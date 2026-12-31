import 'package:moss/companion/self_life.dart';
import 'package:moss/companion/voice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('像机器人的几种证据', () {
    test('问句尾巴要认得出，连引号括号也算', () {
      expect(endsWithQuestion('你昨晚几点睡的？'), isTrue);
      expect(endsWithQuestion('你昨晚几点睡的？」'), isTrue);
      expect(endsWithQuestion('你还好吧'), isFalse);
      expect(endsWithQuestion('   '), isFalse);
    });

    test('连着两轮追问算一次「面试」', () {
      final streak = questionStreak(<String>[
        '行，那我不解释了。',
        '你烦的是哪一点？',
        '那我不交卷了，就问一句：你昨晚几点睡的？',
      ]);
      expect(streak, 2);
    });

    test('中间夹一条陈述句就清零', () {
      expect(
        questionStreak(<String>['你几点睡的？', '我今天看到一条挺有意思的。']),
        0,
      );
    });

    test('自我诊断要抓得住——这就是「客服口吻」', () {
      expect(selfDiagnosis('说实话我接受。但你说的「无趣」是指我老在说正事？'), isTrue);
      expect(selfDiagnosis('那我猜是这样：我老爱把话拆成一二三。'), isTrue);
      expect(selfDiagnosis('我可能会调整一下。'), isTrue);
      expect(selfDiagnosis('今天风大，我把窗户关上了。'), isFalse);
    });

    test('分条列点认得出', () {
      expect(numberedStructure('1. 先这样\n2. 再那样'), isTrue);
      expect(numberedStructure('一，我想说个事'), isTrue);
      expect(numberedStructure('①②③'), isTrue);
      expect(numberedStructure('我饿了。'), isFalse);
    });

    test('连着追问时，当场让他闭嘴别问', () {
      final nudge = voiceNudge(<String>[
        '你烦的是哪一点？',
        '那我不交卷了，问你一句：你几点睡的？',
      ]);
      expect(nudge, contains('不要为了延续聊天再反问'));
      expect(nudge, contains('必需的信息'));
      expect(nudge, contains('连着 2 轮'));
    });

    test('上一轮在自我分析，这一轮要他别体检', () {
      final nudge = voiceNudge(<String>['我猜是这样：我老爱把话拆成一二三。']);
      expect(nudge, contains('别再解释你自己'));
    });

    test('正常说话时不要瞎指挥', () {
      expect(voiceNudge(<String>['嗯，那确实。', '今天风大。']), isEmpty);
      expect(voiceNudge(const <String>[]), isEmpty);
    });
  });

  group('他自己的日子', () {
    test('有原料就说自己的事，并提醒别只会播新闻', () {
      final line = selfLifeLine(const SelfLife(
        workingOn: '算力那笔账',
        favoritePlaces: <String>['华尔街见闻', 'V2EX'],
        topSkill: '画图（Lv3，能画，构图还要人提点）',
        footprints: 7,
      ));
      expect(line, contains('本机保存过这些摄取标题：算力那笔账'));
      expect(line, contains('华尔街见闻、V2EX'));
      expect(line, contains('本机足迹保存了 7 条收集内容'));
      expect(line, contains('这不证明读过全文'));
    });

    test('什么都没有就别硬编', () {
      expect(selfLifeLine(const SelfLife()), isEmpty);
    });

    test('主动开口要三种料轮着来，不要每轮都是新闻', () {
      expect(shareDirection(0, hasInbox: true, hasSelfLife: true), contains('你自己在琢磨'));
      expect(shareDirection(1, hasInbox: true, hasSelfLife: true), contains('他最近说过的一件事'));
      expect(shareDirection(2, hasInbox: true, hasSelfLife: true), contains('你刚看到的东西'));
      expect(shareDirection(2, hasInbox: true, hasSelfLife: true), contains('别念标题'));
      expect(shareDirection(0, hasInbox: false, hasSelfLife: false), isEmpty);
    });
  });
}
