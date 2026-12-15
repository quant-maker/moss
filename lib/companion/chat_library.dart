// 历史会话：把聊过的几段对话存成可回访的列表。
//
// 主人 12-11：「没有打开历史会话的地方，导致无法继续聊」。
// 之前只有「当前这一条历史 + 一份清空前存档」，没有"会话"这个概念。
//
// 存储形状（和设置、历史同一套目录，不经过插件）：
//   sessions/index.json     —— 列表：id / 标题 / 时间 / 条数 / 游标
//   sessions/<id>.json      —— 那一段的全部消息行（和 history.json 同格式）
//
// 读写函数做成可注入的静态缝：测试环境里文件层整层短路，靠注入内存实现来测。
library;

import 'dart:convert';

import '../settings/settings_file.dart';

/// 掉进列表里的一条会话。
class ChatSessionMeta {
  const ChatSessionMeta({
    required this.id,
    required this.title,
    required this.at,
    required this.count,
    this.cursor = 0,
  });

  final String id;
  final String title;
  final DateTime at;
  final int count;

  /// 记忆抽取走到第几条（每个会话自己的进度）。
  final int cursor;

  ChatSessionMeta copyWith({String? title, int? count, int? cursor}) =>
      ChatSessionMeta(
        id: id,
        title: title ?? this.title,
        at: at,
        count: count ?? this.count,
        cursor: cursor ?? this.cursor,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'at': at.toIso8601String(),
        'count': count,
        'cursor': cursor,
      };

  static ChatSessionMeta fromJson(Map<String, dynamic> j) => ChatSessionMeta(
        id: (j['id'] ?? '') as String,
        title: (j['title'] ?? '') as String,
        at: DateTime.tryParse((j['at'] ?? '') as String) ?? DateTime.now(),
        count: (j['count'] as num?)?.toInt() ?? 0,
        cursor: (j['cursor'] as num?)?.toInt() ?? 0,
      );
}

/// 会话存档。纯逻辑 + 可注入 IO，方便测试。
class ChatLibrary {
  /// 保留多少段；再多就把最老的挤掉（文件不清理会一直涨）。
  static const int maxSessions = 30;

  static const String _index = 'sessions/index.json';

  /// 老办法存的那段（`history.json`，0.77 起就是当前对话）。
  ///
  /// 主人 12-15：「历史会话看不见，每次进去都是空空如也的欢迎页面」。
  /// 索引没建起来时（以前只在退后台/开新会话才存快照），列表就是空的；
  /// 而那时候对话正文其实就躺在 `history.json` 里。这里把它当一段显示出来，
  /// 不进索引、不写盘，所以点进去照样能接着聊。
  static const String legacyId = 'history-current';
  static const String _legacyFile = 'history.json';

  /// 注入缝：默认就是真实的文件层。测试里换成内存实现。
  static Future<String?> Function(String name) reader = readNamedJson;
  static Future<SettingsWriteResult> Function(String name, String json) writer =
      writeNamedJson;

  static String idFor(DateTime now) =>
      '${now.year}${_two(now.month)}${_two(now.day)}-'
      '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';

  static String _two(int v) => v < 10 ? '0$v' : '$v';

  static String _path(String id) => 'sessions/$id.json';

  /// 标题取第一句主人说的话，太长的截断；实在没有就用时间。
  static String titleOf(List<String> rows, DateTime at) {
    for (final row in rows) {
      try {
        final m = jsonDecode(row);
        if (m is! Map) continue;
        if (m['role'] != 'user') continue;
        final text = (m['content'] ?? '').toString().trim();
        if (text.isEmpty) continue;
        final oneLine = text.replaceAll(RegExp(r'\s+'), ' ');
        return oneLine.length > 24 ? '${oneLine.substring(0, 24)}…' : oneLine;
      } catch (_) {}
    }
    return '${at.month}月${at.day}日 ${_two(at.hour)}:${_two(at.minute)}';
  }

  static Future<List<ChatSessionMeta>> list() async {
    final raw = await reader(_index);
    if (raw == null) {
      final legacy = await _legacyMeta();
      return legacy == null ? const <ChatSessionMeta>[] : <ChatSessionMeta>[legacy];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <ChatSessionMeta>[];
      final out = <ChatSessionMeta>[];
      for (final e in decoded) {
        if (e is Map) {
          out.add(ChatSessionMeta.fromJson(Map<String, dynamic>.from(e)));
        }
      }
      if (out.isEmpty) {
        final legacy = await _legacyMeta();
        if (legacy != null) out.add(legacy);
      }
      out.sort((a, b) => b.at.compareTo(a.at));
      return out;
    } catch (_) {
      return const <ChatSessionMeta>[];
    }
  }

  /// 把 `history.json` 读成一条"当前这段"，空的话返回 null。
  static Future<ChatSessionMeta?> _legacyMeta() async {
    final rows = await _legacyRows();
    if (rows.isEmpty) return null;
    final at = DateTime.now();
    return ChatSessionMeta(
      id: legacyId,
      title: '${titleOf(rows, at)}（这段还没单独存）',
      at: at,
      count: rows.length,
    );
  }

  static Future<List<String>> _legacyRows() async {
    final raw = await reader(_legacyFile);
    if (raw == null) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>[];
      return decoded.map((e) => e.toString()).toList();
    } catch (_) {
      return const <String>[];
    }
  }

  static Future<List<String>> rowsOf(String id) async {
    if (id == legacyId) return _legacyRows();
    final raw = await reader(_path(id));
    if (raw == null) return const <String>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>[];
      return decoded.map((e) => e.toString()).toList();
    } catch (_) {
      return const <String>[];
    }
  }

  /// 存一段会话。传 [id] 就是覆盖那一段（继续聊时用同一个 id）。
  static Future<ChatSessionMeta> save({
    String? id,
    required List<String> rows,
    required DateTime at,
    int cursor = 0,
    String? title,
  }) async {
    final now = DateTime.now();
    var useId = id ?? idFor(now);
    // 同一秒里连开两段（测试里常见）不能互相覆盖：撞名就加序号。
    if (id == null) {
      final taken = (await list()).map((s) => s.id).toSet();
      var n = 1;
      while (taken.contains(useId)) {
        n++;
        useId = '${idFor(now)}_$n';
      }
    }
    final meta = ChatSessionMeta(
      id: useId,
      title: title ?? titleOf(rows, at),
      at: at,
      count: rows.length,
      cursor: cursor,
    );
    await writer(_path(useId), jsonEncode(rows));
    var all = (await list()).where((s) => s.id != useId).toList();
    all.add(meta);
    all.sort((a, b) => b.at.compareTo(a.at));
    if (all.length > maxSessions) {
      final dropped = all.sublist(maxSessions);
      all = all.sublist(0, maxSessions);
      for (final s in dropped) {
        await writer(_path(s.id), '[]');
      }
    }
    await writer(_index, jsonEncode(all.map((s) => s.toJson()).toList()));
    return meta;
  }

  static Future<void> remove(String id) async {
    if (id == legacyId) return; // 这段不是索引里的，别去动 history.json
    await writer(_path(id), '[]');
    final all = (await list()).where((s) => s.id != id).toList();
    await writer(_index, jsonEncode(all.map((s) => s.toJson()).toList()));
  }
}
