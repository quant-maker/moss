import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/device/soul_context_gateway.dart';
import 'package:moss/device/soul_context_models.dart';
import 'package:moss/device/soul_context_page.dart';
import 'package:moss/settings/kv_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object?> fakeSoulCapture() => <String, Object?>{
  'ok': true,
  'granted': true,
  'capturing': true,
  'active': true,
  'expectedSession': '小周',
  'capturedAt': 1700000000000,
  'source': 'soul_accessibility',
  'sourceVersion': 1,
  'partial': true,
  'nodes': <Map<String, Object?>>[
    <String, Object?>{
      'text': '今晚要不要一起吃饭😊',
      'className': 'android.widget.TextView',
      'viewId': 'cn.soulapp.android:id/message_body',
      'kind': 'text',
      'left': 20,
      'top': 400,
      'right': 500,
      'bottom': 460,
      'path': 'root/1/0',
    },
    <String, Object?>{
      'text': '[图片]',
      'className': 'android.widget.ImageView',
      'viewId': 'cn.soulapp.android:id/photo',
      'kind': 'attachment_hint',
      'left': 15,
      'top': 600,
      'right': 250,
      'bottom': 750,
      'path': 'root/1/1',
    },
    <String, Object?>{
      'text': '嗯嗯',
      'className': 'android.widget.TextView',
      'viewId': 'cn.soulapp.android:id/message_second',
      'kind': 'text',
      'path': 'root/1/2',
    },
    <String, Object?>{
      'text': '嗯嗯',
      'className': 'android.widget.TextView',
      'viewId': 'cn.soulapp.android:id/message_repeated',
      'kind': 'text',
      'path': 'root/1/3',
    },
  ],
};

class FakeSoulBackend {
  bool granted = true;
  bool capturing = false;
  bool hasCapture = false;
  String captureSession = '小周';
  final List<String> methods = <String>[];
  Map<String, Object?> armArguments = <String, Object?>{};
  Completer<void>? stopBarrier;

  Future<Map<String, Object?>> call(
    String method,
    Map<String, Object?> args,
  ) async {
    methods.add(method);
    switch (method) {
      case 'status':
        return <String, Object?>{
          'ok': true,
          'supported': true,
          'granted': granted,
          'capturing': capturing,
          'active': capturing,
          'hasSnapshot': hasCapture && granted,
          'nodeCount': hasCapture && granted ? 4 : 0,
          'remainingMillis': capturing ? 12000 : 0,
          'expectedSession': armArguments['session'] ?? '',
        };
      case 'settings':
        return <String, Object?>{'ok': true};
      case 'arm':
        armArguments = args;
        if (args['consent'] != true || (args['session'] as String).isEmpty) {
          throw StateError('非法同意范围');
        }
        capturing = true;
        return <String, Object?>{
          'ok': true,
          'granted': true,
          'capturing': true,
          'active': true,
          'remainingMillis': 60000,
          'message': '已开启这次单会话读取，请切回 SOUL 的对应会话。',
        };
      case 'snapshot':
        if (!granted) {
          return <String, Object?>{
            'ok': false,
            'granted': false,
            'capturing': false,
            'active': false,
            'nodes': <Object>[],
            'error': '无障碍权限已关闭',
          };
        }
        if (!hasCapture) {
          return <String, Object?>{
            'ok': false,
            'granted': true,
            'capturing': capturing,
            'active': capturing,
            'nodes': <Object>[],
            'error': '还没有读到目标会话。',
          };
        }
        return fakeSoulCapture()..['expectedSession'] = captureSession;
      case 'stop':
        await stopBarrier?.future;
        capturing = false;
        return <String, Object?>{'ok': true, 'capturing': false};
      case 'clear':
        capturing = false;
        hasCapture = false;
        return <String, Object?>{'ok': true, 'hasSnapshot': false};
      default:
        throw UnsupportedError(method);
    }
  }
}

Future<FakeSoulBackend> pumpSoulPage(
  WidgetTester tester, {
  bool withContent = false,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final FakeSoulBackend backend = FakeSoulBackend()..hasCapture = withContent;
  await tester.pumpWidget(
    MaterialApp(
      home: SoulContextPage(
        gateway: SoulContextGateway.forTesting(backend.call),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
  return backend;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('原生通道使用专用 SOUL 路径且保留字段', () async {
    final List<MethodCall> calls = <MethodCall>[];
    const MethodChannel channel = MethodChannel('moss/soul_context');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return <String, Object?>{'ok': true, 'supported': true, 'value': 7};
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final gateway = SoulContextGateway();
    final result = await gateway.call('status');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'status');
    expect(result['value'], 7);
  });

  test('macOS 等 IO 平台在通道调用前明确不支持', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final Map<String, Object?> result = await const SoulContextGateway().call(
        'status',
      );
      expect(result['ok'], isFalse);
      expect(result['supported'], isFalse);
      expect(result['granted'], isFalse);
      expect(result['capturing'], isFalse);
      expect(result['active'], isFalse);
      expect(result['nodes'], isEmpty);
      expect(result['error'], contains('只在 Moss 安卓版试用'));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('没有用户确认便不启动采集', (tester) async {
    final FakeSoulBackend backend = await pumpSoulPage(tester);
    await tester.enterText(
      find.byKey(const ValueKey('soul-session-name')),
      '小周',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('soul-arm')));
    await tester.tap(find.byKey(const ValueKey('soul-arm')));
    await tester.pump();
    expect(backend.methods, isNot(contains('arm')));
    expect(find.textContaining('确认只读取'), findsWidgets);
  });

  testWidgets('会话名称与授权原样传给原生接口', (tester) async {
    final FakeSoulBackend backend = await pumpSoulPage(tester);
    await tester.enterText(
      find.byKey(const ValueKey('soul-session-name')),
      '小周',
    );
    await tester.tap(find.byKey(const ValueKey('soul-consent')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('soul-arm')));
    await tester.tap(find.byKey(const ValueKey('soul-arm')));
    await tester.pump();
    expect(backend.armArguments, <String, Object?>{
      'session': '小周',
      'consent': true,
    });
    expect(find.textContaining('已开启这次单会话读取'), findsWidgets);
  });

  testWidgets('读到真实字段后可由主人主动保存到本地存储', (tester) async {
    final FakeSoulBackend backend = await pumpSoulPage(
      tester,
      withContent: true,
    );
    expect(find.text('今晚要不要一起吃饭😊'), findsOneWidget);
    expect(find.text('[图片]'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('soul-save')));
    await tester.tap(find.byKey(const ValueKey('soul-save')));
    await tester.pump();
    final String? stored = await KvStore.getString(soulConversationArchiveKey);
    expect(stored, isNotNull);
    final SoulContextSnapshot decoded = SoulContextSnapshot.fromJson(
      jsonDecode(stored!),
    );
    expect(decoded.nodes, hasLength(4));
    expect(decoded.nodes[0].text, contains('😊'));
    expect(decoded.nodes[2].text, decoded.nodes[3].text);
    expect(decoded.nodes[2].path, isNot(decoded.nodes[3].path));
    expect(decoded.source, 'soul_accessibility');
    expect(decoded.nodes[1].kind, SoulVisibleNode.kindAttachmentHint);

    backend.captureSession = '另一段同名以外的会话';
    await tester.tap(find.byKey(const ValueKey('soul-save')));
    await tester.pump();
    await tester.pump();
    expect(find.text('替换本机保存的上一段会话？'), findsOneWidget);
    await tester.tap(find.text('先留着上一段'));
    await tester.pump();
    final String? kept = await KvStore.getString(soulConversationArchiveKey);
    expect(
      SoulContextSnapshot.fromJson(jsonDecode(kept!)).expectedSession,
      '小周',
    );

    backend.granted = false;
    backend.hasCapture = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SoulContextPage(
          key: const ValueKey('reopened-soul-page'),
          gateway: SoulContextGateway.forTesting(backend.call),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.byKey(const ValueKey('soul-archive-warning')), findsOneWidget);
    expect(find.byKey(const ValueKey('soul-source-warning')), findsNothing);
    expect(find.byKey(const ValueKey('soul-save')), findsNothing);
    expect(find.textContaining('使用主人保存的旧读取'), findsOneWidget);
    expect(find.byKey(const ValueKey('soul-error')), findsNothing);
  });

  testWidgets('撤销权限后不把旧快照当作当前可读', (tester) async {
    final FakeSoulBackend backend = await pumpSoulPage(
      tester,
      withContent: true,
    );
    backend.granted = false;
    tester.binding.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    await tester.pump();
    expect(find.text('今晚要不要一起吃饭😊'), findsNothing);
    expect(find.byKey(const ValueKey('soul-save')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('soul-read')));
    await tester.pump();
    expect(find.textContaining('无障碍权限已关闭'), findsWidgets);
    expect(find.byKey(const ValueKey('soul-save')), findsNothing);
  });

  testWidgets('清除会停止采集并删除本机这一段，不删除其他资料', (tester) async {
    final FakeSoulBackend backend = await pumpSoulPage(
      tester,
      withContent: true,
    );
    const String otherKey = 'moss.soul.test.unrelated';
    await KvStore.setString(otherKey, 'keep');
    addTearDown(() => KvStore.remove(otherKey));
    await tester.ensureVisible(find.byKey(const ValueKey('soul-save')));
    await tester.tap(find.byKey(const ValueKey('soul-save')));
    await tester.pump();
    expect(await KvStore.getString(soulConversationArchiveKey), isNotNull);
    await tester.ensureVisible(
      find.byKey(const ValueKey('soul-draft-instruction')),
    );
    await tester.enterText(
      find.byKey(const ValueKey('soul-draft-instruction')),
      '明确清段时才移除的本地要求',
    );
    await tester.enterText(
      find.byKey(const ValueKey('soul-draft-editor')),
      '明确清段时才移除的手改草稿',
    );
    final Completer<void> stopBarrier = Completer<void>();
    backend.stopBarrier = stopBarrier;
    await tester.ensureVisible(find.byKey(const ValueKey('soul-clear')));
    await tester.tap(find.byKey(const ValueKey('soul-clear')));
    await tester.pump();
    // Local roles/controllers and late-result identity must be invalidated now,
    // not after a slow native stop eventually returns.
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('soul-draft-instruction')),
          )
          .controller!
          .text,
      isEmpty,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('soul-draft-editor')))
          .controller!
          .text,
      isEmpty,
    );
    expect(backend.methods, isNot(contains('clear')));
    stopBarrier.complete();
    await tester.pump();
    await tester.pump();
    expect(backend.methods, contains('clear'));
    final int clearIndex = backend.methods.lastIndexOf('clear');
    expect(clearIndex, greaterThan(0));
    expect(backend.methods[clearIndex - 1], 'stop');
    expect(await KvStore.getString(soulConversationArchiveKey), isNull);
    expect(await KvStore.getString(otherKey), 'keep');
    expect(find.byKey(const ValueKey('soul-save')), findsNothing);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('soul-draft-instruction')),
          )
          .controller!
          .text,
      isEmpty,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('soul-draft-editor')))
          .controller!
          .text,
      isEmpty,
    );
    expect(backend.capturing, isFalse);
  });
}
