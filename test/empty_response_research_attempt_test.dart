import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moss/companion/reply_correction_context.dart';
import 'package:moss/main.dart' show ChatPage, ChatStore, Message, Settings;
import 'package:moss/ui/surfaces.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _noActivityError = '本轮没有执行检索，也没有拿到可用正文，不能把没做过的事说成已经查过。';
const _otherToolError = '本轮有工具执行尝试，但模型仍没有给出正文；请按实际回执重试，不能把它说成检索成功，也不能编造失败原因。';
const _question = '你如何看待死亡';
const _previousReply = '死亡是生命的一部分……珍惜当下，不留遗憾。\n原文保留：🙂é，结束。';
const _complaint = '感觉还是差点意思，无法深入灵魂的交流，只能聊很浅薄的话题，没有灵魂';

class _Posted {
  _Posted(this.uri, this.headers, this.body);

  final String uri;
  final Map<String, String> headers;
  final Map<String, dynamic> body;
}

Settings _syntheticSettings() => Settings(
  baseUrl: 'https://synthetic.invalid/v1',
  apiKey: 'synthetic-test-key',
  model: 'synthetic-empty-model',
  persona: '这是纯内存测试角色，不读取真实私聊。',
  memoryEnabled: false,
  proactiveEnabled: false,
  proactiveShareEnabled: false,
  sceneEnabled: false,
  comfyUrl: '',
  ttsEnabled: false,
);

List<Message> _syntheticTurn() => <Message>[
  Message('user', _question, at: DateTime.utc(2030, 1, 1, 10)),
  Message('assistant', _previousReply, at: DateTime.utc(2030, 1, 1, 10, 1)),
  Message('user', _complaint, at: DateTime.utc(2030, 1, 1, 10, 2)),
  Message('assistant', '', at: DateTime.utc(2030, 1, 1, 10, 3)),
];

String _emptySse() => 'data: {"choices":[{"delta":{}}]}\n\ndata: [DONE]\n\n';

String _textSse(String text) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    })}\n\n'
    'data: [DONE]\n\n';

Map<String, dynamic> _call(int index, String id, String name, String args) =>
    <String, dynamic>{
      'index': index,
      'id': id,
      'type': 'function',
      'function': <String, dynamic>{'name': name, 'arguments': args},
    };

String _toolsSse(List<Map<String, dynamic>> calls) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'tool_calls': calls},
        },
      ],
    })}\n\n'
    'data: [DONE]\n\n';

List<dynamic> _sentMessages(_Posted post) =>
    post.body['messages'] as List<dynamic>;

Map<String, dynamic> _postedCorrection(_Posted post) {
  final String system = _sentMessages(post)[0]['content'] as String;
  const String marker = '{"schema":"$kReplyCorrectionContextSchema"';
  final int start = system.indexOf(marker);
  expect(start, greaterThanOrEqualTo(0));
  final int end = system.lastIndexOf('\n\n');
  expect(end, greaterThan(start));
  return jsonDecode(system.substring(start, end)) as Map<String, dynamic>;
}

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

/// Every reply is consumed by the production _streamTurn SSE parser. The
/// MockClient only intercepts that real HTTP send; it never supplies an answer
/// generator or a replacement agent loop.
Future<dynamic> _runWithMock(
  WidgetTester tester,
  dynamic state,
  List<String> responses,
  List<_Posted> posts,
  List<Message> messages,
) async {
  http.Client clientFactory() {
    return MockClient((request) async {
      posts.add(
        _Posted(
          request.url.toString(),
          Map<String, String>.of(request.headers),
          jsonDecode(request.body) as Map<String, dynamic>,
        ),
      );
      final String body = responses[posts.length - 1];
      return http.Response.bytes(
        utf8.encode(body),
        200,
        headers: <String, String>{
          'content-type': 'text/event-stream; charset=utf-8',
        },
      );
    });
  }

  // The mocked HTTP Future and production SSE parser run in runAsync. Widget
  // text and history assertions happen after the real future has returned.
  final dynamic result = await tester.runAsync<dynamic>(
    () => state.debugRunAgentForTesting(
      settings: _syntheticSettings(),
      messages: messages,
      clientFactory: clientFactory,
    ),
  );
  return result;
}

void _expectOnlySyntheticModelPosts(List<_Posted> posts) {
  for (final post in posts) {
    expect(post.uri, 'https://synthetic.invalid/v1/chat/completions');
    expect(post.headers['authorization'], 'Bearer synthetic-test-key');
    expect(post.body['model'], 'synthetic-empty-model');
  }
}

void _expectVisibleError(WidgetTester tester, String message) {
  final Finder notice = find.byType(InlineNotice);
  expect(notice, findsOneWidget);
  final Finder renderedText = find.descendant(
    of: notice,
    matching: find.byType(SelectableText),
  );
  expect(renderedText, findsOneWidget);
  expect(tester.widget<SelectableText>(renderedText).data, message);
  expect(tester.getRect(notice).isEmpty, isFalse);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(AppPalette.resetSkin);
    await _syntheticSettings().save();
    await ChatStore.save(const <Message>[]);
  });

  testWidgets('零工具空正文只发一次 POST，错误可见且原对话逐字保留', (tester) async {
    final dynamic state = await _mountedChat(tester);
    final List<_Posted> posts = <_Posted>[];
    final List<Message> input = _syntheticTurn();

    final dynamic result = await _runWithMock(
      tester,
      state,
      <String>[_emptySse()],
      posts,
      input,
    );
    await tester.pump();

    expect(posts, hasLength(1), reason: '不得发生空的搜索式第二次模型请求');
    _expectOnlySyntheticModelPosts(posts);
    final List<dynamic> sent = _sentMessages(posts.single);
    expect(sent, hasLength(4));
    expect(sent[0]['role'], 'system');
    expect(sent.sublist(1), <Map<String, dynamic>>[
      <String, dynamic>{'role': 'user', 'content': _question},
      <String, dynamic>{'role': 'assistant', 'content': _previousReply},
      <String, dynamic>{'role': 'user', 'content': _complaint},
    ]);
    final Map<String, dynamic> correction = _postedCorrection(posts.single);
    expect(
      (correction['preceding_owner_message'] as Map<String, dynamic>)['text'],
      _question,
    );
    expect(
      (correction['previous_assistant_reply'] as Map<String, dynamic>)['text'],
      _previousReply,
    );
    expect(
      (correction['owner_feedback'] as Map<String, dynamic>)['text'],
      _complaint,
    );
    expect(sent.last['role'], 'user');
    expect(
      sent.any((message) => message['content'] == ''),
      isFalse,
      reason: '正在生成的空 assistant 不能通过最终列表消失来反推；这里检查真实 POST',
    );
    expect(result.reply, isEmpty);
    expect(result.error, _noActivityError);
    _expectVisibleError(tester, _noActivityError);
    final List<Message> retained = result.messages as List<Message>;
    expect(retained.map((message) => message.role), <String>[
      'user',
      'assistant',
      'user',
    ]);
    expect(retained.map((message) => message.content), <String>[
      _question,
      _previousReply,
      _complaint,
    ]);
    expect(retained.any((message) => message.content.trim().isEmpty), isFalse);
    expect(find.textContaining('我搜了一下'), findsNothing);
    expect(find.textContaining('人名说准点儿'), findsNothing);

    // Exercise the actual bound dismissal behavior, without converting the
    // earlier coordinate hit-test warning into a fake successful button tap.
    final InlineNotice notice = tester.widget<InlineNotice>(
      find.byType(InlineNotice),
    );
    expect(notice.onDismiss, isNotNull);
    notice.onDismiss!();
    await tester.pump();
    expect(find.byType(InlineNotice), findsNothing);
    expect(retained.map((message) => message.content), <String>[
      _question,
      _previousReply,
      _complaint,
    ]);
  });

  testWidgets('坏参数和重复搜索不算执行，其它合法工具仍走真实回执后续', (tester) async {
    final dynamic state = await _mountedChat(tester);
    final List<_Posted> posts = <_Posted>[];
    final List<Message> input = _syntheticTurn();
    final dynamic result = await _runWithMock(
      tester,
      state,
      <String>[
        _toolsSse(<Map<String, dynamic>>[
          _call(0, 'bad-search-1', 'search_web', '{not-json'),
          _call(1, 'bad-search-2', 'search_web', '{not-json'),
          _call(2, 'local-recall', 'recall', '{}'),
        ]),
        _emptySse(),
        _emptySse(),
      ],
      posts,
      input,
    );
    await tester.pump();

    // The real recall tool returns its existing local missing-query message;
    // malformed/dedup search names neither open a network connection nor count
    // as research. The third POST is the non-research recovery, not a search.
    expect(posts, hasLength(3));
    _expectOnlySyntheticModelPosts(posts);
    final List<dynamic> second = _sentMessages(posts[1]);
    final List<dynamic> tools = second
        .where((message) => message['role'] == 'tool')
        .toList();
    expect(tools, hasLength(3));
    expect(tools[0]['tool_call_id'], 'bad-search-1');
    expect(tools[0]['content'], contains('工具执行失败'));
    expect(tools[1]['tool_call_id'], 'bad-search-2');
    expect(tools[1]['content'], contains('这一步刚刚做过了'));
    expect(tools[2]['tool_call_id'], 'local-recall');
    expect(tools[2]['content'], '请给出检索关键词');
    final Map<String, dynamic> recovery =
        _sentMessages(posts[2]).last as Map<String, dynamic>;
    expect(recovery['role'], 'system');
    expect(recovery['content'], contains('用对话原文和上面这次工具的真实回执回答'));
    expect(recovery['content'], contains('没有进入 search_web 或 fetch_url 的执行'));
    expect(recovery['content'], isNot(contains('顺口问一句他是不是记错了人名')));
    expect(posts[2].body['max_tokens'], 260);
    expect(posts[2].body.containsKey('tools'), isFalse);
    expect(result.reply, isEmpty);
    expect(result.error, _otherToolError);
    _expectVisibleError(tester, _otherToolError);
    expect(result.messages.map((message) => message.content), <String>[
      _question,
      _previousReply,
      _complaint,
    ]);
    expect(find.textContaining('我搜了一下'), findsNothing);
  });

  testWidgets('合法 search_web 参数进入执行后保留检索兜底，重复项不再执行', (tester) async {
    final dynamic state = await _mountedChat(tester);
    final List<_Posted> posts = <_Posted>[];
    final dynamic result = await _runWithMock(
      tester,
      state,
      <String>[
        _toolsSse(<Map<String, dynamic>>[
          _call(0, 'attempt-1', 'search_web', '{}'),
          _call(1, 'attempt-2', 'search_web', '{}'),
        ]),
        _emptySse(),
        _textSse('已有回执'),
      ],
      posts,
      _syntheticTurn(),
    );
    await tester.pump();

    // Empty query stops inside the existing search_web implementation before
    // any web request. This checks attempt bookkeeping, never network success.
    expect(posts, hasLength(3));
    _expectOnlySyntheticModelPosts(posts);
    final List<dynamic> tools = _sentMessages(
      posts[1],
    ).where((message) => message['role'] == 'tool').toList();
    expect(tools, hasLength(2));
    expect(tools[0]['content'], '要搜什么？给我几个关键词');
    expect(tools[1]['content'], contains('这一步刚刚做过了'));
    final Map<String, dynamic> recovery =
        _sentMessages(posts[2]).last as Map<String, dynamic>;
    expect(recovery['role'], 'system');
    expect(recovery['content'], contains('现在不要调工具了，用上面已经拿到的信息回答'));
    expect(recovery['content'], contains('顺口问一句他是不是记错了人名'));
    expect(posts[2].body['max_tokens'], 260);
    expect(posts[2].body.containsKey('tools'), isFalse);
    expect(result.reply, '已有回执');
    expect(result.error, isNull);
  });
}
