import 'soul_context_gateway_web.dart'
    if (dart.library.io) 'soul_context_gateway_io.dart';

typedef SoulContextCall = Future<Map<String, Object?>> Function(
  String method,
  Map<String, Object?> arguments,
);

abstract class SoulContextGateway {
  const factory SoulContextGateway() = PlatformSoulContextGateway;

  const factory SoulContextGateway.forTesting(SoulContextCall callback) =
      PlatformSoulContextGateway.withCallback;
  const SoulContextGateway.internal(SoulContextCall callback) : _callback = callback;

  final SoulContextCall _callback;

  Future<Map<String, Object?>> call(
    String method, {
    Map<String, Object?> arguments = const <String, Object?>{},
  }) => _callback(method, arguments);
}
