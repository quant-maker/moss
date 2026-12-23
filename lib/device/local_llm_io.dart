import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef LocalLlmMessage = ({String role, String text});

/// Only a bounded text-generation request. No other phone action is exposed.
class LocalLlmEngine {
  static const MethodChannel _channel = MethodChannel('moss/local_llm');

  // A reply and a SOUL draft must not allocate two full local engines at once.
  static Future<void> _requestTail = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() work) {
    final request = _requestTail.then((_) => work());
    _requestTail = request.then<void>((_) {}, onError: (_, __) {});
    return request;
  }

  @visibleForTesting
  static Future<Object?> Function(String method, Map<String, dynamic> args)?
  invokerForTesting;

  static Future<Object?> _call(String method, Map<String, dynamic> args) async {
    final hook = invokerForTesting;
    if (hook != null) return hook(method, args);
    if (method == 'status') return _channel.invokeMethod<String>('status');
    if (method == 'generate')
      return _channel.invokeMethod<String>('generate', args);
    throw ArgumentError.value(method, 'method');
  }

  static Future<String> status() async =>
      (await _call('status', const {})).toString();

  static Future<String> generate({
    required String configPath,
    required List<LocalLlmMessage> messages,
    int maxNewTokens = 96,
  }) async {
    return _serialized<String>(() async {
      if (configPath.trim().isEmpty) throw StateError('本机模型路径为空');
      final payload = <Map<String, String>>[
        for (final m in messages)
          if (m.text.trim().isNotEmpty) {'role': m.role, 'text': m.text},
      ];
      if (payload.isEmpty) throw StateError('没有要回复的内容');
      try {
        final result = await _call('generate', {
          'configPath': configPath,
          'messages': payload,
          'maxNewTokens': maxNewTokens,
        });
        final text = (result ?? '').toString().trim();
        if (text.isEmpty) throw StateError('本机模型没有生成可发送的文字');
        return text;
      } catch (e) {
        if (e is StateError) rethrow;
        throw StateError('本机起草失败：$e');
      }
    });
  }
}
