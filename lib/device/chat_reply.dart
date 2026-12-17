/// 聊天消息通知的模型与平台接口。
/// 不把远程输入实现暴露成一个可以任意调用 / 任意发送的 Agent 工具。
library;

export 'chat_reply_web.dart' if (dart.library.io) 'chat_reply_io.dart';

class ChatReplyMessage {
  const ChatReplyMessage({
    required this.id,
    required this.app,
    required this.appName,
    required this.sender,
    required this.body,
    required this.at,
    required this.canReply,
  });

  final String id;
  final String app;
  final String appName;
  final String sender;
  final String body;
  final int at;
  final bool canReply;

  static ChatReplyMessage? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final String id = (raw['id'] ?? '').toString();
    final String app = (raw['app'] ?? '').toString();
    if (id.isEmpty || !kChatReplyApps.containsKey(app)) return null;
    return ChatReplyMessage(
      id: id,
      app: app,
      appName: kChatReplyApps[app]!,
      sender: (raw['sender'] ?? kChatReplyApps[app]).toString(),
      body: (raw['body'] ?? '').toString(),
      at: (raw['at'] as num?)?.toInt() ?? 0,
      canReply: raw['canReply'] == true,
    );
  }

  String get label => '$appName · $sender';
}

const Map<String, String> kChatReplyApps = <String, String>{
  'com.tencent.mm': '微信',
  'com.tencent.mobileqq': 'QQ',
  'com.tencent.tim': 'TIM',
  'cn.soulapp.android': 'SOUL',
};

class ChatReplySnapshot {
  const ChatReplySnapshot({
    required this.granted,
    required this.connected,
    required this.messages,
    this.error = '',
  });

  final bool granted;
  final bool connected;
  final List<ChatReplyMessage> messages;
  final String error;
}

/// 这些动作都需要主人在 UI 中明确点击；agent 并无独立发送消息的能力。
abstract class ChatReplyGateway {
  Future<ChatReplySnapshot> snapshot();

  /// 打开系统的通知使用权页。空串 = 已打开，非空 = 失败原因。
  Future<String> openPermissionSettings();

  /// 对原通知提交草稿，而非自己向任意联系人发明一段新消息。
  /// 返回空串 = 已交给聊天软件，非空 = 拒绝或失败原因。
  Future<String> sendReply(ChatReplyMessage message, String text);

  /// 打开原来的聊天窗口。用户可在这里二次核对实际是否发出。
  Future<String> openThread(ChatReplyMessage message);
}
