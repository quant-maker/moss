import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/local_companion_chat.dart';
import 'package:moss/device/local_companion_model_card.dart';
import 'package:moss/device/local_llm.dart';
import 'package:moss/device/local_llm_models.dart';
import 'package:moss/main.dart' show ChatPage, Message, Settings;
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

LocalLlmInspection _readyModel() => LocalLlmInspection(
  model: qwen3_06BMnn,
  supported: true,
  supportReason: '',
  modelDir: '/synthetic/qwen-06',
  configPath: '/synthetic/qwen-06/config.json',
  files: const [],
  ready: true,
  problems: const [],
  warnings: const [],
);

Settings _settings({bool local = false, String? apiKey}) => Settings(
  baseUrl: 'https://synthetic.invalid/v1',
  apiKey: apiKey ?? 'synthetic-key',
  model: 'synthetic-online-model',
  persona: '主人自己的主聊天人格；不是通知或 SOUL 草稿中的对方。',
  memoryEnabled: false,
  proactiveEnabled: false,
  proactiveShareEnabled: false,
  ttsEnabled: false,
  localCompanionMnn: local,
);

void _resetHooks() {
  LocalCompanionChat.inspectorForTesting = null;
  LocalLlmEngine.invokerForTesting = null;
}

Future<dynamic> _mountedChat(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  return tester.state(find.byType(ChatPage));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    _resetHooks();
    SharedPreferences.setMockInitialValues({});
    addTearDown(_resetHooks);
    addTearDown(AppPalette.resetSkin);
  });

  test('主聊天原文按角色进入本机；不把 SOUL 角色、图片或控制标记伪装成交互', () async {
    LocalCompanionChat.inspectorForTesting = () async => _readyModel();
    List<LocalLlmMessage>? request;
    final result = await LocalCompanionChat.reply(
      conversation: [
        {'role': 'system', 'content': '主人自己的主聊天人格。'},
        {'role': 'user', 'content': '你如何看待死亡'},
        {'role': 'assistant', 'content': '珍惜当下就好了。'},
        {'role': 'user', 'content': '这个回答太浅了，我想听真正的观点。'},
        {'role': 'assistant', 'content': ''},
        {
          'role': 'user',
          'content': [
            {'type': 'image_url', 'image_url': 'not-text-for-local'},
          ],
        },
      ],
      generator:
          ({
            required configPath,
            required messages,
            int maxNewTokens = 96,
          }) async {
            request = messages;
            expect(maxNewTokens, 160);
            expect(configPath, '/synthetic/qwen-06/config.json');
            return '这是一段真实返回的本地文字。';
          },
    );
    expect(result, '这是一段真实返回的本地文字。');
    expect(request, isNotNull);
    final sent = request!;
    expect(sent.first.role, 'system');
    expect(sent.first.text, contains('主人自己的主聊天人格。'));
    expect(sent.map((m) => m.text).join('\n'), contains('你如何看待死亡'));
    expect(sent.map((m) => m.text).join('\n'), contains('珍惜当下就好了。'));
    expect(sent.map((m) => m.text).join('\n'), contains('这个回答太浅了，我想听真正的观点。'));
    expect(sent.last.text, '这个回答太浅了，我想听真正的观点。');
    expect(sent.any((m) => m.role == 'counterpart'), isFalse);
    expect(sent.any((m) => m.text == 'not-text-for-local'), isFalse);
    expect(sent.first.text, contains('本机 Qwen3 0.6B 纯文字对话'));
  });

  test('未经明确准备或模型不支持时不生成、不使用通知起草上下文', () async {
    var calls = 0;
    LocalCompanionChat.inspectorForTesting = () async => LocalLlmInspection(
      model: qwen3_06BMnn,
      supported: true,
      supportReason: '',
      modelDir: '/synthetic/qwen-06',
      configPath: '/synthetic/qwen-06/config.json',
      files: const [],
      ready: false,
      problems: const ['模型还没下载完整'],
      warnings: const [],
    );
    await expectLater(
      LocalCompanionChat.reply(
        conversation: [
          {'role': 'user', 'content': '断网的回答不要上网'},
        ],
        generator:
            ({
              required configPath,
              required messages,
              int maxNewTokens = 96,
            }) async {
              calls++;
              return '不得生成';
            },
      ),
      throwsStateError,
    );
    expect(calls, 0);

    LocalCompanionChat.inspectorForTesting = () async =>
        LocalLlmInspection.unsupported('需要 Android 原生 MNN');
    await expectLater(
      LocalCompanionChat.reply(
        conversation: [
          {'role': 'user', 'content': '断网的回答不要上网'},
        ],
        generator:
            ({
              required configPath,
              required messages,
              int maxNewTokens = 96,
            }) async {
              calls++;
              return '不得生成';
            },
      ),
      throwsStateError,
    );
    expect(calls, 0);
  });

  testWidgets('主聊天开关真正走本机，不调用 HTTP，也不需要在线 Key', (tester) async {
    LocalCompanionChat.inspectorForTesting = () async => _readyModel();
    Map<String, dynamic>? nativeArgs;
    LocalLlmEngine.invokerForTesting = (method, args) async {
      if (method != 'generate') throw StateError('只允许本机生成调用');
      nativeArgs = args;
      return '这是本机针对原问题生成的回答。';
    };
    final state = await _mountedChat(tester);
    final settings = _settings(local: true, apiKey: '');
    var factoryCalls = 0;
    final result = await tester.runAsync(
      () => state.debugRunAgentForTesting(
        settings: settings,
        messages: [Message('user', '刚刚提到的观点还敢坚持吗？'), Message('assistant', '')],
        clientFactory: () {
          factoryCalls++;
          throw StateError('离线主聊天不能创建 HTTP 客户端');
        },
      ),
    );
    expect(result.reply, '这是本机针对原问题生成的回答。');
    expect(factoryCalls, 0);
    expect(nativeArgs, isNotNull);
    expect(nativeArgs!['configPath'], '/synthetic/qwen-06/config.json');
    expect(nativeArgs!['maxNewTokens'], 160);
    final request = (nativeArgs!['messages'] as List)
        .cast<Map<String, dynamic>>();
    expect(request.any((row) => row['text'] == '刚刚提到的观点还敢坚持吗？'), isTrue);
    expect((request.first['text'] as String).contains('主人自己的主聊天人格'), isTrue);
    expect((request.first['text'] as String).contains('你可以调用这些工具'), isFalse);
  });

  testWidgets('本地生成是串行的，SOUL 与主聊天也不会同时加载两个实例', (tester) async {
    await tester.runAsync(() async {
      final release = Completer<String>();
      final firstStarted = Completer<void>();
      var active = 0;
      var peakActive = 0;
      var calls = 0;
      LocalLlmEngine.invokerForTesting = (method, args) async {
        calls++;
        final index = calls;
        active++;
        if (active > peakActive) peakActive = active;
        if (index == 1) {
          if (!firstStarted.isCompleted) firstStarted.complete();
          final text = await release.future;
          active--;
          return text;
        }
        active--;
        return '第二条回复';
      };
      final first = LocalLlmEngine.generate(
        configPath: '/synthetic/qwen-06/config.json',
        messages: [(role: 'user', text: '第一句')],
      );
      final second = LocalLlmEngine.generate(
        configPath: '/synthetic/qwen-06/config.json',
        messages: [(role: 'user', text: '第二句')],
      );
      await firstStarted.future.timeout(const Duration(seconds: 2));
      expect(calls, 1);
      expect(active, 1);
      release.complete('第一条回复');
      await Future.wait([first, second]);
      expect(calls, 2);
      expect(peakActive, 1);
    });
  });

  testWidgets('准备文件只在用户点击后进行，文件齐备不等于已验证生成', (tester) async {
    var inspections = 0;
    var preparations = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: LocalCompanionModelCard(
            inspect: () async {
              inspections++;
              return _readyModel();
            },
            prepare: ({onProgress}) async {
              preparations++;
              return _readyModel();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(inspections, 1);
    expect(preparations, 0);
    expect(
      find.byKey(const ValueKey('settings-local-model-prepare')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('settings-local-model-prepare')),
    );
    await tester.pump();
    expect(preparations, 1);
    expect(find.textContaining('实际断网回答效果仍要在你的手机上试'), findsOneWidget);
  });

  test('保存本机开关不改变原厂商、地址、Key 或模型', () async {
    final original = _settings(local: true);
    final provider = original.provider;
    final base = original.baseUrl;
    final key = original.apiKey;
    final model = original.model;
    await original.save();
    final loaded = await Settings.load();
    expect(loaded.localCompanionMnn, isTrue);
    expect(loaded.provider, provider);
    expect(loaded.baseUrl, base);
    expect(loaded.apiKey, key);
    expect(loaded.model, model);

    loaded.localCompanionMnn = false;
    await loaded.save();
    final restored = await Settings.load();
    expect(restored.localCompanionMnn, isFalse);
    expect(restored.provider, provider);
    expect(restored.baseUrl, base);
    expect(restored.apiKey, key);
    expect(restored.model, model);
    final stored = await SharedPreferences.getInstance();
    final decoded =
        jsonDecode(stored.getString('moss.settings.v3')!)
            as Map<String, dynamic>;
    expect(decoded.containsKey('localCompanionMnn'), isFalse);
  });
}
