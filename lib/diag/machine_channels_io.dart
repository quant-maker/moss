import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../voice/system_tts.dart';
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

  // 系统语音合成：走自己的通道（moss/tts），按包名显式初始化。
  // 用 flutter_tts 的 getLanguages 判断不准：它在"装了引擎但没设默认"的
  // 机器上拿到空列表（初始化失败被吞），看起来像没装。
  try {
    final List<SystemTtsEngine> engines = await listSystemTtsEngines();
    if (engines.isEmpty) {
      out.add(const ProbeItem(
        '系统朗读引擎',
        false,
        '这台手机没带语音引擎（ColorOS 常见），商店里也搜不到——'
            '不用再找了，用本机 Kokoro',
        fix: 'tts_kokoro',
      ));
    } else {
      final SystemTtsEngine first = engines.first;
      final String detail = await probeSystemTts(first.package);
      out.add(ProbeItem(
        '系统朗读引擎',
        detail.startsWith('能说中文'),
        '${engines.length} 个引擎 · ${first.name}：$detail',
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
