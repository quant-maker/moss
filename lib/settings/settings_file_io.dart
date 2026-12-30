import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import 'settings_file.dart';

/// `flutter test` 里没有插件、也不该往真实磁盘写：整个文件层直接短路，
/// 让测试仍旧走 SharedPreferences 的 mock（不然 channel 不回话，保存会卡住）。
bool get _inTest {
  try {
    return Platform.environment['FLUTTER_TEST'] == 'true';
  } catch (_) {
    return false;
  }
}

const String _fileName = 'settings.json';
const String _dirName = 'moss';

/// 安卓当前进程名 —— Flutter 里它就是包名（`/proc/self/cmdline`）。
///
/// 0.77.0 是靠 `Directory.systemTemp` 往上推私有目录的，可安卓上它不一定
/// 是 `/data/user/0/<包名>/cache`（有的设备/引擎给的是 `/tmp`，App 根本
/// 不可写）。那一刻文件层整层静默失败，设置和历史都退回去靠 prefs——
/// 主人 12-11 说「退出重进又是初始界面」就是这么来的。这里不再猜：
/// 直接从进程名拼出 `/data/user/0/<包名>`，读不了再退回老办法。
String? androidPackageName() {
  if (!Platform.isAndroid) return null;
  try {
    final String raw = File('/proc/self/cmdline').readAsStringSync();
    final String name = raw.split('\u0000').first.trim();
    // 包名只可能是这段字符；带冒号的是子进程（:remote），取冒号前那截。
    final String base = name.contains(':') ? name.split(':').first : name;
    if (RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$').hasMatch(base)) {
      return base;
    }
  } catch (_) {}
  return null;
}

/// 候选目录，按"活得久"排：
///
/// 1. **安卓私有数据目录**：包名从 `/proc/self/cmdline` 拿，直接拼
///    `/data/user/0/<包名>/files`（`/data/data/<包名>` 是同一个地方的软链）。
///    这是 App 自己的地盘，读写不要任何权限，卸载才会没，也不经过任何插件。
/// 2. 从 `Directory.systemTemp` 往上推（老办法，仅当它看起来真在 `/data/` 下）。
/// 3. 缓存目录：系统清缓存会没，但总比丢掉强。
/// 4. 桌面上再兜一个用户数据目录（`%APPDATA%` / `$HOME`）和系统临时目录。
List<Directory> _androidDataDirs() {
  final List<Directory> out = <Directory>[];
  final String? pkg = androidPackageName();
  if (pkg == null) return out;
  out.add(Directory('/data/user/0/$pkg/files/$_dirName'));
  out.add(Directory('/data/data/$pkg/files/$_dirName'));
  out.add(Directory('/data/user/0/$pkg/$_dirName'));
  return out;
}

List<Directory> _candidates() {
  final List<Directory> out = <Directory>[];
  final String sep = Platform.pathSeparator;
  final bool sandboxed = Platform.isAndroid || Platform.isIOS;
  if (Platform.isAndroid) out.addAll(_androidDataDirs());
  if (sandboxed) {
    try {
      final Directory tmp = Directory.systemTemp;
      final String parent = tmp.parent.path;
      // 只在它真的指向 App 的私有区时才排前面；`/tmp` 那种写了也白写。
      if (parent.contains('${sep}data$sep') || parent.contains('${sep}var$sep') ||
          parent.contains('/Library/')) {
        out.add(Directory('$parent$sep$_dirName'));
      }
      out.add(Directory('${tmp.path}$sep$_dirName'));
    } catch (_) {
      // 连临时目录都问不出来，往下走桌面那套兜底。
    }
  }
  try {
    final String? home =
        Platform.environment['APPDATA'] ?? Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      out.add(Directory('$home$sep$_dirName'));
    }
  } catch (_) {}
  try {
    out.add(Directory('${Directory.systemTemp.path}$sep$_dirName'));
  } catch (_) {}
  final List<Directory> unique = <Directory>[];
  final Set<String> seen = <String>{};
  for (final Directory dir in out) {
    if (seen.add(dir.path)) unique.add(dir);
  }
  return unique;
}

/// 系统自己告诉我们的 App 私有目录（0.79.5）。
///
/// 前面那条 `/data/user/0/<包名>` 是从 `/proc/self/cmdline` 拼的，绝大多数机器
/// 都对；可 0.79.1 的体检单显示主人手机上**所有文件路径都是空的**——
/// 要么包名没读对，要么目录不在那个位置（分身/多用户/厂商定制）。
/// 现在插件通道修好了（0.79.4），直接问系统要更准：问得到就排最前面，
/// 问不到（或超时）就照旧用拼出来的那套，两不耽误。
Future<Directory?> _pluginStoreDir() async {
  try {
    final Directory base = await getApplicationSupportDirectory()
        .timeout(const Duration(seconds: 2));
    return Directory('${base.path}${Platform.pathSeparator}$_dirName');
  } catch (e) {
    debugPrint('[moss] 拿不到系统目录，退回猜的那套：$e');
    return null;
  }
}

/// 候选目录（异步版）：系统给的排第一，后面才是猜的。
Future<List<Directory>> _candidatesAsync() async {
  final Directory? plugin = await _pluginStoreDir();
  final List<Directory> out = <Directory>[
    if (plugin != null) plugin,
    ..._candidates(),
  ];
  final List<Directory> unique = <Directory>[];
  final Set<String> seen = <String>{};
  for (final Directory dir in out) {
    if (seen.add(dir.path)) unique.add(dir);
  }
  return unique;
}

/// 给「对话/设置存在哪」用的体检：每个候选目录现在到底有没有、多大。
///
/// 返回的是给人看的行，客户端原样显示（复制给开发者就能定位问题）。
Future<List<String>> probeNamedJson(String name) async {
  final List<String> out = <String>[];
  final String? pkg = androidPackageName();
  out.add('平台：${Platform.operatingSystem}，包名：${pkg ?? '（拿不到）'}');
  out.add('systemTemp：${_safeTemp()}');
  for (final Directory dir in await _candidatesAsync()) {
    final String path = '${dir.path}${Platform.pathSeparator}$name';
    try {
      final File f = File(path);
      if (!await f.exists()) {
        out.add('$path —— 没有');
        continue;
      }
      out.add('$path —— ${await f.length()} 字节');
    } catch (e) {
      out.add('$path —— 读不了：$e');
    }
  }
  return out;
}

String _safeTemp() {
  try {
    return Directory.systemTemp.path;
  } catch (e) {
    return '读不到：$e';
  }
}

/// 只读查询候选目录，供不会创建任何文件的模型清理检查使用。
/// 与 primaryStoreDir 不同，这里不建目录，也不写 .probe。
Future<List<Directory>> primaryStoreCandidates() => _candidatesAsync();

/// 给别的模块（记忆库这类）用的：第一层能写进去的目录。
///
/// 以前只有设置和历史走这条路，记忆库还在用 `path_provider`——
/// 插件通道一断，记忆库压根打不开，而且只 `debugPrint` 一句，
/// 主人在界面上看到的就是"什么都不记得"。
Future<Directory?> primaryStoreDir() async {
  for (final Directory dir in await _candidatesAsync()) {
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
      // 真写一个小文件探一下：能建目录不等于写得进去。
      final File probe = File('${dir.path}${Platform.pathSeparator}.probe');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return dir;
    } catch (_) {
      continue;
    }
  }
  return null;
}

/// 读一个具名 JSON 文件：按同样的目录顺序试一遍，第一个能读到的算数。
///
/// 对话历史也走这条路（0.77）：它以前只存在 SharedPreferences 里，
/// 那条通道一断，过几小时打开就是空对话。
Future<String?> readNamedJson(String name) async {
  if (_inTest) return null;
  for (final Directory dir in await _candidatesAsync()) {
    try {
      final File f = File('${dir.path}${Platform.pathSeparator}$name');
      if (!await f.exists()) continue;
      final String raw = await f.readAsString();
      if (raw.trim().isNotEmpty) return raw;
    } catch (_) {
      continue;
    }
  }
  return null;
}

/// 读设置 JSON；没有文件时返回 null。
Future<String?> readSettingsJson() => readNamedJson(_fileName);

/// 写一个具名 JSON 文件；先写临时文件再改名，写到一半被杀掉也不会留下半截 JSON。
Future<SettingsWriteResult> writeNamedJson(String name, String json) async {
  if (_inTest) {
    return const SettingsWriteResult(SettingsStore.none, '测试环境不写盘');
  }
  final List<Directory> dirs = await _candidatesAsync();
  final bool sandboxed = Platform.isAndroid || Platform.isIOS;
  final List<String> failures = <String>[];
  for (int i = 0; i < dirs.length; i++) {
    final Directory dir = dirs[i];
    try {
      if (!await dir.exists()) await dir.create(recursive: true);
      final File f = File('${dir.path}${Platform.pathSeparator}$name');
      // 具名文件可以带子目录（`sessions/<id>.json`），父目录一并建出来。
      if (f.parent.path != dir.path) {
        await f.parent.create(recursive: true);
      }
      final File tmp = File('${f.path}.tmp');
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(f.path);
      // 安卓/iOS 上第 0 层是私有数据目录，第 1 层是缓存；
      // 桌面没有沙箱，写进用户目录都算持久。
      final SettingsStore store = sandboxed && i > 0
          ? SettingsStore.cache
          : SettingsStore.data;
      return SettingsWriteResult(store, f.path);
    } catch (e) {
      failures.add('${dir.path}: $e');
    }
  }
  return SettingsWriteResult(SettingsStore.none, failures.join('；'));
}

/// 写设置 JSON。
Future<SettingsWriteResult> writeSettingsJson(String json) =>
    writeNamedJson(_fileName, json);
