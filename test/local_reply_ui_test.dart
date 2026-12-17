import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/chat_reply.dart';
import 'package:moss/device/chat_reply_page.dart';
import 'package:moss/device/local_llm_models.dart';
import 'package:moss/device/reply_engine_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ChatReplyMessage notification = ChatReplyMessage(
  id: 'mnn-local-widget-1',
  app: 'com.tencent.mm',
  appName: '微信',
  sender: '小周',
  body: '今晚一起吃饭吗？给你看一张照片[图片]',
  at: 1700000000000,
  canReply: true,
);

LocalLlmInspection inspected(bool ready) => LocalLlmInspection(
  model: qwen3_06BMnn,
  supported: true,
  supportReason: '',
  modelDir: '/models/llm_qwen_06',
  configPath: '/models/llm_qwen_06/config.json',
  files: const <LocalLlmFileInspection>[],
  ready: ready,
  problems: ready ? const <String>[] : const <String>['llm.mnn.weight 还没下载'],
  warnings: const <String>[],
);

class Gateway implements ChatReplyGateway {
  int sent = 0;

  @override
  Future<ChatReplySnapshot> snapshot() async => const ChatReplySnapshot(
    granted: true,
    connected: true,
    messages: <ChatReplyMessage>[notification],
  );

  @override
  Future<String> openPermissionSettings() async => '';

  @override
  Future<String> sendReply(ChatReplyMessage message, String text) async {
    sent++;
    return '';
  }

  @override
  Future<String> openThread(ChatReplyMessage message) async => '';
}

class Harness {
  final Gateway gateway = Gateway();
  int prepareCalls = 0;
  int draftCalls = 0;
  ReplyEngineKind? saved;

  Future<void> mount(
    WidgetTester tester, {
    required bool ready,
    ReplyEngineKind initial = ReplyEngineKind.online,
    LocalModelPreparation? prepare,
    ChatDraftGenerator? draft,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: ChatReplyPage(
        gateway: gateway,
        initialEngine: initial,
        prepareLocal: prepare ?? ({LocalLlmProgressCallback? onProgress}) async {
          prepareCalls++;
          return inspected(ready);
        },
        libraryStatus: () async => 'MNN 与 llm 原生库可以加载',
        onEngineChanged: (kind) async => saved = kind,
        onDraft: (message, instruction) async {
          draftCalls++;
          return draft == null ? '七点见。' : draft(message, instruction);
        },
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  Future<void> selectMessage(WidgetTester tester) async {
    await tester.tap(find.text(notification.body));
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('本机文件齐备和原生库加载分开显示', (tester) async {
    final harness = Harness();
    await harness.mount(tester, ready: true, initial: ReplyEngineKind.localMnn);
    await harness.selectMessage(tester);
    expect(find.byKey(const ValueKey('local-model-ready')), findsOneWidget);
    expect(find.textContaining('原生库也可以加载'), findsOneWidget);
    expect(find.byKey(const ValueKey('local-model-download')), findsNothing);
    expect(harness.prepareCalls, 1);
  });

  testWidgets('缺件有实际补齐动作，不是拿“下载完成”做样子', (tester) async {
    final harness = Harness();
    LocalLlmPreparationProgress? last;
    await harness.mount(
      tester,
      ready: false,
      initial: ReplyEngineKind.localMnn,
      prepare: ({onProgress}) async {
        harness.prepareCalls++;
        last = LocalLlmPreparationProgress(
          stage: LocalLlmPreparationStage.downloading,
          completedBytes: 2048,
          totalBytes: 419000000,
          fileName: 'llm.mnn.weight',
          fileReceivedBytes: 1024,
          source: Uri.parse('https://modelscope.cn/models/test/llm.mnn.weight'),
        );
        onProgress?.call(last!);
        return inspected(false);
      },
    );
    await harness.selectMessage(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('local-model-download')));
    expect(tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('local-model-download'))).onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('local-model-download')));
    await tester.pump();
    await tester.pump();
    expect(harness.prepareCalls, 2);
    expect(last!.fileReceivedBytes, 1024);
    expect(last!.source!.host, 'modelscope.cn');
    expect(find.byKey(const ValueKey('local-model-download')), findsOneWidget);
  });

  testWidgets('手工改了草稿，发送按钮要及时亮起，但不自动发出', (tester) async {
    final harness = Harness();
    await harness.mount(tester, ready: true);
    await harness.selectMessage(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('reply-send')));
    await tester.pump();
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('reply-send'))).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('reply-draft-text')), '七点见，我请客。');
    await tester.pump();
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('reply-send'))).onPressed, isNotNull);
    expect(harness.gateway.sent, 0);
    expect(harness.draftCalls, 0);
  });

  testWidgets('本机准备与起草互斥，生成中也不能重下或发送旧草稿', (tester) async {
    final harness = Harness();
    final preparation = Completer<LocalLlmInspection>();
    final generation = Completer<String>();
    await harness.mount(
      tester,
      ready: false,
      initial: ReplyEngineKind.localMnn,
      prepare: ({onProgress}) {
        harness.prepareCalls++;
        return preparation.future;
      },
      draft: (_, _) => generation.future,
    );
    await harness.selectMessage(tester);
    expect(tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('reply-draft'))).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    await tester.pump();
    expect(harness.draftCalls, 0);

    preparation.complete(inspected(false));
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('reply-draft-text')), '旧草稿');
    await tester.ensureVisible(find.byKey(const ValueKey('reply-draft')));
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    await tester.pump();
    expect(harness.draftCalls, 1);
    expect(tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('local-model-download'))).onPressed, isNull);
    expect(tester.widget<FilledButton>(
      find.byKey(const ValueKey('reply-send'))).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('local-model-download')));
    await tester.tap(find.byKey(const ValueKey('reply-send')));
    await tester.pump();
    expect(harness.prepareCalls, 1);
    expect(harness.gateway.sent, 0);
    expect(find.byKey(const ValueKey('reply-send-dialog')), findsNothing);

    generation.complete('七点见。');
    await tester.pump();
    await tester.pump();
    expect(tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('local-model-download'))).onPressed, isNotNull);
  });

  testWidgets('准备失败能显示原因', (tester) async {
    final harness = Harness();
    await harness.mount(
      tester,
      ready: false,
      initial: ReplyEngineKind.localMnn,
      prepare: ({onProgress}) async {
        throw LocalLlmPreparationException('ERR_MNN_PROBE__源文件没有准备齐');
      },
    );
    expect(find.textContaining('ERR_MNN_PROBE__源文件没有准备齐'), findsWidgets);
  });
}
