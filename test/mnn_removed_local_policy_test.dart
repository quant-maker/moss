import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:moss/device/reply_engine_preference.dart';
import 'package:moss/main.dart' show ChatPage, Message, Settings, SettingsPage;
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

Settings _settings({bool legacy = false, String apiKey = 'preserved-key'}) =>
    Settings(
      provider: 'deepseek',
      baseUrl: 'https://preserved.invalid/v1',
      apiKey: apiKey,
      model: 'preserved-online-model',
      persona: '主人已有人格配置',
      memoryEnabled: false,
      proactiveEnabled: false,
      proactiveShareEnabled: false,
      sceneEnabled: false,
      comfyUrl: '',
      ttsEnabled: false,
      localCompanionMnn: legacy,
    );

Future<dynamic> _mountedChat(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(find.byType(ChatPage), findsOneWidget);
  return tester.state(find.byType(ChatPage));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(AppPalette.resetSkin);
  });

  test('旧本机 flag 的保存与接受在线都不改原 provider/base/key/model/persona', () async {
    final Settings original = _settings(legacy: true);
    final String provider = original.provider;
    final String base = original.baseUrl;
    final String key = original.apiKey;
    final String model = original.model;
    final String persona = original.persona;
    await original.save();
    final Settings loaded = await Settings.load();
    expect(loaded.localCompanionMnn, isTrue);
    expect(loaded.provider, provider);
    expect(loaded.baseUrl, base);
    expect(loaded.apiKey, key);
    expect(loaded.model, model);
    expect(loaded.persona, persona);

    // This is the same explicit transition performed by the settings button.
    loaded.localCompanionMnn = false;
    await loaded.save();
    final Settings accepted = await Settings.load();
    expect(accepted.localCompanionMnn, isFalse);
    expect(accepted.provider, provider);
    expect(accepted.baseUrl, base);
    expect(accepted.apiKey, key);
    expect(accepted.model, model);
    expect(accepted.persona, persona);
    final SharedPreferences stored = await SharedPreferences.getInstance();
    final Map<String, dynamic> decoded =
        jsonDecode(stored.getString('moss.settings.v3')!)
            as Map<String, dynamic>;
    expect(decoded.containsKey('localCompanionMnn'), isFalse);
  });

  testWidgets('legacy flag 在 agent 入口阻断：不创建 HTTP、不自动选轻语或原云端', (tester) async {
    final state = await _mountedChat(tester);
    var factoryCalls = 0;
    final result = await tester.runAsync<dynamic>(
      () => state.debugRunAgentForTesting(
        settings: _settings(legacy: true),
        messages: <Message>[
          Message('user', '不得自动发出去'),
          Message('assistant', ''),
        ],
        clientFactory: () {
          factoryCalls++;
          throw StateError('legacy 不允许创建 HTTP');
        },
      ),
    );
    expect(result.reply, isEmpty);
    expect(result.error, kMnnRemovedMessage);
    expect(factoryCalls, 0);
  });

  testWidgets('legacy flag 也阻断 plainChat：即便原配置完整也不会暗中回退', (tester) async {
    final state = await _mountedChat(tester);
    var posts = 0;
    await tester.runAsync<dynamic>(() async {
      await expectLater(
        state.debugPlainChatForTesting(
          _settings(legacy: true),
          '不得发给任何 provider',
          client: MockClient((request) async {
            posts++;
            throw StateError('禁止 HTTP');
          }),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'policy',
            kMnnRemovedMessage,
          ),
        ),
      );
    });
    expect(posts, 0);
  });

  testWidgets('设置页只有在旧 flag 存在时显示迁移卡，按钮明确接受后才解除阻断', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SettingsPage(
          initial: _settings(legacy: true, apiKey: ''),
          memory: null,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('settings-open-model')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('settings-accept-online-after-mnn')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-local-companion')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('settings-local-model-prepare')),
      findsNothing,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-accept-online-after-mnn')),
    );
    await tester.tap(
      find.byKey(const ValueKey('settings-accept-online-after-mnn')),
    );
    await tester.pump(const Duration(milliseconds: 800));
    final SharedPreferences stored = await SharedPreferences.getInstance();
    final Map<String, dynamic> decoded =
        jsonDecode(stored.getString('moss.settings.v3')!)
            as Map<String, dynamic>;
    expect(decoded.containsKey('localCompanionMnn'), isFalse);
    expect(decoded['provider'], 'deepseek');
    expect(decoded['baseUrl'], 'https://preserved.invalid/v1');
    expect(decoded['model'], 'preserved-online-model');
    expect(decoded['persona'], '主人已有人格配置');
  });
}
