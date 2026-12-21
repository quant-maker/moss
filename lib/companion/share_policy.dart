// 「他今天该说什么」——不是频率问题，是配比问题。
//
// 主人 12-11 的原话：「现在老发新闻，虽然有点人气但是时间长了像个播报员」。
// 病根在机制：抓的是华尔街见闻 / HN / V2EX，三十分钟一批；判断开口的条件是
// 「收件箱里有没分享过的」，这个条件几乎永远成立，于是每次想说话都被拉去
// 念一条。去重只有 URL 级，同一件事换个链接就又是"新料"。
//
// 这里全是纯函数，方便测，也方便把规矩讲成人话：
// - 人不会一天往同一个窗口塞三条链接（[linkBudgetLeft]）；
// - 夜里不报新闻，只说自己（[linkAllowedAt]）；
// - 同一条新闻一周只提一次，换个链接也算同一条（[topicShingles] / [sameTopic]）；
// - 连着两条带链接的话他都没接，就冷却两天（[shareCoolingDown]）；
// - 有更私人的料时，先说自己的事（[pickSpeakKind]）。
library;

/// 这一轮该从哪一类料里挑。
enum SpeakKind {
  /// 他自己那一阵在琢磨的事、常去的地方、手上的活。
  selfLife,

  /// 和他有关的事：他最近说过的话、记忆里的旧事、答应过的事。
  aboutHim,

  /// 外面的世界：刚读到的一条。
  link,

  /// 没有料，就是想开口：一句感想、一个疑问、突然想到他。
  justTalk,
}

/// 去掉标点后，中文取双字组、英文取词，得到一条标题的"话题指纹"。
///
/// 不引分词库：中文双字组已经足够把「某公司 Q3 财报超预期」和
/// 「某公司 Q3 财报不及预期」认成同一件事。
Set<String> topicShingles(String title) {
  final buffer = StringBuffer();
  for (final rune in title.toLowerCase().runes) {
    final ch = String.fromCharCode(rune);
    final isWord = RegExp(r'[a-z0-9]').hasMatch(ch);
    final isCjk = rune >= 0x4E00 && rune <= 0x9FFF;
    if (isWord || isCjk) {
      buffer.write(ch);
    } else {
      buffer.write(' ');
    }
  }
  final out = <String>{};
  for (final token
      in buffer.toString().split(RegExp(r'\s+')).where((t) => t.isNotEmpty)) {
    final hasCjk = token.runes.any((r) => r >= 0x4E00 && r <= 0x9FFF);
    if (hasCjk) {
      final chars = token.runes.map(String.fromCharCode).toList();
      if (chars.length == 1) {
        out.add(token);
      } else {
        for (var i = 0; i + 1 < chars.length; i++) {
          out.add('${chars[i]}${chars[i + 1]}');
        }
      }
    } else if (token.length >= 3) {
      out.add(token);
    }
  }
  return out;
}

/// 两条标题的重合度：交集 / 较小那一边的大小。
///
/// 用较小的一边做分母，短标题才不会被长标题稀释掉。
double topicOverlap(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final small = a.length <= b.length ? a : b;
  final big = identical(small, a) ? b : a;
  final hit = small.where(big.contains).length;
  return hit / small.length;
}

/// 存进心跳状态的一句话指纹（排序后拼起来，可比、可存）。
String topicSignature(String title) {
  final list = topicShingles(title).toList()..sort();
  return list.join('|');
}

/// 这个指纹和 [title] 说的是不是同一件事。
bool sameTopic(String signature, String title) {
  final stored = signature.split('|').where((s) => s.isNotEmpty).toSet();
  return topicOverlap(stored, topicShingles(title)) >= 0.5;
}

/// 这条料跟他最近说的话对不对得上（说的是不是同一件事）。
bool onTopic(String title, String talk, {double threshold = 0.2}) {
  final String t = talk.trim();
  if (t.isEmpty) return false;
  return topicOverlap(topicShingles(title), topicShingles(t)) >= threshold;
}

/// 一周之内说过的话题里，有没有一条和它撞了。
bool alreadyTold(List<String> signatures, String title) =>
    signatures.any((sig) => sameTopic(sig, title));

/// 今天还能不能再发一条带链接的。
///
/// 不是"频率配额"，是性格：他不会一天给你发三条链接。
bool linkBudgetLeft(int linksToday, {int cap = 1}) => linksToday < cap;

/// 夜间不报新闻（22:00–09:00）：那会儿只说他自己的事。
bool linkAllowedAt(DateTime now) => now.hour >= 9 && now.hour < 22;

/// 连着两条链接他都没接，就先别发链接了。
bool shareCoolingDown({
  required int ignoredStreak,
  required DateTime? coolUntil,
  required DateTime now,
}) {
  if (ignoredStreak >= 2) return true;
  if (coolUntil == null) return false;
  return now.isBefore(coolUntil);
}

/// 上一条带链接的话还悬着，而且已经悬了三个小时——那就当没被接。
///
/// 不能刚发出去就算"没人接"，人可能正在忙；三个小时还没影，就差不多了。
bool shareIgnored({
  required bool awaiting,
  required DateTime? lastShareAt,
  required DateTime now,
  Duration grace = const Duration(hours: 3),
  Duration window = const Duration(hours: 12),
}) {
  if (!awaiting || lastShareAt == null) return false;
  final Duration gap = now.difference(lastShareAt);
  // 过了半天还没接，就当这件事翻篇了——不能因为一条悬着的链接把链接永久锁死。
  return gap >= grace && gap < window;
}

/// 这条料值不值得带链接说出来。
///
/// 对得上他正在聊的事 → 值得；对不上，那只有真的安静了很久（他自己
/// 一个人在屋里待着，翻到什么想给人看）才偶发放一条。
bool linkWorthSaying({
  required bool onTopic,
  required bool topicFresh,
  required bool budgetOk,
  required Duration quietFor,
  Duration longQuiet = const Duration(hours: 3),
}) {
  if (!budgetOk || !topicFresh) return false;
  return onTopic || quietFor >= longQuiet;
}

/// 这一轮从哪类料里挑。
///
/// 私人那一侧永远排在前面：有自己的事、有和他有关的旧事，就先说这些；
/// 外面的事排在最后，而且预算用完就直接不出现。
SpeakKind pickSpeakKind({
  required int spokenToday,
  required bool hasSelfLife,
  required bool hasAboutHim,
  required bool linkAvailable,
}) {
  final pool = <SpeakKind>[
    if (hasSelfLife) SpeakKind.selfLife,
    if (hasAboutHim) SpeakKind.aboutHim,
    if (linkAvailable) SpeakKind.link,
  ];
  if (pool.isEmpty) return SpeakKind.justTalk;
  return pool[spokenToday.abs() % pool.length];
}

/// 把 [SpeakKind] 讲成一句给他的指令；[SpeakKind.justTalk] 给空串。
String speakKindDirection(SpeakKind kind) {
  switch (kind) {
    case SpeakKind.selfLife:
      return '这一轮可以从真实摄取的标题、工具及技能记录里挑一点。'
          '不要编造身体作息，也不要把摄取标题说成已经读完正文。';
    case SpeakKind.aboutHim:
      return '这一轮说他那边的事——他最近提过的、你后来想到的角度，'
          '或者记忆里那件旧事。不是复述他的话，是你自己的想法。';
    case SpeakKind.link:
      return '这一轮可以说一条你刚读到的东西，只说它让你想到什么；'
          '念标题、念导语就成播报了。';
    case SpeakKind.justTalk:
      return '';
  }
}
