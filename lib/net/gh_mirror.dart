/// 从 GitHub Releases 下模型：一条线路不通就换下一条。
///
/// 2026-12-16 主人手机上实测：`Failed host lookup: 'github.com' (errno = 7)` ——
/// 国内移动网络里 github.com 连域名都解析不出来，于是四个模型一个都下不成。
/// 光给一句 "下载失败" 没用，得**换线路**，并且把每条线路的错因摊开。
///
/// 镜像清单（2026-12 实测，`gh-proxy.com` / `ghfile.geekertao.top` / `ghproxy.cfd`
/// 都能取到 147 MB 的 tarball，回 206）按"快的排前面"排；直连仍排第一，
/// 因为它通的时候最快、也不占别人带宽。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

/// 直连 + 几个 GitHub 加速镜像（前缀拼到完整 GitHub 地址前面）。
const List<String> kGitHubMirrors = <String>[
  '',
  'https://gh-proxy.com/',
  'https://ghfile.geekertao.top/',
  'https://ghproxy.cfd/',
  'https://ghproxy.net/',
];

/// 把一个 GitHub 地址展开成"要按顺序试的地址"。
List<String> ghMirrorUrls(String githubUrl) {
  if (!githubUrl.startsWith('http')) return <String>[githubUrl];
  return <String>[
    for (final String m in kGitHubMirrors)
      m.isEmpty ? githubUrl : '$m$githubUrl',
  ];
}

/// 地址里的主机名，给用户看"哪条线路挂了"。
String mirrorHostLabel(String url) {
  final Uri? u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return url;
  return u.host;
}

/// 所有线路都失败——每条线路的错因都在这里，界面照抄就行。
class ModelMirrorException implements Exception {
  ModelMirrorException(this.what, this.attempts);

  /// 「模型下载失败」之类的前缀。
  final String what;

  /// 形如 `github.com：Failed host lookup`。
  final List<String> attempts;

  @override
  String toString() =>
      '$what（${attempts.length} 条线路都不通）：${attempts.join('；')}';
}

/// 把 [githubUrl] 指向的文件抓到 [target]，按顺路换镜像。
///
/// 先写 `xxx.part`，成功才改名——断网不会留下"看着存在、其实是半个"的模型。
Future<void> downloadWithMirrors(
  String githubUrl,
  File target, {
  void Function(double progress)? onProgress,
}) async {
  final List<String> attempts = <String>[];
  for (final String url in ghMirrorUrls(githubUrl)) {
    try {
      await _fetchOne(url, target, onProgress);
      return;
    } catch (e) {
      attempts.add('${mirrorHostLabel(url)}：${_brief(e)}');
      debugPrint('[moss] 下载线路失败 $url：$e');
    }
  }
  throw ModelMirrorException('模型下载失败', attempts);
}

Future<void> _fetchOne(
  String url,
  File target,
  void Function(double progress)? onProgress,
) async {
  final File part = File('${target.path}.part');
  await target.parent.create(recursive: true);
  if (await part.exists()) await part.delete();

  final http.Client client = http.Client();
  IOSink? sink;
  try {
    final http.StreamedResponse res = await client
        .send(http.Request('GET', Uri.parse(url)))
        .timeout(const Duration(seconds: 40));
    if (res.statusCode != 200 && res.statusCode != 206) {
      throw Exception('HTTP ${res.statusCode}');
    }
    final int total = res.contentLength ?? 0;
    int got = 0;
    sink = part.openWrite();
    await for (final List<int> chunk in res.stream) {
      sink.add(chunk);
      got += chunk.length;
      if (total > 0) {
        onProgress?.call((got / total).clamp(0.0, 1.0));
      }
    }
    await sink.flush();
    await sink.close();
    sink = null;
    if (got == 0) throw Exception('收到 0 字节');
    if (total > 0 && got < total) {
      throw Exception('只下到 $got/$total 字节');
    }
    await part.rename(target.path);
    onProgress?.call(1);
  } catch (e) {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    if (await part.exists()) {
      try {
        await part.delete();
      } catch (_) {}
    }
    rethrow;
  } finally {
    client.close();
  }
}

String _brief(Object e) {
  final String s = e.toString().replaceFirst('Exception: ', '');
  return s.length > 70 ? '${s.substring(0, 70)}…' : s;
}
