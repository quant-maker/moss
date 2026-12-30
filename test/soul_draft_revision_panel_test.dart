import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_draft_context.dart';
import 'package:moss/device/soul_draft_panel.dart';

// Synthetic widgets, snapshots and generator callbacks only. No SOUL or native inference.
SoulContextSnapshot _snapshot({
  int capturedAt = 1700000000000,
  String expectedSession = 'synthetic-session',
  bool readable = true,
  List<SoulVisibleNode>? nodes,
}) => SoulContextSnapshot(
  ok: readable,
  granted: readable,
  capturing: readable,
  active: readable,
  capturedAt: capturedAt,
  expectedSession: expectedSession,
  nodes:
      nodes ??
      const <SoulVisibleNode>[
        SoulVisibleNode(text: '合成待回应原话', kind: SoulVisibleNode.kindText),
        SoulVisibleNode(text: '合成可选风格', kind: SoulVisibleNode.kindText),
      ],
);

Future<void> _pumpPanel(
  WidgetTester tester, {
  required SoulContextSnapshot? snapshot,
  required SoulLocalDraftGenerator generate,
  int clearRevision = 0,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SoulDraftPanel(
          snapshot: snapshot,
          isArchivedOwnerSaved: false,
          clearRevision: clearRevision,
          generate: generate,
        ),
      ),
    ),
  ),
);

Finder _key(String value) => find.byKey(ValueKey<String>(value));

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _choose(
  WidgetTester tester, {
  required bool counterpart,
  required int index,
}) async {
  final prefix = counterpart ? 'counterpart' : 'style';
  await _tap(tester, 'soul-choose-$prefix');
  await tester.pumpAndSettle();
  final candidate = _key('soul-$prefix-candidate-$index');
  await Scrollable.ensureVisible(tester.element(candidate), alignment: 0.5);
  await tester.pump();
  await tester.tap(candidate);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  final finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.enterText(finder, value);
  await tester.pump();
}

String _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller!.text;

CheckboxListTile _revisionTile(WidgetTester tester) =>
    tester.widget<CheckboxListTile>(_key('soul-use-current-draft'));

Future<void> _generate(WidgetTester tester) async {
  await _tap(tester, 'soul-generate');
  await tester.pumpAndSettle();
}

Future<void> _confirmReplacement(WidgetTester tester) async {
  expect(_key('soul-replace-draft-dialog'), findsOneWidget);
  await _tap(tester, 'soul-replace-draft-confirm');
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('主人明确勾选后第二轮拿到最新手改与要求，成功结果恢复不选', (tester) async {
    const initialDraft = '第一版合成草稿';
    const edited = '主人最新手改🌿\u0000\n第二行保留  ';
    const revisedInstruction = '按最新手改缩短，不增加承诺';
    const secondDraft = '第二版合成结果';
    final contexts = <SoulDraftContext>[];
    final instructions = <String>[];

    await _pumpPanel(
      tester,
      snapshot: _snapshot(),
      generate: (context, instruction) async {
        contexts.add(context);
        instructions.add(instruction);
        return contexts.length == 1 ? initialDraft : secondDraft;
      },
    );
    expect(_key('soul-use-current-draft'), findsNothing);
    await _choose(tester, counterpart: true, index: 0);
    await _enter(tester, 'soul-draft-instruction', '最初起草要求');
    await _generate(tester);

    expect(contexts, hasLength(1));
    expect(contexts.single.useCurrentDraft, isFalse);
    expect(contexts.single.localDraftBeforeEdit, isNull);
    expect(_field(tester, 'soul-draft-editor'), initialDraft);
    expect(_revisionTile(tester).value, isFalse);

    await _enter(tester, 'soul-draft-editor', edited);
    await _enter(tester, 'soul-draft-instruction', revisedInstruction);
    // Existing draft text alone never opts in; only this explicit tile does.
    expect(_revisionTile(tester).value, isFalse);
    await _tap(tester, 'soul-use-current-draft');
    expect(_revisionTile(tester).value, isTrue);

    await _generate(tester);
    await _confirmReplacement(tester);

    expect(contexts, hasLength(2));
    expect(instructions, <String>['最初起草要求', revisedInstruction]);
    expect(contexts.last.useCurrentDraft, isTrue);
    expect(contexts.last.localDraftBeforeEdit, edited);
    expect(contexts.last.localDraftBeforeEdit, isNot(initialDraft));
    expect(contexts.last.counterpart.text, '合成待回应原话');
    expect(_field(tester, 'soul-draft-editor'), secondDraft);
    expect(_revisionTile(tester).value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('生成错误保留主人原文要求与已勾选模式', (tester) async {
    const edited = '错误时不能丢的手改\n第二行';
    const instruction = '错误时也保留这条要求';
    var fail = false;
    await _pumpPanel(
      tester,
      snapshot: _snapshot(),
      generate: (context, currentInstruction) async {
        if (fail) throw StateError('synthetic-generation-failure');
        return '合成初稿';
      },
    );
    await _choose(tester, counterpart: true, index: 0);
    await _generate(tester);
    await _enter(tester, 'soul-draft-editor', edited);
    await _enter(tester, 'soul-draft-instruction', instruction);
    await _tap(tester, 'soul-use-current-draft');
    fail = true;

    await _generate(tester);
    await _confirmReplacement(tester);

    expect(_field(tester, 'soul-draft-editor'), edited);
    expect(_field(tester, 'soul-draft-instruction'), instruction);
    expect(_revisionTile(tester).value, isTrue);
    expect(find.textContaining('synthetic-generation-failure'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅更新时间保留选择，真实会话节点变化和清段会撤销草稿复用', (tester) async {
    Future<String> generate(
      SoulDraftContext context,
      String instruction,
    ) async => '生命周期测试合成稿';

    await _pumpPanel(tester, snapshot: _snapshot(), generate: generate);
    await _choose(tester, counterpart: true, index: 0);
    await _generate(tester);
    await _tap(tester, 'soul-use-current-draft');
    expect(_revisionTile(tester).value, isTrue);

    // capturedAt is read time only: same session/nodes retain explicit choices.
    await _pumpPanel(
      tester,
      snapshot: _snapshot(capturedAt: 1700000000001),
      generate: generate,
    );
    await tester.pump();
    expect(_revisionTile(tester).value, isTrue);
    expect(_key('soul-counterpart-preview'), findsOneWidget);

    await _pumpPanel(
      tester,
      snapshot: _snapshot(
        capturedAt: 1700000000002,
        expectedSession: 'a-different-synthetic-session',
      ),
      generate: generate,
    );
    await tester.pump();
    expect(_revisionTile(tester).value, isFalse);
    expect(find.text('尚未选择对方原话'), findsOneWidget);

    await _choose(tester, counterpart: true, index: 0);
    await _tap(tester, 'soul-use-current-draft');
    expect(_revisionTile(tester).value, isTrue);
    await _choose(tester, counterpart: false, index: 1);
    expect(_revisionTile(tester).value, isFalse);

    await _tap(tester, 'soul-use-current-draft');
    await _pumpPanel(
      tester,
      snapshot: _snapshot(
        capturedAt: 1700000000003,
        expectedSession: 'a-different-synthetic-session',
        nodes: const <SoulVisibleNode>[
          SoulVisibleNode(text: '真实节点内容已变化', kind: SoulVisibleNode.kindText),
          SoulVisibleNode(text: '合成可选风格', kind: SoulVisibleNode.kindText),
        ],
      ),
      generate: generate,
    );
    await tester.pump();
    expect(_revisionTile(tester).value, isFalse);
    expect(find.text('尚未选择对方原话'), findsOneWidget);

    await _choose(tester, counterpart: true, index: 0);
    await _enter(tester, 'soul-draft-instruction', '清段时应清空的要求');
    await _tap(tester, 'soul-use-current-draft');
    await _pumpPanel(
      tester,
      snapshot: _snapshot(
        capturedAt: 1700000000003,
        expectedSession: 'a-different-synthetic-session',
        nodes: const <SoulVisibleNode>[
          SoulVisibleNode(text: '真实节点内容已变化', kind: SoulVisibleNode.kindText),
          SoulVisibleNode(text: '合成可选风格', kind: SoulVisibleNode.kindText),
        ],
      ),
      generate: generate,
      clearRevision: 1,
    );
    await tester.pump();
    expect(_key('soul-use-current-draft'), findsNothing);
    expect(_field(tester, 'soul-draft-editor'), isEmpty);
    expect(_field(tester, 'soul-draft-instruction'), isEmpty);

    // New manual text exposes the tile again and proves clear reset the mode.
    await _enter(tester, 'soul-draft-editor', '清段后另写的本地文字');
    expect(_revisionTile(tester).value, isFalse);
    expect(_revisionTile(tester).enabled, isFalse);
    expect(tester.takeException(), isNull);
  });
}
