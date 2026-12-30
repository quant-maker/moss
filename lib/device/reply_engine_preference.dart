import '../settings/kv_store.dart';

const String kMnnRemovedMessage =
    'MNN 本机文字推理已从本版移除，旧的本机选择不会自动改用在线或轻语。'
    '请在设置 → 模型与密钥中明确恢复原来的在线配置，或主动选择轻语后再发送。';

enum ReplyEngineKind {
  online,

  /// Decode-only tombstone for <=0.81.x, never an engine offered for new use.
  legacyMnnRemoved,
}

abstract final class ReplyEnginePreference {
  static const String key = 'moss.reply.engine.v1';
  static const String _legacyMnn = 'local_mnn';
  static const String _online = 'online';

  static Future<ReplyEngineKind> read() async {
    final String raw = (await KvStore.getString(key) ?? _online).trim();
    switch (raw) {
      case _legacyMnn:
        return ReplyEngineKind.legacyMnnRemoved;
      case _online:
      case '':
        return ReplyEngineKind.online;
      default:
        throw StateError(
          '未知的起草方式「$raw」。请在手机行动页重新选择；'
          '不会拿这个错误设置去调用别的模型。',
        );
    }
  }

  static Future<void> write(ReplyEngineKind value) async {
    if (value != ReplyEngineKind.online) {
      throw StateError(kMnnRemovedMessage);
    }
    final bool saved = await KvStore.setString(key, _online);
    if (!saved) {
      throw StateError(
        '这次选择没存进本机，下一次打开时需要重选。'
        '这不会改变本次你已经点选的方式。',
      );
    }
  }
}
