import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_draft_composer.dart';
import 'package:moss/device/soul_draft_context.dart';

// Pure provider-neutral prompt fixtures: no SOUL/native/network/model access.
SoulContextSnapshot mockSnapshot() => SoulContextSnapshot(
  ok: true,
  granted: true,
  capturing: true,
  active: true,
  capturedAt: 1700000000000,
  expectedSession: 'MOCK 显示名（未核实身份）',
  nodes: const <SoulVisibleNode>[
    SoulVisibleNode(text: 'MOCK 未选中的干扰原话', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '今晚一起去看河边的灯吗？🌙', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '我一般会说：好呀，慢慢来 ☕', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(
      text: 'MOCK_ATTACHMENT_HINT_NOT_CONTENT',
      kind: SoulVisibleNode.kindAttachmentHint,
    ),
  ],
);

SoulDraftContext mockContext({bool withOwnerStyle = true}) =>
    SoulDraftContext.fromSnapshot(
      mockSnapshot(),
      counterpartIndex: 1,
      ownerStyleExampleIndex: withOwnerStyle ? 2 : null,
    );

void main() {
  test('SOUL draft prompt 保留选中证据、角色断言、指令与历史边界', () {
    const instruction = '简短自然地回应🌱，但不要替我许诺';
    final String prompt = soulDraftPrompt(
      mockContext(),
      instruction: instruction,
    );
    expect(prompt, contains('capture visible fragment'));
    expect(prompt, contains('不是 full history'));
    expect(prompt, contains('owner_assertion'));
    expect(prompt, contains('不自动发送'));
    expect(prompt, contains('不调用工具'));

    final int jsonStart = prompt.indexOf('{"task":');
    expect(jsonStart, greaterThan(0));
    final Map<String, Object?> user =
        (jsonDecode(prompt.substring(jsonStart)) as Map)
            .cast<String, Object?>();
    expect(user['task'], 'draft_one_local_reply_only');
    expect(user['owner_instruction'], instruction);
    final Map<String, Object?> capture = (user['capture'] as Map).cast();
    expect(capture['source'], SoulContextSnapshot.sourceName);
    expect(capture['scope'], SoulDraftContext.captureScope);
    expect(capture['roleSource'], 'owner_assertion');
    expect(capture['capturedAtReadTimeMs'], 1700000000000);

    final Map<String, Object?> selected = (capture['counterpart'] as Map)
        .cast();
    expect(selected['nodeIndex'], 1);
    expect(selected['text'], '今晚一起去看河边的灯吗？🌙');
    expect(selected['role'], 'counterpart');
    expect(selected['roleSource'], 'owner_assertion');
    expect(selected['capturedNodeDirection'], 'unknown');

    final Map<String, Object?> style =
        (capture['ownerStyleExampleNotToResend'] as Map).cast();
    expect(style['nodeIndex'], 2);
    expect(style['role'], 'owner');
    expect(prompt, isNot(contains('MOCK 未选中的干扰原话')));
    expect(prompt, isNot(contains('MOCK_ATTACHMENT_HINT_NOT_CONTENT')));
    expect(prompt, isNot(contains('originalMessageTime')));
    expect(prompt, isNot(contains('messageAuthoredAt')));
    expect(prompt, isNot(contains('sentAt')));
  });

  test('同一证据可用 provider-neutral role/text 消息，不绑定任何推理引擎', () {
    final List<SoulDraftMessage> messages = mockContext().toDraftMessages();
    expect(messages.map((m) => m.role), <String>['system', 'user']);
    expect(messages[1].role, 'user');
    expect(jsonDecode(messages[1].text), isA<Map<String, dynamic>>());
    expect(
      soulDraftPrompt(mockContext()),
      messages.map((m) => m.text).join('\n\n'),
    );
  });

  test('attachment_hint 即使文本非空也不能成为任何 API 的对方原话', () {
    expect(
      () => SoulDraftContext.fromSnapshot(mockSnapshot(), counterpartIndex: 3),
      throwsA(isA<SoulDraftContextException>()),
    );
  });
}
