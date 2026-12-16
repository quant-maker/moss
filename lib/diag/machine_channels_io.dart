import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'machine_probe.dart';

/// 手机上要测的那几样：系统存储、临时目录、麦克风权限、语音引擎。
///
/// 每样都真调一次接口——只看配置会得出"一切正常"的假结论。
Future<List<ProbeItem>> probeChannels() async {
  final List<ProbeItem> out = <ProbeItem>[];

  // 系统存储这条 Pigeon 通道。0.74/0.77/0.78.1 三次事故都是它断。
  try {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    out.add(ProbeItem('系统存储通道', true, '可用（${sp.getKeys().length} 条）'));
  } catch (e) {
    out.add(ProbeItem('系统存储通道', false, '不可用：${_short(e)}'));
  }

  // 插件给的目录（path_provider）。
  try {
    final Directory dir = await getTemporaryDirectory();
    out.add(ProbeItem('临时目录（插件）', true, dir.path));
  } catch (e) {
    out.add(ProbeItem('临时目录（插件）', false, '拿不到：${_short(e)}'));
  }

  // 麦克风权限。没有它，按住说话和打电话都只会静默失败。
  try {
    final AudioRecorder rec = AudioRecorder();
    final bool ok = await rec.hasPermission();
    out.add(ProbeItem('麦克风权限', ok, ok ? '已授权' : '没授权（首次说话时会弹窗）'));
    await rec.dispose();
  } catch (e) {
    out.add(ProbeItem('麦克风权限', false, '问不到：${_short(e)}'));
  }

  // 系统语音合成。有的机器一个中文引擎都没有，念出来就是没声音。
  try {
    final FlutterTts tts = FlutterTts();
    final Object? langs = await tts
        .getLanguages
        .timeout(const Duration(seconds: 5), onTimeout: () => null);
    if (langs is List && langs.isNotEmpty) {
      final int zh = langs
          .map((Object? e) => '$e')
          .where((String s) => s.toLowerCase().startsWith('zh'))
          .length;
      out.add(ProbeItem('系统朗读引擎', true, '${langs.length} 种语言，中文 $zh 种'));
    } else {
      // 空列表有两种可能：系统里没装引擎，或者引擎装了就绪但一个语言都不报。
      // 上面那行「系统里的朗读引擎」会列出装了哪些，两边一对就知道是哪种。
      bool zh = false;
      try {
        zh = await tts
                .isLanguageAvailable('zh-CN')
                .timeout(const Duration(seconds: 3)) ==
            true;
      } catch (_) {}
      out.add(ProbeItem(
        '系统朗读引擎',
        false,
        zh ? '读得到中文，但语言列表是空的' : '一个都没读到（多半系统里没装朗读引擎，看上一行）',
      ));
    }
  } catch (e) {
    out.add(ProbeItem('系统朗读引擎', false, '调不通：${_short(e)}'));
  }

  return out;
}

String _short(Object e) {
  final String s = '$e';
  return s.length > 160 ? '${s.substring(0, 160)}…' : s;
}
