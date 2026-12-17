import 'package:flutter/services.dart';

import 'chat_reply.dart';

const MethodChannel _channel = MethodChannel('moss/replies');

class PlatformChatRepliesGateway implements ChatReplyGateway {
  Future<Map<String, dynamic>> _call(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    try {
      final Map<String, dynamic>? raw = await _channel
          .invokeMapMethod<String, dynamic>(method, args)
          .timeout(const Duration(seconds: 8));
      if (raw == null) return <String, dynamic>{'ok': false, 'error': '手机没有回应'};
      return raw;
    } catch (e) {
      return <String, dynamic>{'ok': false, 'error': '$e'};
    }
  }

  @override
  Future<ChatReplySnapshot> snapshot() async {
    final Map<String, dynamic> raw = await _call('snapshot');
    final bool granted = raw['granted'] == true;
    // 权限刚被撤掉时，内存中的旧通知也不能继续作为可选对象露出来。
    final List<ChatReplyMessage> messages = granted
        ? (raw['messages'] as List? ?? const <Object?>[])
            .map(ChatReplyMessage.fromMap)
            .whereType<ChatReplyMessage>()
            .toList()
        : <ChatReplyMessage>[];
    return ChatReplySnapshot(
      granted: granted,
      connected: raw['connected'] == true,
      messages: messages,
      error: (raw['error'] ?? '').toString(),
    );
  }

  @override
  Future<String> openPermissionSettings() => _result(_call('settings'));

  @override
  Future<String> sendReply(ChatReplyMessage message, String text) => _result(_call(
        'reply',
        <String, dynamic>{
          'id': message.id,
          'text': text,
          'at': message.at,
          'body': message.body,
        },
      ));

  @override
  Future<String> openThread(ChatReplyMessage message) => _result(_call(
        'open',
        <String, dynamic>{'id': message.id},
      ));

  static Future<String> _result(Future<Map<String, dynamic>> result) async {
    final Map<String, dynamic> raw = await result;
    if (raw['ok'] == true) return '';
    return (raw['error'] ?? '手机没有完成这一步').toString();
  }
}
