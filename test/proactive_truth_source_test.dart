import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _section(String source, String start, String end) {
  final int from = source.indexOf(start);
  expect(from, greaterThanOrEqualTo(0), reason: 'missing section $start');
  final int to = source.indexOf(end, from + start.length);
  expect(to, greaterThan(from), reason: 'missing end of $start');
  return source.substring(from, to);
}

void main() {
  final String source = File('lib/main.dart').readAsStringSync();

  test('主动提示不注入时钟活动，只由真实owner topic触发他的话题', () {
    final String heartbeat = _section(
      source,
      'String _heartbeatPrompt({',
      'static const String _chatNudge',
    );
    expect(heartbeat, isNot(contains('activityAt(')));
    expect(heartbeat, isNot(contains('你刚自己逛了一圈')));
    expect(heartbeat, isNot(contains('_heart.familiar')));
    expect(heartbeat, isNot(contains('又看到你')));
    expect(
      heartbeat,
      contains('final OwnerTopic? ownerTopic = _ownerTopic();'),
    );
    expect(
      RegExp(r'hasAboutHim:\s*ownerTopic != null').hasMatch(heartbeat),
      isTrue,
    );
    expect(heartbeat, contains('if (kind == SpeakKind.aboutHim) {'));
    expect(heartbeat, contains('ownerConversationHint(ownerTopic)'));
  });

  test('交互时间来自实际user消息，不来自聚焦或助手更新时间', () {
    final String proactive = _section(
      source,
      'String _proactiveContext(Settings s)',
      'String _systemPrompt(Settings s)',
    );
    final String heartbeat = _section(
      source,
      'String _heartbeatPrompt({',
      'static const String _chatNudge',
    );
    final String topicReader = _section(
      source,
      'OwnerTopic? _ownerTopic()',
      'String _voiceNudgeLine()',
    );
    expect(proactive, isNot(contains('activityAt(')));
    expect(proactive, contains('lastReplyAt: lastUserAt'));
    expect(proactive, contains('_ownerTopic()?.at'));
    expect(heartbeat, contains('lastReplyAt: ownerTopic?.at'));
    expect(
      RegExp(
        r"m\.role\s*==\s*'user'\s*&&\s*m\.content\.trim\(\)\.isNotEmpty",
      ).hasMatch(topicReader),
      isTrue,
    );
  });

  test('用于判断feed话题的最近话茬只保留用户正文', () {
    final String recentTalk = _section(
      source,
      'String _recentTalk()',
      'List<FeedItem> _shareMaterial(',
    );
    expect(
      RegExp(
        r"m\.role\s*==\s*'user'\s*&&\s*m\.content\.trim\(\)\.isNotEmpty",
      ).hasMatch(recentTalk),
      isTrue,
    );
    expect(recentTalk, isNot(contains('.where((m) => m.content')));
  });
}
