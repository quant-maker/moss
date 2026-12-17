import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/unread_messages.dart';
import 'package:moss/launcher_badge_io.dart';
import 'package:moss/main.dart' show Message;
import 'package:moss/settings/kv_store.dart';
import 'package:moss/settings/settings_file.dart';
import 'package:moss/ui/message_list.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final List<UnreadInbox> inboxes = <UnreadInbox>[];
  final List<int> badges = <int>[];

  UnreadInbox make() {
    final UnreadInbox value = UnreadInbox();
    inboxes.add(value);
    return value;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    KvStore.reader = (_) async => null;
    KvStore.writer = (_, _) async =>
        SettingsWriteResult(SettingsStore.data, '单元测试内存');
    KvStore.prefsLoader = null;
    badges.clear();
    UnreadInbox.badgeWriter = (int count) async => badges.add(count);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('moss/badge'), null);
  });

  tearDown(() {
    UnreadInbox.badgeWriter = null;
    for (final UnreadInbox value in inboxes) {
      value.notice.dispose();
    }
    inboxes.clear();
  });

  test('前台有回复不冒红点；空白内容也绝不造未读', () async {
    final UnreadInbox unread = make();
    await unread.restore();
    final DateTime at = DateTime(2026, 12, 17, 15, 0);
    expect(await unread.noteAssistant(at, '当面说的'), isFalse);
    unread.setAway(true);
    expect(await unread.noteAssistant(at, '   '), isFalse);
    expect(unread.length, 0);
    expect(unread.notice.value, isNull);
    expect(badges, isNot(contains(1)));
  });

  test('离开后的消息才记，保存正文和时间用于回去定位', () async {
    final UnreadInbox unread = make()..setAway(true);
    final DateTime at = DateTime(2026, 12, 17, 15, 2);
    await unread.noteAssistant(at, '${'刚才想到你，' * 30}留了一句');
    expect(unread.length, 1);
    expect(unread.firstAt, at.millisecondsSinceEpoch);
    expect(unread.latest!.text.length, lessThanOrEqualTo(121));
    expect(unread.notice.value!.text, startsWith('刚才想到你'));
    expect(badges.last, 1);
  });

  test('拆成多条时逐条记一次；原生角标收到同一个真实数字', () async {
    final UnreadInbox unread = make()..setAway(true);
    await unread.noteAssistant(DateTime(2026, 12, 17, 15, 3), '第一条');
    await unread.noteAssistant(DateTime(2026, 12, 17, 15, 3, 1), '第二条');
    expect(unread.length, 2);
    expect(badges, <int>[1, 2]);
    unread.setAway(false);
    expect(unread.length, 2, reason: '打开不清掉正文线索，点开看完才算读');
    await unread.read();
    expect(unread.notice.value, isNull);
    expect(badges.last, 0);
  });

  test('真实未读可重启恢复；回复后不会从旧存档复活', () async {
    final UnreadInbox before = make()..setAway(true);
    await before.noteAssistant(DateTime(2026, 12, 17, 15, 4), '回来再聊');
    final UnreadInbox after = make();
    await after.restore();
    expect(after.length, 1);
    expect(after.latest!.text, '回来再聊');
    await after.read();
    final UnreadInbox relaunched = make();
    await relaunched.restore();
    expect(relaunched.length, 0);
    expect(relaunched.notice.value, isNull);
  });

  test('历史里已经找不到的留言要清掉，不能亮空心红点', () async {
    const int real = 1781789100000;
    const int stale = 1781789200000;
    final UnreadInbox unread = make()..setAway(true);
    await unread.noteAssistant(DateTime.fromMillisecondsSinceEpoch(real), '留下来的');
    await unread.noteAssistant(DateTime.fromMillisecondsSinceEpoch(stale), '没存进去的');
    await unread.retainExisting(<int>{real});
    expect(unread.length, 1);
    expect(unread.firstAt, real);
    expect(unread.latest!.text, '留下来的');
  });

  test('慢一拍的恢复不会把刚读掉或新来的状态盖回旧存档', () async {
    final UnreadInbox original = make()..setAway(true);
    await original.noteAssistant(DateTime(2026, 12, 17, 15, 5), '旧存档');
    final Completer<SharedPreferences> gate = Completer<SharedPreferences>();
    var first = true;
    KvStore.prefsLoader = () async {
      if (first) {
        first = false;
        return gate.future;
      }
      return SharedPreferences.getInstance();
    };
    final UnreadInbox current = make();
    final Future<void> loading = current.restore();
    current.setAway(true);
    await current.noteAssistant(DateTime(2026, 12, 17, 15, 6), '刚刚才来的');
    gate.complete(await SharedPreferences.getInstance());
    await loading;
    expect(current.length, 1);
    expect(current.latest!.text, '刚刚才来的');
  });

  test('OPPO 通道用 moss/badge 同步；大数字按系统角标约定封顶 99', () async {
    UnreadInbox.badgeWriter = null;
    final List<dynamic> calls = <dynamic>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('moss/badge'), (call) async {
      calls.add(call.arguments);
      return <String, dynamic>{'ok': true, 'detail': '已交给 ColorOS'};
    });
    final int result = (await setLauncherBadge(100))['ok'] as bool ? 99 : 0;
    expect(result, 99);
    expect(calls.single, <String, dynamic>{'count': 99});
  });

  test('桌面不支持或通道失败，也绝不挡住消息与本机未读', () async {
    UnreadInbox.badgeWriter = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('moss/badge'), (_) async {
      throw PlatformException(code: 'badge', message: 'ColorOS 不允许');
    });
    final UnreadInbox unread = make()..setAway(true);
    expect(
      await unread.noteAssistant(DateTime(2026, 12, 17, 15, 7), '这句仍然存着'),
      isTrue,
    );
    expect(unread.length, 1);
    expect(unread.latest!.text, '这句仍然存着');
    expect(unread.lastBadgeDetail, '桌面角标不可用');
  });

  testWidgets('未读起点有明确标记和可滚动定位的 anchor', (tester) async {
    final GlobalKey anchor = GlobalKey();
    final DateTime at = DateTime(2026, 12, 17, 15, 8);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MessageList(
          messages: <Message>[
            Message('user', '我去忙一会儿'),
            Message('assistant', '好，我在这里', at: at),
          ],
          busy: false,
          waitingFirstToken: false,
          onOpenImage: (_) {},
          unreadStartAt: at.millisecondsSinceEpoch,
          unreadAnchorKey: anchor,
        ),
      ),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-first-unread')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-unread-dot')), findsOneWidget);
    expect(find.text('离开时他来找过你，从这句开始'), findsOneWidget);
    expect(anchor.currentContext, isNotNull);
  });
}
