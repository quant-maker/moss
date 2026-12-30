import 'uninstall_cleanup.dart';

const String _unsupportedReason =
    '当前是 Web，浏览器没有可供 Moss 核对的 Android 私有模型目录；'
    '这里不能检查、删除或宣称模型已经清理。请在 Android App 内操作。';

class WebUninstallCleanupProcess implements UninstallCleanupProcess {
  const WebUninstallCleanupProcess();

  @override
  bool get supported => false;

  @override
  String get supportReason => _unsupportedReason;

  @override
  Future<ModelCleanupInventory> inspect() async {
    return const ModelCleanupInventory(
      supported: false,
      supportReason: _unsupportedReason,
      entries: <ModelCleanupEntry>[],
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
    return const ModelCleanupReport(
      supported: false,
      supportReason: _unsupportedReason,
      completelyRemoved: false,
      entries: <ModelCleanupResultEntry>[],
      problems: <String>[_unsupportedReason],
    );
  }
}

UninstallCleanupProcess createUninstallCleanupProcess() =>
    const WebUninstallCleanupProcess();
