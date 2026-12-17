/// 离开时他确实说过的话，才算未读。
///
/// 不是一个"为了让人点开"而凭空显示的红点，也不是上网拉了多少条新闻。
/// 每条未读必须对应一条真正写进对话的 assistant 消息：内容、时间都在本机，
/// 断网也不会凭空造出"主人，有人找你"。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../launcher_badge.dart';
import '../settings/kv_store.dart';

/// 一句还没招呼到主人的话。不会为了角标额外生成内容。
@immutable
class UnreadItem {
  UnreadItem({required this.at, required String text})
      : text = _preview(text.trim());


  /// 写入这条时所用的消息时间：能在历史里找到那句，不靠索引碰运气。
  final int at;
  final String text;

  Map<String, Object> toJson() => <String, Object>{'at': at, 'text': text};

  static UnreadItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final int? at = (raw['at'] as num?)?.toInt();
    final String text = (raw['text'] ?? '').toString().trim();
    if (at == null || at <= 0 || text.isEmpty) return null;
    return UnreadItem(at: at, text: _preview(text));
  }

  static String _preview(String text) =>
      text.length <= 120 ? text : '${text.substring(0, 120)}…';
}

/// 未读账本 + 各平台的角标。没有网络、通道坏了，聊天记录本身也不受影响。
class UnreadInbox {
  UnreadInbox() : notice = ValueNotifier<UnreadItem?>(null);

  static const String key = 'moss.unread.v1';
  static const int maxItems = 30;

  /// 由 ChatPage 的生命周期维护。只有不在页面上时来的话才记角标。
  bool away = false;
  final List<UnreadItem> _items = <UnreadItem>[];
  int _generation = 0;

  /// 页面顶部的那张"他刚刚找过你"。回来不立刻吞掉，点开看后才读掉。
  final ValueNotifier<UnreadItem?> notice;

  int get length => _items.length;
  int? get firstAt => _items.isEmpty ? null : _items.first.at;
  UnreadItem? get latest => _items.isEmpty ? null : _items.last;

  /// 原生层结果只留调试线索；没显示出来不能靠这个猜。
  String? lastBadgeDetail;

  /// 注入缝：手机角标、测试里的计数器；默认走平台自己的实现。
  static Future<void> Function(int count)? badgeWriter;

  Future<void> _syncBadge(int count) async {
    // 旧异步写落回来的时候他可能已经回来了，不能把清空的红点又点亮。
    final int visibleCount = away ? count : 0;
    try {
      if (badgeWriter != null) {
        await badgeWriter!(visibleCount);
        return;
      }
      final result = await setLauncherBadge(visibleCount);
      lastBadgeDetail = result['detail']?.toString();
    } catch (e) {
      // 桌面不支持不等于这条聊天不能发。
      debugPrint('[moss] launcher badge ignored: $e');
    }
  }

  /// 重启时不丢上次真没读的话；空账本不会为唤醒 App 编一条未读。
  Future<void> restore() async {
    final int generation = _generation;
    try {
      final String? raw = await KvStore.getString(key);
      if (raw != null && raw.trim().isNotEmpty) {
        final Object? data = jsonDecode(raw);
        if (_generation == generation && data is Map && data['items'] is List) {
          _items
            ..clear()
            ..addAll((data['items'] as List)
                .map(UnreadItem.fromJson)
                .whereType<UnreadItem>()
                .take(maxItems));
        }
      }
    } catch (e) {
      debugPrint('[moss] unread restore failed: $e');
    }
    _refresh();
    await _syncBadge(length);
  }

  /// 来了一条已经落到聊天的消息。前台来的话不增加焦虑式的红点。
  Future<bool> noteAssistant(DateTime at, String text) async {
    if (!away || text.trim().isEmpty) return false;
    _generation++;
    _items.add(UnreadItem(at: at.millisecondsSinceEpoch, text: text));
    if (_items.length > maxItems) {
      _items.removeRange(0, _items.length - maxItems);
    }
    _refresh();
    await _save();
    await _syncBadge(length);
    return true;
  }

  void setAway(bool value) {
    away = value;
    if (!away) {
      // 打开 App 就不该在桌面一直留小红点；应用内的那句提示仍留给他点。
      unawaited(_syncBadge(0));
    }
  }

  /// 合并历史后，只留还能找到正文的条目，避免半写入造成空红点。
  Future<void> retainExisting(Set<int> assistantTimestamps) async {
    final int previous = length;
    _generation++;
    _items.removeWhere((item) => !assistantTimestamps.contains(item.at));
    if (_items.length == previous) return;
    _refresh();
    await _save();
    await _syncBadge(length);
  }

  /// 他点"去看看"、回了一句话或主动清空会话，就算处理过这批留言。
  Future<void> read() async {
    _generation++;
    if (_items.isEmpty) return;
    _items.clear();
    _refresh();
    await KvStore.remove(key);
    await _syncBadge(0);
  }

  void _refresh() {
    notice.value = latest;
  }

  Future<void> _save() async {
    await KvStore.setString(
      key,
      jsonEncode(<String, Object>{
        'items': <Map<String, Object>>[for (final item in _items) item.toJson()],
      }),
    );
  }
}
