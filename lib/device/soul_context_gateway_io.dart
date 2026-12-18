import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'soul_context_gateway.dart';

const MethodChannel _channel = MethodChannel('moss/soul_context');

Future<Map<String, Object?>> _callNative(
  String method,
  Map<String, Object?> arguments,
) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    return const <String, Object?>{
      'ok': false,
      'supported': false,
      'granted': false,
      'capturing': false,
      'active': false,
      'nodes': <Object>[],
      'error': 'SOUL 单会话读取目前只在 Moss 安卓版试用',
    };
  }
  try {
    final raw = await _channel
        .invokeMapMethod<String, Object?>(method, arguments)
        .timeout(const Duration(seconds: 6));
    if (raw == null) {
      return const <String, Object?>{
        'ok': false,
        'error': 'SOUL 会话读取没有返回结果',
        'nodes': <Object>[],
      };
    }
    return Map<String, Object?>.from(raw);
  } catch (e) {
    return <String, Object?>{
      'ok': false,
      'error': '读取 SOUL 会话失败：$e',
      'nodes': <Object>[],
    };
  }
}

class PlatformSoulContextGateway extends SoulContextGateway {
  const PlatformSoulContextGateway() : super.internal(_callNative);

  @visibleForTesting
  const PlatformSoulContextGateway.withCallback(super.callback)
    : super.internal();
}
