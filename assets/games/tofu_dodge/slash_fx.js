/* Local, original blade-contact presentation. Geometry tests need no THREE or DOM. */
(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.MossTofuSlash = api;
}(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';
  const EPS = 1e-7;
  const add = (a, b) => a.map((v, i) => v + b[i]);
  const sub = (a, b) => a.map((v, i) => v - b[i]);
  const mul = (a, k) => a.map(v => v * k);
  const dot = (a, b) => a.reduce((sum, v, i) => sum + v * b[i], 0);
  const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  const unit = a => mul(a, 1 / Math.max(EPS, Math.hypot.apply(null, a)));
  const key = p => p.map(v => Math.round(v * 1e6)).join(',');
  const point = p => ({ p: p.p.slice(), n: p.n.slice() });

  /** Split a closed, outward-wound triangle soup against dot(p,n)=offset. */
  function clipTriangles(triangles, normal, offset) {
    const n = unit(normal);
    let low = Infinity; let high = -Infinity;
    triangles.forEach(tri => tri.forEach(v => {
      const d = dot(v.p, n) - offset; low = Math.min(low, d); high = Math.max(high, d);
    }));
    if (!(low < -EPS && high > EPS)) return null;
    const output = { negative: [], positive: [], negativeCap: [], positiveCap: [] };
    const vertices = new Map();
    function weld(v) {
      const k = key(v.p);
      if (!vertices.has(k)) vertices.set(k, point(v));
      return k;
    }
    function intersection(a, b) {
      const da = dot(a.p, n) - offset; const db = dot(b.p, n) - offset;
      const t = da / (da - db);
      return { p: add(a.p, mul(sub(b.p, a.p), t)), n: unit(add(a.n, mul(sub(b.n, a.n), t))) };
    }
    triangles.forEach(triangle => {
      [-1, 1].forEach(side => {
        const polygon = [];
        for (let i = 0; i < triangle.length; i += 1) {
          const a = triangle[i]; const b = triangle[(i + 1) % triangle.length];
          const da = (dot(a.p, n) - offset) * side; const db = (dot(b.p, n) - offset) * side;
          if (da >= -EPS) polygon.push(point(a));
          if ((da < -EPS && db > EPS) || (da > EPS && db < -EPS)) {
            polygon.push(intersection(a, b));
          }
        }
        if (polygon.length >= 3) {
          for (let i = 1; i + 1 < polygon.length; i += 1) output[side < 0 ? 'negative' : 'positive'].push([polygon[0], polygon[i], polygon[i + 1]]);
        }
        // Include intersections through an existing vertex, not just strict edge crossings.
        if (polygon.length >= 3 && triangle.some(v => Math.abs(dot(v.p, n) - offset) > EPS)) {
          for (let i = 0; i < polygon.length; i += 1) {
            const a = polygon[i]; const b = polygon[(i + 1) % polygon.length];
            if (Math.abs(dot(a.p, n) - offset) <= EPS && Math.abs(dot(b.p, n) - offset) <= EPS) { weld(a); weld(b); }
          }
        }
      });
    });
    const loop = Array.from(vertices.values());
    if (loop.length < 3) return null;
    const center = mul(loop.reduce((sum, v) => add(sum, v.p), [0, 0, 0]), 1 / loop.length);
    const u = unit(cross(Math.abs(n[1]) < 0.9 ? [0, 1, 0] : [1, 0, 0], n));
    const v = cross(n, u);
    loop.sort((a, b) => Math.atan2(dot(sub(a.p, center), v), dot(sub(a.p, center), u)) -
      Math.atan2(dot(sub(b.p, center), v), dot(sub(b.p, center), u)));
    for (let i = 0; i < loop.length; i += 1) {
      const a = loop[i]; const b = loop[(i + 1) % loop.length];
      output.positiveCap.push([{ p: center.slice(), n: n.slice() }, { p: a.p.slice(), n: n.slice() }, { p: b.p.slice(), n: n.slice() }]);
      output.negativeCap.push([{ p: center.slice(), n: mul(n, -1) }, { p: b.p.slice(), n: mul(n, -1) }, { p: a.p.slice(), n: mul(n, -1) }]);
    }
    return output;
  }

  function trianglesOf(geometry) {
    const positions = geometry.attributes.position; const normals = geometry.attributes.normal;
    const indices = geometry.index ? geometry.index.array : null;
    const length = indices ? indices.length : positions.count;
    const result = [];
    for (let i = 0; i < length; i += 3) {
      result.push([0, 1, 2].map(j => {
        const index = indices ? indices[i + j] : i + j;
        return { p: [positions.getX(index), positions.getY(index), positions.getZ(index)],
          n: normals ? [normals.getX(index), normals.getY(index), normals.getZ(index)] : [0, 1, 0] };
      }));
    }
    return result;
  }

  function makeGeometry(THREE, triangles) {
    const geometry = new THREE.BufferGeometry();
    const positions = []; const normals = [];
    triangles.forEach(tri => tri.forEach(v => { positions.push.apply(positions, v.p); normals.push.apply(normals, v.n); }));
    geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
    geometry.setAttribute('normal', new THREE.Float32BufferAttribute(normals, 3));
    const uv = [];
    for (let i = 0; i < positions.length; i += 3) uv.push(positions[i] * 2 + 0.5, positions[i + 1] * 2 + 0.5);
    geometry.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
    geometry.computeBoundingSphere();
    return geometry;
  }

  /** A warning authorizes one later hit in that round; misses never enter the ledger. */
  class CutLedger {
    constructor() { this.round = 0; this.pending = new Map(); this.done = new Set(); }
    reset(generation) { this.round = generation; this.pending.clear(); this.done.clear(); }
    warn(event, generation) {
      if (!event || !Number.isInteger(generation) || !event.id || !Array.isArray(event.xs)) return;
      if (generation !== this.round) this.reset(generation);
      this.pending.set(event.id, { id: event.id, xs: event.xs.slice(), z: event.z,
        width: event.width, depth: event.depth, targetZ: event.z, warningAt: event.warningAt, strikeAt: event.strikeAt });
    }
    hit(event) {
      if (!event || event.generation !== this.round || !this.pending.has(event.id) || this.done.has(event.id) ||
          !Number.isFinite(event.x) || !Number.isFinite(event.z) || !Number.isInteger(event.hp)) return null;
      this.done.add(event.id);
      return Object.assign(this.pending.get(event.id), { x: event.x, z: event.z, hp: event.hp });
    }
    known(id) { return this.pending.get(id) || null; }
    blade(id) {
      if (!this.done.has(id)) return null;
      return this.pending.get(id);
    }
  }

  function focusEnvelope(age, reducedMotion) {
    if (reducedMotion || !Number.isFinite(age) || age <= 0) return 0;
    const ease = t => { const x = Math.max(0, Math.min(1, t)); return x * x * (3 - 2 * x); };
    return ease(age / 0.06) * (1 - ease((age - 0.30) / 0.40));
  }

  /** Source is the existing chef station's board-facing socket; target is a warned lane. */
  function incomingTrajectory(attack, progress) {
    const f = Number.isFinite(progress) ? Math.max(0, Math.min(1, progress)) : 0;
    const tipF = f * f * (3 - 2 * f);
    const tailF = Math.max(0, f - 0.20); const tailEase = tailF * tailF * (3 - 2 * tailF);
    const origin = [0, 1.25, -5.02];
    const xs = Array.isArray(attack.xs) ? attack.xs : [];
    const x = Number.isFinite(attack.x) ? attack.x : (Number.isFinite(xs[0]) ? xs[0] : 0);
    const z = Number.isFinite(attack.targetZ) ? attack.targetZ : (Number.isFinite(attack.z) ? attack.z : origin[2]);
    const destination = [x, 0.54, z];
    const move = (t, component) => t === 0 ? origin[component] : t === 1 ? destination[component] :
      origin[component] + (destination[component] - origin[component]) * t;
    const tail = [0, 1, 2].map(i => move(tailEase, i));
    const tip = [0, 1, 2].map(i => move(tipF, i));
    const direction = tip.map((value, i) => value - tail[i]);
    const length = Math.hypot.apply(null, direction);
    return { origin, tip, tail, direction, length, tipF };
  }

  function qiEnvelope(age) {
    if (!(age >= 0) || age > 0.20) return { core: 0, halo: 0, gap: 0 };
    return { core: Math.max(0, 1 - Math.max(0, age - 0.035) / 0.165),
      halo: Math.max(0, 0.13 - age * 0.65), gap: 0.25 * (1 - Math.exp(-age * 13)) };
  }

  function poreTexture(THREE) {
    const canvas = document.createElement('canvas'); canvas.width = canvas.height = 128;
    const ctx = canvas.getContext('2d'); let seed = 81237;
    const warmth = ctx.createRadialGradient(36, 32, 3, 64, 64, 92);
    warmth.addColorStop(0, '#fffcef'); warmth.addColorStop(0.72, '#f8f5e5'); warmth.addColorStop(1, '#eee5cf');
    ctx.fillStyle = warmth; ctx.fillRect(0, 0, 128, 128);
    function random() { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 4294967296; }
    for (let i = 0; i < 240; i += 1) {
      const x = random() * 128; const y = random() * 128; const r = 0.22 + random() * 0.45;
      ctx.fillStyle = i % 5 ? 'rgba(173,149,105,.07)' : 'rgba(130,113,79,.19)';
      ctx.beginPath(); ctx.ellipse(x, y, r * 1.25, r, random() * Math.PI, 0, Math.PI * 2); ctx.fill();
    }
    for (let i = 0; i < 28; i += 1) {
      const x = random() * 128; const y = random() * 128; const radius = 0.75 + random() * 1.25;
      ctx.fillStyle = 'rgba(155,128,80,.45)';
      ctx.beginPath(); ctx.ellipse(x, y, radius, radius * 0.65, random() * Math.PI, 0, Math.PI * 2); ctx.fill();
    }
    const texture = new THREE.CanvasTexture(canvas); texture.colorSpace = THREE.SRGBColorSpace;
    texture.anisotropy = 2;
    return texture;
  }

  function Presentation(THREE, scene, tofuGroup, bodyGeometry, reducedMotion) {
    this.THREE = THREE; this.scene = scene; this.tofuGroup = tofuGroup;
    this.parts = []; this.age = 0; this.lastHit = 0;
    this.reduced = !!reducedMotion; this.failed = false; this.resources = [];
    this.ledger = new CutLedger(); this.qi = []; this.capTexture = poreTexture(THREE);
    this.outerMaterial = new THREE.MeshStandardMaterial({ color: '#e5dac0', roughness: 0.77 });
    this.capMaterial = new THREE.MeshPhysicalMaterial({ color: '#fff9e8', map: this.capTexture,
      bumpMap: this.capTexture, bumpScale: 0.011, roughness: 0.50, clearcoat: 0.24, clearcoatRoughness: 0.27 });
    this.source = trianglesOf(bodyGeometry);
    // An actual thin 3D segment from the chef socket to this attack's warned plane.
    this.flightGeometry = new THREE.CylinderGeometry(0.009, 0.009, 1, 5, 1, true);
    this.flightHaloGeometry = new THREE.CylinderGeometry(0.022, 0.022, 1, 5, 1, true);
    this.flightUp = new THREE.Vector3(0, 1, 0); this.flightDirection = new THREE.Vector3();
    this.flight = [];
    for (let i = 0; i < 4; i += 1) {
      const group = new THREE.Group(); group.visible = false; scene.add(group);
      const core = new THREE.Mesh(this.flightGeometry, new THREE.MeshBasicMaterial({ color: '#e9ffff',
        transparent: true, opacity: 0, depthWrite: false, depthTest: false, toneMapped: false }));
      const halo = new THREE.Mesh(this.flightHaloGeometry, new THREE.MeshBasicMaterial({ color: '#9edcf4',
        transparent: true, opacity: 0, depthWrite: false, depthTest: false, toneMapped: false }));
      group.add(halo); group.add(core);
      this.flight.push({ group, core, halo, from: new THREE.Vector3(), to: new THREE.Vector3() });
    }
    // A narrow tube, not a screen-facing cone: it occupies the blade's actual contact plane.
    const curve = new THREE.CatmullRomCurve3([new THREE.Vector3(-0.69, -0.10, 0),
      new THREE.Vector3(-0.3, 0.10, 0), new THREE.Vector3(0.22, 0.11, 0),
      new THREE.Vector3(0.69, -0.10, 0)]);
    this.curve = curve; this.qiGeometry = new THREE.TubeGeometry(curve, 32, 0.010, 5, false);
    this.qiHaloGeometry = new THREE.TubeGeometry(curve, 32, 0.027, 5, false);
    for (let i = 0; i < 4; i += 1) {
      const group = new THREE.Group(); group.visible = false; scene.add(group);
      const core = new THREE.Mesh(this.qiGeometry, new THREE.MeshBasicMaterial({ color: '#eaffff', transparent: true,
        opacity: 0, depthWrite: false, depthTest: false, toneMapped: false }));
      const halo = new THREE.Mesh(this.qiHaloGeometry, new THREE.MeshBasicMaterial({ color: '#9ddfff',
        transparent: true, opacity: 0, depthWrite: false, depthTest: false, toneMapped: false }));
      group.add(halo); group.add(core); this.qi.push({ group, core, halo, age: 1 });
    }
  }

  Presentation.prototype.reset = function (generation) {
    this.parts.forEach(this.disposePart, this); this.parts = []; this.age = 0; this.lastHit = 0;
    this.ledger.reset(generation || 0); this.failed = false;
    this.flight.forEach(item => { item.group.visible = false; });
    this.qi.forEach(item => { item.group.visible = false; item.age = 1; });
  };

  Presentation.prototype.disposePart = function (part) {
    part.group.children.forEach(mesh => { mesh.geometry.dispose(); });
    this.tofuGroup.remove(part.group);
  };

  Presentation.prototype.addPart = function (tris, cap, baseZ, side, baseY, rotation, yaw, baseX) {
    const group = new this.THREE.Group(); group.position.set(baseX || 0, baseY || 0.42, baseZ);
    group.rotation.x = rotation || 0; group.rotation.y = yaw || 0;
    const outside = new this.THREE.Mesh(makeGeometry(this.THREE, tris), this.outerMaterial);
    const inside = new this.THREE.Mesh(makeGeometry(this.THREE, cap), this.capMaterial);
    outside.castShadow = outside.receiveShadow = true; inside.castShadow = inside.receiveShadow = true;
    group.add(outside); group.add(inside); this.sceneAdd(group);
    this.parts.push({ group, side, baseZ, baseY: baseY || 0.42, baseX: baseX || 0, rotationBase: rotation || 0, yawBase: yaw || 0, age: 0, tris, cap });
  };

  Presentation.prototype.sceneAdd = function (group) { this.tofuGroup.add(group); };

  Presentation.prototype.cut = function (hit) {
    if (this.failed || this.parts.length >= 16) return false;
    const previous = this.parts.slice(); const next = [];
    this.parts = [];
    const initial = [{ tris: this.source, cap: [], baseZ: 0, baseY: 0.42, side: 0, age: 0 }];
    (previous.length ? previous : initial).forEach(part => {
      // The cleaver edge is across X; its swept cutting plane is vertical Z through the model hit point.
      const position = part.group ? part.group.position : { x: 0, y: part.baseY, z: part.baseZ };
      const orientation = part.group ? part.group.rotation : { x: 0, y: 0 };
      const rotation = orientation.x; const yaw = orientation.y; const roll = Math.cos(rotation);
      const normal = [-Math.sin(yaw) * roll, Math.sin(rotation), Math.cos(yaw) * roll];
      const localContact = [hit.x - this.tofuGroup.position.x - position.x,
        this.tofuGroup.position.y + 0.42 - position.y, hit.offset - position.z];
      const result = clipTriangles(part.tris, normal, dot(localContact, normal));
      if (!result) { if (part.group) this.parts.push(part); return; }
      next.push(
        { tris: result.negative, cap: result.negativeCap, baseZ: position.z, baseY: position.y, side: -1, rotation, yaw, baseX: position.x },
        { tris: result.positive, cap: result.positiveCap, baseZ: position.z, baseY: position.y, side: 1, rotation, yaw, baseX: position.x });
    });
    previous.forEach(this.disposePart, this);
    if (next.length > 16) { this.failed = true; return false; }
    next.forEach(part => this.addPart(part.tris, part.cap, part.baseZ, part.side, part.baseY, part.rotation, part.yaw, part.baseX));
    this.cameraMode = hit.mode === 'chef' ? 'chef' : 'tofu';
    this.lastHit = this.age = 0;
    const qi = this.qi.find(item => !item.group.visible) || this.qi[0];
    qi.age = 0; qi.group.visible = true; qi.group.position.set(hit.x, 0.54, hit.z);
    qi.group.scale.x = Math.max(0.65, hit.width / 1.44);
    return true;
  };

  Presentation.prototype.updateIncoming = function (state) {
    let slotIndex = 0;
    this.ledger.pending.forEach((warning, id) => {
      if (slotIndex >= this.flight.length) return;
      const strikeAt = warning.strikeAt;
      // A queued warning, not guessed collision, authorizes only this short source-to-lane flight.
      const fraction = (state.elapsed - (strikeAt - 0.18)) / 0.18;
      if (!(fraction > 0) || state.elapsed > strikeAt + 0.16 || state.generation !== this.ledger.round) return;
      const lanes = Array.isArray(warning.xs) ? warning.xs : [warning.x];
      lanes.forEach(x => {
        const slot = this.flight[slotIndex++];
        if (!slot) return;
        const beam = incomingTrajectory({ xs: [x], targetZ: warning.targetZ }, fraction);
        slot.group.visible = beam.length > 0;
        if (!slot.group.visible) return;
        slot.from.fromArray(beam.tail); slot.to.fromArray(beam.tip);
        slot.group.position.copy(slot.from).add(slot.to).multiplyScalar(0.5);
        this.flightDirection.subVectors(slot.to, slot.from).normalize();
        slot.group.quaternion.setFromUnitVectors(this.flightUp, this.flightDirection);
        slot.group.scale.set(1, beam.length, 1);
        const fade = state.elapsed <= strikeAt ? 1 : Math.max(0, 1 - (state.elapsed - strikeAt) / 0.16);
        slot.core.material.opacity = 0.92 * fade; slot.halo.material.opacity = 0.13 * fade;
      });
    });
    for (; slotIndex < this.flight.length; slotIndex += 1) this.flight[slotIndex].group.visible = false;
  };

  Presentation.prototype.update = function (dt, state) {
    if (state) this.updateIncoming(state);
    this.age += dt;
    this.parts.forEach(part => {
      part.age += dt; const env = qiEnvelope(part.age); const gap = this.reduced ? env.gap * 0.5 : env.gap;
      part.group.position.x = (part.baseX || 0) + part.side * gap * 0.8;
      part.group.position.z = part.baseZ + part.side * gap;
      part.group.position.y = Math.max(0.375, part.baseY - (this.reduced ? 0.018 : 0.045) * Math.min(1, part.age * 3));
      if (!this.reduced) {
        const settle = 1 - Math.exp(-part.age * 10);
        part.group.rotation.x = (part.rotationBase || 0) + (part.side * 0.32 - (part.rotationBase || 0)) * settle;
        const yaw = this.cameraMode === 'tofu' ? 0.34 : -part.side * 0.45;
        part.group.rotation.y = (part.yawBase || 0) + (yaw - (part.yawBase || 0)) * settle;
      }
    });
    this.qi.forEach(item => {
      item.age += dt; const env = qiEnvelope(item.age);
      item.group.visible = env.core > 0; item.core.material.opacity = env.core * 0.92; item.halo.material.opacity = env.halo;
    });
  };

  Presentation.prototype.holdResult = function () { return this.parts.length && this.age < 0.85; };
  Presentation.prototype.needsFrames = function () { return this.parts.length && this.age < 1.15; };
  Presentation.prototype.dispose = function () {
    this.flight.forEach(item => { this.scene.remove(item.group); item.core.material.dispose(); item.halo.material.dispose(); });
    this.flightGeometry.dispose(); this.flightHaloGeometry.dispose();
    this.reset(0); this.qi.forEach(item => { this.scene.remove(item.group); item.core.material.dispose(); item.halo.material.dispose(); });
    this.qiGeometry.dispose(); this.qiHaloGeometry.dispose(); this.outerMaterial.dispose(); this.capMaterial.dispose(); this.capTexture.dispose();
  };

  return { clipTriangles, trianglesOf, CutLedger, Presentation, focusEnvelope, incomingTrajectory, qiEnvelope, makeGeometry };
}));
