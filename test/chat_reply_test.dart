import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/chat_reply.dart';
import 'package:moss/device/chat_reply_page.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/tokens.dart';

ChatReplyMessage notice({
  String id = 'soul-one',
  String app = 'cn.soulapp.android',
  String sender = '小周',
  String body = '下班一起吃饭？',
  int at = 100,
  bool canReply = true,
}) {
  return ChatReplyMessage(
    id: id,
    app: app,
    appName: kChatReplyApps[app] ?? app,
    sender: sender,
    body: body,
    at: at,
    canReply: canReply,
  );
}

class FakeReplies implements ChatReplyGateway {
  FakeReplies({bool granted = true, List<ChatReplyMessage>? messages})
    : current = ChatReplySnapshot(
        granted: granted,
        connected: true,
        messages: messages ?? [notice()],
      );

  ChatReplySnapshot current;
  final List<ChatReplyMessage> sent = <ChatReplyMessage>[];
  final List<String> sentTexts = <String>[];
  final List<String> opened = <String>[];
  String replyError = '';
  bool grantOnOpen = false;
  int permissionCalls = 0;

  @override
  Future<ChatReplySnapshot> snapshot() async => current;

  @override
  Future<String> openPermissionSettings() async {
    permissionCalls++;
    if (grantOnOpen) {
      current = ChatReplySnapshot(
        granted: true,
        connected: true,
        messages: current.messages,
      );
    }
    return '';
  }

  @override
  Future<String> sendReply(ChatReplyMessage message, String text) async {
    sent.add(message);
    sentTexts.add(text);
    return replyError;
  }

  @override
  Future<String> openThread(ChatReplyMessage message) async {
    opened.add(message.id);
    return '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => addTearDown(AppPalette.resetSkin));

  Future<void> pumpPage(
    WidgetTester tester,
    FakeReplies gateway, {
    String draft = '我晚一点到。',
    List<String>? captured,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ChatReplyPage(
          gateway: gateway,
          onDraft: (message, instruction) async {
            captured?.add('${message.id}|${message.body}|$instruction');
            return draft;
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final Finder target = find.byKey(ValueKey<String>(key));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  test('SOUL 和其它支持的应用认包名，陌生应用不混进来', () {
    final soul = ChatReplyMessage.fromMap(<String, Object?>{
      'id': 's1',
      'app': 'cn.soulapp.android',
      'sender': '小周',
      'body': '在吗',
      'at': 123,
      'canReply': false,
    });
    expect(soul, isNotNull);
    expect(soul!.appName, 'SOUL');
    expect(soul.body, '在吗');
    expect(
      ChatReplyMessage.fromMap(<String, Object>{
        'id': 'secret',
        'app': 'com.some.bank',
        'body': '不该读取的数据',
      }),
      isNull,
    );
    expect(
      ChatReplyMessage.fromMap(<String, Object>{
        'id': '',
        'app': 'com.tencent.mm',
        'body': '没编号的通知',
      }),
      isNull,
    );
  });

  test('原生通道撤回授权后，不再返回旧的聊天通知', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('moss/replies'), (
          call,
        ) async {
          expect(call.method, 'snapshot');
          return <String, dynamic>{
            'granted': false,
            'connected': true,
            'messages': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'old',
                'app': 'cn.soulapp.android',
                'body': '撤权前的消息',
              },
            ],
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('moss/replies'), null),
    );
    final ChatReplySnapshot snap = await PlatformChatRepliesGateway()
        .snapshot();
    expect(snap.granted, isFalse);
    expect(snap.messages, isEmpty);
  });

  test('发送协议带原通知 id、时间和原文，拦住通知中途更新', () async {
    late MethodCall sentCall;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('moss/replies'), (
          call,
        ) async {
          if (call.method == 'reply') sentCall = call;
          return <String, dynamic>{'ok': false, 'error': '这段对话又有新消息了'};
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('moss/replies'), null),
    );
    final String error = await PlatformChatRepliesGateway().sendReply(
      notice(),
      '好的',
    );
    expect(error, contains('新消息'));
    expect(sentCall.method, 'reply');
    expect(sentCall.arguments, <String, dynamic>{
      'id': 'soul-one',
      'text': '好的',
      'at': 100,
      'body': '下班一起吃饭？',
    });
  });

  testWidgets('授权入口由系统处理，回来后再刷新消息', (tester) async {
    final gateway = FakeReplies(granted: false)..grantOnOpen = true;
    await pumpPage(tester, gateway);
    expect(find.byKey(const ValueKey('reply-open-settings')), findsOneWidget);
    await tap(tester, 'reply-open-settings');
    expect(gateway.permissionCalls, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      find.byKey(const ValueKey('reply-message-soul-one')),
      findsOneWidget,
    );
    expect(gateway.sent, isEmpty);
  });

  testWidgets('起草后可改；没点确认发送前绝不发；改稿才是最后文字', (tester) async {
    final gateway = FakeReplies();
    final captured = <String>[];
    await pumpPage(tester, gateway, captured: captured);
    await tap(tester, 'reply-message-soul-one');
    await tester.enterText(
      find.byKey(const ValueKey('reply-instruction')),
      '语气放松点',
    );
    await tap(tester, 'reply-draft');
    expect(captured.single, 'soul-one|下班一起吃饭？|语气放松点');
    expect(gateway.sent, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('reply-draft-text')),
      '我晚点自己到，你别等我。',
    );
    await tap(tester, 'reply-send');
    expect(find.byKey(const ValueKey('reply-send-dialog')), findsOneWidget);
    expect(gateway.sent, isEmpty, reason: '现在只是把确认框显示出来，不能直接发');
    await tap(tester, 'reply-send-cancel');
    expect(gateway.sent, isEmpty);
    await tap(tester, 'reply-send');
    await tap(tester, 'reply-send-confirm');
    expect(gateway.sent.single.id, 'soul-one');
    expect(gateway.sentTexts.single, '我晚点自己到，你别等我。');
    expect(find.textContaining('已交给SOUL'), findsOneWidget);
    expect(find.textContaining('对方已收到'), findsNothing);
  });

  testWidgets('SOUL 不提供内嵌回复时只能复制草稿再打开', (tester) async {
    final gateway = FakeReplies(
      messages: <ChatReplyMessage>[notice(canReply: false)],
    );
    await pumpPage(tester, gateway);
    await tap(tester, 'reply-message-soul-one');
    await tap(tester, 'reply-draft');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tap(tester, 'reply-copy-open');
    expect(calls.single.arguments, <String, dynamic>{'text': '我晚一点到。'});
    expect(gateway.opened, <String>['soul-one']);
    expect(gateway.sent, isEmpty);
    expect(find.byKey(const ValueKey('reply-send')), findsNothing);
  });

  testWidgets('原生拒绝发送时坦白显示原因，不把拒绝改成已发送', (tester) async {
    final gateway = FakeReplies()..replyError = '这段对话又有新消息了，请先重看';
    await pumpPage(tester, gateway);
    await tap(tester, 'reply-message-soul-one');
    await tap(tester, 'reply-draft');
    await tap(tester, 'reply-send');
    await tap(tester, 'reply-send-confirm');
    expect(gateway.sent, hasLength(1));
    expect(find.byKey(const ValueKey('reply-error')), findsOneWidget);
    expect(find.textContaining('这段对话又有新消息了'), findsWidgets);
    expect(find.textContaining('已交给SOUL的回复接口'), findsNothing);
  });

  testWidgets('通知更新后，不能继续发送刚才的旧草稿', (tester) async {
    final gateway = FakeReplies();
    await pumpPage(tester, gateway);
    await tap(tester, 'reply-message-soul-one');
    await tap(tester, 'reply-draft');
    gateway.current = ChatReplySnapshot(
      granted: true,
      connected: true,
      messages: <ChatReplyMessage>[notice(body: '那你现在到哪了？', at: 200)],
    );
    await tap(tester, 'reply-refresh');
    expect(find.byKey(const ValueKey('reply-stale')), findsOneWidget);
    expect(gateway.sent, isEmpty);
    final FilledButton button = tester.widget(
      find.byKey(const ValueKey('reply-send')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('旧起草结果不得覆盖新选择的通知或新要求', (tester) async {
    final releaseA = Completer<String>();
    final gateway = FakeReplies(
      messages: [
        notice(id: 'a', sender: '甲', body: '第一条通知', at: 100),
        notice(id: 'b', sender: '乙', body: '第二条通知', at: 200),
      ],
    );
    final requested = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ChatReplyPage(
          gateway: gateway,
          onDraft: (message, instruction) {
            requested.add(message.id);
            if (message.id == 'a') return releaseA.future;
            return Future<String>.value('只属于第二条通知的草稿');
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('reply-message-a')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final TextField instruction = tester.widget(
      find.byKey(const ValueKey('reply-instruction')),
    );
    instruction.controller!.text = '简短一些';
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    expect(requested, ['a']);
    await tester.tap(find.byKey(const ValueKey('reply-message-b')));
    await tester.pump();
    releaseA.complete('只属于第一条通知的旧结果');
    await tester.pump();
    final TextField editor = tester.widget(
      find.byKey(const ValueKey('reply-draft-text')),
    );
    expect(editor.controller!.text, isEmpty);
    expect(editor.controller!.text, isNot(contains('只属于第一条通知')));
    expect(requested, ['a'], reason: '切换通知不应自动起草或重新发起另一条任务');
    expect(gateway.sent, isEmpty);
    expect(find.textContaining('旧结果没有覆盖你当前的草稿'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reply-draft')));
    await tester.pump();
    expect(requested, ['a', 'b']);
    expect(editor.controller!.text, '只属于第二条通知的草稿');
    expect(gateway.sent, isEmpty);
  });
}
