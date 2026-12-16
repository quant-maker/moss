import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/voice/system_tts_io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('moss/tts');

  Object? Function(MethodCall call)? handler;
  List<MethodCall> calls = <MethodCall>[];

  setUp(() {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return handler?.call(call);
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('系统里装了引擎就列出来（包名 + 名字）', () async {
    handler = (MethodCall call) => <Object?>[
          <String, String>{
            'package': 'com.google.android.tts',
            'name': 'Speech Services by Google',
          },
          <String, String>{'package': 'com.iflytek.tts', 'name': '讯飞语音'},
        ];
    final List<SystemTtsEngine> list = await listSystemTtsEngines();
    expect(list.length, 2);
    expect(list.first.package, 'com.google.android.tts');
    expect(list.first.name, 'Speech Services by Google');
    expect(list[1].name, '讯飞语音');
  });

  test('一个引擎都没装时是空表，不是异常', () async {
    handler = (MethodCall call) => <Object?>[];
    expect(await listSystemTtsEngines(), isEmpty);
  });

  test('通道整个不通时也返回空表，别让体检整页失败', () async {
    handler = (MethodCall call) => throw MissingPluginException('no channel');
    expect(await listSystemTtsEngines(), isEmpty);
  });

  test('试引擎：能说中文 / 不支持中文都原样带回来', () async {
    handler = (MethodCall call) {
      expect(call.method, 'probe');
      expect(call.arguments['package'], 'com.iflytek.tts');
      return '能说中文（当前 zh-CN）';
    };
    expect(await probeSystemTts('com.iflytek.tts'), startsWith('能说中文'));

    handler = (MethodCall call) => throw PlatformException(
          code: 'tts',
          message: '引擎起不来：com.x',
        );
    expect(await probeSystemTts('com.x'), contains('起不来'));
  });

  test('说话把包名、文本、语速都送过去', () async {
    handler = (MethodCall call) => true;
    await speakSystemTts(
      package: 'com.google.android.tts',
      text: '你好，我是 Moss。',
      rate: 0.52,
      pitch: 1.05,
    );
    expect(calls.single.method, 'speak');
    final Map<Object?, Object?> args =
        calls.single.arguments as Map<Object?, Object?>;
    expect(args['package'], 'com.google.android.tts');
    expect(args['text'], '你好，我是 Moss。');
    expect((args['rate']! as double), closeTo(0.52, 1e-6));
  });

  test('不指定引擎就用系统默认（package 传 null）', () async {
    handler = (MethodCall call) => true;
    await speakSystemTts(text: '在吗', package: null);
    final Map<Object?, Object?> args =
        calls.single.arguments as Map<Object?, Object?>;
    expect(args['package'], isNull);
    expect(args['text'], '在吗');
  });
}
