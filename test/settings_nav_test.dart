import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:moss/main.dart';
import 'package:moss/ui/skin.dart';
import 'package:moss/ui/tokens.dart';
import 'package:moss/ui/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 设置页的规矩：
/// 1. 进来先看到目录，不是一条上百行的大滚动；
/// 2. 每个入口自带「现在是什么」，不用点进去才知道；
/// 3. 改完不用点保存——换页、退回目录、离开都会自动存。
void main() {
  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: SettingsPage(
          initial: Settings(
            baseUrl: 'https://api.deepseek.com/v1',
            apiKey: 'sk-test',
            model: 'deepseek-chat',
            persona: 'Moss',
          ),
          memory: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('进来先看到目录，入口一个不少', (WidgetTester tester) async {
    await pumpSettings(tester);

    for (final key in <String>[
      'settings-open-model',
      'settings-open-voice',
      'settings-open-vision',
      'settings-open-tools',
      'settings-open-skills',
      'settings-open-self',
      'settings-open-scene',
      'settings-open-memory',
      'settings-open-diag',
      'settings-open-about',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: '缺入口 $key');
    }

    // 目录上不该直接摆着任何一张配置卡
    expect(find.byKey(const ValueKey('settings-section-model')), findsNothing);
    expect(find.byKey(const ValueKey('settings-section-voice')), findsNothing);
  });

  testWidgets('每个入口带着当前配置，不用点进去看', (WidgetTester tester) async {
    await pumpSettings(tester);

    expect(find.text('DeepSeek · deepseek-chat'), findsOneWidget);
    expect(find.text('看图关 · 视频关'), findsOneWidget);
    expect(find.text('不念 · 本机识别'), findsOneWidget);
  });

  testWidgets('点进去只显示那一页，返回回到目录', (WidgetTester tester) async {
    await pumpSettings(tester);

    await tester.tap(find.byKey(const ValueKey('settings-open-model')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-section-model')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-model-cleanup')), findsOneWidget);
    expect(find.text('模型与密钥'), findsWidgets, reason: '标题要跟着变');

    await tester.tap(find.byKey(const ValueKey('settings-back-home')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-open-model')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-section-model')), findsNothing);
  });

  testWidgets('「语音」那张巨型卡拆成了两页', (WidgetTester tester) async {
    await pumpSettings(tester);

    await tester.tap(find.byKey(const ValueKey('settings-open-voice')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-section-voice')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-section-vision')), findsNothing);
    expect(find.text('看图模型'), findsNothing, reason: '看图那半不该跟着语音页');

    await tester.tap(find.byKey(const ValueKey('settings-back-home')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('settings-open-vision')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-section-vision')), findsOneWidget);
    expect(find.text('看图模型'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-section-voice')), findsNothing);
  });

  testWidgets('改完不用点保存：换页就存下来了', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await pumpSettings(tester);

    await tester.tap(find.byKey(const ValueKey('settings-open-memory')));
    await tester.pumpAndSettle();

    // 关掉「自动记忆」
    final toggle = find.text('自动记忆');
    expect(toggle, findsOneWidget);
    final row = find.ancestor(of: toggle, matching: find.byType(Row)).first;
    await tester.tap(find.descendant(of: row, matching: find.byType(Switch)).evaluate().isEmpty
        ? toggle
        : find.descendant(of: row, matching: find.byType(Switch)).first);
    await tester.pumpAndSettle();

    // 回目录 → 这一步会写盘
    await tester.tap(find.byKey(const ValueKey('settings-back-home')));
    await tester.pumpAndSettle();

    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString('moss.settings.v3');
    expect(raw, isNotNull, reason: '换页就该自动存一次');
    final saved = jsonDecode(raw!) as Map<String, dynamic>;
    expect(saved['memoryEnabled'], isFalse, reason: '刚才关掉的开关要落盘');
  });

  testWidgets('「保存」按钮立刻落盘，按钮就地变成「已保存」', (WidgetTester tester) async {
    // 主人报过"自动保存好像没生效"：这时需要一个点了就有反馈的按钮。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await pumpSettings(tester);

    // 先改点东西，让按钮变"脏"
    await tester.tap(find.byKey(const ValueKey('settings-open-model')));
    await tester.pumpAndSettle();
    // 要真的改内容：文本没变的话 onChanged 不会触发，按钮也不会变脏。
    await tester.enterText(
      find.byKey(const ValueKey('settings-base-chat')),
      'https://api.deepseek.com/v2',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('保存'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 存完就地变成「已保存」——一个按钮两种状态，靠颜色和勾区分。
    expect(find.text('已保存'), findsOneWidget);
    expect(find.text('保存'), findsNothing);

    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('moss.settings.v3'), isNotNull);
  });

  testWidgets('换皮肤：配色当场变、会落盘、浏览器标题跟着换', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(AppPalette.resetSkin);
    addTearDown(() => applySkin(MossSkin.moss));
    await pumpSettings(tester);

    final Color mossPrimary = AppPalette.primary;
    expect(mossPrimary, MossColors.primary, reason: '默认是苔藓那套');

    await tester.tap(find.byKey(const ValueKey('settings-open-self')));
    // 皮肤卡里那张琉璃莲一直在动，这一页永远 settle 不了。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 两套皮肤都在，当前那套带勾
    expect(find.byKey(const ValueKey('settings-skin-moss')), findsOneWidget);
    final glazeTile = find.byKey(const ValueKey('settings-skin-glaze'));
    expect(glazeTile, findsOneWidget);

    await tester.tap(glazeTile);
    // 琉璃的莲花一直在动，pumpAndSettle 会等不到头。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(AppPalette.primary, isNot(mossPrimary), reason: '换皮肤要连主色一起换');
    expect(activeSkin.value, MossSkin.glaze);
    expect(MossSkin.glaze.webTitle, 'Moss · 琉璃');

    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString('moss.settings.v3');
    expect(raw, isNotNull);
    final saved = jsonDecode(raw!) as Map<String, dynamic>;
    expect(saved['skin'], 'glaze');
    // 老字段仍写一份，0.70 的存档读得懂
    expect(saved['glazeAvatar'], isTrue);
  });

  testWidgets('存储全断的时候：按钮变「存不进」、点它给详情，界面照样能用',
      (WidgetTester tester) async {
    // 主人 12-10 的原话："即便无法保存到文件系统也应该可以像之前那样能用才行"。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(() => Settings.prefsLoader = null);
    Settings.prefsLoader = () async => throw PlatformException(
          code: 'channel-error',
          message: 'Unable to establish connection on channel: '
              '"dev.flutter.pigeon.shared_preferences_android.'
              'SharedPreferencesApi.getAll", null, null',
        );
    await pumpSettings(tester);

    // 换页就自动存一次，这一存注定失败
    await tester.tap(find.byKey(const ValueKey('settings-open-model')));
    await tester.pumpAndSettle();
    expect(find.text('存不进'), findsOneWidget, reason: '存不住要当场说出来');

    // 默认界面上不许出现 Pigeon 的类名/通道名——那是给"详情"用的
    expect(find.textContaining('channel-error'), findsNothing);
    expect(find.textContaining('pigeon'), findsNothing);

    // 还能改、还能点：点按钮看详情（这里才说清每层为什么没成）
    await tester.enterText(
      find.byKey(const ValueKey('settings-base-chat')),
      'https://api.deepseek.com/v3',
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('存到哪了'), findsOneWidget);
    expect(find.textContaining('不需要任何权限'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // 关掉详情，页面还在，按钮还是「存不进」
    expect(find.text('存不进'), findsOneWidget);
  });
}
