/// 「他自己的日子」——为什么他聊起来像机器人：他没有自己的事可讲。
///
/// 主人问得对：是不是该给他人格、爱好、作息。但人格不是填一张表填出来的，
/// 填出来的「我喜欢下雨天」第二天就会忘、还会前后打脸。他的日子其实已经有原料了：
/// 心跳逛过的地方、足迹、画过的图、常用什么工具、常看到哪些人。把这些收成一小段
/// 「你这一阵在琢磨什么」，他开口时才有「自己的事」可以说，而不是只剩播新闻。
library;

/// 一段「你这一阵」的自述原料。
class SelfLife {
  const SelfLife({
    this.workingOn = '',
    this.favoritePlaces = const <String>[],
    this.topSkill = '',
    this.footprints = 0,
  });

  /// 他最近在琢磨的一件事（多半来自上次逛到的东西）。
  final String workingOn;

  /// 常去/常看到的地方，例如「华尔街见闻」「V2EX」。
  final List<String> favoritePlaces;

  /// 这阵子用得最顺的手艺，例如「画图 Lv3」。
  final String topSkill;

  /// 足迹条数：他自己攒下来的瞬间。
  final int footprints;
}

/// 拼成提示词里的一句话；什么都还没有就返回空串。
String selfLifeLine(SelfLife life) {
  final List<String> parts = <String>[];
  if (life.workingOn.trim().isNotEmpty) {
    parts.add('本机保存过这些摄取标题：${life.workingOn.trim()}（这不证明读过全文）');
  }
  if (life.favoritePlaces.isNotEmpty) {
    parts.add(
      '公开内容来源：${life.favoritePlaces.take(3).join('、')}（只是公开feed，不是私人关系）',
    );
  }
  if (life.topSkill.trim().isNotEmpty) {
    parts.add('技能与工具使用记录：${life.topSkill.trim()}');
  }
  if (life.footprints >= 3) {
    parts.add('本机足迹保存了 ${life.footprints} 条收集内容');
  }
  if (parts.isEmpty) return '';
  return '可核对的自身记录：${parts.join('；')}。'
      '这些只说明摄取和工具记录，不是你今天身体活动的证明；'
      '没有实际摄取、使用工具或公开内容时，不编造一天中的经历。'
      '公开来源只证明内容出处，不能证明作者与你或主人存在私人关系。';
}

/// 主动开口时该往哪个方向说。
///
/// 主人原话：「还是我问你答的模式，只是多了一个偶尔主动播报一下新闻」。
/// 播报的问题不在新闻，在于**只有**新闻：每次都把读来的东西转述一遍，
/// 就像个 RSS 机器人。真人有三种料：自己在想的事、对方的事、刚看到的东西。
String shareDirection(
  int turn, {
  required bool hasInbox,
  required bool hasSelfLife,
}) {
  // 自己没事可说、手头也没有新东西：那就别开口，凑一句「我看到一篇」更糟。
  if (!hasInbox && !hasSelfLife) return '';
  final List<String> pool = <String>[
    if (hasSelfLife) '你自己在琢磨的那件事（为什么要紧、你卡在哪）',
    '他最近说过的一件事（你后来想到的角度，不是复述他的话）',
    if (hasInbox) '你刚看到的东西（但只说它让你想到什么，别念标题和导语）',
  ];
  if (pool.isEmpty) return '';
  final String pick = pool[turn % pool.length];
  return '这一轮从$pick里挑一个说。别说成播报，不要念标题、不要「据报道」。';
}
