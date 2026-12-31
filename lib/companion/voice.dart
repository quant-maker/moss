/// 他为什么听起来像机器人：这不是玄学，有几样东西是可以数出来的。
///
/// 主人的原话：「聊天不是有来有回的，还是我问你答的模式，只是多了一个偶尔
/// 主动播报一下新闻」。翻他的回复，坏习惯很固定：
///   · 连着几轮都以问句收尾（像面试，像客服回访）
///   · 一开口就分析自己「我猜是这样」「那我调整」
///   · 爱把话拆成一二三点
/// 这个文件只负责把这些数出来，然后给一句当场要改的话。
library;

/// 以问号结尾（忽略结尾的引号、括号、空白）。
bool endsWithQuestion(String text) {
  final String t = text.trimRight();
  if (t.isEmpty) return false;
  String s = t;
  while (s.isNotEmpty && '」”"）)】…~～'.contains(s[s.length - 1])) {
    s = s.substring(0, s.length - 1).trimRight();
  }
  return s.endsWith('？') || s.endsWith('?');
}

/// 从最新的一条往回数，连续多少轮是他以问句收尾。
int questionStreak(List<String> assistantTurns) {
  int n = 0;
  for (int i = assistantTurns.length - 1; i >= 0; i--) {
    if (!endsWithQuestion(assistantTurns[i])) break;
    n++;
  }
  return n;
}

/// 自我诊断式的开场：真人很少这么讲话，这是客服/助手的口吻。
bool selfDiagnosis(String text) {
  const List<String> patterns = <String>[
    '我猜是这样',
    '那我猜',
    '我来调整',
    '我会调整',
    '我接受',
    '说实话我',
    '我们这样约定',
    '你直接告诉我',
    '你的意思是不是',
    '我理解你的意思',
    '我说的是',
    '我这边理解',
  ];
  if (patterns.any(text.contains)) return true;
  // 「我可能会调整一下」「我得改」这类也是自我检讨的腔调。
  return RegExp(r'(我|我们)[^。！？]{0,8}(调整|改一改|改正|改进)').hasMatch(text);
}

/// 说话分条：一、二、三 / 1. 2. 3. / ①②③。
bool numberedStructure(String text) {
  if (RegExp(r'^\s*\d[\.、]', multiLine: true).hasMatch(text)) return true;
  if (RegExp(r'^\s*[一二三四五]，', multiLine: true).hasMatch(text)) return true;
  if (RegExp(r'[①②③④⑤]').hasMatch(text)) return true;
  return false;
}

/// 这一轮当场要改的地方。空字符串表示不用改。
///
/// [assistantTurns] 是他最近说过的话（旧→新）。
String voiceNudge(List<String> assistantTurns, {bool allowStructure = false}) {
  if (assistantTurns.isEmpty) return '';
  final List<String> out = <String>[];

  final int streak = questionStreak(assistantTurns);
  if (streak >= 2) {
    out.add('你连着 $streak 轮都在问他。这一轮先说对眼前这件事的具体判断，'
        '不要为了延续聊天再反问。只有缺少完成当前请求必需的信息时才问一句。');
  }

  final String last = assistantTurns.last;
  if (selfDiagnosis(last)) {
    out.add('上一轮你在分析自己怎么说话（真人不会这么干）。'
        '这一轮别再解释你自己、别再提「调整」「接受」，直接说具体的事。');
  }
  if (!allowStructure && numberedStructure(last)) {
    out.add('上一轮你在分条列点。这一轮就用平常说话的口吻，一句接一句，不要点号。');
  }
  return out.join('');
}
