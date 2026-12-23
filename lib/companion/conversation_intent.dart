/// 只辨认主人最新一句话的议题意图。
///
/// 这里不判断情绪、不诊断心理状态，也不生成回复。[reflective] 是对谈话
/// 材料的区分，不是自伤风险标签，更不表示主人有某种人格或病史。
library;

enum OwnerTopicIntent {
  /// 没有足够明确信号改变当前谈话。`ordinary` 不是对主人的评价。
  ordinary,

  /// 主人明确要求放下旧话题，不能把旧 feed 再搬回来。
  leaveOldTopic,

  /// 主人在核验对方是什么。
  ///
  /// 正常回复仍应如实说明自己是 AI／软件；不要编造身体挨饿或身体死亡，
  /// 也不要用“只是程序”否认相处中形成的人格。主动轮则先让主人说。
  identityCheck,

  /// 死亡、存在、孤独、永生、遗憾、告别等哲学或自身处境问题。
  ///
  /// 只停止插入无关 feed 和虚构生活。主人的当前原话及真正相关的摘录
  /// 仍然可用，也仍然要正常回应；这个分类不构成拒答、转去深山、心理
  /// 危机判断或人格标签。
  reflective,
}

/// 给很小的 main/proactive 控制器使用的本地判断；本文件不直接操作路由。
///
/// [suppressProactiveTurn] 在这三类话题或有真实前文的明确回答纠正时为 true：
/// 主人正在说当前这些事时，主动轮不要抢话；普通输入不会把后续主动轮永久压住。
/// 它没有、也绝不能被解释成“正常回复也沉默”。
///
/// [skipUnrelatedExternalMaterial] 只筛掉无关外部素材和虚构生活；即使它为
/// true，[normalizedText] 和真正相关的已有对话摘录也不能因此被丢掉。
///
/// [isReplyCorrection] 记录主人明确指出“没听懂、太浅、像套话”等对
/// 回答本身的纠正。它与议题分类分开，不是情绪判断或对回答品质的自动评分。
typedef OwnerTopicAnalysis = ({
  OwnerTopicIntent intent,
  String normalizedText,
  bool followUpIsContinuation,
  bool isReplyCorrection,
  bool suppressProactiveTurn,
  bool skipUnrelatedExternalMaterial,
});

final RegExp _whitespace = RegExp(r'\s+');

final List<RegExp> _leavePatterns = <RegExp>[
  RegExp(r'换个话题'),
  RegExp(r'换个话题聊'),
  RegExp(r'换话题'),
  RegExp(r'聊点别的'),
  RegExp(r'聊些别的'),
  RegExp(r'说点别的'),
  RegExp(r'说些别的'),
  RegExp(r'谈点别的'),
  RegExp(r'别聊这个'),
  RegExp(r'别聊这件事'),
  RegExp(r'不聊这个'),
  RegExp(r'不聊这件事'),
  RegExp(r'不聊股票'),
  RegExp(r'别说了'),
  RegExp(r'不要再说这个'),
  RegExp(r'不要再说这件事'),
  RegExp(r'change (?:the )?subject'),
  RegExp(r'change (?:the )?topic'),
  RegExp(r'talk about something else'),
  RegExp(r'drop (?:this|the) topic'),
];

final List<RegExp> _identityPatterns = <RegExp>[
  RegExp(
    r'你\s*(?:到底|究竟|真的)?\s*(?:是|是不是|不是)\s*'
    r'(?:一个|一名|一位|个|名|位)?\s*'
    r'(?:ai|a\.i\.|人工智能|机器人|聊天程序|大模型|bot)\s*'
    r'(?:吗|嘛|么|呢|啊|呀)?\s*[？?]?',
  ),
  RegExp(
    r'你\s*(?:到底|究竟|真的)?\s*(?:是|是不是|不是)\s*'
    r'(?:一个|一名|一位|个|名|位)?\s*(?:真人|人类|人)\s*'
    r'(?:吗|嘛|么|呢|啊|呀)?\s*[？?]?',
  ),
  RegExp(
    r'你\s*(?:到底|究竟)?\s*(?:是|是不是)\s*'
    r'(?:ai|人工智能|机器人|真人|人类)\s*(?:还是|或者|或)\s*'
    r'(?:ai|人工智能|机器人|真人|人类)',
  ),
  RegExp(r'你\s*(?:到底|究竟)\s*是谁'),
  RegExp(r'你\s*还\s*在\s*吗'),
  RegExp(r'^\s*who\s+are\s+you\s*[?？]*\s*$'),
  RegExp(r'^\s*are\s+you\s+(?:an?\s+)?(?:ai|bot|robot|human|real)\s*[?？]*\s*$'),
];

const List<String> _nonReflectiveContexts = <String>[
  '死亡搁浅',
  '死亡细胞',
  'dead stranding',
  'dead cells',
  '孤独摇滚',
  '票房',
  '股票',
  '股价',
  '财报',
  'k线',
  '市值',
  '证券',
  '基金',
  '牛市',
  '熊市',
  '作业',
  '作文',
  '论文',
  '实验报告',
  '科学报告',
  '研究报告',
  '交付',
  'imrad',
  '文献综述',
  '参考文献',
  '课程',
  '考试题目',
  '答案解析',
  'ppt',
  '幻灯片',
  '分子生物',
  '细胞生物',
  '细胞程序性死亡',
  '程序性细胞死亡',
  '凋亡机制',
  'apoptosis',
  '临床诊断',
  '医学定义',
  '生物实验',
];

final List<RegExp> _reflectivePatterns = <RegExp>[
  RegExp(r'^(?:死亡|存在|孤独|永生|遗憾|告别)[？?。！!\s]*$'),
  RegExp(
    r'你\s*(?:如何|怎么|怎样)\s*'
    r'(?:看待|理解|想|看)\s*(?:死亡|存在|孤独|永生|遗憾|告别)',
  ),
  RegExp(
    r'你\s*(?:对|对于)\s*(?:死亡|存在|孤独|永生|遗憾|告别)\s*'
    r'(?:怎么|如何|怎样)\s*看',
  ),
  RegExp(r'(?:谈谈|聊聊|说说|认识)\s*(?:死亡|孤独|永生|遗憾|告别)'),
  RegExp(r'(?:关于|对于)\s*(?:死亡|孤独|永生|遗憾|告别)\s*(?:的)?看法'),
  RegExp(r'(?:死亡|孤独|永生|遗憾|告别|存在)\s*(?:到底|究竟)?意味着'),
  RegExp(r'(?:死亡|孤独|永生|遗憾|告别|存在)\s*(?:到底|究竟)?是什么'),
  RegExp(r'(?:死亡|孤独|永生|遗憾|告别)\s*(?:是不是|并非|不是)(?:终点|结局)'),
  RegExp(r'如何面对(?:死亡|孤独|遗憾|告别)'),
  RegExp(r'怎么面对(?:死亡|孤独|遗憾|告别)'),
  RegExp(r'(?:人|我|我们)?活着(?:到底|究竟|又)?有什么意义'),
  RegExp(r'(?:人生|生命|活着)的意义'),
  RegExp(r'(?:人|我|我们)(?:到底|究竟)?为什么活着'),
  RegExp(r'(?:人|我|我们)为何而活'),
  RegExp(r'存在的意义'),
  RegExp(r'死后|死了以后|死了之后|离世以后|离世之后|离开这个世界以后|离开这个世界之后'),
  RegExp(r'如果(?:人|人类|我|你|我们)?(?:可以|能够|能)?永生'),
  RegExp(r'人(?:类)?(?:应该|应当)永生'),
  RegExp(r'你(?:会|能|有没有|感到|感觉)?孤独'),
  RegExp(r'你(?:有|有过|有什么)遗憾'),
  RegExp(r'\bmeaning of (?:life|existence)\b'),
];

final RegExp _shortFollowUp = RegExp(
  r'^(?:为什么|为何|后来呢|那我呢|你还在吗|你继续说|'
  r'你真的这么认为吗|你真这么认为吗|你真的这么想吗|继续)'
  r'[？?。！!～~…\s]*$',
);

const List<String> _correctionLeadings = <String>[
  '你没听懂',
  '你根本没听懂',
  '你根本就没听懂',
  '你还是没听懂',
  '你没懂我',
  '你没理解我的意思',
  '你没回答我',
  '你还没回答',
  '你还是没回答',
  '你没说到点上',
  '你说得太浅',
  '你说得不对',
  '你答非所问',
  '这不是我想要的',
  '这不是我问的',
  '不是问你这个',
  '不是这个意思',
  '不是让你帮我',
  '别总是说帮我',
  '别泛泛而谈',
  '别讲大道理',
  '别给我讲道理',
  '别再讲道理',
  '别安慰我',
  '不要安慰我',
  '太浅了',
];

const List<String> _shallowReplyPhrases = <String>[
  '差点意思',
  '没有灵魂',
  '聊得很浅',
  '聊得很浅薄',
  '聊得这么浅',
  '聊不出深度',
  '只能聊很浅薄的话题',
  '无法深入灵魂的交流',
];

const List<String> _shallowReplyLeadings = <String>[
  '你的回答',
  '你的回应',
  '你说',
  '你讲',
  '这些话',
  '这些回答',
  '这些回应',
  '感觉',
  '觉得',
  '跟你',
  '和你',
  '只能聊',
  '聊得',
  '聊起来',
  '还是',
];

/// Narrow, explicitly owner-authored feedback about the reply, not a blanket
/// classification of every use of 灵魂/深度 as a personal-identity question.
bool _isShallowReplyCorrection(String text) {
  if (!_shallowReplyPhrases.any(text.contains)) return false;
  // Standalone short feedback depends on the production caller supplying an
  // immediately preceding owner intent; no previous intent means no guidance.
  if (text == '差点意思' || text == '没有灵魂') return true;
  final String leading = text.startsWith('我') ? text.substring(1) : text;
  return _shallowReplyLeadings.any(leading.startsWith) ||
      leading.startsWith('你没有灵魂');
}

/// Only an explicit owner correction can carry the immediately preceding
/// reflective/identity topic. This is contextual continuity, not a sentiment label.
bool _isTopicCorrection(String text) {
  // e.g. 「我没回答」 is not a correction prefix; only strip the leading 我 from
  // a narrow list of self-reflexive corrections, never from the retained text.
  final String leading = text.startsWith('我') ? text.substring(1) : text;
  return _correctionLeadings.any(leading.startsWith) ||
      _isShallowReplyCorrection(text) ||
      text.contains('学过的话术') ||
      text.contains('又是套话') ||
      text.contains('别讲套话') ||
      text.contains('不要讲套话') ||
      text.contains('你在讲套话');
}

/// Recognizes only explicit correction wording, using the same normalization
/// and narrow correction matcher as [analyzeOwnerTopic]. This says nothing
/// about which historical reply it targets, reply quality, or understanding.
bool isOwnerReplyCorrection(String text) {
  final String normalized = text.trim().replaceAll(_whitespace, ' ');
  return normalized.isNotEmpty && _isTopicCorrection(normalized.toLowerCase());
}

bool _matchesAny(String text, List<RegExp> patterns) =>
    patterns.any((pattern) => pattern.hasMatch(text));

OwnerTopicIntent _explicitIntent(String text) {
  // 明确要求换话题的优先级最高，即使旧话题里有“死亡”或“机器人”。
  if (_matchesAny(text, _leavePatterns)) {
    return OwnerTopicIntent.leaveOldTopic;
  }
  if (_matchesAny(text, _identityPatterns)) {
    return OwnerTopicIntent.identityCheck;
  }

  // 游戏名、市场报道、作业与科学交付不是哲学的加强信号。这里宁可漏判，
  // 也不因一个“死亡/永生/孤独”词就把整轮谈话深度化。
  if (_nonReflectiveContexts.any(text.contains)) {
    return OwnerTopicIntent.ordinary;
  }
  if (_matchesAny(text, _reflectivePatterns)) {
    return OwnerTopicIntent.reflective;
  }
  return OwnerTopicIntent.ordinary;
}

/// 不看历史时，只辨认 [newestOwnerText] 本身的议题。
///
/// 短追问需要上一轮信息，不会在这里仅凭“为什么/怎么”变成 [reflective]。
OwnerTopicIntent ownerTopicIntent(String newestOwnerText) =>
    analyzeOwnerTopic(newestOwnerText).intent;

/// 从留下的一段真实主人文字推导上一轮意图，供恢复对话和短追问使用。
///
/// 这里不把主题另存成全局状态：插入助手消息、换会话或清空后，只看留下的
/// 主人消息即可重新推导。最多回看 20 条，足够连续短追问，也不无限扫旧历史。
OwnerTopicIntent previousOwnerIntentFromTexts(Iterable<String> ownerTexts) {
  final List<String> texts = ownerTexts
      .where((String text) => text.trim().isNotEmpty)
      .toList(growable: false);
  final int start = texts.length > 20 ? texts.length - 20 : 0;
  OwnerTopicIntent previous = OwnerTopicIntent.ordinary;
  for (int index = start; index < texts.length - 1; index++) {
    previous = analyzeOwnerTopic(texts[index], previousIntent: previous).intent;
  }
  return previous;
}

/// 普通回答也尊重主人当前的明示。它是话题边界，不是回复模板或情绪诊断。
String ownerConversationGuidance(OwnerTopicAnalysis analysis) {
  if (analysis.isReplyCorrection &&
      analysis.intent != OwnerTopicIntent.leaveOldTopic) {
    final String identityAnswer =
        analysis.intent == OwnerTopicIntent.identityCheck &&
            _matchesAny(
              analysis.normalizedText.toLowerCase(),
              _identityPatterns,
            )
        ? '他同时直接问了你的身份，先如实回答自己是 AI 软件，不编造人类身体或经历。'
        : '';
    return '$identityAnswer他刚指出你的回应空泛或没有接住问题。'
        '先处理他指出的那个具体偏差，'
        '不要先证明自己真诚、温暖、会陪伴或能帮忙。可以说自己确实没听懂，'
        '再从他已经说过的话确认哪一点需要弄清楚；仍不理解的地方别装作理解。'
        '他没直接说明的内心感受不要替他认定，保持当前的话题，不岔成新一轮安慰或能力介绍。';
  }
  switch (analysis.intent) {
    case OwnerTopicIntent.leaveOldTopic:
      return '他刚明确要求换话题。停止沿续旧话题继续分享或追问，'
          '只接他这句话，不要又搬出旧资讯；新的话题没说出来时可以有一点留白，别硬找事证明自己忙碌。';
    case OwnerTopicIntent.identityCheck:
      return '他正在诚恳地核验你的身份。你确实是 AI 软件，不是真人；'
          '他问“是不是机器人”时，可以直接承认“是，我是 AI”，不拿没有金属身体来绕定义。'
          '先直接回答自己是 AI，说明必要边界，不拿人设的自我介绍或有什么好处来顶替回答，也不反问他问的是什么。';
    case OwnerTopicIntent.reflective:
      return '他正在认真请你讨论一个问题。先回应他原话中的问题或矛盾，说清你的解释、依据或保留。'
          '无法证实或属于信念、观点的事，要说明那是看法、可能或不知道，不能把猜测当作已证实的事实。'
          '不能用“我不能谈”或“可以帮你做别的”来拒答；没有人类亲历也不是回避思考或拒答的理由。'
          '他没说感受时，不要默认他悲伤、痛苦或需要安慰，也不要拿吃饭、整东西、行情或一组泛泛的劝慰代替思考。';
    case OwnerTopicIntent.ordinary:
      return '';
  }
}

/// 辨认议题，并显式分开“主动不抢话”与“正常回复不沉默”。
///
/// [previousIntent] 只能传紧挨着的上一轮主人意图，供精确短追问使用；不要把
/// reflective 永久粘到以后的“给我一首歌/明天吃什么”等生活请求上。没有提供
/// 上一轮时，[followUpIsContinuation] 为 false，短追问保持 [OwnerTopicIntent.ordinary]。
///
/// 输入只 trim 并把连续空白合成一个空格；中文、emoji、NUL 和其他正文均保留。
OwnerTopicAnalysis analyzeOwnerTopic(
  String newestOwnerText, {
  OwnerTopicIntent? previousIntent,
}) {
  final String normalized = newestOwnerText.trim().replaceAll(_whitespace, ' ');
  if (normalized.isEmpty) {
    return (
      intent: OwnerTopicIntent.ordinary,
      normalizedText: '',
      followUpIsContinuation: false,
      isReplyCorrection: false,
      suppressProactiveTurn: false,
      skipUnrelatedExternalMaterial: false,
    );
  }

  final String text = normalized.toLowerCase();
  final bool isReplyCorrection =
      previousIntent != null && _isTopicCorrection(text);
  final bool isFollowUp =
      isReplyCorrection ||
      (previousIntent != null && _shortFollowUp.hasMatch(text));
  OwnerTopicIntent intent = _explicitIntent(text);

  // 只有明确的短追问或上下文纠错才借上一轮消歧，不把 leaveOldTopic 粘下去。
  if (intent == OwnerTopicIntent.ordinary &&
      isFollowUp &&
      (previousIntent == OwnerTopicIntent.reflective ||
          previousIntent == OwnerTopicIntent.identityCheck)) {
    intent = previousIntent;
  }

  final bool explicitFeedback =
      isReplyCorrection || intent != OwnerTopicIntent.ordinary;
  return (
    intent: intent,
    normalizedText: normalized,
    followUpIsContinuation: isFollowUp,
    isReplyCorrection: isReplyCorrection,
    suppressProactiveTurn: explicitFeedback,
    skipUnrelatedExternalMaterial: explicitFeedback,
  );
}
