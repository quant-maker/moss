import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/owner_context.dart';
import 'package:moss/companion/self_life.dart';

void main() {
  final DateTime earlier = DateTime(2025, 3, 4, 20, 12);

  group('最新的真实主人话题', () {
    test('没有正文或只有空白时没有话题，也不构造提示', () {
      expect(latestOwnerTopic(const <OwnerUtterance>[]), isNull);
      expect(
        latestOwnerTopic(<OwnerUtterance>[(text: ' \n\t ', at: earlier)]),
        isNull,
      );
      expect(ownerConversationHint(null), isEmpty);
    });

    test('保留实际用户正文和消息时间，不把旧话改成刚才', () {
      final OwnerTopic? topic = latestOwnerTopic(<OwnerUtterance>[
        (text: '先把手边事情做完。', at: earlier),
        (text: '周末更想安安静静弄旧相机。', at: earlier.add(const Duration(minutes: 4))),
      ]);
      expect(topic, isNotNull);
      expect(topic!.excerpt, '周末更想安安静静弄旧相机。');
      expect(topic.at, earlier.add(const Duration(minutes: 4)));
      expect(topic.clipped, isFalse);

      final String hint = ownerConversationHint(topic);
      expect(hint, contains('周末更想安安静静弄旧相机。'));
      expect(hint, contains(topic.at.toLocal().toString()));
      expect(hint, isNot(contains('刚才')));
      expect(hint, contains('不告诉你他此刻的心情'));
    });

    test('长文明确标为节选，并按用户感知的字符数截断', () {
      final String repeated = List<String>.generate(
        20,
        (_) => '汉🌿',
      ).join();
      expect(repeated.characters.length, 40);
      final OwnerTopic topic = latestOwnerTopic(<OwnerUtterance>[
        (text: repeated, at: earlier),
      ], maxCharacters: 8)!;
      expect(topic.clipped, isTrue);
      expect(topic.excerpt, '汉🌿汉🌿汉🌿汉🌿…');
      expect(topic.excerpt.characters.length, 9);
      expect(ownerConversationHint(topic), contains('这段原文较长，下面是节选'));
    });

    test('emoji和ZWJ组合字符不会被截裂', () {
      const family = '👨‍👩‍👧‍👦';
      final OwnerTopic topic = latestOwnerTopic(<OwnerUtterance>[
        (text: 'ab${family}c', at: earlier),
      ], maxCharacters: 3)!;
      expect(topic.excerpt, 'ab$family…');
      expect(topic.excerpt, isNot(contains('?')));
    });

    test('中文、emoji和NUL都原样穿过原话与提示', () {
      const text = '这段\u0000里还有花🌱和字。';
      final OwnerTopic topic = latestOwnerTopic(<OwnerUtterance>[
        (text: text, at: earlier),
      ])!;
      expect(topic.excerpt, text);
      expect(ownerConversationHint(topic), contains(text));
    });

    test('最近真实user才被选择，assistant和feed作者不算用户话题', () {
      final rows = <({String role, String text, DateTime at})>[
        (role: 'user', text: '这是用户真正写下的原话。', at: earlier),
        (role: 'assistant', text: '这是我自己的故事。', at: earlier),
        (role: 'feed_author', text: '公开作者的报道。', at: earlier),
      ];
      final OwnerTopic? topic = latestOwnerTopic(
        rows
            .where((m) => m.role == 'user')
            .map((m) => (text: m.text, at: m.at)),
      );
      expect(topic, isNotNull);
      expect(topic!.excerpt, '这是用户真正写下的原话。');
      expect(ownerConversationHint(topic), isNot(contains('公开作者')));
      expect(ownerConversationHint(topic), isNot(contains('自己的故事')));
    });

    test('非法截断预算明确报错，不用伪默认值替代', () {
      expect(
        () => latestOwnerTopic(<OwnerUtterance>[
          (text: '真实消息', at: earlier),
        ], maxCharacters: 0),
        throwsArgumentError,
      );
    });
  });

  group('自身记录只描述能核对的事实', () {
    test('公开来源、摄取和技能/足迹不等于物理生活或私人关系', () {
      final String line = selfLifeLine(
        const SelfLife(
          workingOn: '在HN看到「一个标题」',
          favoritePlaces: <String>['HN', 'V2EX'],
          topSkill: '画图（Lv2）',
          footprints: 4,
        ),
      );
      expect(line, contains('这不证明读过全文'));
      expect(line, contains('只是公开feed'));
      expect(line, contains('技能与工具使用记录：画图（Lv2）'));
      expect(line, contains('本机足迹保存了 4 条收集内容'));
      expect(line, isNot(contains('老去')));
      expect(line, isNot(contains('常看到同一批人')));
      expect(selfLifeLine(const SelfLife()), isEmpty);
    });
  });
}
