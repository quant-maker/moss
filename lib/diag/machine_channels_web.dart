import 'package:shared_preferences/shared_preferences.dart';

import 'machine_probe.dart';

/// 浏览器里能测的只有一条：localStorage（prefs 的 web 实现）。
/// 麦克风、TTS、目录这些浏览器各有自己的规矩，不在这一页管。
Future<List<ProbeItem>> probeChannels() async {
  try {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    return <ProbeItem>[
      ProbeItem('浏览器本地存储', true, '可用（${sp.getKeys().length} 条）'),
    ];
  } catch (e) {
    return <ProbeItem>[ProbeItem('浏览器本地存储', false, '不可用：$e')];
  }
}
