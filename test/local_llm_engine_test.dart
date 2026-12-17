import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/local_llm.dart';
import 'package:moss/device/local_llm_web.dart' as web_engine;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => LocalLlmEngine.invokerForTesting = null);

  test('消息与 system/user 角色原样传入，模型配置使用 config.json 完整路径', () async {
    Map<String, dynamic>? captured;
    LocalLlmEngine.invokerForTesting = (method, args) async {
      expect(method, 'generate');
      captured = args;
      return '你先吃，我晚一点到。';
    };
    final text = await LocalLlmEngine.generate(
      configPath: r'/data/user/0/app.moss.moss/files/llm/config.json',
      messages: const [
        (role: 'system', text: '只写自然的正文'),
        (role: 'user', text: '回复下面这句话：下班一起吃饭吗？'),
      ],
      maxNewTokens: 96,
    );
    expect(text, '你先吃，我晚一点到。');
    expect(captured!['configPath'], endsWith('/llm/config.json'));
    expect(captured!['maxNewTokens'], 96);
    expect(captured!['messages'], [
      {'role': 'system', 'text': '只写自然的正文'},
      {'role': 'user', 'text': '回复下面这句话：下班一起吃饭吗？'},
    ]);
  });

  test('空输入和空模型路径都会明确拒绝，不调用推理', () async {
    var called = false;
    LocalLlmEngine.invokerForTesting = (_, _) async {
      called = true;
      return '不应生成';
    };
    await expectLater(
      LocalLlmEngine.generate(configPath: ' ', messages: const [
        (role: 'user', text: '一个真实的问题'),
      ]),
      throwsStateError,
    );
    await expectLater(
      LocalLlmEngine.generate(configPath: '/valid/config.json', messages: const []),
      throwsStateError,
    );
    expect(called, isFalse);
  });

  test('原生返回空内容时不冒充已写好正文', () async {
    LocalLlmEngine.invokerForTesting = (_, _) async => null;
    await expectLater(
      LocalLlmEngine.generate(
        configPath: '/valid/config.json',
        messages: const [(role: 'user', text: '今晚几点见？')],
      ),
      throwsStateError,
    );
  });

  test('状态探测不依赖真实设备', () async {
    LocalLlmEngine.invokerForTesting = (method, args) async {
      expect(method, 'status');
      expect(args, isEmpty);
      return 'MNN 与 llm 原生库可以加载';
    };
    expect(await LocalLlmEngine.status(), contains('可以加载'));
  });

  test('原生异常保留给界面；绝不在本类中回退到云端', () async {
    LocalLlmEngine.invokerForTesting = (_, _) async {
      throw Exception('模型文件和当前 MNN 不兼容');
    };
    await expectLater(
      LocalLlmEngine.generate(
        configPath: '/valid/config.json',
        messages: const [(role: 'user', text: '会下雨吗？')],
      ),
      throwsA(predicate<Object>((error) =>
          error is StateError && error.message.contains('本机起草失败'))),
    );
  });

  test('Web 返回真实能力说明，不能假装安卓原生模型已经可用', () async {
    expect(await web_engine.LocalLlmEngine.status(), contains('安卓'));
    expect(
      web_engine.LocalLlmEngine.generate(
        configPath: '/web/config.json',
        messages: const [(role: 'user', text: '这句不会被拿去假装本地推理')],
      ),
      throwsA(isA<UnsupportedError>()),
    );
  });
}
