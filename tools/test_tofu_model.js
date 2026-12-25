'use strict';

// Pure deterministic checks: no DOM emulator, packages, timers, phone, or network.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ROOT = path.resolve(__dirname, '..');
const rules = require(path.join(ROOT, 'assets/games/tofu_dodge/model.js'));
const { Game, RULES, selectBest, copyBest } = rules;
let passed = 0;

function test(name, run) {
  run();
  passed += 1;
  console.log('ok ' + passed + ' - ' + name);
}

function advance(game, seconds) {
  const count = Math.ceil(seconds / RULES.maxDt);
  for (let i = 0; i < count; i += 1) game.step(RULES.maxDt);
  return game.snapshot();
}

function ready(options) {
  const game = new Game(Object.assign({ autoKnives: false, seed: 24680 }, options));
  game.start();
  return game;
}

function pastGrace(options) {
  const game = ready(options);
  advance(game, RULES.grace + 0.01);
  return game;
}

test('01 defaults, fresh reset, distinct camera profiles and local-only opponent', function () {
  const game = new Game({ seed: 77 });
  assert.equal(game.snapshot().mode, 'tofu');
  assert.equal(game.snapshot().status, 'ready');
  assert.equal(game.snapshot().camera, 'tofu_chase');
  assert.equal(game.snapshot().localOnly, true);
  game.start('chef');
  assert.equal(game.snapshot().camera, 'chef_overhead');
  assert.equal(game.snapshot().opponent, 'local_scripted_ai');
  game.dragTo(99); // Chef input cannot secretly steer the AI.
  assert.equal(game.actor.targetX, null);
  game.hp = 1;
  game.attackSerial = 8;
  game.restart();
  const state = game.snapshot();
  assert.equal(state.hp, RULES.maxHp);
  assert.equal(state.elapsed, 0);
  assert.equal(state.attacks.length, 0);
  assert.equal(state.mode, 'chef');
  assert.equal(game.generation, 2);
});

test('02 sustained holds, clamped drag, cancellation and no stuck paused movement', function () {
  const game = ready();
  game.hold('left', true);
  advance(game, 0.2);
  assert.ok(game.actor.x < -0.4);
  game.releaseInputs();
  const stoppedX = game.actor.x;
  advance(game, 0.3);
  assert.equal(game.actor.x, stoppedX);
  game.hold('left', true);
  advance(game, 0.5);
  assert.equal(game.actor.x, -game.actorBound);
  game.releaseInputs();
  game.dragTo(Number.POSITIVE_INFINITY);
  assert.equal(game.actor.targetX, null); // Invalid drag is rejected, not clamped.
  game.dragTo(999);
  advance(game, 1.25);
  assert.equal(game.actor.x, game.actorBound);
  assert.equal(game.hold(-1, true), true);
  assert.equal(game.pause(), true);
  assert.equal(game.snapshot().held.left, false);
  advance(game, 1);
  assert.equal(game.actor.x, game.actorBound);
  assert.equal(game.resume(), true);
  advance(game, 0.2);
  assert.equal(game.actor.x, game.actorBound);
});

test('03 telegraph waits through grace and warning before its real strike', function () {
  const game = ready();
  assert.equal(game.requestStrike(1).reason, 'grace');
  advance(game, RULES.grace + 0.01);
  const queued = game.requestStrike(1);
  assert.equal(queued.ok, true);
  const warningLead = queued.attack.strikeAt - game.elapsed;
  assert.ok(Math.abs(warningLead - RULES.warning) < 1e-9);
  advance(game, 0.4);
  assert.equal(game.hp, RULES.maxHp);
  assert.equal(game.snapshot().attacks[0].phase, 'warning');
  advance(game, 0.3);
  assert.equal(game.hp, RULES.maxHp - 1);
  assert.equal(game.getScore(), 0); // A tofu hit is not a score-generating animation.
});

test('04 knife geometry and actor hitbox decrement HP exactly once per serial', function () {
  const game = pastGrace();
  const queued = game.requestStrike(1);
  advance(game, 1.1);
  const events = game.drainEvents();
  assert.equal(game.hp, RULES.maxHp - 1);
  assert.equal(game.hits, 1);
  assert.equal(events.filter(function (event) { return event.type === 'hit'; }).length, 1);
  assert.equal(events.find(function (event) { return event.type === 'hit'; }).id, queued.attack.id);
  assert.equal(game.snapshot().attacks.length, 0);
  advance(game, 1);
  assert.equal(game.hp, RULES.maxHp - 1);
});

test('05 outside the warned lane misses without damage; dodge score is event based', function () {
  const game = ready();
  advance(game, 1);
  assert.equal(game.getScore(), 0);
  advance(game, 0.21);
  assert.equal(game.requestStrike(0).ok, true);
  game.dragTo(999);
  advance(game, 1.1);
  assert.equal(game.actor.x, game.actorBound);
  assert.equal(game.hp, RULES.maxHp);
  assert.equal(game.dodges, 1);
  assert.equal(game.getScore(), 20 + RULES.maxHp * 4);
  assert.equal(game.drainEvents().filter(function (event) { return event.type === 'dodge'; }).length, 1);
});

test('06 alive timeout arrives as tofu win; depleted tofu means chef win on either side', function () {
  const survivor = ready({ duration: 2 });
  advance(survivor, 2.1);
  assert.equal(survivor.status, 'over');
  assert.equal(survivor.result().reason, 'arrived');
  assert.equal(survivor.result().winner, 'tofu');
  assert.equal(survivor.result().integrity, 100);

  const cut = pastGrace({ mode: 'chef', ai: false });
  for (let expectedHits = 1; expectedHits <= RULES.maxHp; expectedHits += 1) {
    while (cut.elapsed + 1e-9 < cut.nextManualAt) cut.step(RULES.maxDt);
    assert.equal(cut.requestStrike(1).ok, true);
    advance(cut, 0.7);
    assert.equal(cut.hits, expectedHits);
  }
  assert.equal(cut.status, 'over');
  assert.equal(cut.result().winner, 'chef');
  assert.equal(cut.result().reason, 'cut');
  assert.equal(cut.result().integrity, 0);
  assert.ok(cut.result().score > 0);
});

test('07 live role switch requires confirmation; accepted switch clears old serials', function () {
  const game = pastGrace();
  const attack = game.requestStrike(1).attack;
  const generation = game.generation;
  const denied = game.requestMode('chef', false);
  assert.equal(denied.requiresConfirmation, true);
  assert.equal(game.mode, 'tofu');
  assert.equal(game.snapshot().attacks[0].id, attack.id);
  const accepted = game.requestMode('chef', true);
  assert.equal(accepted.ok, true);
  assert.equal(game.status, 'running');
  assert.equal(game.mode, 'chef');
  assert.equal(game.elapsed, 0);
  assert.equal(game.hp, RULES.maxHp);
  assert.equal(game.attackSerial, 0);
  assert.equal(game.attacks.length, 0);
  assert.equal(game.generation, generation + 1);
  game.step(80); // Huge input is bounded per step, so no stale strike lands.
  assert.equal(game.hp, RULES.maxHp);
  assert.ok(game.elapsed <= RULES.maxDt);
  advance(game, 0.5); // A new round has no old warning left behind.
  assert.equal(game.status, 'running');
});

test('08 explicit pause and background-style held-input cancellation freeze mathematical time', function () {
  const game = ready();
  game.hold('right', true);
  advance(game, 0.55);
  const before = game.snapshot();
  assert.equal(game.pause(), true);
  advance(game, 30);
  const paused = game.snapshot();
  assert.equal(paused.elapsed, before.elapsed);
  assert.equal(paused.actor.x, before.actor.x);
  assert.equal(paused.actor.vx, 0);
  assert.equal(paused.attacks.length, before.attacks.length);
  assert.equal(game.resume(), true);
  assert.equal(game.requestStrike(1).reason, 'grace');
});

test('09 invalid and huge delta values neither NaN nor jump a live round', function () {
  const game = ready();
  game.hold('right', true);
  game.step(Number.NaN);
  game.step(-100);
  assert.equal(game.elapsed, 0);
  game.step(99999);
  assert.equal(game.elapsed, RULES.maxDt);
  assert.ok(game.actor.x <= RULES.moveSpeed * RULES.maxDt);
  game.pause();
  game.step(99999);
  assert.equal(game.elapsed, RULES.maxDt);
});

test('10 cooldown blocks spam and restart removes pending blade work', function () {
  const game = pastGrace({ mode: 'chef', ai: false });
  const first = game.requestStrike(1);
  assert.equal(first.ok, true);
  for (let i = 0; i < 30; i += 1) {
    assert.equal(game.requestStrike(0).ok, false);
    game.step(0.005);
  }
  assert.equal(game.attackSerial, 1);
  assert.equal(game.hits, 0);
  advance(game, RULES.warning + RULES.maxDt);
  assert.equal(game.hits, 1);
  const beforeGeneration = game.generation;
  game.restart();
  assert.equal(game.attackSerial, 0);
  assert.equal(game.attacks.length, 0);
  assert.equal(game.generation, beforeGeneration + 1);
  assert.equal(game.requestStrike(1).reason, 'grace');
});

test('11 seeded local AI is deterministic, finite, bounded, hittable and dodgeable', function () {
  const a = new Game({ mode: 'chef', seed: 11939 });
  const b = new Game({ mode: 'chef', seed: 11939 });
  a.start();
  b.start();
  for (let tick = 0; tick < 480; tick += 1) {
    for (const game of [a, b]) {
      const state = game.snapshot();
      if (state.status === 'running' && state.elapsed >= RULES.grace &&
          state.elapsed + 1e-9 >= state.nextManualAt && !state.attacks.length) {
        // Anticipation, not an unbounded always-hit command.
        const lane = game.laneAt(state.actor.x + state.actor.vx * RULES.warning * 0.72);
        game.requestStrike(lane);
      }
      game.step(RULES.maxDt);
      const current = game.snapshot();
      assert.ok(Math.abs(current.actor.x) <= game.actorBound + 1e-8);
      assert.ok(Math.abs(current.actor.vx) <= RULES.aiSpeed + 1e-8);
    }
    assert.deepEqual(a.snapshot(), b.snapshot());
  }
  assert.ok(a.elapsed > 0 && a.elapsed <= 24);
  assert.equal(a.hits, b.hits);
  assert.ok(a.hits > 0, 'seeded anticipation should genuinely hit the finite-reaction AI');
  assert.ok(a.dodges > 0, 'the same local AI must genuinely evade some warned strikes');
  assert.ok(a.score < 100 * 24 / RULES.warning, 'no unlimited strike score exploit');
  const noCommands = new Game({ mode: 'chef', seed: 11939 });
  noCommands.start();
  advance(noCommands, 2);
  assert.equal(noCommands.getScore(), 0);
  assert.equal(noCommands.hits, 0);
});

test('12 per-role best selector uses actual results only and never manufacture ranking', function () {
  const empty = copyBest(null);
  assert.deepEqual(empty, {
    tofu: { bestIntegrity: 0, bestDodges: 0, wins: 0 },
    chef: { bestScore: 0, bestHits: 0, wins: 0 }
  });
  const tofu = selectBest(empty, 'tofu', {
    winner: 'tofu', integrity: 75, dodges: 13, score: 100, hits: 1
  });
  assert.equal(tofu.tofu.bestIntegrity, 75);
  assert.equal(tofu.tofu.bestDodges, 13);
  assert.equal(tofu.tofu.wins, 1);
  assert.equal(tofu.chef.bestScore, 0);
  const chef = selectBest(tofu, 'chef', { winner: 'chef', integrity: 0, dodges: 1, hits: 4, score: 475 });
  assert.equal(chef.chef.bestScore, 475);
  assert.equal(chef.chef.wins, 1);
  const lower = selectBest(chef, 'chef', { winner: 'tofu', integrity: 100, dodges: 20, hits: 2, score: 200 });
  assert.equal(lower.chef.bestScore, 475);
  assert.equal(lower.chef.wins, 1);
  assert.equal(Object.keys(lower).length, 2); // Local per-role data only, no cloud field.
  assert.doesNotThrow(function () { JSON.stringify(lower); });
});

test('13 full-health arrival best and five-lane bounds use public model geometry', function () {
  const game = ready({ lanes: 5, duration: 2 });
  assert.equal(game.lanes, 5);
  assert.equal(game.laneAt(-999), 0);
  assert.equal(game.laneAt(999), 4);
  game.dragTo(-999);
  advance(game, 2.1);
  assert.equal(game.result().winner, 'tofu');
  assert.equal(game.result().integrity, 100);
  const best = selectBest(null, 'tofu', game.result());
  assert.equal(best.tofu.bestIntegrity, 100);
});

test('14 UMD loads in a browser-like global without CommonJS or eval', function () {
  const source = fs.readFileSync(path.join(ROOT, 'assets/games/tofu_dodge/model.js'), 'utf8');
  const sandbox = {};
  vm.runInNewContext(source, sandbox, { filename: 'model.js' });
  assert.equal(typeof sandbox.MossTofuRules.Game, 'function');
  const game = new sandbox.MossTofuRules.Game({ autoKnives: false });
  assert.equal(game.start().status, 'running');
});

test('15 packaged HTML is an original local 3D page, with no external resources or native dialogs', function () {
  const vendor = fs.readFileSync(path.join(ROOT, 'assets/vendor/three.min.js'), 'utf8');
  assert.match(vendor, /@license/);
  assert.match(vendor, /SPDX-License-Identifier: MIT/);
  const htmlPath = path.join(ROOT, 'assets/games/tofu_dodge/index.html');
  assert.ok(fs.existsSync(htmlPath));
  const html = fs.readFileSync(htmlPath, 'utf8');
  assert.match(html, /MOSS_THREE/);
  assert.match(html, /src="\.\.\/\.\.\/vendor\/three\.min\.js"/);
  assert.match(html, /src="model\.js"/);
  assert.match(html, /src="game\.js"/);
  assert.match(html, /豆腐视角/);
  assert.match(html, /厨师视角/);
  assert.match(html, /本地AI豆腐/);
  assert.match(html, /max-width:\s*430px/);
  assert.match(html, /@media\s*\(orientation:\s*landscape\)/);
  assert.match(html, /<dialog[^>]+id="switch-dialog"/);
  assert.doesNotMatch(html, /window\.(?:confirm|alert|prompt)\s*\(/);
  assert.doesNotMatch(html, /fetch\s*\(|XMLHttpRequest|WebSocket|postMessage/);
  const srcs = Array.from(html.matchAll(/<(?:script|img|audio|link)[^>]+(?:src|href)="([^"]+)"/g), function (match) { return match[1]; });
  assert.ok(srcs.every(function (src) { return !/^(?:https?:)?\/\//.test(src); }));
});

test('16 runtime wires pointer/keyboard, frame loop, pause lifecycle and mute control', function () {
  const game = fs.readFileSync(path.join(ROOT, 'assets/games/tofu_dodge/game.js'), 'utf8');
  const html = fs.readFileSync(path.join(ROOT, 'assets/games/tofu_dodge/index.html'), 'utf8');
  assert.match(game, /requestAnimationFrame/);
  assert.match(game, /cancelAnimationFrame/);
  assert.match(game, /visibilitychange/);
  assert.match(game, /pagehide/);
  assert.match(game, /pointercancel/);
  assert.match(html + game, /touch-action:\s*none|touchAction/);
  assert.match(game, /showModal/);
  assert.match(game, /AudioContext|webkitAudioContext/);
  assert.match(game, /localStorage/);
  assert.doesNotMatch(game, /\bfetch\s*\(|XMLHttpRequest|WebSocket|postMessage/);
});

console.log('\nPassed ' + passed + ' focused checks with Node ' + process.version + '.');
console.log('These are deterministic model/source checks, not actual touch UI or phone WebGL performance tests.');
