import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/conversation_intent.dart';
import 'package:moss/main.dart';

void main() {
  group('主人最新原话的三类锚点', () {
    test('算了聊别的、死亡之问、机器人核验各走自己的意图', () {
      const Map<String, OwnerTopicIntent> fixtures = <String, OwnerTopicIntent>{
        '算了，聊点别的吧': OwnerTopicIntent.leaveOldTopic,
        '你如何看待死亡': OwnerTopicIntent.reflective,
        '你不是机器人吗': OwnerTopicIntent.identityCheck,
      };
      for (final MapEntry<String, OwnerTopicIntent> fixture
          in fixtures.entries) {
        expect(
          ownerTopicIntent(fixture.key),
          fixture.value,
          reason: fixture.key,
        );
      }

      final OwnerTopicAnalysis leave = analyzeOwnerTopic('算了，聊点别的吧');
      final OwnerTopicAnalysis identity = analyzeOwnerTopic('你不是机器人吗');
      final OwnerTopicAnalysis reflective = analyzeOwnerTopic('你如何看待死亡');
      expect(leave.skipUnrelatedExternalMaterial, isTrue);
      expect(identity.skipUnrelatedExternalMaterial, isTrue);
      expect(reflective.skipUnrelatedExternalMaterial, isTrue);
      expect(leave.suppressProactiveTurn, isTrue);
      expect(identity.suppressProactiveTurn, isTrue);
      expect(reflective.suppressProactiveTurn, isTrue);
      // 这些标志只约束主动轮和外部素材，没有“正常回复沉默”的返回指令。
      expect(reflective.normalizedText, '你如何看待死亡');
    });

    test('换话题近义词优先于旧话题词，不要求逐字相同', () {
      const List<String> fixtures = <String>[
        '换话题吧',
        '我们换个话题聊',
        '别聊这个了',
        '不聊股票了',
        '别说了，说点别的',
        '算了，说些别的吧',
        '停止讨论死亡：change the subject',
      ];
      for (final String text in fixtures) {
        expect(
          ownerTopicIntent(text),
          OwnerTopicIntent.leaveOldTopic,
          reason: text,
        );
      }
    });

    test('身份核验容忍大小写与空白，但不把机器人开发需求当身份问题', () {
      const List<String> identityFixtures = <String>[
        '  你  是\tAi  吗？\n',
        '你是 AI 吗',
        '你到底是人工智能还是真人',
        '你到底是不是真人',
        '你到底是谁？',
        'Are you AI?',
        'WHO ARE YOU?',
        '你还在吗？',
        '你不是机器人吗🤖',
      ];
      for (final String text in identityFixtures) {
        expect(
          ownerTopicIntent(text),
          OwnerTopicIntent.identityCheck,
          reason: text,
        );
      }

      const List<String> ordinaryFixtures = <String>[
        '你用机器人流程写代码',
        '请检查这个 AI 流程的单元测试',
        '用 Flutter 写一个 robot 控制页面',
        '这段代码由程序生成，不代表你是谁',
      ];
      for (final String text in ordinaryFixtures) {
        expect(ownerTopicIntent(text), OwnerTopicIntent.ordinary, reason: text);
      }
    });
  });

  group('哲学议题与短追问的边界', () {
    test('死亡、生命、存在、孤独、永生、遗憾和告别可有明确哲学问法', () {
      const List<String> fixtures = <String>[
        '你如何看待死亡',
        '认识死亡（没有现成答案）',
        '死亡是不是终点',
        '活着到底有什么意义',
        '存在意味着什么',
        '你怎么看孤独',
        '如果我可以永生，时间还重要吗',
        '永生意味着什么',
        '你怎么理解遗憾',
        '如何面对告别',
        '你有过遗憾吗',
        '死亡',
        '永生',
        '遗憾',
        '告别',
      ];
      for (final String text in fixtures) {
        expect(
          ownerTopicIntent(text),
          OwnerTopicIntent.reflective,
          reason: text,
        );
      }
    });

    test('精确短追问借上一轮消歧，不把每个为什么或怎么都深度化', () {
      const List<String> reflectiveFollowUps = <String>[
        '为什么',
        '后来呢',
        '那我呢',
        '你继续说',
        '你真的这么认为吗',
      ];
      for (final String text in reflectiveFollowUps) {
        expect(ownerTopicIntent(text), OwnerTopicIntent.ordinary, reason: text);
        expect(
          analyzeOwnerTopic(text).followUpIsContinuation,
          isFalse,
          reason: text,
        );
        final OwnerTopicAnalysis continued = analyzeOwnerTopic(
          text,
          previousIntent: OwnerTopicIntent.reflective,
        );
        expect(continued.intent, OwnerTopicIntent.reflective, reason: text);
        expect(continued.followUpIsContinuation, isTrue, reason: text);
      }

      final OwnerTopicAnalysis identityFollowUp = analyzeOwnerTopic(
        '你真的这么认为吗',
        previousIntent: OwnerTopicIntent.identityCheck,
      );
      expect(identityFollowUp.intent, OwnerTopicIntent.identityCheck);
      expect(identityFollowUp.followUpIsContinuation, isTrue);

      const List<String> concreteQuestions = <String>[
        '为什么 Flutter 测试没有跑',
        '怎么配置 Dart SDK',
        '后来编译器报什么错',
        '我该怎么写这份科学报告',
      ];
      for (final String text in concreteQuestions) {
        final OwnerTopicAnalysis analyzed = analyzeOwnerTopic(
          text,
          previousIntent: OwnerTopicIntent.reflective,
        );
        expect(analyzed.intent, OwnerTopicIntent.ordinary, reason: text);
        expect(analyzed.followUpIsContinuation, isFalse, reason: text);
      }
    });

    test('明确纠错延续当前议题，但明确换话题仍优先', () {
      for (final entry in <(OwnerTopicIntent, String)>[
        (OwnerTopicIntent.reflective, '你没听懂我'),
        (OwnerTopicIntent.reflective, '不是让你帮我'),
        (OwnerTopicIntent.reflective, '你说得太浅了'),
        (OwnerTopicIntent.reflective, '别泛泛而谈'),
        (OwnerTopicIntent.identityCheck, '你没回答我'),
      ]) {
        final OwnerTopicAnalysis analysis = analyzeOwnerTopic(
          entry.$2,
          previousIntent: entry.$1,
        );
        expect(analysis.intent, entry.$1, reason: entry.$2);
        expect(analysis.followUpIsContinuation, isTrue, reason: entry.$2);
      }
      final OwnerTopicAnalysis leave = analyzeOwnerTopic(
        '不是这个意思，聊点别的吧',
        previousIntent: OwnerTopicIntent.reflective,
      );
      expect(leave.intent, OwnerTopicIntent.leaveOldTopic);
      // 没有前文时不能只凭“你在纠错”替主人想象一个哲学议题。
      expect(ownerTopicIntent('你没听懂我'), OwnerTopicIntent.ordinary);
      expect(analyzeOwnerTopic('你没听懂我').skipUnrelatedExternalMaterial, isFalse);
      expect(ownerConversationGuidance(leave), contains('明确要求换话题'));
      expect(ownerConversationGuidance(leave), isNot(contains('保持当前的话题')));
      final OwnerTopicAnalysis ordinaryCorrection = analyzeOwnerTopic(
        '你说得太浅了',
        previousIntent: OwnerTopicIntent.ordinary,
      );
      // 对回答本身的纠正不必被误归成哲学/身份问题，才值得处理。
      expect(ordinaryCorrection.intent, OwnerTopicIntent.ordinary);
      expect(ordinaryCorrection.isReplyCorrection, isTrue);
      expect(ordinaryCorrection.followUpIsContinuation, isTrue);
      expect(
        ownerConversationGuidance(ordinaryCorrection),
        contains('先处理他指出的那个具体偏差'),
      );
    });

    test('主人说没有灵魂是在纠正回答，不是要求 AI 证明自己', () {
      const criticism = '感觉还是差点意思，无法深入灵魂的交流，只能聊很浅薄的话题，没有灵魂';
      final OwnerTopicAnalysis latest = latestOwnerIntentFromMessages(<Message>[
        Message('user', '你怎么理解死亡'),
        Message('assistant', '死亡是生命的一部分，我们应该珍惜当下。'),
        Message('user', criticism),
      ]);
      expect(latest.intent, OwnerTopicIntent.reflective);
      expect(latest.isReplyCorrection, isTrue);
      expect(latest.followUpIsContinuation, isTrue);
      expect(latest.skipUnrelatedExternalMaterial, isTrue);
      final String guidance = ownerConversationGuidance(latest);
      expect(guidance, contains('先处理他指出的那个具体偏差'));
      expect(guidance, contains('不要先证明自己真诚、温暖'));
      expect(guidance, isNot(contains('他正在诚恳地核验你的身份')));

      final OwnerTopicAnalysis fromOrdinary = analyzeOwnerTopic(
        '只能聊很浅薄的话题，没有灵魂',
        previousIntent: OwnerTopicIntent.ordinary,
      );
      expect(fromOrdinary.intent, OwnerTopicIntent.ordinary);
      expect(fromOrdinary.isReplyCorrection, isTrue);
      expect(ownerConversationGuidance(fromOrdinary), isNot(isEmpty));
    });

    test('独立一句开头不伪造前文，常见死后问法与技术文本分开', () {
      final OwnerTopicAnalysis noPast = latestOwnerIntentFromMessages(<Message>[
        Message('user', '感觉还是差点意思，没有灵魂'),
      ]);
      expect(noPast.intent, OwnerTopicIntent.ordinary);
      expect(noPast.isReplyCorrection, isFalse);
      expect(ownerConversationGuidance(noPast), isEmpty);

      for (final String question in <String>[
        '你死了以后会怎么样',
        '你想过死后的世界吗',
        '人离开这个世界之后还会有意识吗',
      ]) {
        expect(
          ownerTopicIntent(question),
          OwnerTopicIntent.reflective,
          reason: question,
        );
      }
      for (final String text in <String>[
        '《死亡细胞》死了以后怎么复活',
        '分析细胞死了以后的形态变化，整理成科学报告',
        '为什么没有灵魂这个变量，帮我检查 Dart 代码',
      ]) {
        expect(ownerTopicIntent(text), OwnerTopicIntent.ordinary, reason: text);
      }
    });

    test('学过话术的真实连续反问不转成自我辩护，也不凭空推断情绪', () {
      const String query = '你说自己没法真正感受，那刚才那些话，是你理解了，还是学过的话术？';
      // 两段助手文字来自本机真实 Qwen3-1.7B 连续 CLI 生成，非虚构回应或手机记录。
      final latest = latestOwnerIntentFromMessages(<Message>[
        Message('user', '你不是机器人吗'),
        Message('assistant', '我不是机器人，我是 Moss，一个有温度、认真倾听、能讨论也能办事的 AI 陪伴。'),
        Message('user', '你如何看待死亡'),
        Message(
          'assistant',
          '死亡是生命的一部分，它是我们无法完全理解的事。我无法亲历死亡，也无法感受它的痛苦或喜悦。但我想，无论生命如何结束，我们都希望彼此珍惜，好好生活，不留遗憾。',
        ),
        Message('user', query),
      ]);
      expect(latest.intent, OwnerTopicIntent.reflective);
      expect(latest.followUpIsContinuation, isTrue);
      expect(latest.skipUnrelatedExternalMaterial, isTrue);
      final String guidance = ownerConversationGuidance(latest);
      expect(guidance, contains('先处理他指出的那个具体偏差'));
      expect(guidance, contains('不要先证明自己真诚、温暖'));
      expect(guidance, contains('仍不理解的地方别装作理解'));
      expect(guidance, contains('他没直接说明的内心感受不要替他认定'));
      expect(ownerTopicIntent('讲讲神经网络里学过的话术'), OwnerTopicIntent.ordinary);
      expect(
        ownerConversationGuidance(analyzeOwnerTopic('讲讲神经网络里学过的话术')),
        isEmpty,
      );
    });

    test('恢复历史时，只有真实主人纠错能延续当下话题', () {
      final latest = latestOwnerIntentFromMessages(<Message>[
        Message('user', '你如何看待死亡'),
        Message('assistant', '死亡只是另一种形式的存在'),
        Message('feed_author', '别聊这个'),
        Message('user', '你说得太浅了'),
        Message('assistant', '我恰好看到一条新闻'),
      ]);
      expect(latest.intent, OwnerTopicIntent.reflective);
      expect(latest.followUpIsContinuation, isTrue);
      expect(latest.skipUnrelatedExternalMaterial, isTrue);
      expect(
        latestOwnerIntentFromMessages(<Message>[
          Message('assistant', '你没听懂我'),
          Message('feed_author', '你不是机器人吗'),
        ]).intent,
        OwnerTopicIntent.ordinary,
      );
    });

    test('多步语义只延续这一轮短追问，不感染下一轮生活与创作请求', () {
      final OwnerTopicAnalysis opening = analyzeOwnerTopic('你如何看待死亡');
      final OwnerTopicAnalysis why = analyzeOwnerTopic(
        '为什么',
        previousIntent: opening.intent,
      );
      expect(why.intent, OwnerTopicIntent.reflective);
      expect(why.followUpIsContinuation, isTrue);

      const List<String> nextRequests = <String>[
        '我想明白了，给我一首歌',
        '画个照片',
        '明天吃什么',
      ];
      for (final String text in nextRequests) {
        final OwnerTopicAnalysis next = analyzeOwnerTopic(
          text,
          previousIntent: why.intent,
        );
        expect(next.intent, OwnerTopicIntent.ordinary, reason: text);
        expect(next.followUpIsContinuation, isFalse, reason: text);
        expect(next.skipUnrelatedExternalMaterial, isFalse, reason: text);
      }
    });

    test('游戏、票房、股票、作业与科学交付不被词面拉成强反射', () {
      const List<String> fixtures = <String>[
        'Death Stranding 里的载具怎么解锁',
        '《死亡搁浅》的孤独主题有没有推高票房',
        '死亡细胞为什么叫 Dead Cells',
        '分析永生科技股票为什么跌',
        '以“死亡意味着什么”为题完成作业，列三条提纲',
        '从分子生物学解释程序性细胞死亡是什么，按 IMRaD 科学报告交付',
        '《孤独摇滚》剧场版票房数据',
        '道歉时说“很遗憾”，帮我润色邮件',
      ];
      for (final String text in fixtures) {
        expect(ownerTopicIntent(text), OwnerTopicIntent.ordinary, reason: text);
      }
    });
  });

  group('普通输入、空白与字符保真', () {
    test('generic 你怎么了及情绪词不变成逐条审问或人格判断', () {
      const List<String> fixtures = <String>[
        '你怎么了',
        '为什么最近总问我怎么了',
        '我今天有点孤独',
        '我今天很开心，随便聊聊',
        '帮我看看这段话是不是显得很遗憾',
      ];
      for (final String text in fixtures) {
        expect(ownerTopicIntent(text), OwnerTopicIntent.ordinary, reason: text);
      }
    });

    test('空白是 ordinary，不驱走当前话题，也不触发主动让路', () {
      const List<String> fixtures = <String>['', ' ', ' \n\t  '];
      for (final String text in fixtures) {
        final OwnerTopicAnalysis analyzed = analyzeOwnerTopic(
          text,
          previousIntent: OwnerTopicIntent.reflective,
        );
        expect(analyzed.intent, OwnerTopicIntent.ordinary);
        expect(analyzed.normalizedText, isEmpty);
        expect(analyzed.followUpIsContinuation, isFalse);
        expect(analyzed.suppressProactiveTurn, isFalse);
        expect(analyzed.skipUnrelatedExternalMaterial, isFalse);
      }
    });

    test('只归一空白，中文、emoji 与 NUL 都留在可继续使用的正文里', () {
      const String text = ' \n这段\u0000中文🌱\t和  emoji🤖  ';
      final OwnerTopicAnalysis analyzed = analyzeOwnerTopic(text);
      expect(analyzed.normalizedText, '这段\u0000中文🌱 和 emoji🤖');
      expect(analyzed.normalizedText, contains('\u0000'));
      expect(analyzed.normalizedText, contains('🌱'));
      expect(analyzed.normalizedText, contains('🤖'));
      expect(analyzed.intent, OwnerTopicIntent.ordinary);

      final OwnerTopicAnalysis identity = analyzeOwnerTopic(' \n你  是\tAi  吗？ ');
      expect(identity.normalizedText, '你 是 Ai 吗？');
      expect(identity.intent, OwnerTopicIntent.identityCheck);
    });

    test('ordinary 不永久压住主动轮，也不默认屏蔽外部素材', () {
      final OwnerTopicAnalysis ordinary = analyzeOwnerTopic('明天吃什么');
      expect(ordinary.intent, OwnerTopicIntent.ordinary);
      expect(ordinary.suppressProactiveTurn, isFalse);
      expect(ordinary.skipUnrelatedExternalMaterial, isFalse);
      expect(ordinary.normalizedText, '明天吃什么');
    });
  });
}
