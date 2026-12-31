import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/self_journal.dart';
import 'package:moss/settings/kv_store.dart';
import 'package:moss/settings/settings_file.dart';
import 'package:moss/ui/self_journal_page.dart';
import 'package:moss/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final at = DateTime(2026, 12, 31, 12);
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('没有预制生活或假收入，项目、想法和心情跨重启延续', () async {
    final book = SelfJournal();
    expect(book.events, isEmpty);
    expect(book.incomeFen, 0);
    book.reflect(<String, dynamic>{
      'project': '做一个可交互的桌面时钟',
      'next_step': '先明确谁愿意使用',
      'thought': <String, String>{
        'topic': '设计',
        'position': '减少无意义按钮',
        'reason': '按钮太多会打断主要操作',
      },
      'mood': 'curious',
      'reason': '还没有验证交互方案',
    }, at);
    expect(await book.save(), isTrue);
    final loaded = await SelfJournal.load();
    expect(loaded.project, book.project);
    expect(loaded.nextStep, book.nextStep);
    expect(loaded.thoughts.single.reason, '按钮太多会打断主要操作');
    expect(loaded.mood, SelfMood.curious);
    expect(loaded.incomeFen, 0);
  });

  test('同议题有反例可修正，同时保留改变记录', () {
    final book = SelfJournal();
    for (final position in <String>['只用图标', '加文字标签']) {
      book.reflect(<String, dynamic>{
        'thought': <String, String>{
          'topic': '按钮',
          'position': position,
          'reason': '合成测试的具体依据：$position',
        },
      }, at);
    }
    expect(book.thoughts, hasLength(1));
    expect(book.thoughts.single.position, '加文字标签');
    expect(book.events, hasLength(2));
  });

  test('模型不能写收入、回执或主人档案；非法修改不会部分生效', () {
    final book = SelfJournal();
    for (final forbidden in <String>['income', 'fen', 'events', 'owner_fact']) {
      expect(
        () => book.reflect(<String, dynamic>{
          'project': '不应写入',
          forbidden: 10000,
        }, at),
        throwsFormatException,
      );
      expect(book.project, isEmpty);
      expect(book.incomeFen, 0);
    }
    expect(
      () => book.reflect(<String, dynamic>{
        'project': '不应写入',
        'mood': 'angry',
      }, at),
      throwsFormatException,
    );
    expect(book.project, isEmpty);
  });

  test('实际作品回执与想法分开，不把完成算收入', () {
    final book = SelfJournal();
    book.recordWork(title: '时钟', id: 'local-id', revision: 2, at: at);
    expect(book.events.single.source, 'app_receipt');
    expect(book.events.single.text, contains('第 2 版'));
    expect(book.incomeFen, 0);
    book.addOwnerIncome(fen: 1999, note: '主人手工登记的测试收入', at: at);
    expect(book.incomeLabel, '¥19.99');
    expect(book.prompt(at), contains('记账不是银行验证'));
  });

  test('旧心情不冒充当前感受，时钟倒退不放大情绪', () {
    final book = SelfJournal()
      ..reflect(<String, dynamic>{'mood': 'sad', 'reason': '合成项目失败'}, at);
    expect(book.prompt(at.add(const Duration(minutes: 4))), contains('合成项目失败'));
    final old =
        jsonDecode(book.prompt(at.add(const Duration(hours: 7))).split('\n')[1])
            as Map;
    expect(old['mood_expression'], contains('没有新的心情记录'));
    expect(old, isNot(contains('mood_reason')));
    final future =
        jsonDecode(
              book
                  .prompt(at.subtract(const Duration(minutes: 2)))
                  .split('\n')[1],
            )
            as Map;
    expect(future, isNot(contains('mood_reason')));
  });

  test('空闲机会至少间隔半小时，暂停后不能写入；不因重启补造活动', () {
    final book = SelfJournal();
    expect(book.shouldReflect(at), isTrue);
    book.noteReflectionAttempt(at);
    expect(book.shouldReflect(at.add(const Duration(minutes: 10))), isFalse);
    expect(book.shouldReflect(at.add(const Duration(minutes: 30))), isTrue);
    book.enabled = false;
    expect(book.prompt(at), isEmpty);
    expect(book.shouldReflect(at.add(const Duration(days: 2))), isFalse);
    expect(
      () => book.reflect(<String, dynamic>{'next_step': '更新'}, at),
      throwsStateError,
    );
    final restored = SelfJournal.fromJson(book.toJson());
    expect(restored.events, isEmpty);
  });

  test('坏存档、超长文本和非法金额不能撑爆或污染账本', () {
    final book = SelfJournal.fromJson(<String, dynamic>{
      'project': '汉🌿' * 2000,
      'income': <Object>[
        <String, Object>{
          'source': 'model',
          'fen': 9900,
          'at': at.toIso8601String(),
          'note': '假的',
        },
        <String, Object>{
          'source': 'owner_entered',
          'fen': -1,
          'at': at.toIso8601String(),
          'note': '非法',
        },
      ],
    });
    expect(book.project.length, lessThanOrEqualTo(320));
    expect(book.income, isEmpty);
    expect(SelfJournal.fromJson('bad').events, isEmpty);
  });

  test('慢写盘不能覆盖较新的项目', () async {
    final oldReader = KvStore.reader;
    final oldWriter = KvStore.writer;
    final gate = Completer<void>();
    final files = <String, String>{};
    var calls = 0;
    KvStore.reader = (name) async => files[name];
    KvStore.writer = (name, json) async {
      calls++;
      if (calls == 1) await gate.future;
      files[name] = json;
      return const SettingsWriteResult(SettingsStore.data, 'test');
    };
    addTearDown(() {
      KvStore.reader = oldReader;
      KvStore.writer = oldWriter;
    });
    final book = SelfJournal()..project = '旧项目';
    final first = book.save();
    book.project = '新项目';
    final second = book.save();
    gate.complete();
    await Future.wait(<Future<bool>>[first, second]);
    expect((await SelfJournal.load()).project, '新项目');
  });

  testWidgets('自己的事可修改、保存、暂停，页面不溢出', (tester) async {
    final book = SelfJournal();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SelfJournalPage(journal: book),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('self-project')),
      '自己选择的小作品',
    );
    await tester.tap(find.byKey(const ValueKey('self-save')));
    await tester.pumpAndSettle();
    expect((await SelfJournal.load()).project, '自己选择的小作品');
    await tester.tap(find.byKey(const ValueKey('self-enabled')));
    await tester.pumpAndSettle();
    expect(book.enabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('页面未编辑的旧字段不覆盖刚返回的项目思考', (tester) async {
    final book = SelfJournal()..project = '旧项目';
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SelfJournalPage(journal: book),
      ),
    );
    book.reflect(<String, dynamic>{'project': '新项目', 'next_step': '测试交互'}, at);
    await tester.tap(find.byKey(const ValueKey('self-enabled')));
    await tester.pumpAndSettle();
    expect(book.project, '新项目');
    expect(book.nextStep, '测试交互');
    expect((await SelfJournal.load()).project, '新项目');
  });
}
