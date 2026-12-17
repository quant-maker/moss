import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moss/companion/chat_queue.dart';
import 'package:moss/main.dart' show ChatPage, Settings, Message, ChatStore;
import 'package:moss/ui/tokens.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/vision/camera_photo.dart';
import 'package:moss/vision/camera_request.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1×1 PNG，只验证真正读到图，不发往任何模型。
final Uint8List png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    cameraPhotoForTesting = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(AppPalette.resetSkin);
    await Settings(
      baseUrl: 'https://never-called.invalid/v1',
      apiKey: 'unit-test-only',
      model: 'never-called',
      persona: '',
    ).save();
    await ChatStore.save(const <Message>[]);
  });

  tearDown(() => cameraPhotoForTesting = null);

  Future<dynamic> chat(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: const ChatPage(),
      theme: AppTheme.dark(),
    ));
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    return tester.state(find.byType(ChatPage));
  }

  Future<String> decide(WidgetTester tester, dynamic state, {required bool allow}) async {
    final Future<String> response =
        state.debugCameraToolForTesting('看看桌面上是什么') as Future<String>;
    await tester.pump();
    expect(find.byKey(const ValueKey('camera-consent')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey<String>(allow ? 'camera-confirm' : 'camera-cancel')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    return response;
  }

  test('用途要说得具体，空用途不编出拍照理由', () {
    expect(cameraPurpose('   '), '看看你现在面前的东西');
    expect(cameraPurpose('看看\t这个\n 杯子'), '看看 这个 杯子');
    expect(cameraPurpose('看' * 160).length, 81);
  });

  test('权限、无相机、通道挂掉分别说人话', () {
    expect(friendlyCameraError(PlatformException(code: 'camera_access_denied')),
        contains('相机权限没有允许'));
    expect(friendlyCameraError(PlatformException(code: 'no_available_camera')),
        contains('没找到能拍照的系统相机'));
    expect(friendlyCameraError(PlatformException(code: 'MissingPluginException')),
        contains('体检单'));
  });

  testWidgets('他先问；主人拒绝就不开相机，这一轮也不会反复弹', (tester) async {
    int opened = 0;
    cameraPhotoForTesting = () async {
      opened++;
      return XFile.fromData(png, name: 'photo.png');
    };
    final dynamic state = await chat(tester);
    final String declined = await decide(tester, state, allow: false);
    expect(declined, contains('没有打开相机'));
    expect(opened, 0);
    final String second = await state.debugCameraToolForTesting('再看一次');
    expect(second, contains('已经问过一次'));
    expect(opened, 0);
    expect(find.byKey(const ValueKey('camera-consent')), findsNothing);
  });

  testWidgets('主人同意并拍完：真图进入待发队列，不打断上一轮', (tester) async {
    int opened = 0;
    cameraPhotoForTesting = () async {
      opened++;
      return XFile.fromData(png, name: 'camera.png');
    };
    final dynamic state = await chat(tester);
    final String result = await decide(tester, state, allow: true);
    expect(opened, 1);
    expect(result, contains('不知道它的内容'));
    final List<QueuedSay> queue = state.debugCameraQueue as List<QueuedSay>;
    expect(queue, hasLength(1));
    expect(queue.single.text, contains('看看桌面上是什么'));
    expect(queue.single.image, isNotNull);
    expect(base64Decode(queue.single.image!), png);
  });

  testWidgets('从相机返回却没收图：明确没看，不往队列里塞照片', (tester) async {
    cameraPhotoForTesting = () async => null;
    final dynamic state = await chat(tester);
    final String result = await decide(tester, state, allow: true);
    expect(result, contains('没有留下照片'));
    expect(result, contains('你没有看到新的画面'));
    expect((state.debugCameraQueue as List<QueuedSay>), isEmpty);
  });

  testWidgets('相机权限失败上屏，助手收到的是失败结果而不是“看见”', (tester) async {
    cameraPhotoForTesting = () async =>
        throw PlatformException(code: 'camera_access_denied', message: 'denied');
    final dynamic state = await chat(tester);
    final String result = await decide(tester, state, allow: true);
    expect(result, contains('不许说看到了'));
    expect((state.debugCameraQueue as List<QueuedSay>), isEmpty);
    expect(find.textContaining('相机权限没有允许'), findsOneWidget);
  });

  testWidgets('相机给了坏文件，也不能当成有效照片送去认图', (tester) async {
    cameraPhotoForTesting = () async => XFile.fromData(
          Uint8List.fromList(<int>[0, 1, 2, 3]),
          name: 'broken.jpg',
        );
    final dynamic state = await chat(tester);
    final String result = await decide(tester, state, allow: true);
    expect(result, contains('这张图读不出来'));
    expect((state.debugCameraQueue as List<QueuedSay>), isEmpty);
    expect(find.textContaining('没看成'), findsWidgets);
  });
}
