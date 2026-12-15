/// 从一句话里认出「他说的是哪段时间」，并抽出能拿去检索的词。
///
/// 主人的期望是「你还记得吗？三年前……」——这种问法里，
/// 真正的检索线索只有两个：**时间**和**那个名词**。
/// 直接把整句话丢给 FTS 是搜不到的（`LIKE '%你还记得三年前…%'` 命中 0），
/// 所以先在这两个维度上把话拆开。
///
/// 全是纯函数，见 `test/time_hints_test.dart`。
library;

/// 一段时间。`label` 是给人看的（也直接写进提示词）。
class TimeWindow {
  const TimeWindow({required this.from, required this.to, required this.label});

  final DateTime from;
  final DateTime to;
  final String label;

  bool contains(DateTime t) => !t.isBefore(from) && t.isBefore(to);

  /// 窗口正中间：打分时用它算"在窗口里有多新"，而不是拿 now 去算——
  /// 三年前的事按 14 天半衰算出来是 0，那样它们永远排不进去。
  DateTime get center =>
      from.add(Duration(milliseconds: to.difference(from).inMilliseconds ~/ 2));

  @override
  String toString() => 'TimeWindow($label, $from .. $to)';
}

const Map<String, int> _cnNumbers = <String, int>{
  '零': 0, '一': 1, '两': 2, '二': 2, '三': 3, '四': 4, '五': 5,
  '六': 6, '七': 7, '八': 8, '九': 9, '十': 10,
};

/// `三` / `十二` / `二十` / `3` → 数字；认不出返回 null。
int? chineseNumber(String s) {
  final t = s.trim();
  if (t.isEmpty) return null;
  final plain = int.tryParse(t);
  if (plain != null) return plain;
  if (!t.split('').every(_cnNumbers.containsKey)) return null;
  if (t == '十') return 10;
  final idx = t.indexOf('十');
  if (idx < 0) {
    // 单字或连写（「二三」这种不认）
    return t.length == 1 ? _cnNumbers[t] : null;
  }
  final head = idx == 0 ? 1 : (_cnNumbers[t.substring(0, idx)] ?? 0);
  final tailStr = t.substring(idx + 1);
  final tail = tailStr.isEmpty ? 0 : (_cnNumbers[tailStr] ?? -99);
  if (head <= 0 || tail < 0) return null;
  return head * 10 + tail;
}

/// 「三年前」「2023 年」「去年」「上个月」「很久以前」→ 一段时间；认不出返回 null。
///
/// 刻意保守：**认不出就不给窗口**，宁可全库检索，也不要把别人锁死在错的年份里。
TimeWindow? parseTimeWindow(String text, DateTime now) {
  final s = text.trim();
  if (s.isEmpty) return null;

  // 2023 年 / 2023年6月
  final yearMonth = RegExp(r'(20\d{2})\s*年\s*(\d{1,2})?\s*月?').firstMatch(s);
  if (yearMonth != null) {
    final y = int.parse(yearMonth.group(1)!);
    final monthStr = yearMonth.group(2);
    if (monthStr != null && monthStr.isNotEmpty) {
      final m = int.tryParse(monthStr);
      if (m != null && m >= 1 && m <= 12) {
        final from = DateTime(y, m, 1);
        final to = m == 12 ? DateTime(y + 1, 1, 1) : DateTime(y, m + 1, 1);
        return TimeWindow(from: from, to: to, label: '$y年$m月');
      }
    }
    return TimeWindow(
      from: DateTime(y, 1, 1),
      to: DateTime(y + 1, 1, 1),
      label: '$y年',
    );
  }

  // N 年前 / N 年前后
  final nYears = RegExp(r'([0-9]+|[零一两二三四五六七八九十]+)\s*年前').firstMatch(s);
  if (nYears != null) {
    final n = chineseNumber(nYears.group(1)!);
    if (n != null && n > 0 && n <= 60) {
      // 一年宽的带子，落在 n 年前：三年前 = 2.5 年前到 3.5 年前。
      final from = _addMonths(now, -(n * 12 + 6));
      final to = _addMonths(now, -(n * 12 - 6));
      return TimeWindow(from: from, to: to, label: '$n年前');
    }
  }

  // N 个月前
  final nMonths = RegExp(r'([0-9]+|[零一两二三四五六七八九十]+)\s*个月前').firstMatch(s);
  if (nMonths != null) {
    final n = chineseNumber(nMonths.group(1)!);
    if (n != null && n > 0 && n <= 120) {
      return TimeWindow(
        from: _addMonths(now, -(n + 1)),
        to: _addMonths(now, -n + 1),
        label: '$n个月前',
      );
    }
  }

  if (RegExp(r'大前年').hasMatch(s)) {
    return _calendarYear(now.year - 3, '大前年');
  }
  if (RegExp(r'前年').hasMatch(s)) return _calendarYear(now.year - 2, '前年');
  if (RegExp(r'去年|上年|上一年').hasMatch(s)) {
    return _calendarYear(now.year - 1, '去年');
  }
  if (RegExp(r'今年|这一年').hasMatch(s)) {
    return TimeWindow(
      from: DateTime(now.year, 1, 1),
      to: now.add(const Duration(days: 1)),
      label: '今年',
    );
  }

  final thisMonth = RegExp(r'这个月|本月').hasMatch(s);
  if (thisMonth) {
    final from = DateTime(now.year, now.month, 1);
    final to = now.month == 12
        ? DateTime(now.year + 1, 1, 1)
        : DateTime(now.year, now.month + 1, 1);
    return TimeWindow(from: from, to: to, label: '这个月');
  }
  if (RegExp(r'上个月|上月').hasMatch(s)) {
    final from = _addMonths(DateTime(now.year, now.month, 1), -1);
    final to = DateTime(now.year, now.month, 1);
    return TimeWindow(from: from, to: to, label: '上个月');
  }

  if (RegExp(r'小时候|很久以前|很久之前|早年|从前').hasMatch(s)) {
    // 最早的记录也不会早于 App 装好那天，给一个宽到不设边界的窗口。
    return TimeWindow(
      from: DateTime(2000, 1, 1),
      to: now.subtract(const Duration(days: 365)),
      label: '很久以前',
    );
  }
  return null;
}

TimeWindow _calendarYear(int year, String label) => TimeWindow(
      from: DateTime(year, 1, 1),
      to: DateTime(year + 1, 1, 1),
      label: label,
    );

DateTime _addMonths(DateTime t, int months) {
  final total = t.year * 12 + (t.month - 1) + months;
  final y = total ~/ 12;
  final m = total % 12 + 1;
  final day = t.day;
  final lastDay = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, day > lastDay ? lastDay : day, t.hour, t.minute);
}

/// 问句里不该拿去检索的部分。
const List<String> _stopPhrases = <String>[
  '你还记得', '记不记得', '还记得', '记得', '吗', '呢', '吧', '呀', '啊',
  '那时候', '那会儿', '当时', '那次', '那个', '那件', '我们', '咱们',
  '你还', '你说', '我说', '然后', '后来',
];

/// 一句话 → 能拿去检索的词（最多 [max] 个，长了没意义）。
///
/// 「你还记得吗？三年前我们去的那家面馆」→ `['三年前去', '面馆']` 这种。
/// 中文没有空格，所以按标点和虚词切段，再丢掉太短的段。
List<String> contentWords(String text, {int max = 3}) {
  var s = text.trim();
  if (s.isEmpty) return const <String>[];
  // 时间词本身不进检索（它已经变成窗口了）
  s = s.replaceAll(RegExp(r'([0-9]+|[零一两二三四五六七八九十]+)\s*年前?'), ' ');
  s = s.replaceAll(RegExp(r'(20\d{2})\s*年?'), ' ');
  for (final String p in _stopPhrases) {
    s = s.replaceAll(p, ' ');
  }
  s = s.replaceAll(RegExp('[的了吗呢吧呀啊哦嗯，。！？、,.!?;；:：\\-—…（）()「」“”"\'"]'), ' ');
  final out = <String>[];
  for (final String raw in s.split(RegExp(r'\s+'))) {
    final String w = _trimLeading(raw.trim());
    if (w.length < 2) continue;
    if (_stopPhrases.contains(w)) continue;
    if (!out.contains(w)) out.add(w);
    if (out.length >= max) break;
  }
  return out;
}

/// 摘掉句首的指示词和量词：「那家面馆」→「面馆」。
///
/// 不摘的话检索词会带上「那家」，而库里存的是「面馆」，FTS 一个都命不中。
String _trimLeading(String w) {
  var t = w;
  for (final String p in _leadWords) {
    if (t.startsWith(p) && t.length > p.length + 1) {
      t = t.substring(p.length);
      break;
    }
  }
  while (t.length > 2 && _measureWords.contains(t.substring(0, 1))) {
    t = t.substring(1);
  }
  return t;
}

const List<String> _leadWords = <String>['那些', '这些', '那一', '这一', '那', '这', '某'];
const List<String> _measureWords = <String>['家', '件', '次', '个', '条', '张', '本', '只', '位', '场', '回', '段', '碗', '杯'];
