import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moss/main.dart' show ChatPage, Message, Settings;
import 'package:moss/ui/message_list.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Synthetic MockClient/SSE only: no real HTTP, Android, JNI, model,
/// notification, contact, or device lifecycle is exercised by this test file.
Settings _settings() => Settings(
  baseUrl: 'https://synthetic.invalid/v1',
  apiKey: 'synthetic-key',
  model: 'synthetic-online-model',
  persona: '仅用于生命周期回归的合成主聊天人格。',
  memoryEnabled: false,
  proactiveEnabled: false,
  proactiveShareEnabled: false,
  sceneEnabled: false,
  comfyUrl: '',
  ttsEnabled: false,
);

List<Message> _seed() => <Message>[
  Message('user', '此前的普通问题', at: DateTime.utc(2030, 1, 1, 10)),
  Message('assistant', '此前的普通回答', at: DateTime.utc(2030, 1, 1, 10, 1)),
];

http.Response _textResponse(String text) => http.Response.bytes(
  utf8.encode(
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    })}\n\ndata: [DONE]\n\n',
  ),
  200,
  headers: <String, String>{'content-type': 'text/event-stream; charset=utf-8'},
);

Future<dynamic> _mountedChat(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump(const Duration(milliseconds: 25));
  expect(find.byType(ChatPage), findsOneWidget);
  return tester.state(find.byType(ChatPage));
}

Future<void> _submitOwner(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.testTextInput.receiveAction(TextInputAction.send);
  await tester.pump();
}

List<Message> _history(WidgetTester tester) => List<Message>.of(
  tester.widget<MessageList>(find.byType(MessageList)).messages,
);

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(ready(), isTrue, reason: '真实的 post-frame owner drain 没有收尾');
}

Future<void> _pumpSeveral(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter_tts'),
      (call) async => null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_tts'),
        null,
      ),
    );
    addTearDown(AppPalette.resetSkin);
  });

  testWidgets('主动文本回复结束后，两条排队主人话各自只生成一次普通回复', (tester) async {
    final dynamic state = await _mountedChat(tester);
    final release = Completer<http.Response>();
    final proactiveStarted = Completer<void>();
    final requests = <Map<String, dynamic>>[];
    var calls = 0;

    http.Client clientFactory() => MockClient((request) async {
      calls++;
      requests.add(jsonDecode(request.body) as Map<String, dynamic>);
      if (calls == 1) {
        proactiveStarted.complete();
        return release.future;
      }
      return _textResponse(calls == 2 ? '第一条普通答复' : '第二条普通答复');
    });

    late final Future<String> proactive;
    await tester.runAsync(() async {
      proactive =
          state.debugSpeakUpForTesting(
                settings: _settings(),
                messages: _seed(),
                clientFactory: clientFactory,
              )
              as Future<String>;
    });
    await tester.pump();
    await tester.runAsync(
      () => proactiveStarted.future.timeout(const Duration(seconds: 2)),
    );
    await tester.pump();

    // Both submissions take the production _send -> _enqueue branch while the
    // real proactive callback is still awaiting its first generation.
    await _submitOwner(tester, '第一条主人话');
    await _submitOwner(tester, '第二条主人话');
    expect(calls, 1, reason: '排队不能抢先并发新的普通生成');
    expect(find.text('排队 2'), findsOneWidget);

    late String outcome;
    await tester.runAsync(() async {
      release.complete(_textResponse('主动答复'));
      outcome = await proactive.timeout(const Duration(seconds: 2));
    });
    expect(outcome, 'sent-chat');

    await _pumpUntil(
      tester,
      () =>
          calls == 3 &&
          _history(tester).length == 7 &&
          _history(tester).last.content == '第二条普通答复',
    );
    await _pumpSeveral(tester);

    expect(calls, 3, reason: 'proactive drain 与普通轮自己的 drain 不得重复发送');
    expect(requests, hasLength(3));
    for (final entry in <({int request, String owner})>[
      (request: 1, owner: '第一条主人话'),
      (request: 2, owner: '第二条主人话'),
    ]) {
      final messages = requests[entry.request]['messages'] as List;
      expect(
        messages.where(
          (message) =>
              message['role'] == 'user' && message['content'] == entry.owner,
        ),
        hasLength(1),
      );
    }

    final history = _history(tester);
    expect(history.map((message) => message.role), <String>[
      'user',
      'assistant',
      'assistant',
      'user',
      'assistant',
      'user',
      'assistant',
    ]);
    expect(history.map((message) => message.content), <String>[
      '此前的普通问题',
      '此前的普通回答',
      '主动答复',
      '第一条主人话',
      '第一条普通答复',
      '第二条主人话',
      '第二条普通答复',
    ]);
  });

  testWidgets('主动选择 SILENCE 也释放队列；之后没有额外代发生成', (tester) async {
    final dynamic state = await _mountedChat(tester);
    final release = Completer<http.Response>();
    final proactiveStarted = Completer<void>();
    var calls = 0;

    http.Client clientFactory() => MockClient((request) async {
      calls++;
      if (calls == 1) {
        proactiveStarted.complete();
        return release.future;
      }
      return _textResponse('安静之后的普通答复');
    });

    late final Future<String> proactive;
    await tester.runAsync(() async {
      proactive =
          state.debugSpeakUpForTesting(
                settings: _settings(),
                messages: _seed(),
                clientFactory: clientFactory,
              )
              as Future<String>;
    });
    await tester.pump();
    await tester.runAsync(
      () => proactiveStarted.future.timeout(const Duration(seconds: 2)),
    );
    await tester.pump();
    await _submitOwner(tester, '安静路径的主人话');
    expect(calls, 1);

    late String outcome;
    await tester.runAsync(() async {
      release.complete(_textResponse('SILENCE'));
      outcome = await proactive.timeout(const Duration(seconds: 2));
    });
    expect(outcome, 'silent');

    await _pumpUntil(
      tester,
      () =>
          calls == 2 &&
          _history(tester).length == 4 &&
          _history(tester).last.content == '安静之后的普通答复',
    );
    await _pumpSeveral(tester);

    expect(calls, 2, reason: '没有遗留队列时不得自行再开一轮普通生成');
    expect(_history(tester).map((message) => message.role), <String>[
      'user',
      'assistant',
      'user',
      'assistant',
    ]);
    expect(_history(tester).map((message) => message.content), <String>[
      '此前的普通问题',
      '此前的普通回答',
      '安静路径的主人话',
      '安静之后的普通答复',
    ]);
    expect(
      _history(tester).any((message) => message.content.contains('SILENCE')),
      isFalse,
    );
  });

  testWidgets('主动轮完成时从未排队，就不创建 owner 请求', (tester) async {
    final dynamic state = await _mountedChat(tester);
    var calls = 0;
    http.Client clientFactory() => MockClient((request) async {
      calls++;
      return _textResponse('只有主动答复');
    });

    late String outcome;
    await tester.runAsync(() async {
      outcome =
          await state.debugSpeakUpForTesting(
                settings: _settings(),
                messages: _seed(),
                clientFactory: clientFactory,
              )
              as String;
    });
    expect(outcome, 'sent-chat');
    await _pumpSeveral(tester);

    expect(calls, 1);
    expect(_history(tester).map((message) => message.content), <String>[
      '此前的普通问题',
      '此前的普通回答',
      '只有主动答复',
    ]);
    expect(find.byType(TextField), findsOneWidget);
  });
}
