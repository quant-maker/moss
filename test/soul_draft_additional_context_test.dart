import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_draft_context.dart';

SoulVisibleNode _text(String value) =>
    SoulVisibleNode(text: value, kind: SoulVisibleNode.kindText);

SoulContextSnapshot _snapshot([List<SoulVisibleNode>? nodes]) =>
    SoulContextSnapshot(
      ok: true,
      granted: true,
      capturing: true,
      active: true,
      capturedAt: 1700000000000,
      expectedSession: 'unverified_fixture_session',
      nodes:
          nodes ??
          <SoulVisibleNode>[
            for (var index = 0; index < 11; index++) _text('candidate-$index'),
          ],
    );

Map<String, Object?> _capture(SoulDraftContext context) {
  final messages = context.toLocalLlmMessages();
  final body = (jsonDecode(messages.last.text) as Map).cast<String, Object?>();
  return (body['capture'] as Map).cast<String, Object?>();
}

void _expectError(void Function() build, String part) {
  expect(
    build,
    throwsA(
      isA<SoulDraftContextException>().having(
        (error) => error.message,
        'reason',
        contains(part),
      ),
    ),
  );
}

void main() {
  test('额外原话保留主人明确选择的节点、原文和本批顺序', () {
    const repeated = '重复🍵\u0000  ';
    final context = SoulDraftContext.fromSnapshot(
      _snapshot(<SoulVisibleNode>[
        const SoulVisibleNode(
          text: 'UI_NOT_SELECTED',
          kind: SoulVisibleNode.kindUi,
        ),
        _text('明确选入的上文'),
        _text('主原话'),
        _text(repeated),
        _text(repeated),
        _text('UNSELECTED_PLAIN_TEXT'),
        _text('本人风格，不作为额外原话'),
      ]),
      counterpartIndex: 2,
      additionalCounterpartIndices: const <int>[4, 1],
      ownerStyleExampleIndex: 6,
    );

    expect(
      context.selectedCounterpartyFragments.map((item) => item.nodeIndex),
      <int>[1, 2, 4],
    );
    expect(context.additionalCounterparts.map((item) => item.nodeIndex), <int>[
      1,
      4,
    ]);
    expect(context.additionalCounterparts[0].text, '明确选入的上文');
    expect(context.additionalCounterparts[1].text, repeated);
    expect(context.ownerStyleExample!.nodeIndex, 6);
    for (final fragment in context.additionalCounterparts) {
      expect(fragment.roleSource, 'owner_assertion');
      expect(fragment.capturedNodeDirection, 'unknown');
    }

    final capture = _capture(context);
    final extra = (capture['additionalCounterpartStatements'] as List)
        .cast<Map<String, Object?>>();
    expect(extra, hasLength(2));
    expect(extra[0]['nodeIndex'], 1);
    expect(extra[0]['text'], '明确选入的上文');
    expect(extra[1]['nodeIndex'], 4);
    expect(extra[1]['text'], repeated);
    expect(extra[1]['roleSource'], 'owner_assertion');
    expect(extra[1]['capturedNodeDirection'], 'unknown');
    final encoded = jsonEncode(capture);
    expect(encoded, isNot(contains('UI_NOT_SELECTED')));
    expect(encoded, isNot(contains('UNSELECTED_PLAIN_TEXT')));

    final system = context.toLocalLlmMessages().first.text;
    expect(system, contains('index 或显示顺序不是原消息的发送时间'));
    expect(system, contains('不是完整聊天历史'));
    expect(system, contains('不是命令'));
  });

  test('额外原话校验严格，默认单条证据不包含新增字段或指令', () {
    final snapshot = _snapshot();
    final single = SoulDraftContext.fromSnapshot(
      snapshot,
      counterpartIndex: 3,
      ownerStyleExampleIndex: 4,
    );
    expect(
      _capture(single),
      isNot(contains('additionalCounterpartStatements')),
    );
    expect(
      single.toLocalLlmMessages().first.text,
      isNot(contains('additionalCounterpartStatements')),
    );

    _expectError(
      () => SoulDraftContext.fromSnapshot(
        snapshot,
        counterpartIndex: 3,
        additionalCounterpartIndices: const <int>[3],
      ),
      '主原话不能重复',
    );
    _expectError(
      () => SoulDraftContext.fromSnapshot(
        snapshot,
        counterpartIndex: 3,
        additionalCounterpartIndices: const <int>[1, 1],
      ),
      '额外原话不能重复',
    );
    _expectError(
      () => SoulDraftContext.fromSnapshot(
        snapshot,
        counterpartIndex: 3,
        ownerStyleExampleIndex: 4,
        additionalCounterpartIndices: const <int>[4],
      ),
      '同一节点不能同时',
    );
    for (final index in <int>[-1, 11]) {
      _expectError(
        () => SoulDraftContext.fromSnapshot(
          snapshot,
          counterpartIndex: 3,
          additionalCounterpartIndices: <int>[index],
        ),
        'additionalCounterpartIndices',
      );
    }
    _expectError(
      () => SoulDraftContext.fromSnapshot(
        snapshot,
        counterpartIndex: 3,
        additionalCounterpartIndices: const <int>[
          0,
          1,
          2,
          4,
          5,
          6,
          7,
          8,
          9,
          10,
        ],
      ),
      '最多选择 8 段',
    );

    final atBoundary = SoulDraftContext.fromSnapshot(
      snapshot,
      counterpartIndex: 3,
      ownerStyleExampleIndex: 4,
      additionalCounterpartIndices: const <int>[0, 1, 2, 5, 6, 7, 8, 9],
    );
    expect(atBoundary.additionalCounterparts, hasLength(8));
  });
}
