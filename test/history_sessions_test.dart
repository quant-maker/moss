import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/chat_library.dart';
import 'package:moss/settings/settings_file.dart';
import 'package:moss/ui/chat_app_bar.dart';
import 'package:moss/ui/theme.dart';
import 'package:moss/ui/empty_state.dart';
import 'package:moss/scene/scene_stage.dart' show SceneMood;

/// 主人 12-11：「没有打开历史会话的地方，导致无法继续聊」。
/// 这一组盯两件事：会话能存/列/读/删，以及两个入口真的在。
void main() {
  late Map<String, String> disk;

  setUp(() {
    disk = <String, String>{};
    ChatLibrary.reader = (String name) async => disk[name];
    ChatLibrary.writer = (String name, String json) async {
      disk[name] = json;
      return const SettingsWriteResult(SettingsStore.data, 'memory');
    };
  });

  tearDown(() {
    ChatLibrary.reader = readNamedJson;
    ChatLibrary.writer = writeNamedJson;
  });

  test('索引没建起来、但 history.json 里聊过：列表里要能看见那一段', () async {
    // 主人 12-15：「历史会话看不见，每次进去都是空空如也的欢迎页面」。
    // 快照只在退后台/开新会话时收，索引空着；而他真正聊过的内容就在
    // history.json 里。这种时候列表不能是空的。
    disk['history.json'] = jsonEncode(<String>[
      '{"role":"user","content":"你还记得我吗"}',
    ]);

    final list = await ChatLibrary.list();
    expect(list.length, 1);
    expect(list.first.id, ChatLibrary.legacyId);
    expect(list.first.title, contains('你还记得我吗'));
    expect(list.first.count, 1);

    // 点进去要读得到那几行
    final got = await ChatLibrary.rowsOf(ChatLibrary.legacyId);
    expect(got.length, 1);
  });

  test('索引空、history.json 也空：列表还是空（不编造）', () async {
    expect(await ChatLibrary.list(), isEmpty);
  });

  test('删「当前这段」不会去动 history.json', () async {
    disk['history.json'] = jsonEncode(<String>['{"role":"user","content":"在吗"}']);
    await ChatLibrary.remove(ChatLibrary.legacyId);
    expect(disk['history.json'], contains('在吗'));
  });

  List<String> rows(List<String> texts) => <String>[
        for (int i = 0; i < texts.length; i++)
          '{"role":"${i.isEven ? 'user' : 'assistant'}","content":"${texts[i]}"}',
      ];

  test('存一段 → 列表里有一条，标题是第一句主人说的话', () async {
    final meta = await ChatLibrary.save(
      rows: rows(<String>['明天几点开会', '九点', '好']),
      at: DateTime(2026, 12, 11, 20, 5),
    );
    expect(meta.title, '明天几点开会');
    expect(meta.count, 3);

    final list = await ChatLibrary.list();
    expect(list.length, 1);
    expect(list.first.id, meta.id);
    expect(list.first.count, 3);
  });

  test('同一段继续聊是覆盖，不是每句新开一段', () async {
    final first = await ChatLibrary.save(
      rows: rows(<String>['一']),
      at: DateTime(2026, 12, 11, 20, 1),
    );
    await ChatLibrary.save(
      id: first.id,
      rows: rows(<String>['一', '二', '三']),
      at: DateTime(2026, 12, 11, 20, 9),
      title: first.title,
    );
    final list = await ChatLibrary.list();
    expect(list.length, 1);
    expect(list.first.count, 3);
    expect((await ChatLibrary.rowsOf(first.id)).length, 3);
  });

  test('读回来的是那段原来的消息行', () async {
    final meta = await ChatLibrary.save(
      rows: rows(<String>['甲', '乙']),
      at: DateTime(2026, 12, 11, 21),
    );
    final back = await ChatLibrary.rowsOf(meta.id);
    expect(back.length, 2);
    expect(back.first, contains('甲'));
  });

  test('删掉就没了', () async {
    final meta = await ChatLibrary.save(
      rows: rows(<String>['丙']),
      at: DateTime(2026, 12, 11, 22),
    );
    await ChatLibrary.remove(meta.id);
    expect(await ChatLibrary.list(), isEmpty);
    expect(await ChatLibrary.rowsOf(meta.id), isEmpty);
  });

  test('最多留 30 段，最老的被挤掉', () async {
    for (int i = 0; i < ChatLibrary.maxSessions + 3; i++) {
      await ChatLibrary.save(
        rows: rows(<String>['第 $i 段']),
        at: DateTime(2026, 1, 1).add(Duration(minutes: i)),
      );
    }
    final list = await ChatLibrary.list();
    expect(list.length, ChatLibrary.maxSessions);
    // 最新的排在最前
    expect(list.first.title, '第 ${ChatLibrary.maxSessions + 2} 段');
  });

  testWidgets('空对话页有「看看以前的对话」', (WidgetTester tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmptyState(
            samples: const <String>['你好'],
            onSample: (_) {},
            onHistory: () => tapped++,
          ),
        ),
      ),
    );
    final link = find.byKey(const ValueKey<String>('empty-history'));
    expect(link, findsOneWidget);
    await tester.tap(link);
    await tester.pump();
    expect(tapped, 1);
  });

  testWidgets('手机顶栏的「更多」里有历史会话', (WidgetTester tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 780)),
          child: Scaffold(
            appBar: ChatAppBar(
              title: 'Moss',
              showIdentity: false,
              status: '在的',
              mood: SceneMood.idle,
              onFootprints: () {},
              onComfy: () {},
              onNewChat: () {},
              onSettings: () {},
              onHistory: () => tapped++,
            ),
            body: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('more-menu')));
    await tester.pumpAndSettle();
    expect(find.text('历史会话'), findsOneWidget);
    await tester.tap(find.text('历史会话'));
    await tester.pumpAndSettle();
    expect(tapped, 1);
  });
}
