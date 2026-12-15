import 'dart:convert';

import 'package:drift/drift.dart' as dr;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'db_conn.dart';
import 'digest.dart' show FactDraft;
import 'graph.dart';
import 'scoring.dart';
import 'timeline.dart';

export 'scoring.dart' show quantizeVector, cosineInt8, cosine;

/// 某天零点的毫秒时间戳。
int dayStartMs(DateTime t) => DateTime(t.year, t.month, t.day).millisecondsSinceEpoch;

/// 记忆的唯一入口：事实、情景、检索、旧数据迁移。
///
/// 设计原则（见 docs/memory-design.md）：
///  - 只压增量，绝不重写历史
///  - 衰减只降权重，不删数据
///  - 事实带双时间（firstSeen / lastSeen）与重要度
class MemoryStore {
  final MemoryDb db;

  MemoryStore(this.db);

  static Future<MemoryStore> open() async {
    final store = MemoryStore(await openMemoryDb());
    await store._migrateLegacy();
    return store;
  }

  Future<void> close() => db.close();

  // ---------------------------------------------------------------- 事实

  Future<List<Fact>> facts({bool includeInvalidated = false}) {
    final q = db.select(db.facts);
    if (!includeInvalidated) q.where((t) => t.invalidatedAt.isNull());
    q.orderBy([
      (t) => dr.OrderingTerm(expression: t.importance, mode: dr.OrderingMode.desc),
      (t) => dr.OrderingTerm(expression: t.lastSeen, mode: dr.OrderingMode.desc),
    ]);
    return q.get();
  }

  Future<int> factCount() async {
    final c = db.facts.id.count();
    final row = await (db.selectOnly(db.facts)..addColumns([c])).getSingle();
    return row.read(c) ?? 0;
  }

  /// 稳定注入用：按 重要度 × 新鲜度 取，字符预算封顶。
  /// 标了 `localOnly` 的事实一律不进 prompt（敏感内容只留在本机）。
  Future<String> factsPrompt({int maxChars = 1200}) async {
    final all = (await facts()).where((f) => !f.localOnly).toList();
    if (all.isEmpty) return '';
    final now = DateTime.now();
    final scored = all
        .map((f) => MapEntry(
              f,
              0.7 * (f.importance / 5.0) +
                  0.3 * recencyScore(DateTime.fromMillisecondsSinceEpoch(f.lastSeen), now),
            ))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final lines = <String>[];
    var used = 0;
    for (final e in scored) {
      final line = '- ${e.key.content}';
      if (used + line.length <= maxChars) {
        lines.add(line);
        used += line.length + 1;
        continue;
      }
      // 一条超长的事实跳过就好，别让它在预算边缘把后面短的全挤掉。
      if (used == 0 && maxChars > 8) {
        lines.add('${line.substring(0, maxChars - 2)}…');
        used = maxChars;
        break;
      }
    }
    if (lines.isEmpty) return '';
    return '你记得关于主人的这些事（长期记忆，自然使用，不要逐条复述）：\n${lines.join('\n')}';
  }

  Future<void> addFact(
    String text, {
    int importance = 3,
    bool localOnly = false,
    String? subject,
    String? predicate,
    String? object,
  }) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.into(db.facts).insert(
          FactsCompanion.insert(
            content: t,
            subject: dr.Value(_clean(subject)),
            predicate: dr.Value(_clean(predicate)),
            object: dr.Value(_clean(object)),
            importance: dr.Value(importance),
            firstSeen: now,
            lastSeen: now,
            localOnly: dr.Value(localOnly),
          ),
        );
  }

  static String? _clean(String? s) {
    final t = (s ?? '').trim();
    return t.isEmpty ? null : t;
  }

  Future<void> updateFactText(int id, String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    await (db.update(db.facts)..where((f) => f.id.equals(id))).write(
      FactsCompanion(
        content: dr.Value(t),
        lastSeen: dr.Value(DateTime.now().millisecondsSinceEpoch),
        hitCount: dr.Value(1),
      ),
    );
  }

  Future<void> deleteFact(int id) async {
    await (db.delete(db.facts)..where((f) => f.id.equals(id))).go();
  }

  /// 合并新抽取出来的事实：重复的只加权重，不新增行。
  /// 超出 [maxRows] 时按「重要度 × 新鲜度」淘汰分数最低的，而不是 FIFO。
  Future<void> mergeFacts(
    Iterable<String> incoming, {
    int maxRows = 200,
    bool localOnly = false,
  }) =>
      mergeFactDrafts(
        incoming.map(FactDraft.new),
        maxRows: maxRows,
        localOnly: localOnly,
      );

  /// 带主谓宾的合并：命中旧条目时顺手把三元结构补上（老数据都是纯文本）。
  Future<void> mergeFactDrafts(
    Iterable<FactDraft> incoming, {
    int maxRows = 200,
    bool localOnly = false,
  }) async {
    final existing = await facts();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final draft in incoming) {
      final t = draft.text.trim();
      if (t.isEmpty) continue;
      Fact? hit;
      for (final f in existing) {
        if (f.content == t ||
            (f.content.length > 8 && t.length > 8 && (f.content.contains(t) || t.contains(f.content)))) {
          hit = f;
          break;
        }
      }
      if (hit == null) {
        final id = await db.into(db.facts).insert(
              FactsCompanion.insert(
                content: t,
                subject: dr.Value(_clean(draft.subject)),
                predicate: dr.Value(_clean(draft.predicate)),
                object: dr.Value(_clean(draft.object)),
                importance: const dr.Value(3),
                firstSeen: now,
                lastSeen: now,
                localOnly: dr.Value(localOnly),
              ),
            );
        existing.add(await (db.select(db.facts)..where((f) => f.id.equals(id))).getSingle());
      } else {
        await (db.update(db.facts)..where((f) => f.id.equals(hit!.id))).write(
          FactsCompanion(
            hitCount: dr.Value(hit.hitCount + 1),
            lastSeen: dr.Value(now),
            importance: dr.Value((hit.importance + 1).clamp(1, 5)),
            // 旧条目第一次被标成敏感时也要落库，否则它还会从 prompt 里漏出去。
            localOnly: dr.Value(hit.localOnly || localOnly),
            // 旧的纯文本条目第一次拿到结构时补上，已有的不覆盖。
            subject: hit.subject == null ? dr.Value(_clean(draft.subject)) : const dr.Value.absent(),
            predicate: hit.predicate == null ? dr.Value(_clean(draft.predicate)) : const dr.Value.absent(),
            object: hit.object == null ? dr.Value(_clean(draft.object)) : const dr.Value.absent(),
          ),
        );
      }
    }
    await _evictFacts(maxRows);
  }

  Future<void> _evictFacts(int maxRows) async {
    final all = await facts();
    if (all.length <= maxRows) return;
    final now = DateTime.now();
    final ranked = all.toList()
      ..sort((a, b) {
        double s(Fact f) =>
            (f.importance / 5.0) *
            recencyScore(DateTime.fromMillisecondsSinceEpoch(f.lastSeen), now);
        return s(a).compareTo(s(b));
      });
    final drop = all.length - maxRows;
    for (var i = 0; i < drop; i++) {
      // 只标失效，不 DELETE：事实是可以被「翻案」的，删了就再也导不出来。
      await invalidateFact(ranked[i].id, at: now);
    }
  }

  // ---------------------------------------------------------------- 情景

  /// 情景条数。默认只数还在参与回忆的（weight > 0）；被扫进冷宫的不算。
  Future<int> episodeCount({bool includeArchived = false}) async {
    final c = db.episodes.id.count();
    final q = db.selectOnly(db.episodes)..addColumns([c]);
    if (!includeArchived) q.where(db.episodes.weight.isBiggerThanValue(0));
    final row = await q.getSingle();
    return row.read(c) ?? 0;
  }

  Future<int> addEpisode({
    DateTime? at,
    String? title,
    required String body,
    List<double>? vector,
    int importance = 3,
    String? rawRef,
    String? place,
    String? session,
    bool localOnly = false,
    int? localOnlyOverride,
  }) async {
    final text = body.trim();
    if (text.isEmpty) return 0;
    final when = at ?? DateTime.now();
    final vec = (vector == null || vector.isEmpty) ? null : quantizeVector(unitVector(vector));
    return db.into(db.episodes).insert(
          EpisodesCompanion.insert(
            at: when.millisecondsSinceEpoch,
            title: (title == null || title.trim().isEmpty)
                ? text.substring(0, text.length < 24 ? text.length : 24)
                : title.trim(),
            body: text,
            session: dr.Value(session),
            place: dr.Value(place),
            rawRef: dr.Value(rawRef),
            weight: dr.Value((importance / 5.0).clamp(0.2, 1.0)),
            vec: dr.Value(vec),
            vecDims: dr.Value(vec?.length ?? 0),
            localOnly: dr.Value(localOnly),
          ),
        );
  }

  /// 今天的最后 [count] 条摘要，常驻在 prompt 里。
  /// 敏感（localOnly）和被扫进冷宫的不进来：前者不许外发，后者已经没有回忆价值。
  Future<String> recentDigest({DateTime? now, int count = 2}) async {
    final n = now ?? DateTime.now();
    final start = DateTime(n.year, n.month, n.day).millisecondsSinceEpoch;
    final rows = await (db.select(db.episodes)
          ..where((e) =>
              e.at.isBiggerOrEqualValue(start) &
              e.localOnly.equals(false) &
              e.weight.isBiggerThanValue(0))
          ..orderBy([(e) => dr.OrderingTerm(expression: e.at, mode: dr.OrderingMode.asc)]))
        .get();
    if (rows.isEmpty) return '';
    final pick = rows.length > count ? rows.sublist(rows.length - count) : rows;
    return '今天早些时候的摘要：\n${pick.map((e) => '- ${e.body}').join('\n')}';
  }

  /// 前几天（不含今天）的情景，按时间倒序。
  ///
  /// 常驻 prompt 里原来只有「今天早些时候」，等于他的记性只有一天。
  /// 这里把最近几天捞出来，由 `datedMemory()` 加上「昨天 / 前天」这种说法。
  Future<List<({DateTime at, String text})>> pastEpisodes({
    DateTime? now,
    int days = 6,
    int limit = 12,
  }) async {
    final DateTime n = now ?? DateTime.now();
    final DateTime today = DateTime(n.year, n.month, n.day);
    final DateTime from = today.subtract(Duration(days: days));
    final rows = await (db.select(db.episodes)
          ..where((e) =>
              e.at.isBiggerOrEqualValue(from.millisecondsSinceEpoch) &
              e.at.isSmallerThanValue(today.millisecondsSinceEpoch) &
              e.localOnly.equals(false) &
              e.weight.isBiggerThanValue(0))
          ..orderBy([(e) => dr.OrderingTerm(expression: e.at, mode: dr.OrderingMode.desc)])
          ..limit(limit))
        .get();
    return <({DateTime at, String text})>[
      for (final row in rows)
        (at: DateTime.fromMillisecondsSinceEpoch(row.at), text: row.body),
    ];
  }

  /// 关键词候选：够长就走 FTS5 trigram（快、能命中子串），太短退化成 LIKE。
  Future<List<Episode>> _keywordCandidates(
    String query, {
    int limit = 300,
    DateTime? atFrom,
    DateTime? atTo,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const <Episode>[];
    final int? fromMs = atFrom?.millisecondsSinceEpoch;
    final int? toMs = atTo?.millisecondsSinceEpoch;
    bool inWindow(Episode e) {
      if (fromMs != null && e.at < fromMs) return false;
      if (toMs != null && e.at >= toMs) return false;
      return true;
    }

    if (q.length >= 3) {
      try {
        final rows = await db.customSelect(
          'SELECT rowid AS id FROM episode_fts WHERE episode_fts MATCH ? LIMIT ?',
          variables: <dr.Variable>[dr.Variable.withString('"$q"'), dr.Variable.withInt(limit)],
        ).get();
        final ids = rows.map((r) => r.read<int>('id')).toList();
        if (ids.isNotEmpty) {
          final list = await (db.select(db.episodes)
                ..where((e) => e.id.isIn(ids) & e.weight.isBiggerThanValue(0)))
              .get();
          final kept = list.where(inWindow).toList();
          if (kept.isNotEmpty) return kept;
        }
      } catch (_) {
        // FTS 不可用（老库/特殊构建）就掉回 LIKE。
      }
    }
    return (db.select(db.episodes)
          ..where((e) {
            var cond =
                (e.title.like('%$q%') | e.body.like('%$q%')) & e.weight.isBiggerThanValue(0);
            if (fromMs != null) cond = cond & e.at.isBiggerOrEqualValue(fromMs);
            if (toMs != null) cond = cond & e.at.isSmallerThanValue(toMs);
            return cond;
          })
          ..orderBy([(e) => dr.OrderingTerm(expression: e.at, mode: dr.OrderingMode.desc)])
          ..limit(limit))
        .get();
  }

  /// 沿实体边做一跳扩展：从种子情景出发找到它们提到的人/事，
  /// 再收集那些实体连着的其他情景，给一个递减的加成。
  Future<Map<int, double>> _graphBoost(List<int> seedPaths) async {
    if (seedPaths.isEmpty) return const <int, double>{};
    try {
      final seedEdges = await (db.select(db.edges)
            ..where((e) => e.evidenceEpisode.isIn(seedPaths) & e.invalidatedAt.isNull())
            ..limit(400))
          .get();
      final seeds = <int>{};
      for (final e in seedEdges) {
        seeds.add(e.src);
        seeds.add(e.dst);
      }
      if (seeds.isEmpty) return const <int, double>{};
      final near = await (db.select(db.edges)
            ..where((e) => (e.src.isIn(seeds) | e.dst.isIn(seeds)) & e.invalidatedAt.isNull())
            ..limit(800))
          .get();
      final boost = <int, double>{};
      for (final e in near) {
        final ep = e.evidenceEpisode;
        if (ep == null || seedPaths.contains(ep)) continue;
        final w = 0.18 * (e.weight.clamp(0.2, 5.0) / 5.0);
        if (w > (boost[ep] ?? 0)) boost[ep] = w;
      }
      return boost;
    } catch (_) {
      return const <int, double>{};
    }
  }

  /// 混合召回：FTS5 关键词 + int8 向量 + 实体图一跳扩展，再按 相关×重要×新鲜×重复 排序。
  ///
  /// [keywords] 是「去掉口水话之后的检索词」（`time_hints.contentWords`）：
  /// 整句话丢进 FTS 是搜不到老事的，必须拆成词分开试。
  /// [atFrom]/[atTo] 给的是时间段（「三年前」这类）：一旦给了，
  /// **新鲜度按窗口内算**——否则三年前的记录按 14 天半衰算出来是 0，
  /// 永远挤不进前几名，主人问「你还记得三年前…」就只能得到「没印象」。
  Future<List<Episode>> search({
    List<double>? vector,
    String? keyword,
    List<String>? keywords,
    DateTime? atFrom,
    DateTime? atTo,
    int k = 3,
    double threshold = 0.30,
    bool includeLocalOnly = false,
    bool expand = true,
  }) async {
    final query = (keyword ?? '').trim();
    final terms = <String>[
      if (query.isNotEmpty) query,
      ...?keywords?.where((e) => e.trim().isNotEmpty),
    ];
    final qv = (vector == null || vector.isEmpty) ? null : quantizeVector(unitVector(vector));
    final bool windowed = atFrom != null || atTo != null;
    final int fromMs = atFrom?.millisecondsSinceEpoch ?? 0;
    final int toMs = atTo?.millisecondsSinceEpoch ?? 1 << 62;
    bool inWindow(Episode e) => e.at >= fromMs && e.at < toMs;

    // 候选：有关键词就先用 FTS/LIKE 圈一批，命中太少时再补最近的；
    // 注意是「补」不是「换」——整批换掉会把刚命中的旧记忆丢掉。
    // 老库可能上万条，最近 2000 条里全是这几个月的，三年前的根本进不了池子；
    // 所以给了时间窗时，池子按窗口取。
    Future<List<Episode>> recentPool() {
      return (db.select(db.episodes)
            ..where((e) {
              var cond = e.weight.isBiggerThanValue(0);
              if (windowed) cond = cond & e.at.isBetweenValues(fromMs, toMs - 1);
              return cond;
            })
            ..orderBy([(e) => dr.OrderingTerm(expression: e.at, mode: dr.OrderingMode.desc)])
            ..limit(windowed ? 800 : 2000))
          .get();
    }

    List<Episode> pool;
    final found = <Episode>[];
    for (final String term in terms) {
      found.addAll(await _keywordCandidates(term, atFrom: atFrom, atTo: atTo));
    }
    if (found.isNotEmpty) {
      final seen = <int>{};
      pool = <Episode>[
        for (final Episode e in found)
          if (seen.add(e.id)) e,
      ];
    } else {
      pool = const <Episode>[];
    }
    if (pool.length < 5) {
      final known = pool.map((e) => e.id).toSet();
      final more = await recentPool();
      pool = <Episode>[...pool, ...more.where((e) => !known.contains(e.id))];
    }
    if (pool.isEmpty) return const [];

    final now = DateTime.now();
    final scored = <MapEntry<Episode, double>>[];
    for (final e in pool) {
      if (!includeLocalOnly && e.localOnly) continue;
      var rel = 0.0;
      if (qv != null && e.vec != null) {
        final sim = cosineInt8(qv, e.vec!);
        if (sim > rel) rel = sim;
      }
      for (final String term in terms) {
        if (e.title.contains(term) || e.body.contains(term)) {
          if (rel < 0.9) rel = 0.9;
          break;
        }
      }
      // 时间窗里的事，新鲜度按「落在这个窗口」算：三年前也照样能被想起来。
      final rec = windowed && inWindow(e)
          ? 0.9
          : recencyScore(DateTime.fromMillisecondsSinceEpoch(e.at), now);
      final score = hybridScore(
        relevance: rel,
        importance: e.weight,
        recency: rec,
        repetition: 0.5,
      );
      if (score >= threshold) scored.add(MapEntry(e, score));
    }
    scored.sort((a, b) => b.value.compareTo(a.value));

    if (!expand || scored.isEmpty) {
      return scored.take(k).map((m) => m.key).toList();
    }

    // 图扩展：种子用当前前几名，接回来的情景按加成重新计分。
    final seeds = scored.take(k).map((m) => m.key.id).toList();
    final boost = await _graphBoost(seeds);
    if (boost.isEmpty) return scored.take(k).map((m) => m.key).toList();

    final seen = scored.map((m) => m.key.id).toSet();
    final missing = boost.keys.where((id) => !seen.contains(id)).toList();
    final extra = <MapEntry<Episode, double>>[];
    if (missing.isNotEmpty) {
      final rows = await (db.select(db.episodes)
            ..where((e) => e.id.isIn(missing) & e.weight.isBiggerThanValue(0)))
          .get();
      for (final e in rows) {
        if (!includeLocalOnly && e.localOnly) continue;
        final rec = recencyScore(DateTime.fromMillisecondsSinceEpoch(e.at), now);
        final base = hybridScore(
          relevance: boost[e.id] ?? 0.18,
          importance: e.weight,
          recency: rec,
          repetition: 0.5,
        );
        extra.add(MapEntry(e, base));
      }
    }
    final merged = <MapEntry<Episode, double>>[...scored, ...extra]
      ..sort((a, b) => b.value.compareTo(a.value));
    return merged.take(k).map((m) => m.key).toList();
  }

  /// 记忆的覆盖范围：最早一条、最新一条、总条数。
  ///
  /// 这个数字要写进提示词——他得知道「自己记得多久」，
  /// 才不会一问到远处就答「没有记录」，也不会把三年前的事说成上周的。
  Future<({DateTime? first, DateTime? last, int count})> span() async {
    try {
      final rows = await db.customSelect(
        'SELECT MIN(at) AS a, MAX(at) AS b, COUNT(*) AS n FROM episodes WHERE weight > 0',
      ).get();
      if (rows.isEmpty) return (first: null, last: null, count: 0);
      final row = rows.first;
      final int? a = row.data['a'] as int?;
      final int? b = row.data['b'] as int?;
      final int n = (row.data['n'] as int?) ?? 0;
      return (
        first: a == null ? null : DateTime.fromMillisecondsSinceEpoch(a),
        last: b == null ? null : DateTime.fromMillisecondsSinceEpoch(b),
        count: n,
      );
    } catch (_) {
      return (first: null, last: null, count: 0);
    }
  }

  // ---------------------------------------------------------------- 分层块

  /// 按时间升序取情景，供日结/层叠使用。
  /// 取情景，按时间正序返回。
  ///
  /// [limit] 限定的是「最近多少条」而不是「最早多少条」：库里超过上限时，
  /// 先丢的应该是陈年旧账，不是今天的对话。取完再翻回正序，调用方不用关心。
  Future<List<Episode>> episodes({
    int limit = 5000,
    int? fromMs,
    int? toMs,
    bool includeArchived = false,
  }) async {
    final q = db.select(db.episodes);
    if (fromMs != null) q.where((e) => e.at.isBiggerOrEqualValue(fromMs));
    if (toMs != null) q.where((e) => e.at.isSmallerThanValue(toMs));
    // 冷宫里的情景（weight = 0）不再参与回忆，但数据和谱系都还在。
    if (!includeArchived) q.where((e) => e.weight.isBiggerThanValue(0));
    q.orderBy([(e) => dr.OrderingTerm(expression: e.at, mode: dr.OrderingMode.desc)]);
    q.limit(limit);
    final rows = await q.get();
    return rows.reversed.toList();
  }

  /// 同一天里是否已经有几乎一样的情景（避免重复抽取）。
  Future<bool> hasSimilarEpisode(String body, {required int fromMs, required int toMs}) async {
    final t = body.trim();
    if (t.isEmpty) return false;
    final rows = await episodes(fromMs: fromMs, toMs: toMs, limit: 500);
    for (final e in rows) {
      if (e.body == t) return true;
      final a = e.body.length < t.length ? e.body : t;
      final b = e.body.length < t.length ? t : e.body;
      if (a.length >= 12 && b.contains(a)) return true;
    }
    return false;
  }

  Future<List<Block>> blocksOfTier(int tier, {int limit = 500}) {
    final q = db.select(db.blocks)
      ..where((b) => b.tier.equals(tier))
      ..orderBy([(b) => dr.OrderingTerm(expression: b.createdAt, mode: dr.OrderingMode.asc)])
      ..limit(limit);
    return q.get();
  }

  Future<Set<String>> blockTopics(int tier) async {
    final rows = await (db.selectOnly(db.blocks)
          ..addColumns([db.blocks.topic])
          ..where(db.blocks.tier.equals(tier)))
        .get();
    return rows.map((r) => r.read(db.blocks.topic)).whereType<String>().toSet();
  }

  Future<int> putBlock({
    required int tier,
    required String topic,
    required String summary,
    required List<int> directIds,
    required List<int> effectiveIds,
    int? spanFrom,
    int? spanTo,
    DateTime? createdAt,
  }) {
    return db.into(db.blocks).insert(
          BlocksCompanion.insert(
            tier: tier,
            topic: dr.Value(topic),
            summary: summary,
            directIds: jsonEncode(directIds),
            effectiveIds: jsonEncode(effectiveIds),
            createdAt: (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
            spanFrom: dr.Value(spanFrom),
            spanTo: dr.Value(spanTo),
          ),
        );
  }

  Future<void> deleteBlock(int id) async {
    await (db.delete(db.blocks)..where((b) => b.id.equals(id))).go();
  }

  Future<int> blockCount({int? tier}) async {
    final c = db.blocks.id.count();
    final q = db.selectOnly(db.blocks)..addColumns(<dr.Expression<Object>>[c]);
    if (tier != null) q.where(db.blocks.tier.equals(tier));
    final row = await q.getSingle();
    return row.read(c) ?? 0;
  }

  /// 常驻 prompt 的时间线：最近两篇日结 + 今天的情景。
  Future<String> timelinePrompt({int maxChars = 900}) async {
    final now = DateTime.now();
    final cards = await blocksOfTier(1, limit: 200);
    final recent = cards.where((c) => (c.topic ?? '').startsWith('day:')).toList();
    final tail = recent.length > 2 ? recent.sublist(recent.length - 2) : recent;
    final buf = StringBuffer();
    for (final c in tail) {
      final key = (c.topic ?? '').replaceFirst('day:', '');
      final line = '【${dayLabel(key)}】${c.summary}';
      if (buf.length + line.length > maxChars) break;
      buf.writeln(line);
    }
    final todays = (await episodes(fromMs: dayStartMs(now), limit: 8))
        .where((e) => !e.localOnly)
        .take(4)
        .toList();
    if (todays.isNotEmpty) {
      buf.writeln('今天我记下的：');
      for (final e in todays) {
        final line = '- ${e.body}';
        if (buf.length + line.length > maxChars) break;
        buf.writeln(line);
      }
    }
    if (buf.isEmpty) return '';
    return '我自己的记忆（自然使用，别照念）：\n${buf.toString().trim()}';
  }

  // ---------------------------------------------------------------- 星与边

  Future<List<Entity>> entities({int limit = 800}) {
    final q = db.select(db.entities)
      ..orderBy([(e) => dr.OrderingTerm(expression: e.lastTouched, mode: dr.OrderingMode.desc)])
      ..limit(limit);
    return q.get();
  }

  Future<Entity?> entityById(int id) =>
      (db.select(db.entities)..where((e) => e.id.equals(id))).getSingleOrNull();

  /// 建星或强化已有的星。返回实体 id。
  Future<int> upsertEntity({
    required String name,
    String kind = 'thing',
    int importance = 3,
    DateTime? at,
    String? summary,
  }) async {
    final n = name.trim();
    if (n.isEmpty) return 0;
    final when = (at ?? DateTime.now()).millisecondsSinceEpoch;
    // 先按正名找；找不到再翻一次别名——「老王」和「王总」是同一个人，不该长成两颗星。
    final hit = await _findByNameOrAlias(n);
    if (hit == null) {
      return db.into(db.entities).insert(
            EntitiesCompanion.insert(
              name: n,
              kind: dr.Value(kind),
              importance: dr.Value(importance),
              firstSeen: when,
              lastTouched: when,
              summary: dr.Value(summary),
            ),
          );
    }
    // 这次是拿别名找上门的，把他记进别名表，下次直接命中。
    final known = splitAliases(hit.alias);
    final addAlias = normalizeName(hit.name) != normalizeName(n) && !known.contains(n);
    await (db.update(db.entities)..where((e) => e.id.equals(hit.id))).write(
      EntitiesCompanion(
        kind: dr.Value(hit.kind == 'thing' ? kind : hit.kind),
        importance: dr.Value(importance > hit.importance ? importance : hit.importance),
        lastTouched: dr.Value(when),
        strength: dr.Value(reinforce(hit.strength)),
        summary: dr.Value(_pickSummary(summary, hit.summary)),
        alias: addAlias ? dr.Value(joinAliases(<String>[...known, n])) : const dr.Value.absent(),
      ),
    );
    return hit.id;
  }

  /// 正名或别名任一命中就算同一颗星。
  Future<Entity?> _findByNameOrAlias(String name) async {
    final n = normalizeName(name);
    if (n.isEmpty) return null;
    final byName = await (db.select(db.entities)
          ..where((e) => e.name.equals(name.trim()))
          ..limit(1))
        .getSingleOrNull();
    if (byName != null) return byName;
    // 别名存在一个用 | 拼起来的文本列里，SQL 里做 contains 会误伤（go 和 google），
    // 所以取回来在内存里比。星的数量级是几百，够用。
    final rows = await entities(limit: 2000);
    for (final e in rows) {
      for (final a in splitAliases(e.alias)) {
        if (normalizeName(a) == n) return e;
      }
    }
    for (final e in rows) {
      if (looksSameEntity(e.name, name) && e.kind == 'person') return e;
    }
    return null;
  }

  /// 把两颗星并成一颗：边重新接线、权重取大、别名合并，被并掉的那颗删除。
  ///
  /// 手动合并留给星图页用；自动抽取走 [upsertEntity] 的别名匹配就够了。
  Future<void> mergeEntities(int keepId, int dropId, {DateTime? at}) async {
    if (keepId == dropId) return;
    final keep = await entityById(keepId);
    final drop = await entityById(dropId);
    if (keep == null || drop == null) return;
    final when = (at ?? DateTime.now()).millisecondsSinceEpoch;
    await db.transaction(() async {
      final all = await (db.select(db.edges)
            ..where((e) =>
                e.invalidatedAt.isNull() & (e.src.equals(dropId) | e.dst.equals(dropId))))
          .get();
      for (final e in all) {
        final src = e.src == dropId ? keepId : e.src;
        final dst = e.dst == dropId ? keepId : e.dst;
        if (src == dst) {
          await (db.update(db.edges)..where((r) => r.id.equals(e.id))).write(
            EdgesCompanion(invalidatedAt: dr.Value(when)),
          );
          continue;
        }
        final dup = await (db.select(db.edges)
              ..where((r) =>
                  r.invalidatedAt.isNull() &
                  r.src.equals(src) &
                  r.dst.equals(dst) &
                  r.kind.equals(e.kind) &
                  r.id.isNotValue(e.id))
              ..limit(1))
            .getSingleOrNull();
        if (dup == null) {
          await (db.update(db.edges)..where((r) => r.id.equals(e.id))).write(
            EdgesCompanion(src: dr.Value(src), dst: dr.Value(dst)),
          );
        } else {
          await (db.update(db.edges)..where((r) => r.id.equals(dup.id))).write(
            EdgesCompanion(weight: dr.Value((dup.weight + e.weight).clamp(0.2, 5.0))),
          );
          await (db.update(db.edges)..where((r) => r.id.equals(e.id))).write(
            EdgesCompanion(invalidatedAt: dr.Value(when)),
          );
        }
      }
      final aliases = <String>{
        ...splitAliases(keep.alias),
        ...splitAliases(drop.alias),
        if (normalizeName(drop.name) != normalizeName(keep.name)) drop.name,
      }.toList();
      await (db.update(db.entities)..where((e) => e.id.equals(keepId))).write(
        EntitiesCompanion(
          importance: dr.Value(keep.importance > drop.importance ? keep.importance : drop.importance),
          strength: dr.Value(keep.strength > drop.strength ? keep.strength : drop.strength),
          firstSeen: dr.Value(keep.firstSeen < drop.firstSeen ? keep.firstSeen : drop.firstSeen),
          lastTouched: dr.Value(keep.lastTouched > drop.lastTouched ? keep.lastTouched : drop.lastTouched),
          summary: dr.Value(_pickSummary(keep.summary, drop.summary)),
          alias: dr.Value(joinAliases(aliases)),
        ),
      );
      await (db.delete(db.entities)..where((e) => e.id.equals(dropId))).go();
    });
  }

  /// 忘掉一颗星：星本身删掉，连着的边一起失效，不碰情景和事实。
  Future<void> forgetEntity(int id, {DateTime? at}) async {
    final when = (at ?? DateTime.now()).millisecondsSinceEpoch;
    await db.transaction(() async {
      await (db.update(db.edges)
            ..where((e) => e.invalidatedAt.isNull() & (e.src.equals(id) | e.dst.equals(id))))
          .write(EdgesCompanion(invalidatedAt: dr.Value(when)));
      await (db.delete(db.entities)..where((e) => e.id.equals(id))).go();
    });
  }

  String? _pickSummary(String? a, String? b) {
    final x = (a ?? '').trim();
    final y = (b ?? '').trim();
    if (x.isEmpty) return y.isEmpty ? null : y;
    if (y.isEmpty) return x;
    return x.length >= y.length ? x : y;
  }

  /// 手动点亮一颗星（被聊到、被点开）。
  Future<void> touchEntity(int id, {DateTime? at}) async {
    final e = await entityById(id);
    if (e == null) return;
    await (db.update(db.entities)..where((t) => t.id.equals(id))).write(
      EntitiesCompanion(
        strength: dr.Value(reinforce(e.strength)),
        lastTouched: dr.Value((at ?? DateTime.now()).millisecondsSinceEpoch),
      ),
    );
  }

  Future<List<Edge>> edges({bool activeOnly = true, int limit = 3000}) {
    final q = db.select(db.edges);
    if (activeOnly) q.where((e) => e.invalidatedAt.isNull());
    q.orderBy([(e) => dr.OrderingTerm(expression: e.lastSeen, mode: dr.OrderingMode.desc)]);
    q.limit(limit);
    return q.get();
  }

  /// 连线。同一对星、同一种关系只留一条，重复出现就把权重压上去。
  Future<int> upsertEdge({
    required int src,
    required int dst,
    String kind = 'mentions',
    String? label,
    DateTime? at,
    int? evidenceEpisode,
  }) async {
    if (src == 0 || dst == 0 || src == dst) return 0;
    final when = (at ?? DateTime.now()).millisecondsSinceEpoch;
    final hit = await (db.select(db.edges)
          ..where((e) => e.src.equals(src) & e.dst.equals(dst) & e.kind.equals(kind) & e.invalidatedAt.isNull())
          ..limit(1))
        .getSingleOrNull();
    if (hit == null) {
      return db.into(db.edges).insert(
            EdgesCompanion.insert(
              src: src,
              dst: dst,
              kind: dr.Value(kind),
              label: dr.Value(label),
              firstSeen: when,
              lastSeen: when,
              evidenceEpisode: dr.Value(evidenceEpisode),
            ),
          );
    }
    await (db.update(db.edges)..where((e) => e.id.equals(hit.id))).write(
      EdgesCompanion(
        lastSeen: dr.Value(when),
        weight: dr.Value((hit.weight + 0.2).clamp(0.2, 5.0)),
        label: dr.Value(label ?? hit.label),
        evidenceEpisode: dr.Value(evidenceEpisode ?? hit.evidenceEpisode),
      ),
    );
    return hit.id;
  }

  /// 关系不成立了：不删，只打上失效时间（双时间，能回看）。
  Future<void> invalidateEdge(int id, {DateTime? at}) async {
    await (db.update(db.edges)..where((e) => e.id.equals(id))).write(
      EdgesCompanion(invalidatedAt: dr.Value((at ?? DateTime.now()).millisecondsSinceEpoch)),
    );
  }

  Future<void> invalidateFact(int id, {DateTime? at}) async {
    await (db.update(db.facts)..where((f) => f.id.equals(id))).write(
      FactsCompanion(invalidatedAt: dr.Value((at ?? DateTime.now()).millisecondsSinceEpoch)),
    );
  }

  /// 在一组互相打架的说法里定一条为准：保留的抬重要度并刷新时间，其余打上失效时间。
  Future<void> keepFact(int keepId, Iterable<int> dropIds, {DateTime? at}) async {
    final now = at ?? DateTime.now();
    final keep = await (db.select(db.facts)..where((f) => f.id.equals(keepId))).getSingleOrNull();
    if (keep == null) return;
    await (db.update(db.facts)..where((f) => f.id.equals(keepId))).write(
      FactsCompanion(
        importance: dr.Value(keep.importance >= 4 ? keep.importance : 4),
        hitCount: dr.Value(keep.hitCount + 1),
        lastSeen: dr.Value(now.millisecondsSinceEpoch),
        invalidatedAt: const dr.Value(null),
      ),
    );
    for (final id in dropIds) {
      if (id == keepId) continue;
      await invalidateFact(id, at: now);
    }
  }

  /// 把一颗快灭的星重新点亮：不靠增量叠加，直接抬到 1.0。
  Future<void> keepEntity(int id, {DateTime? at}) async {
    await (db.update(db.entities)..where((e) => e.id.equals(id))).write(
      EntitiesCompanion(
        strength: dr.Value(1.0),
        lastTouched: dr.Value((at ?? DateTime.now()).millisecondsSinceEpoch),
      ),
    );
  }

  Future<int> entityCount() async {
    final c = db.entities.id.count();
    final row = await (db.selectOnly(db.entities)..addColumns([c])).getSingle();
    return row.read(c) ?? 0;
  }

  Future<int> edgeCount() async {
    final c = db.edges.id.count();
    final row = await (db.selectOnly(db.edges)..addColumns([c])).getSingle();
    return row.read(c) ?? 0;
  }

  // ---------------------------------------------------------------- 旧数据

  /// 把 SharedPreferences 里的 24 条事实与 JSON 档案导入数据库，只做一次。
  /// 旧 key 保留不动，作为回滚备份。
  Future<void> _migrateLegacy() async {
    try {
      if (await db.meta('legacy_v1_migrated') == '1') return;
      final sp = await SharedPreferences.getInstance();
      final now = DateTime.now();

      final legacyFacts = sp.getStringList('moss.memory.v1') ?? const <String>[];
      // 标记是最后写的：迁移中途崩了会重跑，所以插入前先去重，别把旧事实复制两遍。
      final existingFacts = (await facts()).map((f) => f.content).toSet();
      for (final f in legacyFacts) {
        final t = f.trim();
        if (t.isEmpty || !existingFacts.add(t)) continue;
        await db.into(db.facts).insert(
              FactsCompanion.insert(
                content: t,
                importance: const dr.Value(3),
                firstSeen: now.millisecondsSinceEpoch,
                lastSeen: now.millisecondsSinceEpoch,
              ),
            );
      }

      final raw = sp.getString('moss.archive.v1');
      if (raw != null && raw.isNotEmpty) {
        try {
          for (final item in (jsonDecode(raw) as List)) {
            final m = (item as Map).cast<String, dynamic>();
            final day = (m['day'] ?? '') as String;
            final text = ((m['text'] ?? '') as String).trim();
            if (text.isEmpty) continue;
            final vec = ((m['v'] ?? const <dynamic>[]) as List)
                .map((e) => (e as num).toDouble())
                .toList();
            final at = DateTime.tryParse(day) ?? now;
            final from = dayStartMs(at);
            if (await hasSimilarEpisode(text, fromMs: from, toMs: from + 86400000)) continue;
            await addEpisode(
              at: at,
              body: text,
              vector: vec.isEmpty ? null : vec,
              importance: 3,
            );
          }
        } catch (_) {}
      }

      await db.setMeta('legacy_v1_migrated', '1');
    } catch (_) {
      // 迁移失败不该挡住启动，下次再试。
    }
  }

  Future<Map<String, int>> stats() async => {
        'facts': await factCount(),
        'episodes': await episodeCount(),
        'blocks': await blockCount(),
        'entities': await entityCount(),
        'edges': await edgeCount(),
      };

  /// 主动开口的素材：挑一颗久没碰过、但有细节的星，交给他决定提不提。
  Future<String> hookLine({int staleDays = 21, DateTime? now}) async {
    try {
      final at = now ?? DateTime.now();
      final cutoff = at.subtract(Duration(days: staleDays)).millisecondsSinceEpoch;
      final rows = await entities(limit: 800);
      if (rows.isEmpty) return '';
      rows.sort((a, b) => a.lastTouched.compareTo(b.lastTouched));
      for (final e in rows) {
        if (e.lastTouched >= cutoff) break;
        final detail = (e.summary ?? '').trim();
        if (detail.length < 4) continue;
        final days = at
            .difference(DateTime.fromMillisecondsSinceEpoch(e.lastTouched))
            .inDays
            .clamp(1, 999);
        final short = detail.length > 80 ? '${detail.substring(0, 80)}…' : detail;
        return '你已经 $days 天没提过「${e.name}」了，上次说到：$short';
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  /// 夜里做的收尾：让淡掉的星继续淡、断了的线失效、太旧的情景让位。
  /// 不删星（人还在记忆里），只调强度和边。
  Future<int> nightlySweep({DateTime? now}) async {
    final at = now ?? DateTime.now();
    var changed = 0;
    try {
      final stars = await entities(limit: 800);
      for (final s in stars) {
        final elapsed = at
            .difference(DateTime.fromMillisecondsSinceEpoch(s.lastTouched))
            .inHours;
        if (elapsed < 24 * 7) continue;
        final next = decayStrength(s.strength, Duration(hours: elapsed), tau: const Duration(days: 30));
        if ((s.strength - next).abs() < 0.01) continue;
        await (db.update(db.entities)..where((e) => e.id.equals(s.id))).write(
          EntitiesCompanion(strength: dr.Value(next)),
        );
        changed++;
      }

      final staleEdgeCutoff = at.subtract(const Duration(days: 120)).millisecondsSinceEpoch;
      final dead = await (db.select(db.edges)
            ..where((e) =>
                e.invalidatedAt.isNull() &
                e.weight.isSmallerThanValue(0.25) &
                e.lastSeen.isSmallerThanValue(staleEdgeCutoff))
            ..limit(200))
          .get();
      for (final e in dead) {
        await (db.update(db.edges)..where((row) => row.id.equals(e.id))).write(
          EdgesCompanion(invalidatedAt: dr.Value(at.millisecondsSinceEpoch)),
        );
        changed++;
      }

      // 太旧的情景不删，只把 weight 打到 0（冷宫）：不再进 prompt / 检索，
      // 但数据和块谱系都还在，导出也能带走。
      if (await episodeCount() > 4000) {
        final old = await (db.select(db.episodes)
              ..where((e) => e.weight.isBiggerThanValue(0))
              ..orderBy([(e) => dr.OrderingTerm(expression: e.at, mode: dr.OrderingMode.asc)])
              ..limit(500))
            .get();
        for (final e in old) {
          await (db.update(db.episodes)..where((row) => row.id.equals(e.id))).write(
            const EpisodesCompanion(weight: dr.Value(0.0)),
          );
          changed++;
        }
      }
    } catch (e) {
      debugPrint('[moss] nightly sweep failed: $e');
    }
    return changed;
  }

  /// 导出：给用户一份能自己留档的 JSON。
  Future<Map<String, dynamic>> exportSnapshot() async => <String, dynamic>{
        'exportedAt': DateTime.now().toIso8601String(),
        'facts': (await facts(includeInvalidated: true)).map((f) => f.toJson()).toList(),
        'episodes': (await episodes(limit: 20000, includeArchived: true)).map((e) => e.toJson()).toList(),
        'entities': (await entities(limit: 20000)).map((e) => e.toJson()).toList(),
        'edges': (await edges(activeOnly: false, limit: 20000)).map((e) => e.toJson()).toList(),
        'blocks': (await (db.select(db.blocks)
                  ..orderBy([(b) => dr.OrderingTerm(expression: b.createdAt, mode: dr.OrderingMode.desc)])
                  ..limit(20000))
                .get())
            .map((b) => b.toJson())
            .toList(),
      };

  /// 清空：六张表全清，连带 SharedPreferences 里的旧 key 一起，不可撤销。
  Future<void> wipe() async {
    await db.transaction(() async {
      await db.delete(db.edges).go();
      await db.delete(db.entities).go();
      await db.delete(db.blocks).go();
      await db.delete(db.episodes).go();
      await db.delete(db.facts).go();
      await db.delete(db.metaRows).go();
    });
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.remove('moss.memory.v1');
      await sp.remove('moss.archive.v1');
    } catch (_) {}
  }

  /// 记性体检：够不够厚、有没有打架的事实、哪些星快灭了。
  Future<MemoryHealth> health({DateTime? now}) async {
    final at = now ?? DateTime.now();
    final facts = await this.facts(includeInvalidated: false);
    final eps = await episodes(limit: 2000);
    final stars = await entities(limit: 800);

    // 同一主谓却有不同宾语 → 说法打架。带着原始 Fact 一起返回，界面才能「以这条为准」。
    final groups = <String, List<Fact>>{};
    for (final f in facts) {
      final subj = (f.subject ?? '').trim();
      final pred = (f.predicate ?? '').trim();
      final obj = (f.object ?? '').trim();
      if (subj.isEmpty || pred.isEmpty || obj.isEmpty) continue;
      groups.putIfAbsent('$subj|$pred', () => <Fact>[]).add(f);
    }
    final conflicts = <FactConflict>[];
    for (final entry in groups.entries) {
      final objs = entry.value.map((f) => (f.object ?? '').trim()).toSet();
      if (objs.length > 1) {
        final parts = entry.key.split('|');
        conflicts.add(FactConflict(subject: parts.first, predicate: parts.length > 1 ? parts[1] : '', facts: entry.value));
        if (conflicts.length >= 5) break;
      }
    }

    // 超过 30 天没被碰过、而且本来就淡的星。
    final staleCutoff = at.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
    final stale = <Entity>[];
    for (final s in stars) {
      if (s.lastTouched < staleCutoff && s.strength < 1.0) {
        stale.add(s);
        if (stale.length >= 5) break;
      }
    }

    var localOnly = 0;
    for (final e in eps) {
      if (e.localOnly) localOnly++;
    }

    return MemoryHealth(
      episodes: eps.length,
      facts: facts.length,
      entities: stars.length,
      edges: await edgeCount(),
      dayCards: await blockCount(tier: 1),
      weekCards: await blockCount(tier: 2),
      monthCards: await blockCount(tier: 3),
      localOnly: localOnly,
      oldestAt: eps.isEmpty ? 0 : eps.first.at,
      newestAt: eps.isEmpty ? 0 : eps.last.at,
      conflicts: conflicts,
      staleStars: stale,
      generatedAt: at.millisecondsSinceEpoch,
    );
  }
}

/// 体检结果，纯数据，方便测试和界面直接用。
class MemoryHealth {
  final int episodes;
  final int facts;
  final int entities;
  final int edges;
  final int dayCards;
  final int weekCards;
  final int monthCards;
  final int localOnly;
  final int oldestAt;
  final int newestAt;
  final List<FactConflict> conflicts;
  final List<Entity> staleStars;
  final int generatedAt;

  const MemoryHealth({
    required this.episodes,
    required this.facts,
    required this.entities,
    required this.edges,
    required this.dayCards,
    required this.weekCards,
    required this.monthCards,
    required this.localOnly,
    required this.oldestAt,
    required this.newestAt,
    required this.conflicts,
    required this.staleStars,
    required this.generatedAt,
  });

  /// 0..1：情景、事实、星三样都有一点才算「记得住」。
  double get fullness {
    double part(int n, int target) => (n / target).clamp(0.0, 1.0);
    return (part(episodes, 30) * 0.5 + part(facts, 15) * 0.3 + part(entities, 20) * 0.2);
  }

  int get spanDays {
    if (oldestAt <= 0 || newestAt <= oldestAt) return 0;
    return DateTime.fromMillisecondsSinceEpoch(newestAt)
            .difference(DateTime.fromMillisecondsSinceEpoch(oldestAt))
            .inDays +
        1;
  }
}

/// 一组互相打架的说法：主语和谓语相同，宾语不同。
///
/// 带上原始的 [Fact]，界面才能让人选「以哪条为准」，其余的打上失效时间。
class FactConflict {
  final String subject;
  final String predicate;
  final List<Fact> facts;

  const FactConflict({required this.subject, required this.predicate, required this.facts});

  String get label => predicate.isEmpty ? subject : '$subject 的 $predicate';

  List<String> get values => facts.map((f) => (f.object ?? '').trim()).toList();

  /// 一句话概括，测试和日志用。
  String get summary => '$label：${values.join(' / ')}';
}
