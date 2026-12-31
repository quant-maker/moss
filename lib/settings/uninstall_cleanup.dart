/// 用户明确选择后，清理 Moss 自己使用的本机模型目录。
///
/// 目录来自各模型实际使用的 modelDir(kind)，不是文件管理器路径输入，
/// 也不包括聊天、设置、Key、记忆、人设、作品、共享下载或系统相册。
library;

import 'uninstall_cleanup_web.dart'
    if (dart.library.io) 'uninstall_cleanup_io.dart'
    as platform;

const List<ModelCleanupKind> kModelCleanupKinds = <ModelCleanupKind>[
  ModelCleanupKind('llm_qwen_06', '旧版 MNN 文字模型残留（仅清理）'),
  ModelCleanupKind('asr_tinyasr', 'TinyASR 本机识别'),
  ModelCleanupKind('asr_dolphin', '旧版 Dolphin 残留（仅清理）'),
  ModelCleanupKind('asr_sensevoice', 'SenseVoice 本机识别'),
  ModelCleanupKind('tts_kokoro', 'Kokoro 本机朗读'),
  ModelCleanupKind('upscale', 'Real-ESRGAN 超分模型'),
];

class ModelCleanupKind {
  const ModelCleanupKind(this.name, this.label);

  /// 同时就是 modelDir 的子目录名，调用者不能改成任意路径。
  final String name;
  final String label;
}

ModelCleanupKind? modelCleanupKind(String name) {
  for (final ModelCleanupKind kind in kModelCleanupKinds) {
    if (kind.name == name) return kind;
  }
  return null;
}

enum ModelCleanupEntryState { absent, empty, present, blocked }

class ModelCleanupEntry {
  const ModelCleanupEntry({
    required this.kind,
    required this.path,
    required this.state,
    this.fileCount = 0,
    this.bytes = 0,
    this.filePaths = const <String>[],
    this.problems = const <String>[],
  });

  final ModelCleanupKind kind;
  final String? path;
  final ModelCleanupEntryState state;
  final int fileCount;
  final int bytes;

  /// 本次真实枚举到的普通文件（包含任何层级和 .part），不使用官方大小猜测。
  final List<String> filePaths;
  final List<String> problems;

  bool get selectable =>
      state == ModelCleanupEntryState.present &&
      path != null &&
      fileCount > 0 &&
      problems.isEmpty;

  String get sizeLabel => formatModelCleanupBytes(bytes);
}

class ModelCleanupInventory {
  const ModelCleanupInventory({
    required this.supported,
    required this.supportReason,
    required this.entries,
  });

  final bool supported;
  final String supportReason;
  final List<ModelCleanupEntry> entries;

  List<ModelCleanupEntry> get selectableEntries =>
      List<ModelCleanupEntry>.unmodifiable(
        entries.where((ModelCleanupEntry entry) => entry.selectable),
      );
}

class ModelCleanupResultEntry {
  const ModelCleanupResultEntry({
    required this.kind,
    required this.path,
    required this.attempted,
    required this.fullyRemoved,
    this.deletedFileCount = 0,
    this.deletedBytes = 0,
    this.remainingPaths = const <String>[],
    this.problems = const <String>[],
  });

  final ModelCleanupKind kind;
  final String? path;
  final bool attempted;

  /// 只有删除后的根目录和文件实查都通过才为 true。
  final bool fullyRemoved;
  final int deletedFileCount;
  final int deletedBytes;
  final List<String> remainingPaths;
  final List<String> problems;

  String get deletedSizeLabel => formatModelCleanupBytes(deletedBytes);
}

class ModelCleanupReport {
  const ModelCleanupReport({
    required this.supported,
    required this.supportReason,
    required this.completelyRemoved,
    required this.entries,
    this.problems = const <String>[],
  });

  final bool supported;
  final String supportReason;
  final bool completelyRemoved;
  final List<ModelCleanupResultEntry> entries;
  final List<String> problems;

  bool get attempted =>
      entries.any((ModelCleanupResultEntry entry) => entry.attempted);
  int get deletedFileCount => entries.fold<int>(
    0,
    (int sum, ModelCleanupResultEntry entry) => sum + entry.deletedFileCount,
  );
  int get deletedBytes => entries.fold<int>(
    0,
    (int sum, ModelCleanupResultEntry entry) => sum + entry.deletedBytes,
  );
  List<String> get remainingPaths => List<String>.unmodifiable(
    entries.expand((ModelCleanupResultEntry entry) => entry.remainingPaths),
  );
  String get deletedSizeLabel => formatModelCleanupBytes(deletedBytes);
}

/// 生产与测试共用的窄接口。生产实现没有任何自定义目录参数。
abstract interface class UninstallCleanupProcess {
  bool get supported;
  String get supportReason;

  Future<ModelCleanupInventory> inspect();

  /// [confirmedDirectories] 来自最近一次界面展示的 kind -> 精确完整路径。
  /// 当前目录不同、出现链接、文件不可读或已知模型任务忙碌时不会删除。
  Future<ModelCleanupReport> cleanup({
    required Map<String, String> confirmedDirectories,
    required bool confirmOwnedModels,
    required bool confirmDirectoriesExact,
  });
}

UninstallCleanupProcess createUninstallCleanupProcess() =>
    platform.createUninstallCleanupProcess();

String formatModelCleanupBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000000) return '${(bytes / 1000).toStringAsFixed(1)} KB';
  if (bytes < 1000000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
  return '${(bytes / 1000000000).toStringAsFixed(2)} GB';
}

String modelCleanupErrorText(Object error) {
  final String text = error.toString().replaceFirst('Exception: ', '');
  return text.length > 220 ? '${text.substring(0, 220)}…' : text;
}
