import 'chat_reply.dart';

/// 浏览器没有安卓「通知使用权」，明确不支持，不显示假的通知列表。
class PlatformChatRepliesGateway implements ChatReplyGateway {
  static const String _why = '网页读不到手机聊天通知，请在 Moss 安卓版里用这项';

  @override
  Future<String> openPermissionSettings() async => _why;

  @override
  Future<ChatReplySnapshot> snapshot() async => const ChatReplySnapshot(
        granted: false,
        connected: false,
        messages: <ChatReplyMessage>[],
        error: _why,
      );

  @override
  Future<String> sendReply(ChatReplyMessage message, String text) async => _why;

  @override
  Future<String> openThread(ChatReplyMessage message) async => _why;
}
