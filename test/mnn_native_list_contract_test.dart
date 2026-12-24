import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/local_llm.dart';

void main() {
  group('real JNI Java List contract', () {
    test('native consumes List rather than Java object arrays', () {
      final source = File(
        'android/app/src/main/cpp/moss_llm.cpp',
      ).readAsStringSync();
      expect(
        source,
        contains('jstring config, jobject messages, jint maxTokens'),
      );
      expect(source, contains('env->FindClass("java/util/List");'));
      expect(source, contains('env->GetMethodID(listClass, "size", "()I");'));
      expect(
        source,
        contains(
          'env->GetMethodID(listClass, "get", "(I)Ljava/lang/Object;");',
        ),
      );
      expect(source, contains('env->CallIntMethod(messages, sizeMethod);'));
      expect(
        source,
        contains('env->CallObjectMethod(messages, getMethod, i);'),
      );
      expect(source, contains('env->DeleteLocalRef(listClass);'));
      expect(source, isNot(contains('jobjectArray messages,')));
      expect(source, isNot(contains('env->GetArrayLength(messages);')));
      expect(
        source,
        isNot(contains('env->GetObjectArrayElement(messages, i);')),
      );
      expect(source, contains('Java_app_moss_moss_LocalMnnBridge_generate'));
    });
  });

  group('Dart to native-invocable role/text maps', () {
    tearDown(() => LocalLlmEngine.invokerForTesting = null);

    test(
      'keeps owner question, prior viewpoint and later request in order',
      () async {
        Map<String, dynamic>? capturedArgs;
        LocalLlmEngine.invokerForTesting = (method, args) async {
          expect(method, 'generate');
          capturedArgs = Map<String, dynamic>.from(args);
          return '一份来自本地调用桩的回答';
        };
        final answer = await LocalLlmEngine.generate(
          configPath: '/synthetic/qwen/config.json',
          messages: [
            (role: 'user', text: '死亡意味着什么，你怎么看？'),
            (role: 'assistant', text: '我认为应该珍惜当下。'),
            (role: 'user', text: '别回避，展开你刚才的观点。'),
          ],
          maxNewTokens: 160,
        );
        expect(answer, '一份来自本地调用桩的回答');
        expect(capturedArgs, isNotNull);
        expect(capturedArgs!['configPath'], '/synthetic/qwen/config.json');
        expect(capturedArgs!['maxNewTokens'], 160);
        final messages = (capturedArgs!['messages'] as List)
            .cast<Map<String, dynamic>>();
        expect(messages.map((m) => m['role']), ['user', 'assistant', 'user']);
        expect(messages.map((m) => m['text']), [
          '死亡意味着什么，你怎么看？',
          '我认为应该珍惜当下。',
          '别回避，展开你刚才的观点。',
        ]);
      },
    );
  });
}
