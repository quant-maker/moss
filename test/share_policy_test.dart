import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/heartbeat.dart';
import 'package:moss/companion/share_policy.dart';

void main() {
  group('同一条新闻换个链接，还是同一条', () {
    test('同一个主题的不同标题会被认成一件', () {
      const a = '英伟达 Q3 财报超预期，股价盘后大涨';
      const b = '英伟达第三季度财报超预期 盘后股价走高';
      expect(sameTopic(topicSignature(a), b), isTrue);
    });

    test('不相干的两条不会误判', () {
      const a = '英伟达 Q3 财报超预期';
      const b = 'V2EX 网友在讨论怎么养猫';
      expect(sameTopic(topicSignature(a), b), isFalse);
    });

    test('记过的清单能挡住重复', () {
      final told = <String>[topicSignature('某公司 Q3 财报超预期，股价涨')];
      expect(alreadyTold(told, '某公司 Q3 财报再超预期'), isTrue);
      expect(alreadyTold(told, '另一家公司裁员两千人'), isFalse);
    });
  });

  group('一天只发一条链接，夜里不发', () {
    test('今天还没发过 → 可以', () {
      expect(linkBudgetLeft(0), isTrue);
      expect(linkBudgetLeft(1), isFalse);
      expect(linkBudgetLeft(2), isFalse);
    });

    test('白天可以，深夜不行', () {
      expect(linkAllowedAt(DateTime(2026, 12, 11, 10)), isTrue);
      expect(linkAllowedAt(DateTime(2026, 12, 11, 21, 59)), isTrue);
      expect(linkAllowedAt(DateTime(2026, 12, 11, 23)), isFalse);
      expect(linkAllowedAt(DateTime(2026, 12, 11, 3)), isFalse);
    });
  });

  group('连着两条链接他都没接，就冷却', () {
    test('一条没接不算', () {
      expect(
        shareCoolingDown(
          ignoredStreak: 1,
          coolUntil: null,
          now: DateTime(2026, 12, 11),
        ),
        isFalse,
      );
    });

    test('两条没接就停', () {
      expect(
        shareCoolingDown(
          ignoredStreak: 2,
          coolUntil: null,
          now: DateTime(2026, 12, 11),
        ),
        isTrue,
      );
    });

    test('冷却期过了才恢复', () {
      final now = DateTime(2026, 12, 11);
      expect(
        shareCoolingDown(
          ignoredStreak: 0,
          coolUntil: now.add(const Duration(days: 1)),
          now: now,
        ),
        isTrue,
      );
      expect(
        shareCoolingDown(
          ignoredStreak: 0,
          coolUntil: now.subtract(const Duration(minutes: 1)),
          now: now,
        ),
        isFalse,
      );
    });
  });

  group('这条料值不值得带链接说', () {
    bool worth({
      bool onTopic = false,
      bool fresh = true,
      bool budget = true,
      Duration quiet = const Duration(minutes: 20),
    }) => linkWorthSaying(
      onTopic: onTopic,
      topicFresh: fresh,
      budgetOk: budget,
      quietFor: quiet,
    );

    test('对得上当下的话题：值得', () {
      expect(worth(onTopic: true), isTrue);
    });

    test('对不上、只是安静了一会儿：不值得（别硬塞）', () {
      expect(worth(), isFalse);
    });

    test('对不上，但安静了很久：可以偶发放一条', () {
      expect(worth(quiet: const Duration(hours: 4)), isTrue);
    });

    test('预算用完或话题重复：多好的料也不发', () {
      expect(worth(onTopic: true, budget: false), isFalse);
      expect(worth(onTopic: true, fresh: false), isFalse);
    });
  });

  group('这一轮从哪类料里挑', () {
    test('有自己的事：先说自己', () {
      expect(
        pickSpeakKind(
          spokenToday: 0,
          hasSelfLife: true,
          hasAboutHim: true,
          linkAvailable: true,
        ),
        SpeakKind.selfLife,
      );
    });

    test('轮到他那边', () {
      expect(
        pickSpeakKind(
          spokenToday: 1,
          hasSelfLife: true,
          hasAboutHim: true,
          linkAvailable: true,
        ),
        SpeakKind.aboutHim,
      );
    });

    test('链接排最后', () {
      expect(
        pickSpeakKind(
          spokenToday: 2,
          hasSelfLife: true,
          hasAboutHim: true,
          linkAvailable: true,
        ),
        SpeakKind.link,
      );
    });

    test('没有预算时链接根本不进池子', () {
      expect(
        pickSpeakKind(
          spokenToday: 2,
          hasSelfLife: true,
          hasAboutHim: true,
          linkAvailable: false,
        ),
        SpeakKind.selfLife,
      );
    });

    test('什么料都没有：就是想说话', () {
      expect(
        pickSpeakKind(
          spokenToday: 5,
          hasSelfLife: false,
          hasAboutHim: false,
          linkAvailable: false,
        ),
        SpeakKind.justTalk,
      );
      expect(speakKindDirection(SpeakKind.justTalk), isEmpty);
      expect(speakKindDirection(SpeakKind.selfLife), contains('真实摄取'));
      expect(
        speakKindDirection(SpeakKind.selfLife),
        isNot(contains('今天干了什么蠢事')),
      );
      expect(speakKindDirection(SpeakKind.link), contains('播报'));
    });
  });

  group('心跳记着这些事', () {
    test('发了带链接的一条：计数、话题、等他接', () {
      final state = HeartbeatState(day: DateTime(2026, 12, 11));
      final now = DateTime(2026, 12, 11, 15);
      state.noteSpoken(now, withLink: true, topic: topicSignature('某公司财报超预期'));
      expect(state.linksToday, 1);
      expect(state.shareAwaitingReply, isTrue);
      expect(state.toldTopics, hasLength(1));
      expect(state.alreadyToldTopic('某公司财报又超预期'), isTrue);
      expect(state.alreadyToldTopic('完全不相干的一条'), isFalse);
    });

    test('不带链接的话不占链接预算', () {
      final state = HeartbeatState(day: DateTime(2026, 12, 11));
      state.noteSpoken(DateTime(2026, 12, 11, 15), withLink: false);
      expect(state.linksToday, 0);
      expect(state.shareAwaitingReply, isFalse);
    });

    test('上一条还悬着就又发一条：记一次没被接', () {
      final state = HeartbeatState(day: DateTime(2026, 12, 11));
      final now = DateTime(2026, 12, 11, 15);
      state.noteSpoken(now, withLink: true, topic: 'a|b|c');
      expect(state.ignoredStreak, 0, reason: '刚发出去，还没到"没人接"');
      state.noteSpoken(
        now.add(const Duration(hours: 2)),
        withLink: true,
        topic: 'd|e|f',
      );
      expect(state.ignoredStreak, 1);
      expect(state.shareAwaitingReply, isTrue);
    });

    test('一条链接悬了三小时还没人接：当作没被接，冷却', () {
      final now = DateTime(2026, 12, 11, 15);
      final state = HeartbeatState(
        day: DateTime(2026, 12, 11),
        shareAwaitingReply: true,
        lastShareAt: now.subtract(const Duration(hours: 4)),
      );
      expect(
        shareIgnored(
          awaiting: state.shareAwaitingReply,
          lastShareAt: state.lastShareAt,
          now: now,
        ),
        isTrue,
      );
      // 刚发出去两分钟，不能算
      expect(
        shareIgnored(
          awaiting: true,
          lastShareAt: now.subtract(const Duration(minutes: 2)),
          now: now,
        ),
        isFalse,
      );
      // 过了半天还没接：翻篇，不要因为一条悬着的链接把链接永久锁死
      expect(
        shareIgnored(
          awaiting: true,
          lastShareAt: now.subtract(const Duration(hours: 20)),
          now: now,
        ),
        isFalse,
      );
    });

    test('两条都没被接之后，持久化下来也是冷却', () {
      final now = DateTime(2026, 12, 11, 17);
      final state = HeartbeatState(
        day: DateTime(2026, 12, 11),
        ignoredStreak: 2,
        coolShareUntil: DateTime(2026, 12, 13),
      );
      expect(
        shareCoolingDown(
          ignoredStreak: state.ignoredStreak,
          coolUntil: state.coolShareUntil,
          now: now,
        ),
        isTrue,
      );
    });

    test('他一句话就把冷却清零', () {
      final state = HeartbeatState(day: DateTime(2026, 12, 11));
      final now = DateTime(2026, 12, 11, 15);
      state.noteSpoken(now, withLink: true, topic: 'a|b');
      state.noteSpoken(
        now.add(const Duration(minutes: 30)),
        withLink: true,
        topic: 'c|d',
      );
      state.noteHeReplied();
      expect(state.ignoredStreak, 0);
      expect(state.shareAwaitingReply, isFalse);
      expect(state.coolShareUntil, isNull);
    });

    test('跨天重置链接预算，但话题记忆留着', () {
      final state = HeartbeatState(day: DateTime(2026, 12, 11));
      state.noteSpoken(
        DateTime(2026, 12, 11, 15),
        withLink: true,
        topic: 'a|b',
      );
      state.rollDay(DateTime(2026, 12, 12, 9));
      expect(state.linksToday, 0);
      expect(state.toldTopics, hasLength(1));
    });

    test('存盘再读，记的东西都还在', () {
      final state = HeartbeatState(day: DateTime(2026, 12, 11));
      state.noteSpoken(
        DateTime(2026, 12, 11, 15),
        withLink: true,
        topic: 'a|b',
      );
      final back = HeartbeatState.fromJson(state.toJson());
      expect(back.linksToday, 1);
      expect(back.shareAwaitingReply, isTrue);
      expect(back.toldTopics, state.toldTopics);
    });
  });
}
