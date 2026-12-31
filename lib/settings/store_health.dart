/// 「本机存到哪」——一份能贴给开发者的存储体检单。
///
/// 为什么要有：0.74 设置、0.77 对话、0.78.1 作品、0.79.0 记忆，
/// 四次都是同一条 `SharedPreferences` 通道断掉（或目录猜错），
/// 而界面上什么都不说，只能靠人一样一样试。
/// 这张单子一次列完：每一份数据在哪、有没有、多大，以及那条通道到底通不通。
library;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import 'settings_file.dart';

/// 名字 → 说明。顺序就是显示顺序。
const List<({String name, String label})> _files = <({String name, String label})>[
  (name: 'history.json', label: '当前这段对话'),
  (name: 'history-archive.json', label: '存档的那段对话'),
  (name: 'sessions/index.json', label: '历史会话列表'),
  (name: 'games/index.json', label: '他的作品目录'),
  (name: 'settings.json', label: '设置'),
  (name: 'kv/moss.self.v1.json', label: 'Moss 自己的事与手工收入账目'),
  (name: 'moss_memory.sqlite', label: '记忆库'),
];

Future<List<String>> localStoreHealth() async {
  final List<String> out = <String>[];

  // 目录层：平台、包名、每个候选目录里文件在不在。
  out.addAll(await probeNamedJson('history.json'));
  out.add('');

  for (final ({String name, String label}) f in _files) {
    final List<String> where = await probeNamedJson(f.name);
    // probeNamedJson 的头两行是平台信息，跳过，只看路径行。
    final List<String> paths = where.length > 2 ? where.sublist(2) : const <String>[];
    final int? bytes = _firstSize(paths);
    out.add('${f.label}（${f.name}）：'
        '${bytes == null ? '没有' : '$bytes 字节'}');
  }

  out.add('');
  out.add('系统存储通道：${await _prefsState()}');
  return out;
}

int? _firstSize(List<String> lines) {
  for (final String line in lines) {
    final RegExpMatch? m = RegExp(r'——\s*(\d+)\s*字节').firstMatch(line);
    if (m != null) return int.tryParse(m.group(1)!);
  }
  return null;
}

/// 这条通道通不通，是这几次事故里最该先看的一行。
Future<String> _prefsState() async {
  try {
    final SharedPreferences sp = await SharedPreferences.getInstance();
    final Set<String> keys = sp.getKeys();
    return '可用（${keys.length} 条）';
  } catch (e) {
    debugPrint('[moss] prefs 通道不可用：$e');
    return '不可用：$e';
  }
}
