import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moss/companion/initiative.dart';
import 'package:moss/companion/game_store.dart';
import 'package:moss/companion/generated_game_document.dart';
import 'package:moss/companion/self_journal.dart';
import 'package:moss/main.dart';
import 'package:moss/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Settings _settings() => Settings(
  baseUrl: 'https://synthetic.invalid/v1',
  apiKey: 'synthetic',
  model: 'synthetic',
  persona: 'synthetic',
  memoryEnabled: false,
  proactiveEnabled: false,
  proactiveShareEnabled: false,
  sceneEnabled: false,
  comfyUrl: '',
);

http.Response _reply({String? text, List<Map<String, dynamic>>? calls}) =>
    http.Response.bytes(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'choices': <Object>[
            <String, Object>{
              'message': <String, dynamic>{
                'role': 'assistant',
                'content': text,
                if (calls != null) 'tool_calls': calls,
              },
            },
          ],
        }),
      ),
      200,
      headers: <String, String>{
        'content-type': 'application/json; charset=utf-8',
      },
    );

Map<String, dynamic> _call(
  String name,
  Map<String, dynamic> args, {
  String id = 'call-1',
}) => <String, dynamic>{
  'id': id,
  'type': 'function',
  'function': <String, String>{'name': name, 'arguments': jsonEncode(args)},
};

Future<dynamic> _mount(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(theme: AppTheme.dark(), home: const ChatPage()),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  await tester.pump(const Duration(seconds: 3));
  return tester.state(find.byType(ChatPage));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('空闲项目真实存为本机作品，回执不算收入', (tester) async {
    final state = await _mount(tester);
    var calls = 0;
    http.Client client() => MockClient((request) async {
      calls++;
      if (calls == 1) {
        return _reply(
          calls: <Map<String, dynamic>>[
            _call('make_game', <String, dynamic>{
              'title': '单键节拍原型',
              'html':
                  '''<style>body{font-family:system-ui}button{border-radius:14px;font-size:16px}</style>
              <button onclick="score++">节拍</button><button onclick="score=0">重开</button>
              <script>let score=0;function tick(){requestAnimationFrame(tick)}tick();</script>''',
              'note': '验证单键交互，尚未测试市场需求',
            }),
          ],
        );
      }
      return _reply(text: 'SILENCE');
    });
    final result = await tester.runAsync<String>(
      () => state.debugSpeakUpForTesting(
        settings: _settings(),
        messages: <Message>[Message('user', '自己做个小作品')],
        trigger: InitiativeTrigger.presence,
        clientFactory: client,
      ),
    );
    expect(result, 'silent');
    final games = await tester.runAsync(() => GameStore().list());
    expect(games!.single.title, '单键节拍原型');
    expect(games.single.html, contains('score++'));
    final book = await tester.runAsync(SelfJournal.load);
    expect(book!.events.single.source, 'app_receipt');
    expect(book.events.single.text, contains(games.single.id));
    expect(book.incomeFen, 0);
    expect(
      generatedGameDocument(games.single.html),
      contains("connect-src 'none'"),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('空闲响应晚于停止，不执行迟到的工具，也不发主动消息', (tester) async {
    final state = await _mount(tester);
    final started = Completer<void>();
    final response = Completer<http.Response>();
    var calls = 0;
    late Future<String> turn;
    await tester.runAsync(() async {
      turn =
          state.debugSpeakUpForTesting(
                settings: _settings(),
                messages: <Message>[Message('user', '自己想想')],
                trigger: InitiativeTrigger.presence,
                clientFactory: () => MockClient((request) {
                  calls++;
                  started.complete();
                  return response.future;
                }),
              )
              as Future<String>;
    });
    for (var i = 0; i < 40 && !started.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(started.isCompleted, isTrue);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('turn-stop')));
    await tester.runAsync(() async {
      response.complete(
        _reply(
          calls: <Map<String, dynamic>>[
            _call('self_reflect', <String, dynamic>{'project': '迟到的不应保存'}),
          ],
        ),
      );
      expect(await turn, 'silent');
    });
    expect(calls, 1);
    final book = await tester.runAsync(SelfJournal.load);
    expect(book!.project, isEmpty);
    expect(book.events, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('真实普通 JSON tool-call 回路写自己的观点，下一轮继续接着聊；拆句不丢后半段', (tester) async {
    final state = await _mount(tester);
    var count = 0;
    final bodies = <Map<String, dynamic>>[];
    http.Client client() => MockClient((request) async {
      bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
      count++;
      if (count == 1) {
        return _reply(
          calls: <Map<String, dynamic>>[
            _call('self_reflect', <String, dynamic>{
              'project': '做一个单手用的番茄钟',
              'next_step': '先验证暂停和继续的交互',
              'thought': <String, String>{
                'topic': '暂停键',
                'position': '保持一个主按钮',
                'reason': '减轻单手操作负担',
              },
              'mood': 'curious',
              'reason': '想验证一个主按钮是否足够',
            }),
          ],
        );
      }
      if (count == 2) return _reply(text: '我想先把单手操作做好。|||暂停和继续共用一个按钮。');
      return _reply(text: '先验证那个主按钮。');
    });
    final first = await tester.runAsync<dynamic>(
      () => state.debugRunAgentForTesting(
        settings: _settings(),
        messages: <Message>[
          Message('user', '自己选一个项目做'),
          Message('assistant', ''),
        ],
        clientFactory: client,
      ),
    );
    expect(first.reply, '我想先把单手操作做好。|||暂停和继续共用一个按钮。');
    expect(
      (first.messages as List<Message>)
          .where((m) => m.role == 'assistant')
          .map((m) => m.content),
      <String>['我想先把单手操作做好。', '暂停和继续共用一个按钮。'],
    );
    final book = await tester.runAsync(SelfJournal.load);
    expect(book!.project, '做一个单手用的番茄钟');
    expect(book.incomeFen, 0);
    expect(
      bodies[1]['messages'].any(
        (m) =>
            m['role'] == 'tool' && (m['content'] as String).contains('已留在本机'),
      ),
      isTrue,
    );
    await tester.runAsync<dynamic>(
      () => state.debugRunAgentForTesting(
        settings: _settings(),
        messages: <Message>[
          ...first.messages as List<Message>,
          Message('user', '下一步呢'),
          Message('assistant', ''),
        ],
        clientFactory: client,
      ),
    );
    expect(
      (bodies.last['messages'] as List).first['content'],
      contains('做一个单手用的番茄钟'),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('空闲只给本机项目工具，恶意请求摄像头被执行层拒绝，沉默仍保存想法', (tester) async {
    final state = await _mount(tester);
    var calls = 0;
    final posts = <Map<String, dynamic>>[];
    http.Client client() => MockClient((request) async {
      posts.add(jsonDecode(request.body) as Map<String, dynamic>);
      calls++;
      if (calls == 1) {
        return _reply(
          calls: <Map<String, dynamic>>[
            _call('take_photo', <String, dynamic>{
              'purpose': '不应执行',
            }, id: 'forbidden'),
            _call('self_reflect', <String, dynamic>{
              'project': '一个离线时钟',
              'next_step': '画出状态转换',
            }, id: 'allowed'),
          ],
        );
      }
      return _reply(text: 'SILENCE');
    });
    final result = await tester.runAsync<String>(
      () => state.debugSpeakUpForTesting(
        settings: _settings(),
        messages: <Message>[
          Message('user', '我去忙会儿'),
          Message('assistant', '好'),
        ],
        trigger: InitiativeTrigger.presence,
        mode: InitiativeMode.chat,
        clientFactory: client,
      ),
    );
    expect(result, 'silent');
    final names = (posts.first['tools'] as List)
        .map((t) => t['function']['name'])
        .toSet();
    expect(names, kOwnProjectTools);
    expect(
      (posts[1]['messages'] as List).any(
        (m) =>
            m['role'] == 'tool' &&
            (m['content'] as String).contains('没有执行其它操作'),
      ),
      isTrue,
    );
    final book = await tester.runAsync(SelfJournal.load);
    expect(book!.project, '一个离线时钟');
    expect(book.incomeFen, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
