import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/conversation_intent.dart';
import 'package:moss/main.dart';

/// Extract implementation sections rather than pinning source line numbers or
/// requiring a particular formatter layout inside a method.
String _section(String source, String start, String end) {
  final int from = source.indexOf(start);
  expect(from, greaterThanOrEqualTo(0), reason: 'missing section $start');
  final int to = source.indexOf(end, from + start.length);
  expect(to, greaterThan(from), reason: 'missing end of $start');
  return source.substring(from, to);
}

void _expectBefore(String source, String first, String later) {
  final int a = source.indexOf(first);
  final int b = source.indexOf(later);
  expect(a, greaterThanOrEqualTo(0), reason: 'missing $first');
  expect(b, greaterThan(a), reason: '$first must precede $later');
}

void main() {
  final String source = File('lib/main.dart').readAsStringSync();

  test('普通 system 保留主人、记忆和工具能力，不默认注入主动状态', () {
    final String system = _section(
      source,
      'String _systemPrompt(Settings s)',
      'Future<void> _send(',
    );
    expect(system, contains('s.persona.trim()'));
    expect(system, contains('timelineBlock(<RecentTurn>['));
    expect(system, contains('for (final Message m in _messages)'));
    expect(system, contains('if (s.memoryEnabled) _factsPrompt'));
    expect(system, contains('if (s.memoryEnabled) _recallLine'));
    expect(system, contains('_onlineAgentCapabilities(s.localCompanionMnn)'));
    final String onlineTools = _section(
      source,
      'String _onlineAgentCapabilities(bool offline)',
      'String _systemPrompt(Settings s)',
    );
    expect(onlineTools, contains("if (offline) return '';"));
    expect(onlineTools, contains('你可以调用这些工具：'));
    final Settings defaults = Settings(
      baseUrl: 'https://synthetic.invalid/v1',
      apiKey: 'synthetic-key',
      model: 'synthetic-model',
      persona: 'synthetic-owner-persona',
    );
    expect(defaults.localCompanionMnn, isFalse);
    expect(system, isNot(contains('_selfLifeLine()')));
    expect(system, isNot(contains('_proactiveContext(')));
    expect(system, isNot(contains('_skills.promptLine()')));
    expect(system, isNot(contains('_usage.promptLine')));

    final String ordinaryTurn = _section(
      source,
      'Future<String> _runAgent()',
      'Future<void> _answerWithWhatWeHave(',
    );
    expect(
      ordinaryTurn,
      contains("{'role': 'system', 'content': _systemPrompt(s)}"),
    );
    expect(
      ordinaryTurn,
      contains('...debugOrdinaryChatHistoryWindowForEvaluation(_messages),'),
    );
    final String ordinaryHistory = _section(
      source,
      'List<Map<String, dynamic>> debugOrdinaryChatHistoryWindowForEvaluation(',
      '/// Conversation history that survives restarts.',
    );
    expect(ordinaryHistory, contains('tail[i].toJson()'));
    expect(ordinaryTurn, isNot(contains('suppressProactiveTurn')));
    expect(ordinaryTurn, isNot(contains("return 'SILENCE'")));
  });

  test('feed、心跳与工具历史只在主动 generation 的 nudge 中补上', () {
    final String proactiveTurn = _section(
      source,
      'Future<String> _runProactiveTurn(',
      'Future<void> _digestMemory(',
    );
    expect(proactiveTurn, contains('_proactiveContext(s)'));
    expect(proactiveTurn, contains('_skills.promptLine()'));
    expect(proactiveTurn, contains('_usage.promptLine'));
    expect(proactiveTurn, contains('nudge: proactiveNudge'));
    expect(proactiveTurn, contains("role: m.role, content: m.content"));
    expect(proactiveTurn, contains('systemPrompt: _systemPrompt(s)'));
  });

  test('真实 role=user 的最后正文不会被后方 assistant 或 feed 覆盖', () {
    final OwnerTopicAnalysis latest = latestOwnerIntentFromMessages(<Message>[
      Message('user', '算了，聊点别的吧'),
      Message('assistant', '你如何看待死亡'),
      Message('feed_author', '你不是机器人吗'),
    ]);
    expect(latest.intent, OwnerTopicIntent.leaveOldTopic);
    expect(latest.normalizedText, '算了，聊点别的吧');
    expect(latest.skipUnrelatedExternalMaterial, isTrue);

    final OwnerTopicAnalysis continued =
        latestOwnerIntentFromMessages(<Message>[
          Message('user', '你如何看待死亡'),
          Message('assistant', '这是我的回答'),
          Message('feed_author', '为什么'),
          Message('user', '为什么'),
        ], previousIntent: OwnerTopicIntent.reflective);
    expect(continued.intent, OwnerTopicIntent.reflective);
    expect(continued.followUpIsContinuation, isTrue);

    final OwnerTopicAnalysis nextRequest =
        latestOwnerIntentFromMessages(<Message>[
          Message('user', '你如何看待死亡'),
          Message('assistant', '我的看法'),
          Message('user', '我想明白了，给我一首歌'),
        ], previousIntent: continued.intent);
    expect(nextRequest.intent, OwnerTopicIntent.ordinary);
    expect(nextRequest.suppressProactiveTurn, isFalse);
  });

  test('恢复及切换历史会从真实主人文字重建短追问关系', () {
    final OwnerTopicAnalysis restored = latestOwnerIntentFromMessages(<Message>[
      Message('user', '你如何看待死亡'),
      Message('assistant', '我的看法'),
      Message('user', '为什么'),
      Message('assistant', ''),
    ]);
    expect(restored.intent, OwnerTopicIntent.reflective);
    expect(restored.followUpIsContinuation, isTrue);
    expect(restored.suppressProactiveTurn, isTrue);

    final OwnerTopicAnalysis newSession = latestOwnerIntentFromMessages(
      <Message>[Message('user', '我想明白了，给我一首歌'), Message('assistant', '好的')],
    );
    expect(newSession.intent, OwnerTopicIntent.ordinary);
    expect(newSession.skipUnrelatedExternalMaterial, isFalse);
    expect(
      latestOwnerIntentFromMessages(const <Message>[]).intent,
      OwnerTopicIntent.ordinary,
    );
  });

  test('普通回答拿到当前明示的话题边界，而不是硬编码一段回复', () {
    final String system = _section(
      source,
      'String _systemPrompt(Settings s)',
      'Future<void> _send(',
    );
    // Tolerate formatter line breaks, but still require the current-owner call.
    expect(
      system,
      contains(
        RegExp(
          r'ownerConversationGuidance\s*\(\s*_latestOwnerIntent\(\)\s*,?\s*\)',
        ),
      ),
    );
    expect(
      ownerConversationGuidance(analyzeOwnerTopic('算了，聊点别的吧')),
      contains('停止沿续旧话题'),
    );
    expect(
      ownerConversationGuidance(analyzeOwnerTopic('你不是机器人吗')),
      allOf(contains('直接回答自己是 AI'), isNot(contains('死亡'))),
    );
    expect(
      ownerConversationGuidance(analyzeOwnerTopic('你如何看待死亡')),
      allOf(
        contains('先回应他原话'),
        contains('没有人类亲历也不是回避思考或拒答的理由'),
        contains('不要默认他悲伤、痛苦或需要安慰'),
      ),
    );
    expect(ownerConversationGuidance(analyzeOwnerTopic('给我一首歌')), isEmpty);
  });

  test('leaveOldTopic 在预算与feed遍历前截断候选，两个主动入口均先让路', () {
    final String share = _section(
      source,
      'List<FeedItem> _shareMaterial(',
      'Future<void> _maybeHeartbeatShare(',
    );
    _expectBefore(
      share,
      '_shouldSuppressUnrelatedExternalMaterial()',
      '_linkBudgetOpen(now)',
    );
    _expectBefore(
      share,
      '_shouldSuppressUnrelatedExternalMaterial()',
      '_inbox.items',
    );

    final String heartbeat = _section(
      source,
      'String _heartbeatPrompt({',
      'static const String _chatNudge',
    );
    expect(heartbeat, contains("return 'SILENCE'"));
    _expectBefore(
      heartbeat,
      'ownerIntent.suppressProactiveTurn',
      '_heart.lastNote',
    );
    expect(heartbeat, contains('includeExternalMaterial'));

    final String initiative = _section(
      source,
      'Future<String> _runInitiative(',
      'String _initiativeStatusFrom(',
    );
    _expectBefore(
      initiative,
      'ownerIntent.suppressProactiveTurn',
      '_shareMaterial(DateTime.now()',
    );
    _expectBefore(
      initiative,
      'ownerIntent.suppressProactiveTurn',
      '_speakUp(trigger, mode)',
    );
  });

  test('普通股票不屏蔽素材或工具，特殊意图只挡主动轮而不改正常回复', () {
    final OwnerTopicAnalysis stocks = analyzeOwnerTopic('分析 NVIDIA 股票为什么涨');
    expect(stocks.intent, OwnerTopicIntent.ordinary);
    expect(stocks.suppressProactiveTurn, isFalse);
    expect(stocks.skipUnrelatedExternalMaterial, isFalse);

    const Map<String, OwnerTopicIntent> special = <String, OwnerTopicIntent>{
      '算了，聊点别的吧': OwnerTopicIntent.leaveOldTopic,
      '你不是机器人吗': OwnerTopicIntent.identityCheck,
      '你如何看待死亡': OwnerTopicIntent.reflective,
    };
    for (final MapEntry<String, OwnerTopicIntent> fixture in special.entries) {
      final OwnerTopicAnalysis analyzed = analyzeOwnerTopic(fixture.key);
      expect(analyzed.intent, fixture.value);
      expect(analyzed.suppressProactiveTurn, isTrue, reason: fixture.key);
      expect(
        analyzed.skipUnrelatedExternalMaterial,
        isTrue,
        reason: fixture.key,
      );
    }

    final String ordinaryTurn = _section(
      source,
      'Future<String> _runAgent()',
      'Future<void> _answerWithWhatWeHave(',
    );
    expect(ordinaryTurn, contains('await _streamTurn'));
    expect(ordinaryTurn, contains('await _execTool'));
    expect(ordinaryTurn, isNot(contains('_latestOwnerIntent()')));
  });
}
