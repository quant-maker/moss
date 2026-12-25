/* Original, deterministic gameplay rules. No DOM, storage, timers, or network. */
(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.MossTofuRules = api;
}(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict';

  const RULES = Object.freeze({
    duration: 42,
    lanes: 3,
    boardWidth: 6,
    boardStartZ: 4,
    boardFinishZ: -4.2,
    tofuWidth: 0.68,
    tofuDepth: 0.72,
    moveSpeed: 5.4,
    moveAcceleration: 30,
    aiSpeed: 3.45,
    aiAcceleration: 10,
    grace: 1.2,
    warning: 0.65,
    active: 0.14,
    cooldown: 0.36,
    maxHp: 4,
    maxDt: 0.05,
    eventLimit: 40
  });

  function clamp(value, min, max) {
    return Math.max(min, Math.min(max, value));
  }

  function finite(value, fallback) {
    return Number.isFinite(value) ? value : fallback;
  }

  function approach(value, target, amount) {
    if (value < target) return Math.min(value + amount, target);
    return Math.max(value - amount, target);
  }

  function copyBest(value) {
    const source = value || {};
    const tofu = source.tofu || {};
    const chef = source.chef || {};
    return {
      tofu: {
        bestIntegrity: clamp(finite(tofu.bestIntegrity, 0), 0, 100),
        bestDodges: Math.max(0, finite(tofu.bestDodges, 0)),
        wins: Math.max(0, finite(tofu.wins, 0))
      },
      chef: {
        bestScore: Math.max(0, finite(chef.bestScore, 0)),
        bestHits: Math.max(0, finite(chef.bestHits, 0)),
        wins: Math.max(0, finite(chef.wins, 0))
      }
    };
  }

  /** Pure selector: DOM storage decides whether/where this result is persisted. */
  function selectBest(previous, mode, result) {
    const next = copyBest(previous);
    if (!result || (mode !== 'tofu' && mode !== 'chef')) return next;
    if (mode === 'tofu') {
      if (result.winner === 'tofu') {
        next.tofu.wins += 1;
        next.tofu.bestIntegrity = Math.max(next.tofu.bestIntegrity, result.integrity);
      }
      next.tofu.bestDodges = Math.max(next.tofu.bestDodges, result.dodges);
    } else {
      next.chef.bestScore = Math.max(next.chef.bestScore, result.score);
      next.chef.bestHits = Math.max(next.chef.bestHits, result.hits);
      if (result.winner === 'chef') next.chef.wins += 1;
    }
    return next;
  }

  class Game {
    constructor(options) {
      const opts = options || {};
      this.mode = opts.mode === 'chef' ? 'chef' : 'tofu';
      this.lanes = opts.lanes === 5 ? 5 : RULES.lanes;
      this.duration = clamp(finite(opts.duration, RULES.duration), 2, 59);
      this.seed = (finite(opts.seed, 7351) >>> 0) || 1;
      this.autoKnives = opts.autoKnives !== false;
      this.aiEnabled = opts.ai !== false;
      this.generation = 0;
      this._events = [];
      this._buildRound();
    }

    _buildRound() {
      this._rng = this.seed;
      this.elapsed = 0;
      this.hp = RULES.maxHp;
      this.score = 0;
      this.hits = 0;
      this.dodges = 0;
      this.misses = 0;
      this.combo = 0;
      this.status = 'ready';
      this.winner = null;
      this.reason = null;
      this.attacks = [];
      this.attackSerial = 0;
      this.nextAutoAt = RULES.grace;
      this.nextManualAt = RULES.grace;
      this.actor = { x: 0, vx: 0, targetX: null };
      this.held = { left: false, right: false };
      this.aiTargetX = 0;
      this.aiThinkAt = 0.55;
      this.aiAttackId = null;
      this._events.length = 0;
    }

    start(mode) {
      if (mode === 'tofu' || mode === 'chef') this.mode = mode;
      this.generation += 1;
      this._buildRound();
      this.status = 'running';
      this._emit('start', { mode: this.mode, generation: this.generation });
      return this.snapshot();
    }

    restart() {
      return this.start(this.mode);
    }

    /**
     * A live switch never happens implicitly. The caller must show its own
     * confirmation UI, then repeat with confirmed=true for a brand-new round.
     */
    requestMode(mode, confirmed) {
      if (mode !== 'tofu' && mode !== 'chef') {
        return { ok: false, requiresConfirmation: false, reason: 'invalid_mode' };
      }
      if (mode === this.mode) {
        return { ok: true, changed: false, requiresConfirmation: false };
      }
      if (this.status === 'ready') {
        this.mode = mode;
        return { ok: true, changed: true, started: false, requiresConfirmation: false };
      }
      const live = this.status === 'running' || this.status === 'paused';
      if (live && confirmed !== true) {
        return { ok: false, requiresConfirmation: true, reason: 'fresh_round_required' };
      }
      this.start(mode);
      return { ok: true, changed: true, requiresConfirmation: false };
    }

    pause() {
      if (this.status !== 'running') return false;
      this.status = 'paused';
      this.releaseInputs();
      this._emit('pause', {});
      return true;
    }

    resume() {
      if (this.status !== 'paused') return false;
      this.releaseInputs();
      this.status = 'running';
      this._emit('resume', {});
      return true;
    }

    releaseInputs() {
      this.held.left = false;
      this.held.right = false;
      this.actor.targetX = null;
      this.actor.vx = 0;
    }

    hold(direction, pressed) {
      if (this.mode !== 'tofu' || this.status !== 'running') return false;
      const key = direction === -1 || direction === 'left' ? 'left' :
        direction === 1 || direction === 'right' ? 'right' : null;
      if (!key) return false;
      this.held[key] = pressed === true;
      if (this.held[key]) this.actor.targetX = null;
      return true;
    }

    dragTo(worldX) {
      if (this.mode !== 'tofu' || this.status !== 'running' || !Number.isFinite(worldX)) {
        return false;
      }
      this.actor.targetX = clamp(worldX, -this.actorBound, this.actorBound);
      return true;
    }

    get actorBound() {
      return RULES.boardWidth / 2 - RULES.tofuWidth / 2;
    }

    get laneWidth() {
      return RULES.boardWidth / this.lanes;
    }

    get attackWidth() {
      return this.laneWidth * 0.72;
    }

    laneX(lane) {
      return (lane - (this.lanes - 1) / 2) * this.laneWidth;
    }

    laneAt(worldX) {
      return clamp(Math.floor((finite(worldX, 0) + RULES.boardWidth / 2) / this.laneWidth),
        0, this.lanes - 1);
    }

    actorZAt(time) {
      const progress = clamp(time / this.duration, 0, 1);
      return RULES.boardStartZ + (RULES.boardFinishZ - RULES.boardStartZ) * progress;
    }

    get actorZ() {
      return this.actorZAt(this.elapsed);
    }

    /** Manual chef strike; also public for deterministic rule tests in tofu mode. */
    requestStrike(lane) {
      if (this.status !== 'running') return { ok: false, reason: 'not_running' };
      if (this.elapsed < RULES.grace) return { ok: false, reason: 'grace' };
      if (this.mode === 'chef' && this.elapsed + 1e-9 < this.nextManualAt) {
        return { ok: false, reason: 'cooldown' };
      }
      if (this.attacks.length) return { ok: false, reason: 'blade_busy' };
      const parsed = Array.isArray(lane) ? lane : [lane];
      const lanes = Array.from(new Set(parsed.filter(function (item) {
        return Number.isInteger(item) && item >= 0 && item < this.lanes;
      }, this))).sort(function (a, b) { return a - b; });
      if (!lanes.length || lanes.length > 2) return { ok: false, reason: 'invalid_lane' };
      const attack = this._createAttack(lanes, 'player');
      if (this.mode === 'chef') this.nextManualAt = attack.activeUntil + RULES.cooldown;
      return { ok: true, attack: this._attackSnapshot(attack) };
    }

    _random() {
      // xorshift32: reproducible across desktop Node and the local WebView.
      let x = this._rng >>> 0;
      x ^= x << 13;
      x ^= x >>> 17;
      x ^= x << 5;
      this._rng = x >>> 0;
      return this._rng / 4294967296;
    }

    _createAttack(lanes, source) {
      const strikeAt = this.elapsed + RULES.warning;
      const attack = {
        id: this.generation + ':' + (++this.attackSerial),
        serial: this.attackSerial,
        round: this.generation,
        lanes: lanes.slice(),
        xs: lanes.map(this.laneX, this),
        width: this.attackWidth,
        depth: 1.06,
        z: this.actorZAt(strikeAt),
        warningAt: this.elapsed,
        strikeAt: strikeAt,
        activeUntil: strikeAt + RULES.active,
        noticeAt: this.elapsed + 0.23 + this._random() * 0.14,
        source: source,
        resolved: false,
        hit: false
      };
      this.attacks.push(attack);
      this.aiAttackId = null;
      this._emit('warning', { id: attack.id, lanes: attack.lanes, xs: attack.xs,
        z: attack.z, width: attack.width, depth: attack.depth, strikeAt: strikeAt });
      return attack;
    }

    _spawnAutomaticKnife() {
      const current = this.laneAt(this.actor.x);
      let lane = current;
      const roll = this._random();
      if (roll < 0.26) lane = clamp(current + (this._random() < 0.5 ? -1 : 1), 0, this.lanes - 1);
      else if (roll < 0.47) lane = Math.floor(this._random() * this.lanes);
      this._createAttack([lane], 'board');
      this.nextAutoAt = Infinity;
    }

    _advancePlayer(dt) {
      let desired = 0;
      if (this.held.left !== this.held.right) desired = this.held.left ? -RULES.moveSpeed : RULES.moveSpeed;
      if (!this.held.left && !this.held.right && this.actor.targetX !== null) {
        const difference = this.actor.targetX - this.actor.x;
        if (Math.abs(difference) < 0.018) {
          this.actor.x = this.actor.targetX;
          this.actor.targetX = null;
        } else {
          desired = clamp(difference * 10, -RULES.moveSpeed, RULES.moveSpeed);
        }
      }
      this.actor.vx = approach(this.actor.vx, desired, RULES.moveAcceleration * dt);
      this.actor.x += this.actor.vx * dt;
      if (this.actor.x <= -this.actorBound || this.actor.x >= this.actorBound) {
        this.actor.x = clamp(this.actor.x, -this.actorBound, this.actorBound);
        this.actor.vx = 0;
        if ((this.actor.targetX < -this.actorBound) || (this.actor.targetX > this.actorBound)) {
          this.actor.targetX = null;
        }
      }
    }

    _advanceAI(dt) {
      if (!this.aiEnabled) return;
      const warning = this.attacks.find(function (attack) {
        return !attack.resolved && this.elapsed >= attack.noticeAt && this.elapsed < attack.strikeAt;
      }, this);
      if (warning && warning.id !== this.aiAttackId) {
        this.aiAttackId = warning.id;
        const predictedX = this.actor.x + this.actor.vx * (warning.strikeAt - this.elapsed);
        const threatened = warning.xs.some(function (x) {
          return Math.abs(predictedX - x) < (RULES.tofuWidth + warning.width) / 2 + 0.18;
        });
        // Not every warning causes a dodge; wrongly anticipated chef strikes remain useful.
        if (threatened) {
          const safe = [];
          for (let lane = 0; lane < this.lanes; lane += 1) {
            const x = this.laneX(lane);
            if (warning.xs.every(function (bladeX) {
              return Math.abs(x - bladeX) > (RULES.tofuWidth + warning.width) / 2 + 0.16;
            })) safe.push(x);
          }
          if (safe.length) {
            const actorX = this.actor.x;
            safe.sort(function (a, b) { return Math.abs(a - actorX) - Math.abs(b - actorX); });
            const choice = safe.length > 1 && this._random() < 0.34 ? 1 : 0;
            this.aiTargetX = safe[choice] + (this._random() - 0.5) * 0.16;
            this.aiThinkAt = this.elapsed + 0.42;
          }
        }
      } else if (!warning && this.elapsed >= this.aiThinkAt) {
        this.aiTargetX = this.laneX(Math.floor(this._random() * this.lanes)) + (this._random() - 0.5) * 0.48;
        this.aiTargetX = clamp(this.aiTargetX, -this.actorBound, this.actorBound);
        this.aiThinkAt = this.elapsed + 0.72 + this._random() * 0.68;
      }
      const difference = this.aiTargetX - this.actor.x;
      const desired = Math.abs(difference) < 0.035 ? 0 : clamp(difference * 5, -RULES.aiSpeed, RULES.aiSpeed);
      this.actor.vx = approach(this.actor.vx, desired, RULES.aiAcceleration * dt);
      this.actor.x += this.actor.vx * dt;
      if (this.actor.x <= -this.actorBound || this.actor.x >= this.actorBound) {
        this.actor.x = clamp(this.actor.x, -this.actorBound, this.actorBound);
        this.actor.vx = 0;
      }
    }

    _resolveKnives() {
      for (const attack of this.attacks) {
        if (attack.round !== this.generation || attack.resolved) continue;
        let resolved = false;
        if (this.elapsed + 1e-9 >= attack.strikeAt && this.elapsed < attack.activeUntil) {
          const xOverlap = attack.xs.some(function (x) {
            return Math.abs(this.actor.x - x) <= (RULES.tofuWidth + attack.width) / 2;
          }, this);
          const zOverlap = Math.abs(this.actorZ - attack.z) <= (RULES.tofuDepth + attack.depth) / 2;
          if (xOverlap && zOverlap) {
            attack.hit = true;
            attack.resolved = true;
            resolved = true;
            this.hp = Math.max(0, this.hp - 1);
            this.hits += 1;
            this.combo += 1;
            if (this.mode === 'chef') this.score += 100 + Math.min(3, this.combo - 1) * 25;
            this._emit('hit', { id: attack.id, x: this.actor.x, z: this.actorZ,
              hp: this.hp, score: this.score, combo: this.combo });
          }
        }
        if (!resolved && this.elapsed + 1e-9 >= attack.activeUntil) {
          attack.resolved = true;
          resolved = true;
          this.misses += 1;
          this.dodges += 1;
          this.combo = 0;
          if (this.mode === 'tofu') this.score += 20 + this.hp * 4;
          this._emit('dodge', { id: attack.id, x: this.actor.x, z: this.actorZ,
            dodges: this.dodges, score: this.score });
        }
        if (resolved) this.nextAutoAt = this.elapsed + RULES.cooldown;
      }
      this.attacks = this.attacks.filter(function (attack) { return !attack.resolved; });
      if (this.hp <= 0) this._finish('chef', 'cut');
    }

    _finish(winner, reason) {
      if (this.status === 'over') return;
      this.winner = winner;
      this.reason = reason;
      this.status = 'over';
      this.attacks.length = 0;
      this.releaseInputs();
      this._emit('finish', this.result());
    }

    step(seconds) {
      if (this.status !== 'running') return this.snapshot();
      const dt = clamp(finite(seconds, 0), 0, RULES.maxDt);
      if (dt <= 0) return this.snapshot();
      this.elapsed = Math.min(this.duration, this.elapsed + dt);
      if (this.mode === 'tofu') this._advancePlayer(dt);
      else this._advanceAI(dt);

      // The board schedules only the tofu-player mode. Chef strikes are explicit input.
      if (this.mode === 'tofu' && this.autoKnives && !this.attacks.length &&
          this.elapsed + 1e-9 >= this.nextAutoAt) this._spawnAutomaticKnife();
      this._resolveKnives();
      if (this.status === 'running' && this.elapsed + 1e-9 >= this.duration) {
        this._finish('tofu', 'arrived');
      }
      return this.snapshot();
    }

    _emit(type, detail) {
      const event = Object.assign({ type: type, at: this.elapsed, generation: this.generation }, detail);
      this._events.push(event);
      if (this._events.length > RULES.eventLimit) this._events.splice(0, this._events.length - RULES.eventLimit);
    }

    drainEvents() {
      return this._events.splice(0, this._events.length);
    }

    result() {
      return {
        mode: this.mode,
        winner: this.winner,
        reason: this.reason,
        elapsed: this.elapsed,
        integrity: Math.round(this.hp / RULES.maxHp * 100),
        score: this.score,
        hits: this.hits,
        dodges: this.dodges,
        progress: clamp(this.elapsed / this.duration, 0, 1)
      };
    }

    getScore() {
      return this.score;
    }

    _attackSnapshot(attack) {
      return {
        id: attack.id, round: attack.round, lanes: attack.lanes.slice(), xs: attack.xs.slice(),
        width: attack.width, depth: attack.depth, z: attack.z, warningAt: attack.warningAt,
        strikeAt: attack.strikeAt, activeUntil: attack.activeUntil, hit: attack.hit,
        phase: this.elapsed < attack.strikeAt ? 'warning' : 'active'
      };
    }

    snapshot() {
      return {
        version: 1,
        localOnly: true,
        mode: this.mode,
        camera: this.mode === 'tofu' ? 'tofu_chase' : 'chef_overhead',
        opponent: this.mode === 'chef' ? 'local_scripted_ai' : 'scripted_knife_board',
        status: this.status,
        generation: this.generation,
        elapsed: this.elapsed,
        duration: this.duration,
        remaining: Math.max(0, this.duration - this.elapsed),
        progress: clamp(this.elapsed / this.duration, 0, 1),
        hp: this.hp,
        integrity: Math.round(this.hp / RULES.maxHp * 100),
        score: this.score,
        hits: this.hits,
        dodges: this.dodges,
        combo: this.combo,
        winner: this.winner,
        reason: this.reason,
        lanes: this.lanes,
        actor: { x: this.actor.x, z: this.actorZ, vx: this.actor.vx,
          width: RULES.tofuWidth, depth: RULES.tofuDepth },
        held: { left: this.held.left, right: this.held.right },
        attacks: this.attacks.map(this._attackSnapshot, this),
        nextManualAt: this.nextManualAt
      };
    }
  }

  return { Game: Game, RULES: RULES, selectBest: selectBest, copyBest: copyBest };
}));
