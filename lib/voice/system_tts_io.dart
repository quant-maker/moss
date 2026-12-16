import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

/// 一个系统语音引擎。
class SystemTtsEngine {
  const SystemTtsEngine({required this.package, required this.name});

  final String package;
  final String name;
}

const MethodChannel _ch = MethodChannel('moss/tts');

/// 这台机器装了哪些语音引擎。空表 = 真没装。
Future<List<SystemTtsEngine>> listSystemTtsEngines() async {
  try {
    final List<Object?>? raw =
        await _ch.invokeMethod<List<Object?>>('engines');
    if (raw == null) return const <SystemTtsEngine>[];
    return <SystemTtsEngine>[
      for (final Object? e in raw)
        if (e is Map)
          SystemTtsEngine(
            package: '${e['package'] ?? ''}',
            name: '${e['name'] ?? e['package'] ?? ''}',
          ),
    ];
  } catch (e) {
    debugPrint('[moss] 列语音引擎失败：$e');
    return const <SystemTtsEngine>[];
  }
}

/// 试一下这个引擎：返回一句人话（能说中文 / 缺数据 / 不支持）。
Future<String> probeSystemTts(String? package) async {
  try {
    final String? detail = await _ch
        .invokeMethod<String>('probe', <String, Object?>{'package': package})
        .timeout(const Duration(seconds: 8));
    return detail ?? '引擎没有回答';
  } on PlatformException catch (e) {
    return '起不来：${e.message ?? e.code}';
  } catch (e) {
    return '起不来：$e';
  }
}

/// 用系统引擎说一句。
///
/// [awaitCompletion] 为 false 时照样等引擎回调（有的引擎说完才回），
/// 调用方用 `unawaited` 就行——别让朗读挡住聊天。
Future<void> speakSystemTts({
  String? package,
  required String text,
  double rate = 0.52,
  double pitch = 1.05,
}) async {
  await _ch.invokeMethod<bool>('speak', <String, Object?>{
    'package': package,
    'text': text,
    'rate': rate,
    'pitch': pitch,
  });
}
