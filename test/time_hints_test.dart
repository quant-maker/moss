import 'package:flutter_test/flutter_test.dart';
import 'package:moss/memory/time_hints.dart';

/// 主人的期望：「你还记得吗？三年前……」。
/// 这组盯两件事：话里的时间要认得出，话里的名词要抽得出。
void main() {
  final DateTime now = DateTime(2026, 12, 15, 20);

  group('chineseNumber', () {
    test('单字与十位', () {
      expect(chineseNumber('三'), 3);
      expect(chineseNumber('十'), 10);
      expect(chineseNumber('十二'), 12);
      expect(chineseNumber('二十'), 20);
      expect(chineseNumber('二十三'), 23);
      expect(chineseNumber('7'), 7);
    });

    test('认不出就给 null', () {
      expect(chineseNumber(''), isNull);
      expect(chineseNumber('仨'), isNull);
      expect(chineseNumber('二三'), isNull);
    });
  });

  group('parseTimeWindow', () {
    test('三年前：一年宽的带子', () {
      final w = parseTimeWindow('你还记得吗？三年前我们去的那家面馆', now)!;
      expect(w.label, '3年前');
      expect(w.from, DateTime(2023, 6, 15, 20));
      expect(w.to, DateTime(2024, 6, 15, 20));
      expect(w.contains(DateTime(2023, 9, 1)), isTrue);
      expect(w.contains(DateTime(2026, 1, 1)), isFalse);
    });

    test('具体年份', () {
      final w = parseTimeWindow('2023 年那次搬家', now)!;
      expect(w.from, DateTime(2023, 1, 1));
      expect(w.to, DateTime(2024, 1, 1));
      expect(w.label, '2023年');
    });

    test('某年某月', () {
      final w = parseTimeWindow('2023年6月', now)!;
      expect(w.from, DateTime(2023, 6, 1));
      expect(w.to, DateTime(2023, 7, 1));
      expect(w.label, '2023年6月');
    });

    test('去年 / 前年 / 大前年 是整年', () {
      expect(parseTimeWindow('去年冬天', now)!.from, DateTime(2025, 1, 1));
      expect(parseTimeWindow('前年', now)!.from, DateTime(2024, 1, 1));
      expect(parseTimeWindow('大前年', now)!.from, DateTime(2023, 1, 1));
    });

    test('月份级', () {
      final last = parseTimeWindow('上个月买的', now)!;
      expect(last.from, DateTime(2026, 11, 1));
      expect(last.to, DateTime(2026, 12, 1));
      final thisM = parseTimeWindow('这个月', now)!;
      expect(thisM.from, DateTime(2026, 12, 1));
    });

    test('很多个月以前', () {
      final w = parseTimeWindow('十八个月前', now)!;
      expect(w.label, '18个月前');
      expect(w.contains(DateTime(2025, 6, 20)), isTrue);
    });

    test('很久以前：给个开区间，不装懂', () {
      final w = parseTimeWindow('很久以前你说过', now)!;
      expect(w.from.year, 2000);
      expect(w.to.isBefore(now), isTrue);
      expect(w.label, '很久以前');
    });

    test('认不出就 null（宁可全库检索，也不锁错年份）', () {
      expect(parseTimeWindow('你吃饭了吗', now), isNull);
      expect(parseTimeWindow('那次你说的话', now), isNull);
    });
  });

  group('contentWords', () {
    test('把时间词和口水话摘掉，留下名词', () {
      final w = contentWords('你还记得吗？三年前我们去的那家面馆');
      expect(w, contains('面馆'));
      expect(w.any((e) => e.contains('记得')), isFalse);
      expect(w.any((e) => e.contains('三年前')), isFalse);
    });

    test('最多三个，去重', () {
      final w = contentWords('面馆 面馆 搬家 猫粮 狗粮', max: 3);
      expect(w.length, 3);
      expect(w.first, '面馆');
      expect(w, contains('猫粮'));
    });

    test('纯口水话返回空', () {
      expect(contentWords('你还记得吗'), isEmpty);
      expect(contentWords('嗯嗯'), isEmpty);
    });
  });
}
