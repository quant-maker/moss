import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/chat_reply.dart';
import 'package:moss/device/local_llm.dart';
import 'package:moss/device/local_llm_models.dart';
import 'package:moss/device/reply_composer.dart';
import 'package:moss/device/reply_engine_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ChatReplyMessage sourceMessage = ChatReplyMessage(
  id: 'local-test-1',
  app: 'com.tencent.mm',
  appName: '微信',
  sender: '小周',
  body: '今晚一起吃饭吗？给你看一张照片[图片]',
  at: 1700000000000,
  canReply: true,
);

LocalLlmInspection fileInspection({required bool ready}) {
  return LocalLlmInspection(
    model: qwen3_06BMnn,
    supported: true,
    supportReason: '',
    modelDir: '/models/llm_qwen_06',
    configPath: '/models/llm_qwen_06/config.json',
    files: const <LocalLlmFileInspection>[],
    ready: ready,
    problems: ready
        ? const <String>[]
        : const <String>['llm.mnn.weight 还没有下载完整'],
    warnings: const <String>[],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => LocalLlmEngine.invokerForTesting = null);

  test('默认只有原来的在线方式，用户选过本机才记住本机', () async {
    expect(await ReplyEnginePreference.read(), ReplyEngineKind.online);
    await ReplyEnginePreference.write(ReplyEngineKind.localMnn);
    expect(await ReplyEnginePreference.read(), ReplyEngineKind.localMnn);
    await ReplyEnginePreference.write(ReplyEngineKind.online);
    expect(await ReplyEnginePreference.read(), ReplyEngineKind.online);
  });

  test('无法识别的偏好会报错，不会退回在线模型', () async {
    SharedPreferences.setMockInitialValues({
      ReplyEnginePreference.key: 'local_model_but_not_a_supported_name',
    });
    await expectLater(
      ReplyEnginePreference.read(),
      throwsA(isA<StateError>().having((e) => e.message, '原因', contains('不会'))),
    );
  });

  test('真实准备结果给 config.json；只带当前这条消息与主人选定要求', () async {
    Map<String, dynamic>? args;
    LocalLlmEngine.invokerForTesting = (method, payload) async {
      expect(method, 'generate');
      args = payload;
      return '草稿：我七点能到，先别点太多菜。';
    };
    final out = await composeLocalReply(
      sourceMessage,
      '告诉他我七点能到',
      inspectionOverride: fileInspection(ready: true),
    );
    expect(out, '我七点能到，先别点太多菜。');
    expect(args!['configPath'], '/models/llm_qwen_06/config.json');
    expect(args!['maxNewTokens'], 96);
    final List<Object?> messages = args!['messages'] as List<Object?>;
    expect(messages, hasLength(2));
    final String serialized = messages.toString();
    expect(serialized, contains('今晚一起吃饭吗？'));
    expect(serialized, contains('告诉他我七点能到'));
    expect(serialized, contains('文字提示'));
    expect(serialized, isNot(contains('[图片] 的内容是这个花园里有一朵红花')));
  });

  test('文件没下载齐不能一律写给服务端，也不会调用本机推理', () async {
    var called = false;
    LocalLlmEngine.invokerForTesting = (_, _) async {
      called = true;
      return '这个回复不应该生成';
    };
    await expectLater(
      composeLocalReply(
        sourceMessage,
        '自然回答',
        inspectionOverride: fileInspection(ready: false),
      ),
      throwsA(isA<StateError>().having((e) => e.message, '提示', contains('不会改用在线模型'))),
    );
    expect(called, isFalse);
  });

  test('平台本身不支持时说明真因', () async {
    await expectLater(
      composeLocalReply(
        sourceMessage,
        '自然回答',
        inspectionOverride: LocalLlmInspection.unsupported('浏览器没有安卓 MNN 库'),
      ),
      throwsStateError,
    );
  });

  test('对话控制标记不会混入交给主人检查的正文', () async {
    LocalLlmEngine.invokerForTesting = (_, _) async => '<|im_start|>assistant\n你好。<|im_end|>';
    await expectLater(
      composeLocalReply(
        sourceMessage,
        '打个招呼',
        inspectionOverride: fileInspection(ready: true),
      ),
      throwsStateError,
    );
  });
}
