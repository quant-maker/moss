import 'package:flutter_test/flutter_test.dart';
import 'package:moss/net/gh_mirror.dart';

void main() {
  const String ghUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/'
      'kokoro-int8-multi-lang-v1_1.tar.bz2';

  test('直连排第一，后面每个镜像都拼在这个地址前面', () {
    final List<String> urls = ghMirrorUrls(ghUrl);
    expect(urls.first, ghUrl, reason: '直连通的时候最快');
    expect(urls.length, greaterThan(2), reason: '一条不通要能换下一条');
    for (final String m in kGitHubMirrors.where((String m) => m.isNotEmpty)) {
      expect(urls, contains('$m$ghUrl'));
    }
    // 每个地址都还得是 GitHub 那个路径，别把路径拼丢
    for (final String u in urls) {
      expect(u, endsWith('kokoro-int8-multi-lang-v1_1.tar.bz2'));
    }
  });

  test('主机名取出来是给人看的，不是整条地址', () {
    expect(mirrorHostLabel('https://gh-proxy.com/https://github.com/a/b'),
        'gh-proxy.com');
    expect(mirrorHostLabel(ghUrl), 'github.com');
    // 畸形地址不许抛，原样交回去
    expect(mirrorHostLabel('不是地址'), '不是地址');
  });

  test('全部线路失败时，把每条线路的错因摊开', () {
    final ModelMirrorException e = ModelMirrorException(
      '模型下载失败',
      <String>['github.com：连不上', 'gh-proxy.com：超时'],
    );
    expect(e.toString(), contains('2 条线路都不通'));
    expect(e.toString(), contains('github.com：连不上'));
    expect(e.toString(), contains('gh-proxy.com：超时'));
  });

  test('主机清单里没有重复、也没有空壳地址', () {
    final Set<String> seen = <String>{};
    for (final String m in kGitHubMirrors) {
      if (m.isEmpty) continue; // 直连用空串表示
      expect(seen.add(m), isTrue, reason: '重复的镜像没有意义：$m');
      expect(m, startsWith('https://'));
      expect(m, endsWith('/'), reason: '拼地址靠这个斜杠，少了会拼出错误的 URL');
    }
  });
}
