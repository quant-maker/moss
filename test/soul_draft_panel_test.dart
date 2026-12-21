import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/local_llm_models.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_draft_context.dart';
import 'package:moss/device/soul_draft_panel.dart';

// Every fixture is synthetic. No test reads SOUL, invokes MNN or uses a network.
SoulContextSnapshot panelSnapshot({
  int capturedAt = 1700000000000,
  String? expectedSession = '合成会话',
  List<SoulVisibleNode>? nodes,
  bool readable = true,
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
        SoulVisibleNode(text: '合成对方原话', kind: SoulVisibleNode.kindText),
        SoulVisibleNode(text: '合成本人例句', kind: SoulVisibleNode.kindText),
      ],
);

LocalLlmInspection panelInspection({bool ready = true}) => LocalLlmInspection(
  model: qwen3_06BMnn,
  supported: true,
  supportReason: '',
  modelDir: ready ? '/synthetic/qwen' : null,
  configPath: ready ? '/synthetic/qwen/config.json' : null,
  files: const <LocalLlmFileInspection>[],
  ready: ready,
  problems: ready ? const <String>[] : const <String>['合成模型未就绪'],
  warnings: const <String>[],
);

Future<void> pumpPanel(
  WidgetTester tester, {
  SoulContextSnapshot? snapshot,
  bool archived = false,
  int clearRevision = 0,
  SoulLocalDraftGenerator? generate,
  SoulLocalModelPreparation? prepareLocal,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SoulDraftPanel(
          snapshot: snapshot ?? panelSnapshot(),
          isArchivedOwnerSaved: archived,
          clearRevision: clearRevision,
          generate:
              generate ??
              (SoulDraftContext context, String instruction) async =>
                  '不应被默认调用的合成正文',
          prepareLocal:
              prepareLocal ??
              ({LocalLlmProgressCallback? onProgress}) async =>
                  panelInspection(),
        ),
      ),
    ),
  ),
);

Future<void> chooseStatement(
  WidgetTester tester, {
  required bool counterpart,
  required int index,
}) async {
  final String prefix = counterpart ? 'counterpart' : 'style';
  await tester.ensureVisible(
    find.byKey(ValueKey<String>('soul-choose-$prefix')),
  );
  await tester.tap(find.byKey(ValueKey<String>('soul-choose-$prefix')));
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(ValueKey<String>('soul-$prefix-candidate-$index')),
  );
  await tester.pumpAndSettle();
}

String textFieldValue(WidgetTester tester, String key) => tester
    .widget<TextField>(find.byKey(ValueKey<String>(key)))
    .controller!
    .text;

Future<void> enterInstruction(WidgetTester tester, String value) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey<String>('soul-draft-instruction')),
  );
  await tester.enterText(
    find.byKey(const ValueKey<String>('soul-draft-instruction')),
    value,
  );
}

Future<void> tapGenerate(WidgetTester tester) async {
  await tester.ensureVisible(
    find.byKey(const ValueKey<String>('soul-generate')),
  );
  await tester.tap(find.byKey(const ValueKey<String>('soul-generate')));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('未由主人选择 counterpart 时按钮阻断且模型准备不会自动触发', (tester) async {
    var generated = 0;
    var prepared = 0;
    await pumpPanel(
      tester,
      generate: (context, instruction) async {
        generated++;
        return '不能生成';
      },
      prepareLocal: ({LocalLlmProgressCallback? onProgress}) async {
        prepared++;
        return panelInspection();
      },
    );
    await tester.pumpAndSettle();

    expect(find.text('尚未选择对方原话'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('soul-generate')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-generate')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(generated, 0);
    expect(prepared, 0);
    expect(textFieldValue(tester, 'soul-draft-editor'), isEmpty);
  });

  testWidgets('显式 index 保留中文 emoji NUL 原话及 owner_assertion 并排除 UI 附件', (
    tester,
  ) async {
    const raw = '明确选中的晚安🌙\u0000  ';
    const style = '主人指定的风格☕';
    final contexts = <SoulDraftContext>[];
    final instructions = <String>[];
    final snapshot = panelSnapshot(
      nodes: const <SoulVisibleNode>[
        SoulVisibleNode(text: '首条不能自动成为对方', kind: SoulVisibleNode.kindText),
        SoulVisibleNode(
          text: '合成附件不是正文',
          kind: SoulVisibleNode.kindAttachmentHint,
        ),
        SoulVisibleNode(text: raw, kind: SoulVisibleNode.kindText),
        SoulVisibleNode(text: style, kind: SoulVisibleNode.kindText),
        SoulVisibleNode(text: '发送', kind: SoulVisibleNode.kindUi),
      ],
    );
    await pumpPanel(
      tester,
      snapshot: snapshot,
      generate: (context, instruction) async {
        contexts.add(context);
        instructions.add(instruction);
        return '合成草稿 ${contexts.length}';
      },
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('soul-choose-counterpart')),
    );
    await tester.pumpAndSettle();
    expect(find.text('合成附件不是正文'), findsNothing);
    expect(find.text('发送'), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-counterpart-candidate-2')),
    );
    await tester.pumpAndSettle();
    await chooseStatement(tester, counterpart: false, index: 3);
    await enterInstruction(tester, '只回应这一句，不替我承诺');

    await tapGenerate(tester);
    await tester.pumpAndSettle();
    expect(contexts, hasLength(1));
    expect(instructions.single, '只回应这一句，不替我承诺');
    expect(contexts.single.counterpart.nodeIndex, 2);
    expect(contexts.single.counterpart.text, raw);
    expect(contexts.single.counterpart.role, SoulStatementRole.counterpart);
    expect(contexts.single.counterpart.roleSource, 'owner_assertion');
    expect(contexts.single.counterpart.capturedNodeDirection, 'unknown');
    expect(contexts.single.ownerStyleExample!.nodeIndex, 3);
    expect(contexts.single.ownerStyleExample!.text, style);
    expect(contexts.single.ownerStyleExample!.role, SoulStatementRole.owner);
    expect(contexts.single.roleSource, 'owner_assertion');

    // A same-index role conflict is rejected instead of silently inventing two
    // roles or replacing an existing assertion.
    await chooseStatement(tester, counterpart: true, index: 3);
    expect(find.textContaining('同一节点不能同时'), findsOneWidget);
    expect(contexts.single.counterpart.nodeIndex, 2);
    expect(contexts.single.ownerStyleExampleIndexOrNull, 3);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('soul-owner-style-clear')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-owner-style-clear')),
    );
    await tester.pump();
    expect(find.text('未选择本人风格例句（可选）'), findsOneWidget);

    await tapGenerate(tester);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-replace-draft-confirm')),
    );
    await tester.pumpAndSettle();
    expect(contexts, hasLength(2));
    expect(contexts.last.counterpart.text, raw);
    expect(contexts.last.ownerStyleExample, isNull);
  });

  testWidgets('成功后草稿可编辑，覆盖前确认，复制准确为已复制且从不发送', (tester) async {
    var generated = 0;
    await pumpPanel(
      tester,
      generate: (context, instruction) async {
        generated++;
        expect(instruction, '用轻松语气回应');
        return '第一行🌿\n第二行';
      },
    );
    await chooseStatement(tester, counterpart: true, index: 0);
    await enterInstruction(tester, '用轻松语气回应');
    await tapGenerate(tester);
    await tester.pumpAndSettle();
    expect(textFieldValue(tester, 'soul-draft-editor'), '第一行🌿\n第二行');

    final editor = find.byKey(const ValueKey<String>('soul-draft-editor'));
    await tester.ensureVisible(editor);
    await tester.enterText(editor, '主人亲手改过，不能被下一块按钮碰掉');
    await enterInstruction(tester, '尚未确认的新起草要求');
    expect(textFieldValue(tester, 'soul-draft-editor'), '主人亲手改过，不能被下一块按钮碰掉');

    await tapGenerate(tester);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('soul-replace-draft-dialog')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-replace-draft-cancel')),
    );
    await tester.pumpAndSettle();
    expect(generated, 1);
    expect(textFieldValue(tester, 'soul-draft-editor'), '主人亲手改过，不能被下一块按钮碰掉');

    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('soul-copy-draft')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('soul-copy-draft')));
    await tester.pump();
    final copy = calls.singleWhere(
      (call) => call.method == 'Clipboard.setData',
    );
    expect(
      (copy.arguments as Map<Object?, Object?>)['text'],
      '主人亲手改过，不能被下一块按钮碰掉',
    );
    expect(find.textContaining('已复制，没有发送'), findsOneWidget);
    expect(find.textContaining('已发送'), findsNothing);
    expect(find.byKey(const ValueKey<String>('soul-send')), findsNothing);
  });

  testWidgets('模型未就绪显示真实失败且显式准备按钮只调用一次', (tester) async {
    var prepared = 0;
    await pumpPanel(
      tester,
      prepareLocal: ({LocalLlmProgressCallback? onProgress}) async {
        prepared++;
        return panelInspection(ready: false);
      },
      generate: (context, instruction) async {
        throw StateError('本机模型还没准备好：合成缺权重。不会改用在线模型。');
      },
    );
    expect(prepared, 0);
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('soul-model-prepare')),
    );
    await tester.tap(find.byKey(const ValueKey<String>('soul-model-prepare')));
    await tester.pumpAndSettle();
    expect(prepared, 1);
    expect(find.textContaining('尚未齐备'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(prepared, 1);

    await chooseStatement(tester, counterpart: true, index: 0);
    await tapGenerate(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('本机模型还没准备好'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('soul-draft-error')))
          .data,
      contains('不会改用在线模型'),
    );
    expect(textFieldValue(tester, 'soul-draft-editor'), isEmpty);
    expect(find.textContaining('起草结果已填入'), findsNothing);
  });

  testWidgets('换源换同名 index 内容会撤旧角色并挡迟到结果且保留手改为过期', (tester) async {
    final completer = Completer<String>();
    await pumpPanel(
      tester,
      snapshot: panelSnapshot(
        nodes: const <SoulVisibleNode>[
          SoulVisibleNode(text: '旧窗口 A', kind: SoulVisibleNode.kindText),
          SoulVisibleNode(text: '旧窗口 B', kind: SoulVisibleNode.kindText),
        ],
      ),
      generate: (context, instruction) => completer.future,
    );
    await chooseStatement(tester, counterpart: true, index: 0);
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('soul-draft-editor')),
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('soul-draft-editor')),
      '主人这段旧编辑不能消失',
    );
    await tapGenerate(tester);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-replace-draft-confirm')),
    );
    await tester.pump();
    expect(find.text('本机起草中…'), findsOneWidget);

    await pumpPanel(
      tester,
      snapshot: panelSnapshot(
        capturedAt: 1700000001000,
        nodes: const <SoulVisibleNode>[
          SoulVisibleNode(
            text: '同一 index 的全新内容',
            kind: SoulVisibleNode.kindText,
          ),
          SoulVisibleNode(text: '旧窗口 B', kind: SoulVisibleNode.kindText),
        ],
      ),
      generate: (context, instruction) => completer.future,
    );
    await tester.pump();
    expect(textFieldValue(tester, 'soul-draft-editor'), '主人这段旧编辑不能消失');
    expect(
      find.byKey(const ValueKey<String>('soul-draft-stale')),
      findsOneWidget,
    );
    expect(find.text('尚未选择对方原话'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('soul-generate')),
          )
          .onPressed,
      isNull,
    );

    completer.complete('迟到的旧窗口答案');
    await tester.pumpAndSettle();
    expect(textFieldValue(tester, 'soul-draft-editor'), '主人这段旧编辑不能消失');
    expect(find.text('迟到的旧窗口答案'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('soul-draft-stale')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('只更新读取时间的 immutable JSON 新对象保留真实同节点选择', (tester) async {
    final contexts = <SoulDraftContext>[];
    Future<String> generate(
      SoulDraftContext context,
      String instruction,
    ) async {
      contexts.add(context);
      return '同内容的合成结果';
    }

    await pumpPanel(
      tester,
      snapshot: panelSnapshot(capturedAt: 1700000000000),
      generate: generate,
    );
    await chooseStatement(tester, counterpart: true, index: 0);
    await chooseStatement(tester, counterpart: false, index: 1);

    await pumpPanel(
      tester,
      snapshot: panelSnapshot(capturedAt: 1700000099999),
      generate: generate,
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('soul-counterpart-preview')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('soul-owner-style-preview')),
      findsOneWidget,
    );
    expect(find.textContaining('可见片段或会话已变化'), findsNothing);
    await tapGenerate(tester);
    await tester.pumpAndSettle();
    expect(contexts.single.capturedAt, 1700000099999);
    expect(contexts.single.counterpart.nodeIndex, 0);
    expect(contexts.single.ownerStyleExample!.nodeIndex, 1);
  });

  testWidgets('主人明确清段会清本地选择与控制器并忽略清段前迟到结果', (tester) async {
    final completer = Completer<String>();
    Future<String> generate(SoulDraftContext context, String instruction) =>
        completer.future;
    await pumpPanel(tester, generate: generate);
    await chooseStatement(tester, counterpart: true, index: 0);
    await enterInstruction(tester, '这段要求也要随明确清段清掉');
    await tapGenerate(tester);
    expect(find.text('本机起草中…'), findsOneWidget);

    await pumpPanel(
      tester,
      snapshot: panelSnapshot(),
      clearRevision: 1,
      generate: generate,
    );
    // A null source is exercised separately below; this keeps content equal
    // and verifies clearRevision rather than relying on content comparison.
    await tester.pump();
    expect(textFieldValue(tester, 'soul-draft-editor'), isEmpty);
    expect(textFieldValue(tester, 'soul-draft-instruction'), isEmpty);
    expect(
      find.byKey(const ValueKey<String>('soul-draft-stale')),
      findsNothing,
    );
    expect(find.text('尚未选择对方原话'), findsOneWidget);
    completer.complete('清段前的迟到正文');
    await tester.pumpAndSettle();
    expect(textFieldValue(tester, 'soul-draft-editor'), isEmpty);
    expect(find.text('清段前的迟到正文'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有有效来源或 dispose 后，迟到结果不覆写、不崩溃', (tester) async {
    final first = Completer<String>();
    await pumpPanel(tester, generate: (context, instruction) => first.future);
    await chooseStatement(tester, counterpart: true, index: 0);
    await tester.enterText(
      find.byKey(const ValueKey<String>('soul-draft-editor')),
      '撤权后仍保留的本地旧编辑',
    );
    await tapGenerate(tester);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('soul-replace-draft-confirm')),
    );
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SoulDraftPanel(
              snapshot: null,
              isArchivedOwnerSaved: false,
              generate: (context, instruction) => first.future,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(textFieldValue(tester, 'soul-draft-editor'), '撤权后仍保留的本地旧编辑');
    expect(
      find.byKey(const ValueKey<String>('soul-draft-stale')),
      findsOneWidget,
    );
    first.complete('撤权前就生成完的旧文字');
    await tester.pumpAndSettle();
    expect(textFieldValue(tester, 'soul-draft-editor'), '撤权后仍保留的本地旧编辑');
    expect(find.text('撤权前就生成完的旧文字'), findsNothing);

    final pending = Completer<String>();
    await pumpPanel(
      tester,
      clearRevision: 1,
      generate: (context, instruction) => pending.future,
    );
    await chooseStatement(tester, counterpart: true, index: 0);
    await tapGenerate(tester);
    await tester.pumpWidget(const SizedBox());
    pending.complete('dispose 后才到的正文');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('dispose 后才到的正文'), findsNothing);
  });

  testWidgets('没有 kindText 或只有伪造控件文本时不造候选也不谈完整历史', (tester) async {
    var generated = 0;
    await pumpPanel(
      tester,
      snapshot: panelSnapshot(
        nodes: const <SoulVisibleNode>[
          SoulVisibleNode(text: '发送', kind: SoulVisibleNode.kindUi),
          SoulVisibleNode(
            text: '[合成图片提示]',
            kind: SoulVisibleNode.kindAttachmentHint,
          ),
          SoulVisibleNode(text: '', kind: SoulVisibleNode.kindText),
        ],
      ),
      generate: (context, instruction) async {
        generated++;
        return '不应出现';
      },
    );
    expect(
      find.byKey(const ValueKey<String>('soul-no-text-candidates')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('soul-choose-counterpart')),
      findsNothing,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey<String>('soul-generate')),
          )
          .onPressed,
      isNull,
    );
    expect(generated, 0);
    expect(textFieldValue(tester, 'soul-draft-editor'), isEmpty);
    expect(find.textContaining('读取完整历史'), findsNothing);
  });

  testWidgets('主人保存旧读取可把 archive 标记传给真实 Context 工厂', (tester) async {
    SoulDraftContext? captured;
    await pumpPanel(
      tester,
      archived: true,
      generate: (context, instruction) async {
        captured = context;
        return '只来自旧读取的合成草稿';
      },
    );
    expect(find.textContaining('使用主人保存的旧读取'), findsOneWidget);
    await chooseStatement(tester, counterpart: true, index: 0);
    await tapGenerate(tester);
    await tester.pumpAndSettle();
    expect(captured, isNotNull);
    expect(captured!.isArchivedOwnerSaved, isTrue);
    expect(captured!.source, SoulContextSnapshot.sourceName);
    expect(captured!.counterpart.roleSource, 'owner_assertion');
  });
}

extension on SoulDraftContext {
  int? get ownerStyleExampleIndexOrNull => ownerStyleExample?.nodeIndex;
}
