import 'package:flutter_test/flutter_test.dart';
import 'package:moss/diag/machine_probe.dart';

/// 体检单的两条纯逻辑：把系统事实排成给人看的话，以及认出 16 KB 内存页。
///
/// 主人 12-15：「作品打不开、语音不能用、打电话没反应，小模型都没工作」。
/// 三块一起坏，最可能是这台机器缺了某样东西；16 KB 页面就是能让所有
/// 老 SDK 编的 native 库一起加载失败的那种。
void main() {
  test('把系统事实排成几行，没值的项跳过', () {
    final List<String> lines = factLines(<String, Object?>{
      '机型': 'Xiaomi 14',
      '系统': 'Android 15（SDK 35）',
      'ABI': 'arm64-v8a',
      '页面大小': '16384 字节（16 KB）',
      'WebView': 'com.google.android.webview 130.0',
      '录音权限': '已授权',
    });
    expect(lines.length, 6);
    expect(lines.first, '机型：Xiaomi 14');
    expect(lines[3], '内存页面大小：16384 字节（16 KB）');

    final List<String> thin = factLines(<String, Object?>{
      '机型': 'Xiaomi 14',
      '系统': '',
    });
    expect(thin, <String>['机型：Xiaomi 14']);
  });

  test('系统那边出错也写出来，不吞', () {
    expect(factLines(<String, Object?>{'错误': 'MissingPluginException'}),
        <String>['系统查询失败：MissingPluginException']);
  });

  test('插件行原样上屏，方便判断通道全不通', () {
    final List<String> lines = factLines(<String, Object?>{
      '机型': 'OPPO PLJ110',
      '插件': '插件数：0',
      '插件_1': '插件：一个都没有',
      '插件_2': '挂不上：RecordPlugin：IllegalStateException: x',
    });
    expect(lines, <String>[
      '机型：OPPO PLJ110',
      '插件数：0',
      '插件：一个都没有',
      '挂不上：RecordPlugin：IllegalStateException: x',
    ]);
  });

  test('朗读引擎那行也上屏（ColorOS 常见「一个都没装」）', () {
    final lines = factLines(<String, Object?>{
      '机型': 'OPPO PLJ110',
      '朗读引擎': '一个都没装（系统里没有语音合成引擎）',
    });
    expect(lines, contains('系统里的朗读引擎：一个都没装（系统里没有语音合成引擎）'));
  });

  test('缺模型的行带着能修的标记', () {
    const ProbeItem item = ProbeItem(
      '离线朗读·Kokoro',
      false,
      '没下载（/x/model.onnx）',
      fix: 'tts_kokoro',
    );
    expect(item.fix, 'tts_kokoro');
    expect(item.ok, isFalse);
    expect(item.line, startsWith('✗ 离线朗读·Kokoro：'));
    // 没标记的项照旧能构造（兼容老调用点）
    const ProbeItem plain = ProbeItem('WebView', true, '能加载页面');
    expect(plain.fix, isNull);
  });

  test('16 KB 内存页认得出来', () {
    expect(isLargePage(<String, Object?>{'页面大小': '16384 字节（16 KB）'}), isTrue);
    expect(isLargePage(<String, Object?>{'页面大小': '4096 字节（4 KB）'}), isFalse);
    expect(isLargePage(<String, Object?>{}), isFalse);
  });

  test('空事实给一句人话，不是空页', () {
    expect(factLines(<String, Object?>{}), <String>['读不到这台机器的信息']);
  });
}
