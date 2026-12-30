import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'model_dirs_io.dart';
import 'uninstall_cleanup.dart';

const int _maxEntriesPerModel = 100000;
const String _supportedReason = '只处理五种 Moss 模型目录；最终是否完成以删除后的真实文件系统复核为准。';
const String _nonAndroidReason =
    '这项卸载前模型清理只在 Android App 内提供；当前系统没有可核对的 Android 模型目录，未执行删除。';

@visibleForTesting
typedef ModelCleanupTestDirectoryProvider =
    Future<Directory> Function(ModelCleanupKind kind);

@visibleForTesting
typedef ModelCleanupEntityTypeReader =
    Future<FileSystemEntityType> Function(String path);

@visibleForTesting
typedef ModelCleanupDirectoryLister =
    Stream<FileSystemEntity> Function(Directory directory);

@visibleForTesting
typedef ModelCleanupFileLengthReader = Future<int> Function(File file);

@visibleForTesting
typedef ModelCleanupDirectoryDeleter =
    Future<void> Function(Directory directory);

@visibleForTesting
typedef ModelCleanupIdleProbe = Future<bool> Function();

/// 原始路径的形状检查。绝不 resolveSymbolicLinks，也不靠字符串前缀猜归属。
@visibleForTesting
String? modelCleanupPathProblem(
  String rawPath,
  ModelCleanupKind kind, {
  required bool windows,
}) {
  if (rawPath.isEmpty || rawPath != rawPath.trim()) return '目录路径为空或首尾含空格';
  final bool posixAbsolute = rawPath.startsWith('/');
  final bool windowsAbsolute =
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(rawPath) || rawPath.startsWith(r'\\');
  if (windows ? !windowsAbsolute : !posixAbsolute) return '模型目录必须是原生绝对路径';

  final String slashed = rawPath.replaceAll('\\', '/');
  final List<String> segments = slashed.split('/');
  if (segments.any((String segment) => segment == '..')) {
    return '模型目录不能含 .. 路径段';
  }
  if (segments.any((String segment) => segment == '.')) return '模型目录不能含 . 路径段';
  final List<String> names = segments
      .where((String segment) => segment.isNotEmpty)
      .toList();
  if (names.isEmpty || names.last != kind.name) return '目录名必须精确等于 ${kind.name}';

  final String withTrailingRemoved = slashed.length > 1 && slashed.endsWith('/')
      ? slashed.substring(0, slashed.length - 1)
      : slashed;
  final int lastSlash = withTrailingRemoved.lastIndexOf('/');
  final String parent = lastSlash < 0
      ? ''
      : withTrailingRemoved.substring(0, lastSlash);
  if (parent.isEmpty ||
      parent == '/' ||
      RegExp(r'^[A-Za-z]:$').hasMatch(parent)) {
    return '不能把文件系统根下的直属位置当作模型目录';
  }
  return null;
}

class NativeUninstallCleanupProcess implements UninstallCleanupProcess {
  NativeUninstallCleanupProcess._({
    required ModelCleanupTestDirectoryProvider directoryProvider,
    required ModelCleanupEntityTypeReader typeReader,
    required ModelCleanupDirectoryLister directoryLister,
    required ModelCleanupFileLengthReader lengthReader,
    required ModelCleanupDirectoryDeleter directoryDeleter,
    required ModelCleanupIdleProbe? idleProbe,
    required bool platformSupported,
  }) : _directoryProvider = directoryProvider,
       _typeReader = typeReader,
       _directoryLister = directoryLister,
       _lengthReader = lengthReader,
       _directoryDeleter = directoryDeleter,
       _idleProbe = idleProbe,
       _platformSupported = platformSupported;

  factory NativeUninstallCleanupProcess.production() {
    return NativeUninstallCleanupProcess._(
      directoryProvider: (ModelCleanupKind kind) =>
          modelDir(kind.name, createIfMissing: false),
      typeReader: _realType,
      directoryLister: _realList,
      lengthReader: _realLength,
      directoryDeleter: _realDelete,
      // 当前没有跨 ASR/TTS/超分的统一空闲状态。旧 MNN 仅列作残留清理，
      // 不会启动生成；界面仍不能把“没接入”写成“已验证全部停止”。
      idleProbe: null,
      platformSupported: Platform.isAndroid,
    );
  }

  /// 仅供沙箱测试提供目录与故障。生产入口使用 production()，没有该参数面。
  @visibleForTesting
  factory NativeUninstallCleanupProcess.forTesting({
    required ModelCleanupTestDirectoryProvider directoryProvider,
    ModelCleanupEntityTypeReader typeReader = _realType,
    ModelCleanupDirectoryLister directoryLister = _realList,
    ModelCleanupFileLengthReader lengthReader = _realLength,
    ModelCleanupDirectoryDeleter directoryDeleter = _realDelete,
    ModelCleanupIdleProbe? idleProbe,
  }) {
    return NativeUninstallCleanupProcess._(
      directoryProvider: directoryProvider,
      typeReader: typeReader,
      directoryLister: directoryLister,
      lengthReader: lengthReader,
      directoryDeleter: directoryDeleter,
      idleProbe: idleProbe,
      // 沙箱测试允许 Windows/Linux 临时夹具；不开放到生产入口。
      platformSupported: true,
    );
  }

  final ModelCleanupTestDirectoryProvider _directoryProvider;
  final ModelCleanupEntityTypeReader _typeReader;
  final ModelCleanupDirectoryLister _directoryLister;
  final ModelCleanupFileLengthReader _lengthReader;
  final ModelCleanupDirectoryDeleter _directoryDeleter;
  final ModelCleanupIdleProbe? _idleProbe;
  final bool _platformSupported;
  bool _activeOperation = false;

  @override
  bool get supported => _platformSupported;

  @override
  String get supportReason => supported ? _supportedReason : _nonAndroidReason;

  @override
  Future<ModelCleanupInventory> inspect() async {
    if (!supported) {
      return const ModelCleanupInventory(
        supported: false,
        supportReason: _nonAndroidReason,
        entries: <ModelCleanupEntry>[],
      );
    }
    if (_activeOperation) throw StateError('已有一次模型检查或清理正在进行');
    _activeOperation = true;
    try {
      return await _inspectUnlocked();
    } finally {
      _activeOperation = false;
    }
  }

  Future<ModelCleanupInventory> _inspectUnlocked() async {
    final List<ModelCleanupEntry> entries = <ModelCleanupEntry>[];
    for (final ModelCleanupKind kind in kModelCleanupKinds) {
      try {
        final _DirectoryReading reading = await _readDirectory(
          kind,
          await _directoryProvider(kind),
        );
        entries.add(reading.entry);
      } catch (error) {
        entries.add(
          ModelCleanupEntry(
            kind: kind,
            path: null,
            state: ModelCleanupEntryState.blocked,
            problems: <String>['定位模型目录失败：${modelCleanupErrorText(error)}'],
          ),
        );
      }
    }
    return ModelCleanupInventory(
      supported: true,
      supportReason: _supportedReason,
      entries: List<ModelCleanupEntry>.unmodifiable(entries),
    );
  }

  @override
  Future<ModelCleanupReport> cleanup({
    required Map<String, String> confirmedDirectories,
    required bool confirmOwnedModels,
    required bool confirmDirectoriesExact,
  }) async {
    if (!confirmOwnedModels || !confirmDirectoriesExact) {
      throw StateError('清理模型需要用户明确确认所属目录与精确路径');
    }
    if (!supported) {
      return const ModelCleanupReport(
        supported: false,
        supportReason: _nonAndroidReason,
        completelyRemoved: false,
        entries: <ModelCleanupResultEntry>[],
        problems: <String>[_nonAndroidReason],
      );
    }
    for (final String name in confirmedDirectories.keys) {
      if (modelCleanupKind(name) == null) {
        throw ArgumentError.value(name, 'confirmedDirectories', '不支持的模型目录');
      }
    }
    if (_activeOperation) throw StateError('已有一次模型检查或清理正在进行');
    _activeOperation = true;
    try {
      final Map<String, String> confirmed = Map<String, String>.unmodifiable(
        confirmedDirectories,
      );
      if (confirmed.isEmpty) {
        return const ModelCleanupReport(
          supported: true,
          supportReason: _supportedReason,
          completelyRemoved: false,
          entries: <ModelCleanupResultEntry>[],
          problems: <String>['没有选择包含实际文件的模型目录，未执行删除。'],
        );
      }

      // 不信任页面旧 inventory：所有允许 kind 都重新定位，选中项再核对路径。
      final ModelCleanupInventory fresh = await _inspectUnlocked();
      // 删除前还会按精确路径再读一次；预检条目本身已包含全部文件清单。
      final List<_DirectoryReading> selected = <_DirectoryReading>[];
      final List<String> preflightErrors = <String>[];
      for (final ModelCleanupKind kind in kModelCleanupKinds) {
        final String? expectedPath = confirmed[kind.name];
        if (expectedPath == null) continue;
        final ModelCleanupEntry entry = fresh.entries.singleWhere(
          (ModelCleanupEntry candidate) => candidate.kind.name == kind.name,
        );
        final List<String> problems = <String>[...entry.problems];
        if (entry.path != expectedPath) {
          problems.add('目录路径与确认时不同，需要重新检查：${entry.path ?? '无法定位'}');
        }
        if (!entry.selectable) {
          problems.add('目录在确认后已为空、消失或不再安全，没有把这次操作算作清理完成');
        }
        final _DirectoryReading reading = _DirectoryReading(
          ModelCleanupEntry(
            kind: kind,
            path: entry.path,
            state: entry.state,
            fileCount: entry.fileCount,
            bytes: entry.bytes,
            filePaths: entry.filePaths,
            problems: List<String>.unmodifiable(problems),
          ),
          const <String, int>{},
        );
        selected.add(reading);
        preflightErrors.addAll(problems);
      }

      final ModelCleanupIdleProbe? idleProbe = _idleProbe;
      if (idleProbe != null) {
        try {
          if (!await idleProbe()) {
            preflightErrors.add('检测到模型下载或生成仍在进行，请先等待结束');
          }
        } catch (error) {
          preflightErrors.add('无法确认模型任务已空闲：${modelCleanupErrorText(error)}');
        }
      }
      if (preflightErrors.isNotEmpty) {
        // 整个预检完成前不删除任何一个所选根目录。
        return _blockedReport(selected, <String>[
          '本次预检未通过，未执行任何删除。',
          ...preflightErrors.toSet(),
        ]);
      }

      final List<ModelCleanupResultEntry> results = <ModelCleanupResultEntry>[];
      for (final _DirectoryReading planned in selected) {
        results.add(
          await _deleteAndVerify(planned.entry.kind, planned.entry.path!),
        );
      }
      final bool fullyRemoved =
          results.isNotEmpty &&
          results.every(
            (ModelCleanupResultEntry result) =>
                result.attempted && result.fullyRemoved,
          );
      return ModelCleanupReport(
        supported: true,
        supportReason: _supportedReason,
        completelyRemoved: fullyRemoved,
        entries: List<ModelCleanupResultEntry>.unmodifiable(results),
      );
    } finally {
      _activeOperation = false;
    }
  }

  ModelCleanupReport _blockedReport(
    List<_DirectoryReading> selected,
    List<String> globalProblems,
  ) {
    return ModelCleanupReport(
      supported: true,
      supportReason: _supportedReason,
      completelyRemoved: false,
      entries: List<ModelCleanupResultEntry>.unmodifiable(
        selected.map((_DirectoryReading reading) {
          final ModelCleanupEntry entry = reading.entry;
          return ModelCleanupResultEntry(
            kind: entry.kind,
            path: entry.path,
            attempted: false,
            fullyRemoved: false,
            remainingPaths: _remainingPaths(entry),
            problems: entry.problems,
          );
        }),
      ),
      problems: List<String>.unmodifiable(globalProblems),
    );
  }

  Future<ModelCleanupResultEntry> _deleteAndVerify(
    ModelCleanupKind kind,
    String exactPath,
  ) async {
    final List<String> errors = <String>[];
    _DirectoryReading? inspectedBefore;
    try {
      // 删除前直接复核同一精确路径，包括根类型、嵌套链接和文件可读性。
      final _DirectoryReading current = await _readDirectory(
        kind,
        Directory(exactPath),
      );
      inspectedBefore = current;
      if (!current.entry.selectable || current.entry.path != exactPath) {
        errors.addAll(
          current.entry.problems.isEmpty
              ? const <String>['删除前目录不再可安全清理']
              : current.entry.problems,
        );
        return ModelCleanupResultEntry(
          kind: kind,
          path: exactPath,
          attempted: false,
          fullyRemoved: false,
          remainingPaths: _remainingPaths(current.entry),
          problems: List<String>.unmodifiable(errors),
        );
      }
      if (await _typeReader(exactPath) != FileSystemEntityType.directory) {
        throw StateError('删除前根目录类型发生变化');
      }
      await _directoryDeleter(Directory(exactPath));
    } catch (error) {
      errors.add('删除失败：${modelCleanupErrorText(error)}');
    }

    // 保留真正的删除前清单；即使操作半途失败，也能逐项核实消失的文件。
    final _DirectoryReading before =
        inspectedBefore ?? await _readDirectory(kind, Directory(exactPath));
    final _DirectoryReading after = await _readDirectory(
      kind,
      Directory(exactPath),
    );
    errors.addAll(after.entry.problems);
    int deletedCount = 0;
    int deletedBytes = 0;
    if (after.rootIsLink) {
      // 根变成链接后，即使 file.path 文本仍在原根下，也不能沿它的祖先读目标。
      errors.add('删除后根目录变成链接，未沿其路径核查任何文件，也不能标记完成');
    } else {
      for (final MapEntry<String, int> file in before.fileBytes.entries) {
        try {
          if (await _typeReader(file.key) == FileSystemEntityType.notFound) {
            deletedCount++;
            deletedBytes += file.value;
          }
        } catch (error) {
          errors.add(
            '无法核实旧文件是否移除：${file.key}（${modelCleanupErrorText(error)}）',
          );
        }
      }
    }
    if (after.entry.state != ModelCleanupEntryState.absent) {
      errors.add('删除后该目录或其内容仍存在，不能标记完成');
    }
    final bool fullyRemoved =
        after.entry.state == ModelCleanupEntryState.absent && errors.isEmpty;
    return ModelCleanupResultEntry(
      kind: kind,
      path: exactPath,
      attempted: true,
      fullyRemoved: fullyRemoved,
      deletedFileCount: deletedCount,
      deletedBytes: deletedBytes,
      remainingPaths: _remainingPaths(after.entry),
      problems: List<String>.unmodifiable(errors),
    );
  }

  Future<_DirectoryReading> _readDirectory(
    ModelCleanupKind kind,
    Directory supplied,
  ) async {
    final String raw = supplied.path;
    final String? shapeProblem = modelCleanupPathProblem(
      raw,
      kind,
      windows: Platform.isWindows,
    );
    if (shapeProblem != null) {
      return _blocked(kind, raw, shapeProblem);
    }
    final String root = supplied.absolute.path;
    try {
      final FileSystemEntityType rootType = await _typeReader(root);
      if (rootType == FileSystemEntityType.notFound) {
        return _DirectoryReading(
          ModelCleanupEntry(
            kind: kind,
            path: root,
            state: ModelCleanupEntryState.absent,
          ),
          const <String, int>{},
        );
      }
      if (rootType == FileSystemEntityType.link) {
        return _blocked(kind, root, '模型根目录是链接，拒绝跟随或删除', rootIsLink: true);
      }
      if (rootType != FileSystemEntityType.directory) {
        return _blocked(kind, root, '模型路径不是目录（实际类型：$rootType），拒绝递归删除');
      }

      final List<String> paths = <String>[];
      final Map<String, int> fileBytes = <String, int>{};
      final List<String> problems = <String>[];
      int bytes = 0;
      int entries = 0;
      await for (final FileSystemEntity entity in _directoryLister(
        Directory(root),
      )) {
        entries++;
        if (entries > _maxEntriesPerModel) {
          problems.add('目录条目超过 $_maxEntriesPerModel，停止检查以确保删除范围可控');
          break;
        }
        final String path = entity.absolute.path;
        if (!_insideRoot(root, path, windows: Platform.isWindows)) {
          problems.add('枚举结果越出所选模型目录，拒绝继续：$path');
          continue;
        }
        final FileSystemEntityType type = await _typeReader(path);
        switch (type) {
          case FileSystemEntityType.directory:
            break;
          case FileSystemEntityType.file:
            try {
              final int size = await _lengthReader(File(path));
              paths.add(path);
              fileBytes[path] = size;
              bytes += size;
            } catch (error) {
              problems.add('读不到文件大小：$path（${modelCleanupErrorText(error)}）');
            }
          case FileSystemEntityType.link:
            problems.add('目录内发现链接，拒绝跟随或删除：$path');
          case FileSystemEntityType.notFound:
            problems.add('检查期间文件发生变化：$path');
          default:
            problems.add('目录内存在无法安全处理的文件类型 $type：$path');
        }
      }
      paths.sort();
      final ModelCleanupEntryState state = problems.isNotEmpty
          ? ModelCleanupEntryState.blocked
          : (paths.isEmpty
                ? ModelCleanupEntryState.empty
                : ModelCleanupEntryState.present);
      return _DirectoryReading(
        ModelCleanupEntry(
          kind: kind,
          path: root,
          state: state,
          fileCount: paths.length,
          bytes: bytes,
          filePaths: List<String>.unmodifiable(paths),
          problems: List<String>.unmodifiable(problems),
        ),
        Map<String, int>.unmodifiable(fileBytes),
      );
    } catch (error) {
      return _blocked(kind, root, '无法完整检查模型目录：${modelCleanupErrorText(error)}');
    }
  }

  _DirectoryReading _blocked(
    ModelCleanupKind kind,
    String path,
    String problem, {
    bool rootIsLink = false,
  }) {
    return _DirectoryReading(
      ModelCleanupEntry(
        kind: kind,
        path: path,
        state: ModelCleanupEntryState.blocked,
        problems: <String>[problem],
      ),
      const <String, int>{},
      rootIsLink: rootIsLink,
    );
  }
}

class _DirectoryReading {
  const _DirectoryReading(
    this.entry,
    this.fileBytes, {
    this.rootIsLink = false,
  });

  final ModelCleanupEntry entry;
  final Map<String, int> fileBytes;
  final bool rootIsLink;
}

List<String> _remainingPaths(ModelCleanupEntry entry) {
  return List<String>.unmodifiable(<String>{
    ...entry.filePaths,
    if (entry.path != null && entry.state != ModelCleanupEntryState.absent)
      entry.path!,
  });
}

bool _insideRoot(String root, String candidate, {required bool windows}) {
  String normalize(String value) {
    final String slashed = value.replaceAll('\\', '/');
    return windows ? slashed.toLowerCase() : slashed;
  }

  final String rootPath = normalize(root);
  final String childPath = normalize(candidate);
  if (childPath.split('/').contains('..')) return false;
  final String prefix = rootPath.endsWith('/') ? rootPath : '$rootPath/';
  return childPath.startsWith(prefix) && childPath.length > prefix.length;
}

Future<FileSystemEntityType> _realType(String path) =>
    FileSystemEntity.type(path, followLinks: false);

Stream<FileSystemEntity> _realList(Directory directory) =>
    directory.list(recursive: true, followLinks: false);

Future<int> _realLength(File file) => file.length();

Future<void> _realDelete(Directory directory) async {
  await directory.delete(recursive: true);
}

UninstallCleanupProcess createUninstallCleanupProcess() =>
    NativeUninstallCleanupProcess.production();
