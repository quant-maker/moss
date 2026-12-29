/* Original procedural 2.5D presentation and local DOM input for 豆腐别跑. */
(function () {
  'use strict';

  const byId = function (id) { return document.getElementById(id); };
  const refs = {
    canvas: byId('scene'), stage: byId('stage'), intro: byId('intro-panel'), pausePanel: byId('pause-panel'),
    endPanel: byId('end-panel'), tofuMode: byId('mode-tofu'), chefMode: byId('mode-chef'),
    start: byId('start'), resume: byId('resume'), restart: byId('restart'), pauseRestart: byId('pause-restart'),
    endRestart: byId('end-restart'), endOther: byId('end-other'), pause: byId('pause'), mute: byId('mute'),
    hp: byId('hp'), score: byId('score'), seconds: byId('seconds'), eventLabel: byId('event-label'),
    eventCount: byId('event-count'), timeLeft: byId('time-left'), journey: byId('journey'),
    viewTag: byId('view-tag'), dangerTag: byId('danger-tag'), hitFlash: byId('hit-flash'),
    roleCopy: byId('role-copy'), opponent: byId('opponent-copy'), hint: byId('control-hint'),
    introCopy: byId('intro-copy'), tofuControls: byId('tofu-controls'), chefControls: byId('chef-controls'),
    left: byId('hold-left'), right: byId('hold-right'), endTitle: byId('end-title'),
    endKicker: byId('end-kicker'), endCopy: byId('end-copy'), result: byId('result-stats'),
    bestTofu: byId('best-tofu'), bestChef: byId('best-chef'), storage: byId('storage-note'),
    dialog: byId('switch-dialog'), dialogTarget: byId('switch-target'), confirm: byId('confirm-switch'),
    cancel: byId('cancel-switch'), graphicsError: byId('graphics-error'), graphicsMessage: byId('graphics-message')
  };
  if (!window.MossTofuRules) {
    refs.graphicsError.hidden = false;
    refs.graphicsMessage.textContent = '本地规则文件没有正确载入。请重新打开小游戏；没有联网下载备用资源。';
    refs.start.disabled = true;
    return;
  }

  const Rules = window.MossTofuRules;
  const game = new Rules.Game({ seed: 51941, duration: 42, lanes: 3 });
  const listeners = new AbortController();
  function on(target, type, callback, options) {
    target.addEventListener(type, callback, Object.assign({ signal: listeners.signal }, options || {}));
  }

  let renderer = null;
  let scene = null;
  let tofuCamera = null;
  let chefCamera = null;
  let activeCamera = null;
  let tofuGroup = null;
  let tofuBody = null;
  let garnish = null;
  let slashFx = null;
  let impactBlade = null;
  let visualFailed = false;
  let tailFrameId = 0;
  let previousTailAt = 0;
  const bladeItems = new Map();
  let chipMeshes = [];
  let knifePool = [];
  let particlePool = [];
  let resizeObserver = null;
  let fatal = false;
  let frameId = 0;
  let previousFrameAt = 0;
  let flashUntil = -1;
  let pendingMode = null;
  let resumeAfterDialog = false;
  let dragPointer = null;
  let savedGeneration = 0;
  let muted = false;
  let audioContext = null;
  let audioBus = null;
  const BEST_KEY = 'moss.tofu-dodge.best.v1';
  let storageAvailable = true;
  let best = Rules.copyBest(null);

  function storageNote(message, error) {
    refs.storage.textContent = message;
    refs.storage.classList.toggle('error', error === true);
  }

  try {
    const encoded = window.localStorage.getItem(BEST_KEY);
    if (encoded) best = Rules.copyBest(JSON.parse(encoded));
    storageNote(encoded ? '已读取本机最佳；不上传，也没有排行榜。' : '尚无最好成绩；完成一局后才在本机记录。', false);
  } catch (error) {
    storageAvailable = false;
    storageNote('本机存储不可用：最佳仅在当前页面内保留，无法写入设备。游戏仍可正常游玩。', true);
  }

  const audio = {
    unlock: function () {
      if (muted || fatal) return;
      try {
        if (!audioContext) {
          const Context = window.AudioContext || window.webkitAudioContext;
          if (!Context) return;
          audioContext = new Context();
          audioBus = audioContext.createGain();
          audioBus.gain.value = 0.16;
          audioBus.connect(audioContext.destination);
        }
        if (audioContext.state === 'suspended') audioContext.resume().catch(function () {});
      } catch (error) { /* Sound is optional; never block the actual toy board. */ }
    },
    note: function (frequency, duration, type, endFrequency) {
      if (muted || !audioContext || !audioBus || audioContext.state !== 'running') return;
      const now = audioContext.currentTime;
      const oscillator = audioContext.createOscillator();
      const gain = audioContext.createGain();
      oscillator.type = type || 'sine';
      oscillator.frequency.setValueAtTime(frequency, now);
      if (endFrequency) oscillator.frequency.exponentialRampToValueAtTime(endFrequency, now + duration);
      gain.gain.setValueAtTime(0.0001, now);
      gain.gain.exponentialRampToValueAtTime(0.5, now + Math.min(0.018, duration / 3));
      gain.gain.exponentialRampToValueAtTime(0.0001, now + duration);
      oscillator.connect(gain);
      gain.connect(audioBus);
      oscillator.start(now);
      oscillator.stop(now + duration + 0.02);
      oscillator.onended = function () { oscillator.disconnect(); gain.disconnect(); };
    },
    cut: function () {
      // Air-borne steel first, then a short, soft contact with the wooden board.
      this.note(1480, 0.078, 'triangle', 470);
      this.note(235, 0.055, 'sine', 160);
    },
    suspend: function () {
      if (audioContext && audioContext.state === 'running') audioContext.suspend().catch(function () {});
    }
  };

  function failGraphics(message) {
    fatal = true;
    refs.graphicsError.hidden = false;
    refs.graphicsMessage.textContent = message || '当前系统 WebView 未开启 3D 图形能力，请更新系统 WebView 或启用硬件加速后重试。';
    stopFrames();
    audio.suspend();
    syncUI();
  }

  function standard(color, roughness, metalness) {
    return new THREE.MeshStandardMaterial({ color: color, roughness: roughness === undefined ? 0.8 : roughness,
      metalness: metalness || 0 });
  }

  function addBox(parent, dimensions, position, material) {
    const result = new THREE.Mesh(new THREE.BoxGeometry(dimensions[0], dimensions[1], dimensions[2]), material);
    result.position.set(position[0], position[1], position[2]);
    result.castShadow = true;
    result.receiveShadow = true;
    parent.add(result);
    return result;
  }

  function initGraphics() {
    if (!window.THREE) {
      failGraphics('本地 3D 组件未能载入。请确认应用资源完整后重试；不会联网下载替代组件。');
      return;
    }
    try {
      renderer = new THREE.WebGLRenderer({ canvas: refs.canvas, antialias: true, alpha: false,
        powerPreference: 'low-power', preserveDrawingBuffer: true });
    } catch (error) {
      failGraphics('当前系统 WebView 未开启 3D 图形能力，请更新系统 WebView 或启用硬件加速后重试。');
      return;
    }
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.12;
    renderer.shadowMap.enabled = true;
    renderer.shadowMap.type = THREE.PCFSoftShadowMap;
    scene = new THREE.Scene();
    scene.background = new THREE.Color('#0b1114');
    scene.fog = new THREE.Fog('#0b1114', 15, 28);
    scene.add(new THREE.HemisphereLight('#e8f1ee', '#33453c', 2.0));
    const sunlight = new THREE.DirectionalLight('#fff0d4', 3.0);
    sunlight.position.set(-3, 8, 5);
    sunlight.castShadow = true;
    sunlight.shadow.mapSize.set(1024, 1024);
    sunlight.shadow.camera.left = -8;
    sunlight.shadow.camera.right = 8;
    sunlight.shadow.camera.top = 9;
    sunlight.shadow.camera.bottom = -9;
    sunlight.shadow.normalBias = 0.025;
    scene.add(sunlight);
    const rim = new THREE.DirectionalLight('#5fc8b4', 1.25);
    rim.position.set(6, 3, -7);
    scene.add(rim);

    const wood = standard('#ad8354', 0.92);
    const woodLight = standard('#c3a071', 0.92);
    const woodDark = standard('#786246', 0.94);
    const cream = standard('#eee5ca', 0.83);
    const creamSide = standard('#d8cbae', 0.87);
    const gold = standard('#d9b26a', 0.62, 0.12);
    const teal = standard('#5fc8b4', 0.72);
    addBox(scene, [25, 0.55, 25], [0, -0.65, 0], standard('#172328', 1));
    addBox(scene, [7.05, 0.3, 10.6], [0, -0.19, -0.35], woodDark);
    addBox(scene, [6.85, 0.23, 10.4], [0, -0.04, -0.35], wood);
    addBox(scene, [6.12, 0.06, 9.22], [0, 0.108, -0.22], woodLight);
    addBox(scene, [3.9, 0.08, 2.3], [-4.95, -0.29, -2.3], standard('#234640', 1));
    for (let i = 0; i < 4; i += 1) addBox(scene, [0.05, 0.02, 2.2], [-6.3 + i * 0.18, -0.235, -2.3], teal);
    for (let lane = 0; lane < game.lanes; lane += 1) {
      const strip = addBox(scene, [game.laneWidth - 0.055, 0.012, 8.65],
        [game.laneX(lane), 0.145, -0.08], lane % 2 ? woodLight : standard('#b59468', 0.94));
      strip.castShadow = false;
    }
    for (let n = 0; n < 9; n += 1) {
      addBox(scene, [0.028, 0.009, 7.8], [-3.03 + n * 0.757, 0.159, -0.18], standard('#c6a778', 1)).castShadow = false;
    }
    addBox(scene, [6.15, 0.015, 0.075], [0, 0.166, -4.5], gold).castShadow = false;
    addBox(scene, [0.08, 0.11, 10.1], [-3.32, 0.1, -0.35], woodDark);
    addBox(scene, [0.08, 0.11, 10.1], [3.32, 0.1, -0.35], woodDark);
    for (let i = 0; i < 10; i += 1) {
      const herb = new THREE.Mesh(new THREE.ConeGeometry(0.08, 0.25, 4), teal);
      herb.position.set(i % 2 ? 3.74 : -3.7, 0.22, -3.9 + i * 0.7);
      herb.rotation.z = (i % 3 - 1) * 0.45;
      herb.castShadow = true;
      scene.add(herb);
    }

    // The chef is represented by a geometric station and hat, never a humanoid body.
    const hat = new THREE.Group();
    hat.position.set(0, 0.2, -5.58);
    const brim = new THREE.Mesh(new THREE.CylinderGeometry(0.78, 0.86, 0.16, 24), creamSide);
    brim.position.y = 0.28;
    hat.add(brim);
    const band = new THREE.Mesh(new THREE.CylinderGeometry(0.57, 0.62, 0.4, 24), cream);
    band.position.y = 0.53;
    hat.add(band);
    [[-0.39, 0.91, 0], [0, 1.04, 0], [0.39, 0.91, 0]].forEach(function (position) {
      const puff = new THREE.Mesh(new THREE.SphereGeometry(0.43, 18, 12), cream);
      puff.position.set(position[0], position[1], position[2]);
      puff.scale.y = 0.8;
      hat.add(puff);
    });
    const hatBand = new THREE.Mesh(new THREE.CylinderGeometry(0.625, 0.625, 0.07, 24), gold);
    hatBand.position.y = 0.44;
    hat.add(hatBand);
    hat.traverse(function (part) { if (part.isMesh) { part.castShadow = true; part.receiveShadow = true; } });
    scene.add(hat);

    // Rounded convex volume; the exact triangles are retained for real plane clipping on a hit.
    tofuGroup = new THREE.Group();
    const width = Rules.RULES.tofuWidth; const height = 0.61; const depth = Rules.RULES.tofuDepth;
    const bevel = 0.035; const hw = width / 2; const hh = height / 2;
    const outline = new THREE.Shape();
    outline.moveTo(-hw + bevel, -hh);
    outline.lineTo(hw - bevel, -hh); outline.quadraticCurveTo(hw, -hh, hw, -hh + bevel);
    outline.lineTo(hw, hh - bevel); outline.quadraticCurveTo(hw, hh, hw - bevel, hh);
    outline.lineTo(-hw + bevel, hh); outline.quadraticCurveTo(-hw, hh, -hw, hh - bevel);
    outline.lineTo(-hw, -hh + bevel); outline.quadraticCurveTo(-hw, -hh, -hw + bevel, -hh);
    const bodyGeometry = new THREE.ExtrudeGeometry(outline, { depth: depth - bevel * 2,
      bevelEnabled: true, bevelSegments: 2, steps: 1, curveSegments: 3,
      bevelSize: bevel, bevelThickness: bevel });
    bodyGeometry.translate(0, 0, -depth / 2 + bevel);
    tofuBody = new THREE.Mesh(bodyGeometry, cream);
    tofuBody.position.y = 0.42;
    tofuBody.castShadow = true;
    tofuBody.receiveShadow = true;
    tofuGroup.add(tofuBody);
    try {
      if (window.MossTofuSlash) slashFx = new window.MossTofuSlash.Presentation(THREE, scene, tofuGroup, bodyGeometry,
        window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
    } catch (error) { slashFx = null; } // Old HP chips remain a fully local graphics fallback.
    chipMeshes = [];
    [[-1, -1], [1, -1], [-1, 1], [1, 1]].forEach(function (corner) {
      const chip = addBox(tofuGroup, [0.16, 0.13, 0.17],
        [corner[0] * 0.26, 0.735, corner[1] * 0.27], cream);
      chip.rotation.y = corner[0] * 0.08;
      chipMeshes.push(chip);
    });
    garnish = new THREE.Mesh(new THREE.ConeGeometry(0.075, 0.24, 5), teal);
    garnish.position.set(0.12, 0.87, -0.09);
    garnish.rotation.z = -0.65;
    tofuGroup.add(garnish);
    scene.add(tofuGroup);

    const bladeShape = new THREE.Shape();
    bladeShape.moveTo(-0.6, 0);
    bladeShape.lineTo(0.43, 0);
    bladeShape.lineTo(0.6, 0.13);
    bladeShape.lineTo(0.46, 0.64);
    bladeShape.lineTo(-0.6, 0.64);
    bladeShape.closePath();
    const bladeGeometry = new THREE.ExtrudeGeometry(bladeShape,
      { depth: 0.09, bevelEnabled: true, bevelSegments: 1, steps: 1, bevelSize: 0.015, bevelThickness: 0.015 });
    bladeGeometry.translate(0, 0, -0.045);
    const bladeMaterial = standard('#e8f1ee', 0.27, 0.72);
    for (let i = 0; i < 4; i += 1) {
      const knife = new THREE.Group();
      const steel = new THREE.Mesh(bladeGeometry, bladeMaterial);
      steel.castShadow = true;
      knife.add(steel);
      addBox(knife, [0.44, 0.23, 0.18], [0, 0.81, 0], woodDark);
      addBox(knife, [0.49, 0.055, 0.21], [0, 0.69, 0], gold);
      knife.visible = false;
      scene.add(knife);
      const markerMaterial = new THREE.MeshBasicMaterial({ color: '#d9b26a', transparent: true,
        opacity: 0.4, depthWrite: false, side: THREE.DoubleSide });
      const marker = new THREE.Mesh(new THREE.PlaneGeometry(1, 1), markerMaterial);
      marker.rotation.x = -Math.PI / 2;
      marker.visible = false;
      scene.add(marker);
      knifePool.push({ knife: knife, marker: marker });
    }

    const crumbGeometry = new THREE.BoxGeometry(0.037, 0.031, 0.041);
    for (let i = 0; i < 6; i += 1) {
      const mesh = new THREE.Mesh(crumbGeometry, cream);
      mesh.visible = false;
      scene.add(mesh);
      particlePool.push({ mesh: mesh, age: 0, vx: 0, vy: 0, vz: 0 });
    }
    tofuCamera = new THREE.PerspectiveCamera(42, 1, 0.1, 50);
    chefCamera = new THREE.OrthographicCamera(-5, 5, 6, -6, 0.1, 60);
    resize();
    if (window.ResizeObserver) {
      resizeObserver = new ResizeObserver(resize);
      resizeObserver.observe(refs.stage);
    }
    renderScene(game.snapshot(), 0);
  }

  function resize() {
    if (!renderer) return;
    const width = Math.max(1, refs.stage.clientWidth);
    const height = Math.max(1, refs.stage.clientHeight);
    renderer.setSize(width, height, false);
    const aspect = width / height;
    tofuCamera.aspect = aspect;
    tofuCamera.updateProjectionMatrix();
    let halfHeight = 5.5;
    let halfWidth = halfHeight * aspect;
    if (halfWidth < 3.8) { halfWidth = 3.8; halfHeight = halfWidth / aspect; }
    chefCamera.left = -halfWidth;
    chefCamera.right = halfWidth;
    chefCamera.top = halfHeight;
    chefCamera.bottom = -halfHeight;
    chefCamera.updateProjectionMatrix();
    renderScene(game.snapshot(), 0);
  }

  function clearEffects() {
    flashUntil = -1;
    refs.hitFlash.style.opacity = '0';
    impactBlade = null;
    bladeItems.clear();
    visualFailed = false;
    if (slashFx) slashFx.reset(game.generation);
    if (tofuBody) tofuBody.visible = true;
    if (garnish) garnish.visible = true;
    particlePool.forEach(function (particle) { particle.mesh.visible = false; particle.age = 0; });
    knifePool.forEach(function (item) { item.knife.visible = false; item.marker.visible = false; });
  }

  function burst(event) {
    // A few food crumbs at the cut, not a multicolor radial fireworks pool.
    particlePool.forEach(function (particle, index) {
      const side = index % 2 ? 1 : -1;
      particle.age = 0.42 + (index % 3) * 0.055;
      particle.vx = (index - 2.5) * 0.035;
      particle.vz = side * (0.18 + (index % 3) * 0.06);
      particle.vy = 0.28 + (index % 3) * 0.085;
      particle.mesh.position.set(event.x + (index - 2.5) * 0.025, 0.46, event.z);
      particle.mesh.scale.setScalar(0.7 + (index % 4) * 0.13);
      particle.mesh.visible = true;
    });
  }

  function cutFromHit(event, state) {
    if (!slashFx || visualFailed) return;
    try {
      const hit = slashFx.ledger.hit(event);
      if (!hit) return;
      if (slashFx.cut(Object.assign(hit, { offset: hit.z - state.actor.z, mode: state.mode }))) {
        const blades = bladeItems.get(hit.id) || [];
        const blade = blades.reduce(function (best, candidate) {
          return !best || Math.abs(candidate.x - hit.x) < Math.abs(best.x - hit.x) ? candidate : best;
        }, null);
        impactBlade = Object.assign({ item: blade ? blade.item : knifePool[0],
          age: Math.max(0, state.elapsed - hit.strikeAt) }, hit);
      }
    } catch (error) {
      // Never turn a presentation failure into a fake hit, altered score, or white screen.
      visualFailed = true;
      slashFx.reset(game.generation);
      impactBlade = null;
    }
  }

  function renderScene(state, dt) {
    if (!renderer || fatal) return;
    tofuGroup.position.set(state.actor.x, 0.11, state.actor.z);
    const hasCuts = !!(slashFx && !visualFailed && slashFx.parts.length);
    const focus = hasCuts ? window.MossTofuSlash.focusEnvelope(slashFx.age, slashFx.reduced) : 0;
    tofuGroup.rotation.z = hasCuts ? 0 : -state.actor.vx * 0.017;
    tofuGroup.rotation.y = hasCuts ? 0 : state.actor.vx * 0.012;
    tofuBody.visible = !hasCuts;
    garnish.visible = !hasCuts;
    chipMeshes.forEach(function (chip, index) { chip.visible = !hasCuts && index < state.hp; });
    if (state.mode === 'tofu') {
      activeCamera = tofuCamera;
      const x = state.actor.x; const z = state.actor.z;
      const mix = (home, close) => home + (close - home) * focus;
      tofuCamera.position.set(mix(x * 0.3, x + 0.75), mix(3.5, 1.64), mix(z + 4.75, z + 2.18));
      tofuCamera.lookAt(mix(x * 0.36, x), mix(0.22, 0.42), mix(z - 2.4, z - 0.05));
    } else {
      activeCamera = chefCamera;
      const tx = state.actor.x * focus;
      const ty = 0.38 * focus;
      const tz = -0.25 + (state.actor.z + 0.25) * focus;
      chefCamera.position.set(6.4 + tx, 10.5 + ty, -7.8 + tz + 0.25);
      chefCamera.lookAt(tx, ty, tz);
      chefCamera.zoom = 1 + focus * 0.95;
      chefCamera.updateProjectionMatrix();
    }
    bladeItems.clear();
    let poolIndex = 0;
    state.attacks.forEach(function (attack) {
      attack.xs.forEach(function (x) {
        const item = knifePool[poolIndex++];
        if (!item) return;
        if (!bladeItems.has(attack.id)) bladeItems.set(attack.id, []);
        bladeItems.get(attack.id).push({ item: item, x: x });
        const warningPhase = state.elapsed < attack.strikeAt;
        const fraction = warningPhase ? (state.elapsed - attack.warningAt) / (attack.strikeAt - attack.warningAt) :
          (state.elapsed - attack.strikeAt) / (attack.activeUntil - attack.strikeAt);
        const until = Math.max(0, attack.strikeAt - state.elapsed);
        const incoming = warningPhase ? Math.min(1, Math.max(0, (0.18 - until) / 0.18)) : 1;
        const y = warningPhase ? 2.4 + Math.sin(state.elapsed * 9) * 0.035 * (1 - incoming) - 2.21 * incoming * incoming * incoming :
          0.19 + Math.pow(Math.max(0, fraction - 0.30) / 0.70, 2) * 2.2;
        item.marker.visible = true;
        item.marker.position.set(x, 0.174, attack.z);
        item.marker.scale.set(attack.width, attack.depth, 1);
        item.marker.material.color.set(warningPhase ? '#d9b26a' : '#c6f2ff');
        item.marker.material.opacity = warningPhase ? 0.18 + Math.max(0, fraction) * 0.33 : 0.25;
        item.knife.visible = true;
        item.knife.position.set(x, y, attack.z);
        item.knife.scale.set(attack.width / 1.2, 1, 1);
        item.knife.rotation.z = -incoming * 0.1;
      });
    });
    for (; poolIndex < knifePool.length; poolIndex += 1) {
      knifePool[poolIndex].knife.visible = false;
      knifePool[poolIndex].marker.visible = false;
    }
    if (impactBlade && impactBlade.item) {
      impactBlade.age += dt;
      const active = impactBlade.age < 0.20;
      impactBlade.item.knife.visible = active;
      impactBlade.item.marker.visible = active;
      if (active) {
        // Keep the real blade on the event's exact plane until it has passed through the tofu.
        const rise = Math.max(0, impactBlade.age - 0.045);
        impactBlade.item.knife.position.set(impactBlade.x, 0.19 + rise * rise * 67, impactBlade.z);
        impactBlade.item.knife.rotation.z = -0.1;
        impactBlade.item.marker.material.opacity = 0.12;
      }
    }
    if (dt > 0) {
      if (slashFx) {
        try { slashFx.update(dt, state); } catch (error) { visualFailed = true; slashFx.reset(state.generation); }
      }
      particlePool.forEach(function (particle) {
        if (!particle.mesh.visible) return;
        particle.age -= dt;
        if (particle.age <= 0) { particle.mesh.visible = false; return; }
        particle.vy -= 4.8 * dt;
        particle.mesh.position.x += particle.vx * dt;
        particle.mesh.position.y = Math.max(0.19, particle.mesh.position.y + particle.vy * dt);
        particle.mesh.position.z += particle.vz * dt;
        if (particle.mesh.position.y === 0.19) { particle.vy = 0; particle.vx *= 0.85; particle.vz *= 0.85; }
        particle.mesh.rotation.x += dt * 2;
        particle.mesh.rotation.z += dt * 1.5;
      });
    }
    refs.hitFlash.style.opacity = '0';
    renderer.render(scene, activeCamera);
  }

  function updateBest() {
    refs.bestTofu.textContent = best.tofu.wins ? '豆腐最佳 · 完整 ' + best.tofu.bestIntegrity + '% · ' + best.tofu.wins + ' 次到达' : '豆腐最佳 · 尚未到达';
    refs.bestChef.textContent = '厨师最佳 · ' + best.chef.bestScore + ' 分 · 切中 ' + best.chef.bestHits;
  }

  function persistResult(state) {
    if (savedGeneration === state.generation || state.status !== 'over') return;
    savedGeneration = state.generation;
    best = Rules.selectBest(best, state.mode, game.result());
    if (storageAvailable) {
      try {
        window.localStorage.setItem(BEST_KEY, JSON.stringify(best));
        storageNote('本局真实结果已保存在本机；不上传，也没有排行榜。', false);
      } catch (error) {
        storageAvailable = false;
        storageNote('保存失败：设备存储被拒绝或已满。最佳仅在当前页面内保留，未宣称写入设备。', true);
      }
    } else {
      storageNote('无法写入本机存储：本局最佳只留在当前页面内，未保存到设备。', true);
    }
    updateBest();
  }

  function presentResult(state) {
    const result = game.result();
    const playerWon = state.mode === 'tofu' ? result.winner === 'tofu' : result.winner === 'chef';
    refs.endKicker.textContent = playerWon ? '你赢下这一局' : '本局结束 · 换个预判再来';
    if (state.mode === 'tofu') {
      refs.endTitle.textContent = result.winner === 'tofu' ? (result.integrity === 100 ? '完整到达！' : '带着小缺角，到达！') : '这次被切中了';
      refs.endCopy.textContent = result.winner === 'tofu' ? '豆腐抵达案板尽头。胜利来自实际存活，不按动画送分。' : '厨师切中了豆腐。观察金色预警，等下一局提前换道。';
    } else {
      refs.endTitle.textContent = result.winner === 'chef' ? '这套预判，切中了！' : '本地AI豆腐到达';
      refs.endCopy.textContent = result.winner === 'chef' ? '本地脚本的反应和惯性都有限，你的预判赢下了小局。' : '它躲过了这次挑战。试试瞄向正在移动的目标道，而非连续盲点。';
    }
    refs.result.textContent = (state.mode === 'tofu' ? '躲过 ' + result.dodges + ' 把刀' : '切中 ' + result.hits + ' 次') +
      ' · 得分 ' + result.score + ' · 完整度 ' + result.integrity + '%';
  }

  function syncUI() {
    const state = game.snapshot();
    const tofu = state.mode === 'tofu';
    refs.tofuMode.setAttribute('aria-pressed', String(tofu));
    refs.chefMode.setAttribute('aria-pressed', String(!tofu));
    refs.canvas.setAttribute('aria-label', tofu ? '豆腐追跑视角：三维案板，左右移动豆腐躲避金色刀道' : '厨师俯视视角：从案板另一端点击刀道，预判本地AI豆腐的移动');
    refs.viewTag.textContent = tofu ? '豆腐视角 · 你逃' : '厨师视角 · 你切';
    refs.roleCopy.textContent = tofu ? '你控制豆腐 · 躲过预警刀道' : '你手动落刀 · 预判移动方向';
    refs.opponent.textContent = tofu ? '本地脚本案板' : '本地AI豆腐';
    refs.introCopy.innerHTML = tofu ? '<strong>豆腐视角</strong>：按住左右或直接拖动，在 42 秒内躲开落刀，抵达案板尽头。金色区域与真正碰撞范围一致。' :
      '<strong>厨师视角</strong>：点击案板刀道或数字 1–3 落刀。对手是本地AI豆腐，有反应延迟和惯性，不是在线真人。切中 4 次获胜。';
    refs.start.textContent = '开始 · ' + (tofu ? '豆腐视角' : '厨师视角');
    refs.hint.textContent = tofu ? '按住移动 · ← → / A D · 也可在案板上拖动' : '点案板落刀 · 数字 1–3 · 同一把刀只结算一次';
    refs.tofuControls.hidden = !tofu;
    refs.chefControls.hidden = tofu;
    refs.hp.textContent = state.integrity + '%';
    refs.score.textContent = String(state.score);
    refs.seconds.textContent = state.status === 'ready' ? '42s' : Math.ceil(state.remaining) + 's';
    refs.timeLeft.textContent = state.status === 'ready' ? '等待开局' : state.status === 'over' ? '小局结束' : '已走 ' + Math.floor(state.progress * 100) + '%';
    refs.journey.value = Math.round(state.progress * 100);
    refs.eventLabel.textContent = tofu ? '躲过' : '切中';
    refs.eventCount.textContent = String(tofu ? state.dodges : state.hits);
    refs.dangerTag.hidden = !state.attacks.length;
    refs.pause.disabled = fatal || state.status === 'ready' || state.status === 'over';
    refs.pause.textContent = state.status === 'paused' ? '继续 P' : '暂停 P';
    refs.start.disabled = fatal;
    refs.restart.disabled = fatal;
    refs.tofuMode.disabled = fatal;
    refs.chefMode.disabled = fatal;
    refs.left.disabled = fatal || state.status !== 'running' || !tofu;
    refs.right.disabled = refs.left.disabled;
    Array.from(refs.chefControls.querySelectorAll('button')).forEach(function (button) {
      button.disabled = fatal || state.status !== 'running' || tofu || state.elapsed < state.nextManualAt;
    });
    refs.intro.hidden = state.status !== 'ready' || fatal;
    refs.pausePanel.hidden = state.status !== 'paused' || fatal || refs.dialog.open;
    refs.endPanel.hidden = state.status !== 'over' || fatal || !!(slashFx && slashFx.holdResult());
    refs.endOther.textContent = tofu ? '换当厨师' : '换当豆腐';
    if (state.status === 'over') { persistResult(state); presentResult(state); }
    updateBest();
  }

  function consumeEvents() {
    game.drainEvents().forEach(function (event) {
      if (event.generation !== game.generation) return;
      if (event.type === 'warning') {
        if (slashFx) slashFx.ledger.warn(event, event.generation);
        audio.note(295, 0.045, 'sine', 335);
      }
      if (event.type === 'hit') { cutFromHit(event, game.snapshot()); burst(event); audio.cut(); }
      if (event.type === 'dodge') audio.note(610, 0.09, 'sine', 790);
      if (event.type === 'finish') audio.note(event.winner === game.mode ? 660 : 220, 0.18, 'sine', event.winner === game.mode ? 930 : 145);
    });
  }

  function scheduleEffectTail() {
    if (!tailFrameId && !fatal && !document.hidden && slashFx && slashFx.needsFrames()) {
      tailFrameId = requestAnimationFrame(effectTail);
    }
  }

  function effectTail(now) {
    tailFrameId = 0;
    if (fatal || document.hidden || !slashFx) { previousTailAt = 0; return; }
    const raw = previousTailAt ? (now - previousTailAt) / 1000 : 0;
    previousTailAt = now;
    const dt = Number.isFinite(raw) ? Math.min(Math.max(0, raw), Rules.RULES.maxDt) : 0;
    // Presentation only: do not step, pause, resume, score, or restart the model here.
    renderScene(game.snapshot(), dt);
    syncUI();
    if (slashFx.needsFrames()) scheduleEffectTail(); else previousTailAt = 0;
  }

  function stopFrames() {
    if (frameId) cancelAnimationFrame(frameId);
    if (tailFrameId) cancelAnimationFrame(tailFrameId);
    frameId = 0; tailFrameId = 0;
    previousFrameAt = 0; previousTailAt = 0;
    game.releaseInputs();
    dragPointer = null;
  }

  function scheduleFrame() {
    if (!frameId && !fatal && game.status === 'running' && !document.hidden) frameId = requestAnimationFrame(frame);
  }

  function frame(now) {
    frameId = 0;
    if (fatal || game.status !== 'running' || document.hidden) { previousFrameAt = 0; return; }
    const raw = previousFrameAt ? (now - previousFrameAt) / 1000 : 0;
    previousFrameAt = now;
    const dt = Number.isFinite(raw) ? Math.min(Math.max(0, raw), Rules.RULES.maxDt) : 0;
    game.step(dt);
    consumeEvents();
    const state = game.snapshot();
    renderScene(state, dt);
    syncUI();
    if (state.status === 'running') scheduleFrame();
    else { previousFrameAt = 0; previousTailAt = 0; scheduleEffectTail(); }
  }

  function beginRound(mode) {
    stopFrames();
    clearEffects();
    game.start(mode);
    previousFrameAt = 0;
    audio.unlock();
    consumeEvents();
    syncUI();
    renderScene(game.snapshot(), 0);
    scheduleFrame();
    refs.canvas.focus({ preventScroll: true });
  }

  function pauseRound() {
    if (!game.pause()) return;
    stopFrames();
    audio.suspend();
    syncUI();
  }

  function resumeRound() {
    if (!game.resume()) return;
    audio.unlock();
    previousFrameAt = 0;
    syncUI();
    scheduleFrame();
  }

  function suspendForBackground() {
    stopFrames();
    if (game.status === 'running') game.pause();
    audio.suspend();
    syncUI();
  }

  function chooseMode(mode) {
    if (fatal) return;
    const response = game.requestMode(mode, false);
    if (response.requiresConfirmation) {
      pendingMode = mode;
      resumeAfterDialog = game.status === 'running';
      if (resumeAfterDialog) pauseRound();
      stopFrames();
      refs.dialogTarget.textContent = mode === 'tofu' ? '切换到豆腐视角' : '切换到厨师视角';
      refs.dialog.showModal();
      syncUI();
      refs.cancel.focus();
      return;
    }
    if (!response.changed) return;
    if (response.started === false) {
      stopFrames();
      clearEffects();
      syncUI();
      renderScene(game.snapshot(), 0);
    } else {
      // The only start() call on this branch is inside the accepted requestMode.
      stopFrames();
      clearEffects();
      audio.unlock();
      consumeEvents();
      syncUI();
      renderScene(game.snapshot(), 0);
      scheduleFrame();
    }
  }

  function confirmModeSwitch() {
    if (!pendingMode) return;
    const mode = pendingMode;
    pendingMode = null;
    resumeAfterDialog = false;
    refs.dialog.close();
    stopFrames();
    clearEffects();
    game.requestMode(mode, true); // Confirmed in our HTML dialog; this starts exactly one fresh round.
    audio.unlock();
    consumeEvents();
    syncUI();
    renderScene(game.snapshot(), 0);
    scheduleFrame();
  }

  function cancelModeSwitch() {
    if (refs.dialog.open) refs.dialog.close();
  }

  function strike(lane) {
    if (fatal || game.mode !== 'chef' || game.status !== 'running') return;
    audio.unlock();
    const result = game.requestStrike(lane);
    if (result.ok) { consumeEvents(); renderScene(game.snapshot(), 0); syncUI(); }
  }

  const raycaster = window.THREE ? new THREE.Raycaster() : null;
  const pointerVector = window.THREE ? new THREE.Vector2() : null;
  const boardPlane = window.THREE ? new THREE.Plane(new THREE.Vector3(0, 1, 0), 0) : null;
  const intersection = window.THREE ? new THREE.Vector3() : null;
  function pointerToBoard(event) {
    if (!renderer || !activeCamera) return null;
    const rect = refs.canvas.getBoundingClientRect();
    if (!rect.width || !rect.height) return null;
    pointerVector.set((event.clientX - rect.left) / rect.width * 2 - 1,
      -((event.clientY - rect.top) / rect.height) * 2 + 1);
    raycaster.setFromCamera(pointerVector, activeCamera);
    const point = raycaster.ray.intersectPlane(boardPlane, intersection);
    return point && Math.abs(point.z) < 5.5 && Math.abs(point.x) < 3.4 ? point : null;
  }

  function bindHold(button, direction) {
    on(button, 'pointerdown', function (event) {
      if (fatal || game.status !== 'running' || game.mode !== 'tofu') return;
      event.preventDefault();
      button.setPointerCapture(event.pointerId);
      game.hold(direction, true);
    });
    ['pointerup', 'pointercancel', 'lostpointercapture'].forEach(function (type) {
      on(button, type, function (event) {
        event.preventDefault();
        game.hold(direction, false);
        if (button.hasPointerCapture(event.pointerId)) button.releasePointerCapture(event.pointerId);
      });
    });
    on(button, 'pointerleave', function () { game.hold(direction, false); });
  }

  on(refs.tofuMode, 'click', function () { chooseMode('tofu'); });
  on(refs.chefMode, 'click', function () { chooseMode('chef'); });
  on(refs.start, 'click', function () { beginRound(game.mode); });
  on(refs.restart, 'click', function () { beginRound(game.mode); });
  on(refs.pauseRestart, 'click', function () { beginRound(game.mode); });
  on(refs.endRestart, 'click', function () { beginRound(game.mode); });
  on(refs.endOther, 'click', function () { chooseMode(game.mode === 'tofu' ? 'chef' : 'tofu'); });
  on(refs.pause, 'click', function () { if (game.status === 'paused') resumeRound(); else pauseRound(); });
  on(refs.resume, 'click', resumeRound);
  on(refs.mute, 'click', function () {
    muted = !muted;
    refs.mute.textContent = muted ? '已静音' : '声音开';
    refs.mute.setAttribute('aria-pressed', String(!muted));
    if (muted) audio.suspend(); else audio.unlock();
  });
  on(refs.confirm, 'click', confirmModeSwitch);
  on(refs.cancel, 'click', cancelModeSwitch);
  on(refs.dialog, 'close', function () {
    const shouldResume = resumeAfterDialog;
    pendingMode = null;
    resumeAfterDialog = false;
    syncUI();
    if (shouldResume) resumeRound();
  });
  bindHold(refs.left, 'left');
  bindHold(refs.right, 'right');
  Array.from(refs.chefControls.querySelectorAll('[data-lane]')).forEach(function (button) {
    on(button, 'pointerdown', function (event) {
      event.preventDefault();
      strike(Number(button.dataset.lane));
    });
    on(button, 'click', function (event) {
      if (event.detail === 0) strike(Number(button.dataset.lane));
    });
  });
  on(refs.canvas, 'pointerdown', function (event) {
    if (fatal || game.status !== 'running' || dragPointer !== null || !event.isPrimary || event.button !== 0) return;
    const point = pointerToBoard(event);
    if (!point) return;
    event.preventDefault();
    if (game.mode === 'chef') { strike(game.laneAt(point.x)); return; }
    dragPointer = event.pointerId;
    refs.canvas.setPointerCapture(event.pointerId);
    game.dragTo(point.x);
  });
  on(refs.canvas, 'pointermove', function (event) {
    if (game.mode !== 'tofu' || dragPointer !== event.pointerId) return;
    const point = pointerToBoard(event);
    if (point) game.dragTo(point.x);
  });
  ['pointerup', 'pointercancel', 'lostpointercapture'].forEach(function (type) {
    on(refs.canvas, type, function (event) {
      if (dragPointer !== event.pointerId) return;
      dragPointer = null;
      game.releaseInputs();
      if (refs.canvas.hasPointerCapture(event.pointerId)) refs.canvas.releasePointerCapture(event.pointerId);
    });
  });
  on(window, 'keydown', function (event) {
    if (refs.dialog.open || fatal) return;
    const key = event.key.toLowerCase();
    if (key === 'p' || key === 'escape') {
      if (game.status === 'running' || game.status === 'paused') {
        event.preventDefault();
        if (game.status === 'paused') resumeRound(); else pauseRound();
      }
      return;
    }
    if (game.status !== 'running' || event.ctrlKey || event.metaKey || event.altKey) return;
    if (game.mode === 'chef' && /^[1-3]$/.test(key)) { event.preventDefault(); strike(Number(key) - 1); return; }
    const direction = key === 'arrowleft' || key === 'a' ? 'left' : key === 'arrowright' || key === 'd' ? 'right' : null;
    if (direction) { event.preventDefault(); game.hold(direction, true); }
  });
  on(window, 'keyup', function (event) {
    const key = event.key.toLowerCase();
    const direction = key === 'arrowleft' || key === 'a' ? 'left' : key === 'arrowright' || key === 'd' ? 'right' : null;
    if (direction) { event.preventDefault(); game.hold(direction, false); }
  });
  on(document, 'visibilitychange', function () { if (document.hidden) suspendForBackground(); });
  on(window, 'pagehide', suspendForBackground);
  on(window, 'blur', suspendForBackground);
  on(window, 'resize', resize);
  on(refs.canvas, 'webglcontextlost', function (event) {
    event.preventDefault();
    failGraphics('3D 图形上下文已中断。请回到作品页重新打开本游戏；本局没有转成假玩的计分。');
  });

  initGraphics();
  syncUI();

  window.__mossShot = function () {
    if (!renderer || fatal) return null;
    renderer.render(scene, activeCamera);
    return refs.canvas.toDataURL('image/png');
  };
  window.MossTofu = {
    dispose: function () {
      stopFrames();
      listeners.abort();
      if (resizeObserver) resizeObserver.disconnect();
      audio.suspend();
      if (slashFx) slashFx.dispose();
      if (tofuBody) {
        tofuBody.geometry.dispose();
        if (Array.isArray(tofuBody.material)) tofuBody.material.forEach(function (m) { m.dispose(); });
        else tofuBody.material.dispose();
      }
      if (renderer) renderer.dispose();
    },
    snapshot: function () { return game.snapshot(); }
  };
}());
