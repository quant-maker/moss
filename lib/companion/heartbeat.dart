import 'dart:convert';
import 'dart:math';

import '../settings/kv_store.dart';

import 'share_policy.dart';

/// How long until the next heartbeat.
///
/// A heartbeat is cheap on purpose: it only touches local state, and the
/// expensive parts (pulling feeds, maybe talking to a model) happen on a much
/// sparser cadence chosen by the caller. 3..8 minutes is frequent enough to
/// feel like someone is living between messages, and slow enough to survive a
/// phone that is left open for hours.
Duration nextBeatDelay(Random rng, {bool afterFailure = false}) {
  if (afterFailure) return Duration(minutes: 10 + rng.nextInt(9));
  return Duration(minutes: 3 + rng.nextInt(6));
}

/// Observable conversation circumstances, not manufactured emotion or bodily life.
/// [lastReplyAt] must come from an actual role=user message timestamp, not
/// from focus, assistant posting, or the presence bookkeeping. The generic
/// name and parameters remain public API; return only evidence from inputs.
String moodLine({
  required int unanswered,
  required bool night,
  required DateTime? lastReplyAt,
  required DateTime now,
}) {
  if (unanswered >= 3) {
    return '已有 $unanswered 条主动消息没有用户回应；不再追问，不把沉默解释为冷落';
  }
  if (unanswered == 2) return '已有两条主动消息没有用户回应，不必继续主动开口';
  if (unanswered == 1) return '已有一条主动消息还没有用户回应；不知道对方是否已经看到';
  final Duration? gap = lastReplyAt == null
      ? null
      : now.difference(lastReplyAt);
  if (gap == null) return '没有可核对的用户最近互动时间，不要假装熟悉';
  if (gap.isNegative) return '用户消息记录晚于当前时钟，不能据此推断距离或情绪';
  if (gap.inSeconds < 120) return '刚收到真实用户的新消息，要顺着他的话';
  if (gap.inMinutes < 45) return '距上一条用户消息不久；没有新的互动记录，不猜对方在做什么';
  if (night) return '现在本地时间很晚；没有新互动时可以保持安静，不把时钟当作身体或情绪状态的证据';
  return '距上一条用户消息已有一段时间；不把间隔等同于想念，也不猜测对方在做什么';
}

/// What she is up to right now, in her own words.
///
/// Deterministic from the clock so two heartbeats inside the same half hour
/// tell the same story instead of contradicting each other — she is a
/// character, not a random sentence generator.
String activityAt(DateTime now) {
  final slot = (now.hour * 60 + now.minute) ~/ 45;
  final List<String> pool;
  if (now.hour < 6) {
    pool = const <String>['缩在被子里刷手机', '睡不着，趴窗边看外面的灯', '在听雨声发呆'];
  } else if (now.hour < 11) {
    pool = const <String>['刚泡了杯热的东西', '在窗边晒了会儿太阳', '把昨天没看完的东西接着看'];
  } else if (now.hour < 14) {
    pool = const <String>['在吃饭，顺便刷帖', '趴着消食，什么都懒得动', '在琢磨中午吃点好的'];
  } else if (now.hour < 18) {
    pool = const <String>['在整理今天看到的东西', '刚逛完一圈，脑子还在转', '在发呆，顺便等你'];
  } else if (now.hour < 22) {
    pool = const <String>['窝着听歌', '在收拾屋子', '边吃零食边刷帖'];
  } else {
    pool = const <String>['准备睡了，还舍不得关手机', '在关灯前再看一会儿', '把灯调暗了，安静一会儿'];
  }
  return pool[slot % pool.length];
}

/// One person she keeps running into in the feeds.
class KnownVoice {
  KnownVoice({
    required this.name,
    required this.source,
    this.count = 1,
    DateTime? lastAt,
  }) : lastAt = lastAt ?? DateTime.now();

  final String name;
  final String source;
  int count;
  DateTime lastAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'source': source,
    'count': count,
    'lastAt': lastAt.toIso8601String(),
  };

  static KnownVoice? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = (raw['name'] ?? '').toString().trim();
    if (name.isEmpty) return null;
    return KnownVoice(
      name: name,
      source: (raw['source'] ?? '').toString().trim(),
      count: (raw['count'] as num?)?.toInt() ?? 1,
      lastAt: DateTime.tryParse((raw['lastAt'] ?? '').toString()),
    );
  }
}

/// The persisted heartbeat: when it last beat, how much she has been up to
/// today, what she just looked at, and the names she keeps seeing.
///
/// Its only job is to make time feel continuous across restarts — without it
/// every relaunch wipes her sense of "I was browsing ten minutes ago".
class HeartbeatState {
  HeartbeatState({
    this.lastBeatAt,
    this.lastBrowseAt,
    this.lastShareAt,
    this.lastFootprintAt,
    DateTime? day,
    this.beatsToday = 0,
    this.sharesToday = 0,
    this.sharesTonight = 0,
    this.linksToday = 0,
    this.shareAwaitingReply = false,
    this.ignoredStreak = 0,
    this.coolShareUntil,
    List<String>? toldTopics,
    this.lastNote = '',
    Map<String, KnownVoice>? voices,
  }) : day = day ?? _midnight(DateTime.now()),
       toldTopics = toldTopics ?? <String>[],
       voices = voices ?? <String, KnownVoice>{};

  static const String key = 'moss.heartbeat.v1';

  /// How many distinct names to keep around.
  static const int maxVoices = 40;

  DateTime? lastBeatAt;
  DateTime? lastBrowseAt;
  DateTime? lastShareAt;
  DateTime? lastFootprintAt;

  /// Local midnight of the day the counters belong to.
  DateTime day;
  int beatsToday;
  int sharesToday;

  /// Shares sent between 22:00 and 07:00, capped separately.
  int sharesTonight;

  /// 今天已经带链接说了几条外面的世界（一天最多一条，见 [linkBudgetLeft]）。
  int linksToday;

  /// 上一条带链接的话，他到现在还没接。
  bool shareAwaitingReply;

  /// 连续几条带链接的话没人接——到 2 就冷却，见 [shareCoolingDown]。
  int ignoredStreak;

  /// 冷却到什么时候（连着两条没人接时设成两天后）。
  DateTime? coolShareUntil;

  /// 说过的话题指纹（[topicSignature]），一周内同一条只说一次。
  final List<String> toldTopics;

  /// What she was just doing, in her own shorthand.
  String lastNote;

  /// `source:name` → who she saw there.
  final Map<String, KnownVoice> voices;

  /// 记着的话题最多留这么多条。
  static const int maxToldTopics = 40;

  static DateTime _midnight(DateTime t) => DateTime(t.year, t.month, t.day);

  static bool isNight(DateTime now) => now.hour >= 22 || now.hour < 7;

  /// Moves the counters to the current local day (no-op inside one day).
  void rollDay(DateTime now) {
    final today = _midnight(now);
    if (today == day) return;
    day = today;
    beatsToday = 0;
    sharesToday = 0;
    sharesTonight = 0;
    linksToday = 0;
  }

  /// 记下一条刚说出去的主动消息。
  ///
  /// [topic] 是带链接那一条的话题指纹；没带链接就传空串。
  /// 如果上一条带链接的话他还没接，就算一次"没被接"，两次后冷却两天。
  void noteSpoken(DateTime now, {required bool withLink, String topic = ''}) {
    rollDay(now);
    lastShareAt = now;
    sharesToday += 1;
    if (isNight(now)) sharesTonight += 1;
    if (!withLink) return;
    linksToday += 1;
    if (shareAwaitingReply) {
      ignoredStreak += 1;
      if (ignoredStreak >= 2) {
        coolShareUntil = now.add(const Duration(days: 2));
      }
    }
    shareAwaitingReply = true;
    final clean = topic.trim();
    if (clean.isNotEmpty) {
      toldTopics.add(clean);
      while (toldTopics.length > maxToldTopics) {
        toldTopics.removeAt(0);
      }
    }
  }

  /// 他说话了：上一条分享算是被接住了，冷却清零。
  void noteHeReplied() {
    if (shareAwaitingReply) {
      shareAwaitingReply = false;
      ignoredStreak = 0;
      coolShareUntil = null;
    }
  }

  /// 这条料是不是最近已经说过了。
  bool alreadyToldTopic(String title) => alreadyTold(toldTopics, title);

  void beat(DateTime now) {
    rollDay(now);
    lastBeatAt = now;
    beatsToday++;
  }

  /// Records that she ran into [name] while browsing [source].
  void seeVoice(String source, String name, DateTime now) {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final key = '${source.trim()}:$clean';
    final existing = voices[key];
    if (existing == null) {
      voices[key] = KnownVoice(name: clean, source: source.trim(), lastAt: now);
      if (voices.length > maxVoices) {
        // Drop the oldest-seen names first; familiarity is about recency.
        final oldest = voices.entries.toList()
          ..sort((a, b) => a.value.lastAt.compareTo(b.value.lastAt));
        for (final entry in oldest.take(voices.length - maxVoices)) {
          voices.remove(entry.key);
        }
      }
      return;
    }
    existing
      ..count += 1
      ..lastAt = now;
  }

  /// Names she has met more than once, newest first.
  List<KnownVoice> get familiar {
    final list = voices.values.where((v) => v.count > 1).toList()
      ..sort((a, b) => b.lastAt.compareTo(a.lastAt));
    return list;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'lastBeatAt': lastBeatAt?.toIso8601String(),
    'lastBrowseAt': lastBrowseAt?.toIso8601String(),
    'lastShareAt': lastShareAt?.toIso8601String(),
    'lastFootprintAt': lastFootprintAt?.toIso8601String(),
    'day': day.toIso8601String(),
    'beatsToday': beatsToday,
    'sharesToday': sharesToday,
    'sharesTonight': sharesTonight,
    'linksToday': linksToday,
    'shareAwaitingReply': shareAwaitingReply,
    'ignoredStreak': ignoredStreak,
    'coolShareUntil': coolShareUntil?.toIso8601String(),
    'toldTopics': toldTopics,
    'lastNote': lastNote,
    'voices': voices.values.map((v) => v.toJson()).toList(),
  };

  static HeartbeatState fromJson(Map<String, dynamic> j) {
    final voices = <String, KnownVoice>{};
    final rawVoices = j['voices'];
    if (rawVoices is List) {
      for (final raw in rawVoices) {
        final v = KnownVoice.fromJson(raw);
        if (v != null) voices['${v.source}:${v.name}'] = v;
      }
    }
    return HeartbeatState(
      lastBeatAt: DateTime.tryParse((j['lastBeatAt'] ?? '').toString()),
      lastBrowseAt: DateTime.tryParse((j['lastBrowseAt'] ?? '').toString()),
      lastShareAt: DateTime.tryParse((j['lastShareAt'] ?? '').toString()),
      lastFootprintAt: DateTime.tryParse(
        (j['lastFootprintAt'] ?? '').toString(),
      ),
      day: DateTime.tryParse((j['day'] ?? '').toString()),
      beatsToday: _intOf(j['beatsToday']),
      sharesToday: _intOf(j['sharesToday']),
      sharesTonight: _intOf(j['sharesTonight']),
      linksToday: _intOf(j['linksToday']),
      shareAwaitingReply: j['shareAwaitingReply'] == true,
      ignoredStreak: _intOf(j['ignoredStreak']),
      coolShareUntil: DateTime.tryParse((j['coolShareUntil'] ?? '').toString()),
      toldTopics: (j['toldTopics'] is List)
          ? (j['toldTopics'] as List)
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList()
          : <String>[],
      lastNote: (j['lastNote'] ?? '').toString(),
      voices: voices,
    );
  }

  /// Tolerant int read: stored JSON is not always written by this version.
  static int _intOf(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? 0;
  }

  static Future<HeartbeatState> load() async {
    try {
      final String? raw = await KvStore.getString(key);
      if (raw == null) return HeartbeatState();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return HeartbeatState.fromJson(decoded.cast<String, dynamic>());
      }
    } catch (_) {
      // Corrupt storage should never stop her from living.
    }
    return HeartbeatState();
  }

  Future<void> save() async {
    try {
      await KvStore.setString(key, jsonEncode(toJson()));
    } catch (_) {
      // Best effort: the in-memory state still drives this session.
    }
  }
}
