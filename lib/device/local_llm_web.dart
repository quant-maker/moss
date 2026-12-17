import 'package:flutter/foundation.dart';

/// Browsers cannot load an Android MNN library. Never substitute cloud inference.
typedef LocalLlmMessage = ({String role, String text});

class LocalLlmEngine {
  @visibleForTesting
  static Future<Object?> Function(String method, Map<String, dynamic> args)?
      invokerForTesting;

  static const String unsupported = '本机 MNN 只在 Moss 安卓版中可用。'
      '请在手机上安装对应模型；网页不会替你调用云端模型代替本地回复。';

  static Future<String> status() async => unsupported;

  static Future<String> generate({
    required String configPath,
    required List<LocalLlmMessage> messages,
    int maxNewTokens = 96,
  }) async {
    if (invokerForTesting != null) {
      final value = await invokerForTesting!('generate', {
        'configPath': configPath,
        'messages': [
          for (final m in messages) {'role': m.role, 'text': m.text},
        ],
        'maxNewTokens': maxNewTokens,
      });
      return (value ?? '').toString().trim();
    }
    throw UnsupportedError(unsupported);
  }
}
