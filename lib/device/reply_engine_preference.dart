import '../settings/kv_store.dart';

/// Which engine is used for the other-chat reply page, not for main chat.
enum ReplyEngineKind { online, localMnn }

abstract final class ReplyEnginePreference {
  static const String key = 'moss.reply.engine.v1';
  static const String _local = 'local_mnn';
  static const String _online = 'online';

  static Future<ReplyEngineKind> read() async {
    final String raw = (await KvStore.getString(key) ?? _online).trim();
    switch (raw) {
      case _local:
        return ReplyEngineKind.localMnn;
      case _online:
      case '':
        return ReplyEngineKind.online;
      default:
        throw StateError('未知的起草方式「$raw」。请在手机行动页重新选择；'
            '不会拿这个错误设置去调用别的模型。');
    }
  }

  static Future<void> write(ReplyEngineKind value) async {
    final String next = value == ReplyEngineKind.localMnn ? _local : _online;
    final bool saved = await KvStore.setString(key, next);
    if (!saved) {
      throw StateError('这次选择没存进本机，下一次打开时需要重选。'
          '这不会改变本次你已经点选的方式。');
    }
  }
}
