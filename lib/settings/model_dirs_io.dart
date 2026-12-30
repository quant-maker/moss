import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'settings_file.dart';

/// 模型缓存目录（超分模型、语音模型、导出文件）。
///
/// 以前直接用 `path_provider` 的 support 目录——那条插件通道一断就抛，
/// 模型"下好了却放不进去"，语音和超分整块不可用，界面上只看到一句失败。
/// 现在：老位置已经有东西就继续用（别让人重下 200 MB），
/// 否则落到和设置/历史同一套的 App 私有目录。
Future<Directory> modelDir(String sub, {bool createIfMissing = true}) async {
  Directory? old;
  try {
    old = Directory(
      '${(await getApplicationSupportDirectory()).path}$_sep$sub',
    );
    if (createIfMissing) {
      if (await old.exists()) return old;
    } else if (await FileSystemEntity.type(old.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      return old;
    }
  } catch (_) {
    // 通道不通，走下面。
  }

  if (!createIfMissing) {
    // 检查绝不能为了找模型创建私有目录，或让 primaryStoreDir 往别的目录写 .probe。
    // 如果旧 support 与新私有位置都曾落地，只认当前实际存在的那个模型根；
    // 根链接也原样返回，交给清理的 no-follow 检查阻断，不能在这里跟过去。
    final List<Directory> bases = await primaryStoreCandidates();
    final List<Directory> candidates = <Directory>[
      if (old != null) old,
      for (final Directory base in bases) Directory('${base.path}$_sep$sub'),
    ];
    final List<Directory> unique = <Directory>[];
    final Set<String> seen = <String>{};
    for (final Directory dir in candidates) {
      if (seen.add(dir.path)) unique.add(dir);
    }
    for (final Directory dir in unique) {
      try {
        if (await FileSystemEntity.type(dir.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          return dir;
        }
      } catch (_) {
        // 某个候选位置不可读，继续找其他实际模型根。
      }
    }
    // 没有任何物理模型根，只报告一个缺失候选，不能把缺失当已清理。
    for (final Directory dir in unique) {
      try {
        if (await dir.parent.exists()) return dir;
      } catch (_) {}
    }
    if (unique.isNotEmpty) return unique.first;
    throw StateError('找不到可供只读检查的应用模型目录');
  }

  final Directory? base = await primaryStoreDir();
  if (base != null) {
    final Directory dir = Directory('${base.path}$_sep$sub');
    await dir.create(recursive: true);
    return dir;
  }
  // 两个都不行：让它抛，调用方会把原因告诉主人。
  final Directory dir =
      old ??
      Directory('${(await getApplicationSupportDirectory()).path}$_sep$sub');
  await dir.create(recursive: true);
  return dir;
}

String get _sep => Platform.pathSeparator;
