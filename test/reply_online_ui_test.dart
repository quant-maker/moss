import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/chat_reply.dart';
import 'package:moss/device/chat_reply_page.dart';
import 'package:moss/device/reply_engine_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ChatReplyMessage notification = ChatReplyMessage(
  id: 'online-widget-1',
  app: 'com.tencent.mm',
  appName: '微信',
  sender: '小周',
  body: '今晚一起吃饭吗？',
  at: 1700000000000,
  canReply: true,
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
  int draftCalls = 0;
  ReplyEngineKind? saved;

  Future<void> mount(
    WidgetTester tester, {
    ReplyEngineKind initial = ReplyEngineKind.online,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ChatReplyPage(
          gateway: gateway,
          initialEngine: initial,
          onEngineChanged: (kind) async => saved = kind,
          onDraft: (message, instruction) async {
            draftCalls++;
            return '七点见。';
          },
        ),
      ),
    );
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

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('正常 online 保留通知阅读、手工编辑与点击后才起草', (tester) async {
    final Harness harness = Harness();
    await harness.mount(tester);
    await harness.selectMessage(tester);
    expect(harness.draftCalls, 0);
    expect(
      find.byKey(const ValueKey('reply-use-online-after-mnn')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('reply-engine-local')), findsNothing);
    expect(find.byKey(const ValueKey('local-model-download')), findsNothing);

    final editor = find.byKey(const ValueKey('reply-draft-text'));
    await tester.ensureVisible(editor);
    await tester.enterText(editor, '手工文字不进入模型');
    await tester.pump();
    expect(harness.draftCalls, 0);
    expect(harness.gateway.sent, 0);

    await tester.ensureVisible(find.byKey(const ValueKey('reply-draft')));
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    await tester.pump();
    await tester.pump();
    expect(harness.draftCalls, 1);
    expect(harness.gateway.sent, 0);
  });

  testWidgets('墓碑偏好先阻断起草，只有本页明确接受 online 才恢复', (tester) async {
    final Harness harness = Harness();
    await harness.mount(tester, initial: ReplyEngineKind.legacyMnnRemoved);
    await harness.selectMessage(tester);
    expect(find.byKey(const ValueKey('reply-mnn-removed')), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-engine-local')), findsNothing);
    expect(harness.draftCalls, 0);

    await tester.ensureVisible(find.byKey(const ValueKey('reply-draft')));
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    await tester.pump();
    expect(harness.draftCalls, 0);
    expect(find.textContaining(kMnnRemovedMessage), findsWidgets);

    await tester.ensureVisible(
      find.byKey(const ValueKey('reply-use-online-after-mnn')),
    );
    await tester.tap(find.byKey(const ValueKey('reply-use-online-after-mnn')));
    await tester.pump();
    await tester.pump();
    expect(harness.saved, ReplyEngineKind.online);
    // Merely accepting still sends no notification body to an API.
    expect(harness.draftCalls, 0);

    await tester.ensureVisible(find.byKey(const ValueKey('reply-draft')));
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    await tester.pump();
    await tester.pump();
    expect(harness.draftCalls, 1);
  });
}
