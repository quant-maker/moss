import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moss/companion/builtin_games.dart';
import 'package:moss/companion/changelog.dart';

void main() {
  const String root = 'assets/games/tofu_dodge/';
  final BuiltinGame game = builtinGameById('builtin:tofu_dodge')!;

  test('豆腐别跑目录元数据、资源声明与精确小版本一致', () {
    expect(game.id, 'builtin:tofu_dodge');
    expect(kBuiltinGames.first.id, 'builtin:tofu_dodge');
    expect(game.title, '豆腐别跑');
    expect(game.note, contains('双视角'));
    expect(game.note, contains('42 秒'));
    expect(game.dir, root);
    expect(game.entry, 'index.html');
    expect(game.asset, isEmpty);
    expect(game.landscapeHint, isFalse);
    expect(game.entryAsset, '${root}index.html');
    expect(loadBuiltinEntry('builtin:tofu_dodge'), '${root}index.html');
    // These values intentionally keep the displayed and packaged current versions in sync.
    const String expected = 'version: 0.83.0+830';
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.replaceAll('\r\n', '\n'), contains('\n$expected\n'));
    expect(pubspec, isNot(contains('version: 0.810+810')));
    expect(kMossVersion, '0.83.0');
    expect(kChangeNotes.first.version, kMossVersion);
    expect(
      kChangeNotes.where((item) => item.version == '0.83.0'),
      hasLength(1),
    );
    expect(pubspec, contains('- $root'));
  });

  test('真实目录入口、规则、渲染与现有 Three 文件都可读且许可保留', () {
    final File entry = File(game.entryAsset!);
    expect(entry.existsSync(), isTrue, reason: '目录型入口必须是实际 asset 文件');
    final String html = entry.readAsStringSync();
    expect(html, contains('src="../../vendor/three.min.js"'));
    expect(html, contains('src="model.js"'));
    expect(html, contains('src="slash_fx.js"'));
    expect(html, contains('src="game.js"'));
    expect(
      html.indexOf('src="model.js"'),
      lessThan(html.indexOf('src="slash_fx.js"')),
    );
    expect(
      html.indexOf('src="slash_fx.js"'),
      lessThan(html.indexOf('src="game.js"')),
    );
    expect(html, contains('<!--MOSS_THREE'));
    expect(File('${root}model.js').lengthSync(), greaterThan(5000));
    expect(File('${root}game.js').lengthSync(), greaterThan(5000));
    final String slash = File('${root}slash_fx.js').readAsStringSync();
    expect(slash.length, greaterThan(5000));
    expect(slash, contains('clipTriangles'));
    expect(slash, contains('CutLedger'));
    expect(slash, contains('focusEnvelope'));
    expect(slash, contains('incomingTrajectory'));
    expect(slash, contains('targetZ: event.z'));
    final String slashSuite = File(
      'tools/test_tofu_slash_fx.js',
    ).readAsStringSync();
    expect(slashSuite, contains('node:assert/strict'));
    expect(slashSuite, contains('require(path.join(ROOT'));
    final String vendor = File('assets/vendor/three.min.js').readAsStringSync();
    expect(vendor, contains('@license'));
    expect(vendor, contains('Copyright 2010-2023 Three.js Authors'));
    expect(vendor, contains('SPDX-License-Identifier: MIT'));
    final String license = File('${root}LICENSE-three.txt').readAsStringSync();
    expect(license, contains('Copyright 2010-2023 Three.js Authors'));
    expect(license, contains('Permission is hereby granted, free of charge'));
    // The real Node CI step executes these rules; existence-only checks are not
    // offered as proof of actual touch interaction or WebGL performance.
    final String nodeSuite = File(
      'tools/test_tofu_model.js',
    ).readAsStringSync();
    expect(nodeSuite, contains("require('node:assert/strict')"));
    expect(nodeSuite, contains("require(path.join(ROOT"));
  });

  test('手机触控布局、两个角色与页面内换边确认都是真实源码', () {
    final String html = File(game.entryAsset!).readAsStringSync();
    expect(html, contains('豆腐视角'));
    expect(html, contains('厨师视角'));
    expect(html, contains('本地AI豆腐'));
    expect(html, contains('width=device-width'));
    expect(html, contains('max-width: 430px'));
    expect(html, contains('@media (orientation: landscape)'));
    expect(html, contains('touch-action: none'));
    expect(html, contains('min-height: 44px'));
    expect(html, contains('<dialog id="switch-dialog"'));
    expect(html, contains('id="confirm-switch"'));
    expect(html, contains('id="cancel-switch"'));
    expect(
      html,
      isNot(matches(RegExp(r'window\.(confirm|alert|prompt)\s*\('))),
    );
    expect(html, contains("connect-src 'none'"));
    expect(html, isNot(matches(RegExp(r'(?:src|href)="https?://'))));
    final String controller = File('${root}game.js').readAsStringSync();
    for (final String event in <String>[
      'pointerdown',
      'pointerup',
      'pointercancel',
      'lostpointercapture',
    ]) {
      expect(controller, contains(event));
    }
    expect(controller, contains('showModal'));
    expect(controller, contains('requestMode(mode, true)'));
    expect(controller, contains('localStorage'));
    expect(controller, contains('保存失败'));
  });

  test('实际帧循环、数学步进、暂停、合成音频与本地AI接线存在', () {
    final String model = File('${root}model.js').readAsStringSync();
    final String controller = File('${root}game.js').readAsStringSync();
    expect(controller, contains('new Rules.Game('));
    expect(controller, contains('new THREE.WebGLRenderer('));
    expect(controller, contains('new THREE.PerspectiveCamera('));
    expect(controller, contains('new THREE.OrthographicCamera('));
    expect(controller, contains('requestAnimationFrame(frame)'));
    expect(controller, contains('cancelAnimationFrame(frameId)'));
    expect(controller, contains('game.step(dt)'));
    expect(controller, contains('Rules.RULES.maxDt'));
    expect(controller, contains("game.hold(direction"));
    expect(controller, contains('game.requestStrike(lane)'));
    for (final String lifecycle in <String>[
      'visibilitychange',
      'pagehide',
      'blur',
    ]) {
      expect(controller, contains(lifecycle));
    }
    expect(controller, contains('suspendForBackground'));
    expect(controller, contains('AudioContext'));
    expect(controller, contains("muted = !muted"));
    expect(controller, contains("event.type === 'hit'"));
    expect(
      controller,
      contains('slashFx.ledger.warn(event, event.generation)'),
    );
    expect(controller, contains('slashFx.ledger.hit(event)'));
    expect(controller, contains('game.requestStrike(lane)'));
    expect(controller, contains('AI豆腐'));
    expect(model, contains('local_scripted_ai'));
    expect(model, contains("this.mode === 'chef'"));
    expect(model, contains('fresh_round_required'));
    expect(model, contains('_advanceAI'));
    expect(model, contains('RULES.warning'));
    expect(
      model,
      isNot(contains('requestAnimationFrame')),
      reason: '纯规则模型不应被渲染帧钟驱动',
    );
  });
}
