'use strict';
// Pure triangle and presentation seam checks. No browser, packages, assets, or network.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ROOT = path.resolve(__dirname, '..');
const fx = require(path.join(ROOT, 'assets/games/tofu_dodge/slash_fx.js'));
const rules = require(path.join(ROOT, 'assets/games/tofu_dodge/model.js'));
let passed = 0;
function test(name, run) { run(); passed += 1; console.log('ok ' + passed + ' - ' + name); }
const add = (a, b) => a.map((v, i) => v + b[i]);
const sub = (a, b) => a.map((v, i) => v - b[i]);
const dot = (a, b) => a.reduce((v, n, i) => v + n * b[i], 0);
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
function tri(a, b, c, normal) {
  const n = normal || cross(sub(b, a), sub(c, a));
  const length = Math.hypot.apply(null, n);
  return [a, b, c].map(p => ({ p, n: n.map(v => v / length) }));
}
function cube(size, center) {
  const c = center || [0, 0, 0]; const h = size / 2;
  const v = [[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1],
    [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]].map(p => add(c, p.map(n => n * h)));
  return [[0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7], [0, 1, 5], [0, 5, 4],
    [3, 7, 6], [3, 6, 2], [0, 7, 3], [0, 4, 7], [1, 2, 6], [1, 6, 5]].map(f => tri(...f.map(i => v[i])));
}
function sphere(radius, rings, segments) {
  const vertices = [];
  for (let y = 0; y <= rings; y += 1) for (let x = 0; x <= segments; x += 1) {
    const theta = y / rings * Math.PI; const phi = x / segments * Math.PI * 2;
    vertices.push([Math.sin(theta) * Math.cos(phi) * radius, Math.cos(theta) * radius, Math.sin(theta) * Math.sin(phi) * radius]);
  }
  const triangles = [];
  for (let y = 0; y < rings; y += 1) for (let x = 0; x < segments; x += 1) {
    const a = y * (segments + 1) + x; const b = a + segments + 1;
    triangles.push(tri(vertices[a], vertices[a + 1], vertices[b]));
    triangles.push(tri(vertices[a + 1], vertices[b + 1], vertices[b]));
  }
  return triangles;
}
function volume(triangles) {
  return Math.abs(triangles.reduce((sum, t) => sum + dot(t[0].p, cross(t[1].p, t[2].p)) / 6, 0));
}
function assertFiniteAndUnit(part, normal) {
  [...part.tris, ...part.cap].forEach(t => { assert.equal(t.length, 3); t.forEach(v => {
    v.p.forEach(n => assert.ok(Number.isFinite(n)));
    v.n.forEach(n => assert.ok(Number.isFinite(n)));
    assert.ok(Math.abs(Math.hypot.apply(null, v.n) - 1) < 1e-5);
  }); });
  if (part.cap.length) {
    const n = cross(sub(part.cap[0][1].p, part.cap[0][0].p), sub(part.cap[0][2].p, part.cap[0][0].p));
    assert.ok(dot(n, normal) > 0);
    part.cap.forEach(t => t.forEach(v => assert.ok(Math.abs(dot(v.p, normal) - v.offset) < 1e-5)));
  }
}
const original = cube(2);
const serialized = JSON.stringify(original);
const center = fx.clipTriangles(original, [0, 0, 1], 0);

test('01 center cut clips a solid cube into two nonempty finite volume-preserving parts', function () {
  assert.ok(center && center.negative.length && center.positive.length);
  assert.ok(center.negativeCap.length >= 4 && center.positiveCap.length >= 4);
  assert.equal(JSON.stringify(original), serialized, 'input geometry is untouched before/after clipping');
  assert.ok(Math.abs(volume(center.negative) + volume(center.negativeCap) +
    volume(center.positive) + volume(center.positiveCap) - volume(original)) < 1e-8);
  const negative = { tris: center.negative, cap: center.negativeCap };
  const positive = { tris: center.positive, cap: center.positiveCap };
  negative.cap.forEach(t => t.forEach(v => { v.offset = 0; }));
  positive.cap.forEach(t => t.forEach(v => { v.offset = 0; }));
  assertFiniteAndUnit(negative, [0, 0, -1]); assertFiniteAndUnit(positive, [0, 0, 1]);
});

test('02 center face has a closed, consistently wound manifold cap topology', function () {
  const edges = new Map();
  center.positiveCap.forEach(t => {
    const keys = t.map(v => v.p.map(x => Math.round(x * 1e6)).join(','));
    for (let i = 0; i < 3; i += 1) {
      const a = keys[i]; const b = keys[(i + 1) % 3]; const k = [a, b].sort().join('|');
      const edge = edges.get(k) || { count: 0, sign: 0 }; edge.count += 1; edge.sign += a < b ? 1 : -1; edges.set(k, edge);
    }
  });
  assert.equal(edges.size, center.positiveCap.length * 2, 'collinear boundary vertices share both edges');
  assert.equal(Math.abs(center.positiveCap.reduce((sum, t) => sum +
    cross(sub(t[1].p, t[0].p), sub(t[2].p, t[0].p))[2] / 2, 0)), 4);
  let perimeter = 0;
  edges.forEach(edge => {
    if (edge.count === 1) { perimeter += 1; assert.equal(Math.abs(edge.sign), 1); }
    else { assert.equal(edge.count, 2); assert.equal(edge.sign, 0, 'internal fan spokes must oppose'); }
  });
  assert.equal(perimeter, center.positiveCap.length, 'only the exterior perimeter is open');
});

test('03 non-center plane obeys the supplied cut offset and independent interior normals', function () {
  const split = fx.clipTriangles(original, [1, 0, 0], 0.4);
  assert.ok(split);
  [...split.negative, ...split.positive].flat().forEach(v => assert.ok(v.p[0] >= -1.000001 && v.p[0] <= 1.000001));
  split.negative.flat().forEach(v => assert.ok(v.p[0] <= 0.400001));
  split.positive.flat().forEach(v => assert.ok(v.p[0] >= 0.399999));
  split.negativeCap.flat().forEach(v => assert.ok(Math.abs(v.p[0] - 0.4) < 1e-7));
  assert.ok(split.negativeCap[0][0].n[0] < 0 && split.positiveCap[0][0].n[0] > 0);
});

test('04 a plane beyond a ball and a tangent plane do not invent separation', function () {
  assert.equal(fx.clipTriangles(sphere(0.5, 8, 12), [1, 0, 0], 0.6), null);
  assert.equal(fx.clipTriangles(sphere(0.5, 8, 12), [1, 0, 0], 0.5), null);
  const inside = fx.clipTriangles(sphere(0.5, 8, 12), [1, 0, 0], 0);
  assert.ok(inside && inside.negative.length > 20 && inside.positive.length > 20);
});

test('05 a real model hit after a warning cuts once; a miss creates no geometry or qi', function () {
  const ledger = new fx.CutLedger(); const game = new rules.Game({ autoKnives: false, seed: 1 }); game.start('tofu');
  for (let t = 0; t < 1.22; t += 0.01) game.step(0.01);
  const queued = game.requestStrike(1).attack;
  game.drainEvents().forEach(event => { if (event.type === 'warning') ledger.warn(event, game.generation); });
  for (let i = 0; i < 14; i += 1) game.step(0.05);
  const impacts = game.drainEvents().filter(event => event.type === 'hit');
  assert.equal(impacts.length, 1);
  const hit = ledger.hit(impacts[0]); assert.equal(hit.id, queued.id); assert.equal(hit.hp, 3);
  assert.equal(ledger.hit(impacts[0]), null, 'duplicate drain cannot chop twice');
  assert.equal(fx.qiEnvelope(-0.001).core, 0); assert.equal(fx.qiEnvelope(0.201).core, 0);
});

test('06 warning-only miss is empty, stale generation cannot resolve a future round', function () {
  const ledger = new fx.CutLedger();
  ledger.warn({ id: '1:9', xs: [0], z: 3, width: 1, depth: 1 }, 1);
  assert.equal(ledger.hit({ id: 'missing', x: 0, z: 3, hp: 3, generation: 1 }), null);
  assert.equal(ledger.hit({ id: '1:9', x: 0, z: 3, hp: 3, generation: 2 }), null);
  ledger.reset(2); assert.equal(ledger.blade('1:9'), null);
  assert.equal(ledger.pending.size, 0); assert.equal(ledger.done.size, 0);
});

test('07 short sharp qi expires; bounded physical separation has a reduced-motion equivalent', function () {
  assert.ok(fx.qiEnvelope(0).core > 0.9); assert.ok(fx.qiEnvelope(0.015).halo < 0.13);
  assert.ok(fx.qiEnvelope(0.1).gap > 0 && fx.qiEnvelope(0.1).gap < 0.26);
  assert.equal(fx.qiEnvelope(1).core, 0); assert.equal(fx.qiEnvelope(1).gap, 0);
  for (let i = 0; i <= 500; i += 1) assert.ok(Number.isFinite(fx.qiEnvelope(i / 1000).core));
});

test('08 local HTML loads the original helper in the required order; game has model-event-only seam', function () {
  const html = fs.readFileSync(path.join(ROOT, 'assets/games/tofu_dodge/index.html'), 'utf8');
  const model = html.indexOf('src="model.js"'); const slash = html.indexOf('src="slash_fx.js"'); const game = html.indexOf('src="game.js"');
  assert.ok(model >= 0 && model < slash && slash < game);
  const source = fs.readFileSync(path.join(ROOT, 'assets/games/tofu_dodge/game.js'), 'utf8');
  assert.match(source, /if \(event\.type === 'hit'\)/);
  assert.match(source, /slashFx\.ledger\.hit\(event\)/);
  const browser = {}; vm.runInNewContext(fs.readFileSync(path.join(ROOT, 'assets/games/tofu_dodge/slash_fx.js'), 'utf8'), browser);
  assert.equal(typeof browser.MossTofuSlash.clipTriangles, 'function');
  assert.equal(typeof browser.MossTofuSlash.incomingTrajectory, 'function');
});
test('09 reset releases owned fragment geometries and removes their owning groups', function () {
  let disposed = 0; let removed = 0;
  const geometry = { dispose: () => { disposed += 1; } };
  const part = { group: { children: [{ geometry }, { geometry }] } };
  const live = Object.create(fx.Presentation.prototype);
  live.parts = [part]; live.qi = [{ age: 0, group: { visible: true } }]; live.ledger = new fx.CutLedger(); live.flight = [];
  live.tofuGroup = { remove: group => { assert.equal(group, part.group); removed += 1; } };
  live.reset(7);
  assert.equal(disposed, 2); assert.equal(removed, 1); assert.equal(live.parts.length, 0);
  assert.equal(live.ledger.round, 7); assert.equal(live.qi[0].group.visible, false);
  const bounded = Object.create(fx.Presentation.prototype); bounded.parts = Array(16).fill({}); bounded.failed = false;
  assert.equal(bounded.cut({}), false, 'fragment budget is an explicit bound');
});

test('10 contact focus is bounded, returns home, and respects reduced motion', function () {
  assert.equal(fx.focusEnvelope(-1), 0); assert.equal(fx.focusEnvelope(0), 0);
  assert.ok(fx.focusEnvelope(0.18) > 0.98); assert.ok(fx.focusEnvelope(0.50) > 0 && fx.focusEnvelope(0.50) < 1);
  assert.equal(fx.focusEnvelope(0.70), 0); assert.equal(fx.focusEnvelope(0.18, true), 0);
  for (let i = 0; i <= 100; i += 1) assert.ok(fx.focusEnvelope(i / 100) >= 0 && fx.focusEnvelope(i / 100) <= 1);
});
test('11 incoming trajectory grows from chef to exact lane, stays finite and ends at strike', function () {
  const attack = { xs: [-2], targetZ: 2.25 };
  const atZero = fx.incomingTrajectory(attack, 0);
  assert.deepEqual(atZero.origin, [0, 1.25, -5.02]); assert.equal(atZero.length, 0);
  const middle = fx.incomingTrajectory(attack, 0.5);
  assert.ok(middle.tip[2] > atZero.tip[2] && middle.tip[2] < 2.25);
  assert.ok(middle.length > 0 && middle.length < Math.hypot(2, 0.71, 7.27));
  const end = fx.incomingTrajectory(attack, 1);
  assert.deepEqual(end.tip, [-2, 0.54, 2.25]);
  const trailFraction = (1 - 0.20) ** 2 * (3 - 2 * (1 - 0.20));
  assert.ok(Math.abs(end.length - (1 - trailFraction) * Math.hypot(-2, 0.54 - 1.25, 2.25 + 5.02)) < 1e-9);
  for (let i = -10; i < 30; i += 1) {
    const point = fx.incomingTrajectory({ xs: [0], targetZ: -5.02 }, i / 20);
    [...point.origin, ...point.tip, ...point.tail, ...point.direction].forEach(value => assert.ok(Number.isFinite(value)));
    assert.ok(point.tip[2] <= 2.25 && point.length >= 0);
  }
  const invalid = fx.incomingTrajectory({ xs: [0], targetZ: -5.02 }, NaN);
  assert.equal(invalid.length, 0, 'degenerate source and invalid progress are not NaN');
});

test('12 trajectory evaluation alone cannot change model HP or score during an unresolved warning', function () {
  const game = new rules.Game({ autoKnives: false, seed: 51941 }); game.start('tofu');
  for (let i = 0; i < 26; i += 1) game.step(0.05);
  const queued = game.requestStrike(1).attack; const before = game.snapshot();
  const ray = fx.incomingTrajectory(queued, 1);
  assert.deepEqual(ray.tip, [queued.xs[0], 0.54, queued.z]);
  const after = game.snapshot();
  assert.equal(after.hp, before.hp); assert.equal(after.score, before.score); assert.equal(after.hits, 0);
  assert.equal(ray.hp, undefined, 'visual geometry has no damage payload');
  const generic = JSON.stringify(queued);
  fx.incomingTrajectory(queued, 0.5); assert.equal(JSON.stringify(queued), generic, 'warning data is not mutated');
});
console.log('\nPassed ' + passed + ' geometry/event checks with Node ' + process.version + '.');
console.log('These validate the pure seam, not visible materials, audio output, or phone GPU performance.');
