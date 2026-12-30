import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moss/main.dart' show ChatPage, Settings, SettingsPage;
import 'package:moss/settings/endpoint_memory.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(AppPalette.resetSkin);

  testWidgets('轻语 health/models 只在用户点测试后调用，不自动启动或探服务', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final List<String> paths = <String>[];
    final MockClient client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/health') {
        return http.Response.bytes(
          utf8.encode('{"status":"ok","version":"0.3.0"}'),
          200,
        );
      }
      if (request.url.path == '/v1/models') {
        return http.Response.bytes(
          utf8.encode(
            '{"object":"list","data":[{"id":"actual-current-model"}]}',
          ),
          200,
        );
      }
      return http.Response.bytes(utf8.encode('not found'), 404);
    });
    final Settings settings = Settings(
      provider: 'qingyu',
      baseUrl: 'http://127.0.0.1:18080/v1',
      apiKey: '',
      model: 'qwen3-4b-2507',
      persona: '轻语设置页测试',
      memoryEnabled: false,
      proactiveEnabled: false,
      proactiveShareEnabled: false,
      sceneEnabled: false,
      comfyUrl: '',
      ttsEnabled: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SettingsPage(
          initial: settings,
          memory: null,
          httpClientFactoryForTesting: () => client,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('settings-open-model')));
    await tester.pump();
    expect(paths, isEmpty);
    expect(find.textContaining('由你主动启动服务'), findsOneWidget);

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-qingyu-test')),
    );
    await tester.tap(find.byKey(const ValueKey('settings-qingyu-test')));
    await tester.pump();
    await tester.pump();
    expect(paths, <String>['/health', '/v1/models']);
    expect(find.textContaining('轻语 API 已连通'), findsOneWidget);
    expect(find.textContaining('读取到 1 个模型'), findsOneWidget);
  });

  testWidgets('非轻语页面不会自动发起轻语 health 请求', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    var calls = 0;
    final Settings settings = Settings(
      provider: 'deepseek',
      baseUrl: 'https://preserved.invalid/v1',
      apiKey: '',
      model: 'existing-model',
      persona: '原设置不变',
      memoryEnabled: false,
      proactiveEnabled: false,
      proactiveShareEnabled: false,
      sceneEnabled: false,
      comfyUrl: '',
      ttsEnabled: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SettingsPage(
          initial: settings,
          memory: null,
          httpClientFactoryForTesting: () => MockClient((request) async {
            calls++;
            return http.Response.bytes(utf8.encode('{}'), 200);
          }),
        ),
      ),
    );
    await tester.pump();
    expect(calls, 0);
    expect(find.byKey(const ValueKey('settings-qingyu-test')), findsNothing);
  });

  testWidgets('显式厂商选择与独立迁移后，保存的 Qingyu endpoint 才进入生成', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(480, 2300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const String oldKey = 'deepseek-private-key-A';
    const String qingyuKey = 'qingyu-private-key-B';
    final List<http.Request> requests = <http.Request>[];
    final MockClient client = MockClient((request) async {
      requests.add(request);
      if (request.url.path.endsWith('/models')) {
        return http.Response.bytes(
          utf8.encode('{"object":"list","data":[]}'),
          200,
        );
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode(<String, Object?>{
            'choices': <Object>[
              <String, Object?>{
                'message': <String, String>{
                  'role': 'assistant',
                  'content': '来自已选择且明确迁移后的 Qingyu mock',
                },
              },
            ],
          }),
        ),
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    final EndpointMemory endpoints = EndpointMemory();
    endpoints.remember(
      EndpointMemory.chat,
      'deepseek',
      const EndpointSlot(
        key: oldKey,
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'original-deepseek-model',
      ),
    );
    final Settings initial = Settings(
      provider: 'deepseek',
      baseUrl: 'https://api.deepseek.com/v1',
      apiKey: oldKey,
      model: 'original-deepseek-model',
      persona: '主人原配置',
      endpoints: endpoints,
      localCompanionMnn: true,
      memoryEnabled: false,
      proactiveEnabled: false,
      proactiveShareEnabled: false,
      sceneEnabled: false,
      comfyUrl: '',
      ttsEnabled: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SettingsPage(
          initial: initial,
          memory: null,
          httpClientFactoryForTesting: () => client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-open-model')));
    await tester.pumpAndSettle();
    expect(
      requests.every((request) => request.url.host != '127.0.0.1'),
      isTrue,
      reason: '尚在选择轻语前不应访问它的服务',
    );

    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('轻语 · 本机 LLM API').last);
    await tester.pumpAndSettle();
    TextField keyField() => tester.widget<TextField>(
      find.byKey(const ValueKey('settings-key-chat')),
    );
    TextField modelField() => tester.widget<TextField>(
      find.byKey(const ValueKey('settings-model-chat')),
    );
    expect(keyField().controller!.text, isEmpty, reason: '不串 DeepSeek 的 Key');
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('settings-base-chat')))
          .controller!
          .text,
      'http://127.0.0.1:18080/v1',
    );
    expect(modelField().controller!.text, 'qwen3-4b-2507');
    expect(
      find.byKey(const ValueKey('settings-accept-online-after-mnn')),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const ValueKey('settings-key-chat')),
      qingyuKey,
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    final Settings selected = await Settings.load();
    expect(selected.provider, 'qingyu');
    expect(selected.apiKey, qingyuKey);
    expect(selected.baseUrl, 'http://127.0.0.1:18080/v1');
    expect(selected.localCompanionMnn, isTrue, reason: 'dropdown 不等于联网授权迁移');
    expect(
      selected.endpoints.slotFor(EndpointMemory.chat, 'deepseek').key,
      oldKey,
    );
    expect(
      selected.endpoints.slotFor(EndpointMemory.chat, 'qingyu').key,
      qingyuKey,
    );
    expect(requests.any((request) => request.url.host == '127.0.0.1'), isFalse);

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-accept-online-after-mnn')),
    );
    await tester.tap(
      find.byKey(const ValueKey('settings-accept-online-after-mnn')),
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    final Settings accepted = await Settings.load();
    expect(accepted.localCompanionMnn, isFalse);
    expect(accepted.provider, 'qingyu');
    expect(accepted.apiKey, qingyuKey);
    expect(
      accepted.endpoints.slotFor(EndpointMemory.chat, 'deepseek').key,
      oldKey,
    );

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    final dynamic chatState = tester.state(find.byType(ChatPage));
    final String? answer = await tester.runAsync<String>(
      () => chatState.debugPlainChatForTesting(
        accepted,
        '这条明确发送的文本才能进入轻语 API',
        client: client,
      ),
    );
    expect(answer, '来自已选择且明确迁移后的 Qingyu mock');
    final http.Request completion = requests.singleWhere(
      (request) =>
          request.method == 'POST' &&
          request.url.path == '/v1/chat/completions',
    );
    expect(completion.headers['authorization'], 'Bearer $qingyuKey');
    expect(completion.headers['authorization'], isNot('Bearer $oldKey'));
    final Map<String, dynamic> body =
        jsonDecode(completion.body) as Map<String, dynamic>;
    expect(body['model'], 'qwen3-4b-2507');
    expect(body['messages'][0]['content'], '这条明确发送的文本才能进入轻语 API');
  });
}
