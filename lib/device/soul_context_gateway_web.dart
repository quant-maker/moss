import 'soul_context_gateway.dart';

Future<Map<String, Object?>> _unsupported(
  String method,
  Map<String, Object?> arguments,
) async => const <String, Object?>{
  'ok': false,
  'supported': false,
  'granted': false,
  'nodes': <Object>[],
  'error': 'SOUL 单会话读取只在 Moss 安卓版试用；网页不假装能读取手机上的会话。',
};

class PlatformSoulContextGateway extends SoulContextGateway {
  const PlatformSoulContextGateway() : super.internal(_unsupported);
  const PlatformSoulContextGateway.withCallback(super.callback) : super.internal();
}
