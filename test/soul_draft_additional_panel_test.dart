import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_draft_context.dart';
import 'package:moss/device/soul_draft_panel.dart';

// Synthetic fixtures and generator callbacks only. No SOUL, model, or network.
SoulContextSnapshot _snapshot({
  int capturedAt = 1700000000000,
  String expectedSession = 'scope-a',
}) => SoulContextSnapshot(
  ok: true,
  granted: true,
  capturing: true,
  active: true,
  capturedAt: capturedAt,
  expectedSession: expectedSession,
  nodes: const <SoulVisibleNode>[
    SoulVisibleNode(text: '先前提到的决定', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '半途补充的限制', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '要回应的主原话', kind: SoulVisibleNode.kindText),
    SoulVisibleNode(text: '仅供参考的本人风格', kind: SoulVisibleNode.kindText),
  ],
);

Future<void> _pumpPanel(
  WidgetTester tester,
  SoulContextSnapshot snapshot,
  Future<String> Function(SoulDraftContext, String) generate,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SoulDraftPanel(
            snapshot: snapshot,
            isArchivedOwnerSaved: false,
            generate: generate,
          ),
        ),
      ),
    ),
  );
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey<String>(key)));
  await tester.tap(find.byKey(ValueKey<String>(key)));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('多选上文随主原话进入起草，换源和改选择不会让迟到结果冒充新对话', (tester) async {
    final contexts = <SoulDraftContext>[];
    final late = Completer<String>();
    await _pumpPanel(tester, _snapshot(), (context, instruction) async {
      contexts.add(context);
      if (contexts.length == 1) return '合成旧草稿';
      return late.future;
    });

    await _tapKey(tester, 'soul-choose-counterpart');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'soul-counterpart-candidate-2');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'soul-choose-style');
    await tester.pumpAndSettle();
    final styleCandidate = find.byKey(
      const ValueKey<String>('soul-style-candidate-3'),
    );
    await Scrollable.ensureVisible(
      tester.element(styleCandidate),
      alignment: 0.5,
    );
    await tester.pump();
    await tester.tap(styleCandidate);
    await tester.pumpAndSettle();

    await _tapKey(tester, 'soul-choose-related');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('soul-related-candidate-2')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('soul-related-candidate-3')),
      findsNothing,
    );
    await _tapKey(tester, 'soul-related-candidate-1');
    await _tapKey(tester, 'soul-related-candidate-0');
    await _tapKey(tester, 'soul-related-confirm');
    await tester.pumpAndSettle();
    expect(find.text('已附 2 段相关原话；这不代表完整聊天历史。'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('soul-related-preview-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('soul-related-preview-1')),
      findsOneWidget,
    );

    await _tapKey(tester, 'soul-generate');
    await tester.pumpAndSettle();
    expect(contexts, hasLength(1));
    expect(contexts.single.counterpart.nodeIndex, 2);
    expect(
      contexts.single.additionalCounterparts.map((item) => item.nodeIndex),
      <int>[0, 1],
    );
    expect(contexts.single.ownerStyleExample!.nodeIndex, 3);
    for (final item in contexts.single.additionalCounterparts) {
      expect(item.roleSource, 'owner_assertion');
      expect(item.capturedNodeDirection, 'unknown');
    }

    await _tapKey(tester, 'soul-generate');
    await tester.pumpAndSettle();
    await _tapKey(tester, 'soul-replace-draft-confirm');
    await tester.pump();
    expect(contexts, hasLength(2));

    await _tapKey(tester, 'soul-related-clear');
    late.complete('迟到结果，不应覆盖新的选择');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('soul-draft-editor')),
          )
          .controller!
          .text,
      '合成旧草稿',
    );
    expect(find.textContaining('角色选择已变化'), findsOneWidget);

    // Reading-time changes alone do not invalidate the explicit roles.
    await _pumpPanel(
      tester,
      _snapshot(capturedAt: 1700000000001),
      (context, instruction) async => '不应被新调用',
    );
    await tester.pump();
    expect(find.text('尚未选择对方原话'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('soul-related-summary')),
      findsNothing,
    );
    expect(contexts, hasLength(2));

    // A genuinely changed scope/session clears all roles. Existing editing
    // retains its old/stale label rather than silently sending or overwriting.
    await _pumpPanel(
      tester,
      _snapshot(capturedAt: 1700000000002, expectedSession: 'scope-b'),
      (context, instruction) async => '不应被新调用',
    );
    await tester.pump();
    expect(find.text('尚未选择对方原话'), findsOneWidget);
    expect(find.textContaining('可见片段或会话已变化'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('soul-generate')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey<String>('soul-draft-editor')),
          )
          .controller!
          .text,
      '合成旧草稿',
    );
    expect(contexts, hasLength(2));
  });
}
