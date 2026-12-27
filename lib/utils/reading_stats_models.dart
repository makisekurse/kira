import 'pica_id.dart';

/// 阅读统计内部配置与目标偏好（随 `reading_stats_v1` 持久化，不新增顶层 prefs 键）。
class ReadingStatsConfig {
  static const String goalModeDaily = 'daily';
  static const String goalModeWeekly = 'weekly';
  static const String picaPrivacyFull = 'full';
  static const String picaPrivacyDurationOnly = 'durationOnly';

  static const int minDailyGoalMinutes = 5;
  static const int maxDailyGoalMinutes = 600;
  static const int defaultDailyGoalMinutes = 30;
  static const int minWeeklyGoalDays = 1;
  static const int maxWeeklyGoalDays = 7;
  static const int defaultWeeklyGoalDays = 4;

  final String goalMode;
  final int dailyGoalMinutes;
  final int weeklyGoalDays;
  final bool goalEnabled;
  final String picaPrivacyMode;
  final List<String> shieldUsedDays;

  const ReadingStatsConfig({
    this.goalMode = goalModeDaily,
    this.dailyGoalMinutes = defaultDailyGoalMinutes,
    this.weeklyGoalDays = defaultWeeklyGoalDays,
    this.goalEnabled = true,
    this.picaPrivacyMode = picaPrivacyFull,
    this.shieldUsedDays = const [],
  });

  static const ReadingStatsConfig defaults = ReadingStatsConfig();

  bool get isDailyGoal => goalMode != goalModeWeekly;
  bool get isWeeklyGoal => goalMode == goalModeWeekly;
  bool get isPicaFullPrivacy => picaPrivacyMode != picaPrivacyDurationOnly;

  bool get isDefault =>
      goalMode == goalModeDaily &&
      dailyGoalMinutes == defaultDailyGoalMinutes &&
      weeklyGoalDays == defaultWeeklyGoalDays &&
      goalEnabled == true &&
      picaPrivacyMode == picaPrivacyFull &&
      shieldUsedDays.isEmpty;

  ReadingStatsConfig copyWith({
    String? goalMode,
    int? dailyGoalMinutes,
    int? weeklyGoalDays,
    bool? goalEnabled,
    String? picaPrivacyMode,
    List<String>? shieldUsedDays,
  }) {
    final resolvedGoalMode = (goalMode ?? this.goalMode) == goalModeWeekly
        ? goalModeWeekly
        : goalModeDaily;
    final resolvedDailyMinutes = (dailyGoalMinutes ?? this.dailyGoalMinutes)
        .clamp(minDailyGoalMinutes, maxDailyGoalMinutes);
    final resolvedWeeklyDays = (weeklyGoalDays ?? this.weeklyGoalDays).clamp(
      minWeeklyGoalDays,
      maxWeeklyGoalDays,
    );
    final resolvedPrivacy =
        (picaPrivacyMode ?? this.picaPrivacyMode) == picaPrivacyDurationOnly
        ? picaPrivacyDurationOnly
        : picaPrivacyFull;
    final resolvedShields = _sanitizeShieldDays(
      shieldUsedDays ?? this.shieldUsedDays,
    );
    return ReadingStatsConfig(
      goalMode: resolvedGoalMode,
      dailyGoalMinutes: resolvedDailyMinutes,
      weeklyGoalDays: resolvedWeeklyDays,
      goalEnabled: goalEnabled ?? this.goalEnabled,
      picaPrivacyMode: resolvedPrivacy,
      shieldUsedDays: resolvedShields,
    );
  }

  factory ReadingStatsConfig.fromJson(Map<String, dynamic> json) {
    final rawMode = json['goalMode']?.toString();
    final goalMode = rawMode == goalModeWeekly ? goalModeWeekly : goalModeDaily;
    final rawDaily = _readPositiveInt(json['dailyGoalMinutes']);
    final dailyGoalMinutes = rawDaily > 0
        ? rawDaily.clamp(minDailyGoalMinutes, maxDailyGoalMinutes)
        : defaultDailyGoalMinutes;
    final rawWeekly = _readPositiveInt(json['weeklyGoalDays']);
    final weeklyGoalDays = rawWeekly > 0
        ? rawWeekly.clamp(minWeeklyGoalDays, maxWeeklyGoalDays)
        : defaultWeeklyGoalDays;
    final goalEnabled = json['goalEnabled'] is bool
        ? json['goalEnabled'] as bool
        : true;
    final rawPrivacy = json['picaPrivacyMode']?.toString();
    final picaPrivacyMode = rawPrivacy == picaPrivacyDurationOnly
        ? picaPrivacyDurationOnly
        : picaPrivacyFull;
    final rawShields = json['shieldUsedDays'] is List
        ? (json['shieldUsedDays'] as List).whereType<String>()
        : const <String>[];
    return ReadingStatsConfig(
      goalMode: goalMode,
      dailyGoalMinutes: dailyGoalMinutes,
      weeklyGoalDays: weeklyGoalDays,
      goalEnabled: goalEnabled,
      picaPrivacyMode: picaPrivacyMode,
      shieldUsedDays: _sanitizeShieldDays(rawShields),
    );
  }

  void writeToJson(Map<String, dynamic> out) {
    if (goalMode != goalModeDaily) out['goalMode'] = goalMode;
    if (dailyGoalMinutes != defaultDailyGoalMinutes) {
      out['dailyGoalMinutes'] = dailyGoalMinutes;
    }
    if (weeklyGoalDays != defaultWeeklyGoalDays) {
      out['weeklyGoalDays'] = weeklyGoalDays;
    }
    if (!goalEnabled) out['goalEnabled'] = false;
    if (picaPrivacyMode != picaPrivacyFull) {
      out['picaPrivacyMode'] = picaPrivacyMode;
    }
    if (shieldUsedDays.isNotEmpty) {
      out['shieldUsedDays'] = shieldUsedDays;
    }
  }

  static List<String> _sanitizeShieldDays(Iterable<String> input) {
    final valid = <String>{};
    for (final day in input) {
      final trimmed = day.trim();
      if (trimmed.length == 10 && DateTime.tryParse(trimmed) != null) {
        valid.add(trimmed);
      }
    }
    final list = valid.toList()..sort();
    if (list.length > 120) {
      return List<String>.unmodifiable(list.sublist(list.length - 120));
    }
    return List<String>.unmodifiable(list);
  }

  static int _readPositiveInt(Object? value) {
    if (value is int) return value > 0 ? value : 0;
    if (value is num && value.isFinite && value > 0) return value.toInt();
    return 0;
  }
}

/// 单日单部作品的轻量明细记录：`[primaryCount, durationSeconds, chaptersCount]`。
class DailyWorkEntry {
  final int primaryCount;
  final int durationSeconds;
  final int chaptersCount;

  const DailyWorkEntry({
    this.primaryCount = 0,
    this.durationSeconds = 0,
    this.chaptersCount = 0,
  });

  bool get isEmpty =>
      primaryCount <= 0 && durationSeconds <= 0 && chaptersCount <= 0;

  int get weight => durationSeconds * 10 + primaryCount + chaptersCount * 5;

  DailyWorkEntry merge(DailyWorkEntry other) => DailyWorkEntry(
    primaryCount: primaryCount + other.primaryCount,
    durationSeconds: durationSeconds + other.durationSeconds,
    chaptersCount: chaptersCount + other.chaptersCount,
  );

  List<int> toJson() => [primaryCount, durationSeconds, chaptersCount];

  factory DailyWorkEntry.fromJson(Object? raw) {
    if (raw is! List || raw.isEmpty) return const DailyWorkEntry();
    int at(int i) {
      if (i >= raw.length) return 0;
      final v = raw[i];
      if (v is int) return v > 0 ? v : 0;
      if (v is num && v.isFinite && v > 0) return v.toInt();
      return 0;
    }

    return DailyWorkEntry(
      primaryCount: at(0),
      durationSeconds: at(1),
      chaptersCount: at(2),
    );
  }
}

/// 单日的作品明细桶：漫画 `c` 与轻小说 `n` 分离存储。
class DailyWorksDay {
  static const String otherBucketKey = '_other';
  static const String picaOtherBucketKey = '${PicaId.prefix}_other';

  final Map<String, DailyWorkEntry> comics;
  final Map<String, DailyWorkEntry> novels;

  const DailyWorksDay({this.comics = const {}, this.novels = const {}});

  bool get isEmpty => comics.isEmpty && novels.isEmpty;

  Map<String, dynamic> toJson() => {
    if (comics.isNotEmpty)
      'c': {for (final e in comics.entries) e.key: e.value.toJson()},
    if (novels.isNotEmpty)
      'n': {for (final e in novels.entries) e.key: e.value.toJson()},
  };

  factory DailyWorksDay.fromJson(Object? raw) {
    if (raw is! Map) return const DailyWorksDay();
    Map<String, DailyWorkEntry> readDomain(Object? node) {
      if (node is! Map) return const {};
      final result = <String, DailyWorkEntry>{};
      for (final entry in node.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty) continue;
        final parsed = DailyWorkEntry.fromJson(entry.value);
        if (!parsed.isEmpty) result[key] = parsed;
      }
      return result;
    }

    return DailyWorksDay(
      comics: readDomain(raw['c']),
      novels: readDomain(raw['n']),
    );
  }
}

class ReadingStatsSnapshot {
  final int schemaVersion;
  final Map<String, ComicStat> comicMeta;
  final Map<String, int> daily;
  final DateTime? since;
  final Map<String, int> comicDurationDaily;
  final int comicTotalDurationSeconds;
  final bool comicHistoryInitialized;

  /// 哔咔独立分桶（schemaVersion >= 2 后严格与表站分离）。
  final Map<String, int> picaDaily;
  final Map<String, int> picaDurationDaily;
  final int picaTotalDurationSeconds;
  final List<int> picaHourlySec;
  final List<int> picaWeekdaySec;
  final String? picaSplitSince;

  final Map<String, NovelStat> novelMeta;
  final Map<String, int> novelDaily;
  final DateTime? novelSince;
  final Map<String, int> novelDurationDaily;
  final int novelTotalDurationSeconds;
  final bool novelHistoryInitialized;

  /// 累计节律桶：小时长度 24（0..23），星期长度 7（周一=0..周日=6）。
  final List<int> comicHourlySec;
  final List<int> novelHourlySec;
  final List<int> comicWeekdaySec;
  final List<int> novelWeekdaySec;
  final List<int> weekdaySec;

  /// 近 180 天轻量日作品明细（单日上限 30 部）。
  final Map<String, DailyWorksDay> dailyWorks;

  /// 目标与隐私偏好。
  final ReadingStatsConfig config;

  static const List<int> zeroHours = [
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
  ];
  static const List<int> zeroWeekdays = [0, 0, 0, 0, 0, 0, 0];

  const ReadingStatsSnapshot({
    this.schemaVersion = 2,
    required this.comicMeta,
    required this.daily,
    this.since,
    this.comicDurationDaily = const {},
    this.comicTotalDurationSeconds = 0,
    this.comicHistoryInitialized = false,
    this.picaDaily = const {},
    this.picaDurationDaily = const {},
    this.picaTotalDurationSeconds = 0,
    this.picaHourlySec = zeroHours,
    this.picaWeekdaySec = zeroWeekdays,
    this.picaSplitSince,
    this.novelMeta = const {},
    this.novelDaily = const {},
    this.novelSince,
    this.novelDurationDaily = const {},
    this.novelTotalDurationSeconds = 0,
    this.novelHistoryInitialized = false,
    this.comicHourlySec = zeroHours,
    this.novelHourlySec = zeroHours,
    this.comicWeekdaySec = zeroWeekdays,
    this.novelWeekdaySec = zeroWeekdays,
    this.weekdaySec = zeroWeekdays,
    this.dailyWorks = const {},
    this.config = ReadingStatsConfig.defaults,
  });

  bool get isEmpty =>
      comicMeta.isEmpty &&
      daily.isEmpty &&
      comicTotalDurationSeconds == 0 &&
      comicDurationDaily.isEmpty &&
      picaDaily.isEmpty &&
      picaTotalDurationSeconds == 0 &&
      picaDurationDaily.isEmpty &&
      novelMeta.isEmpty &&
      novelDaily.isEmpty &&
      novelTotalDurationSeconds == 0 &&
      novelDurationDaily.isEmpty &&
      dailyWorks.isEmpty;
}

class ComicStat {
  final String name;
  final List<String> tags;
  final Map<String, int> chapterImages;
  final int durationSeconds;
  final String? lastAt;
  final List<String> authors;

  /// 来源标识：`'online'` | `'pica'` | `'local'`。
  final String source;

  const ComicStat({
    required this.name,
    required this.tags,
    required this.chapterImages,
    this.durationSeconds = 0,
    this.lastAt,
    this.authors = const [],
    this.source = 'online',
  });
}

class NovelStat {
  final String name;
  final List<String> tags;
  final int totalWords;

  /// 卷 ID → 原始章节索引 → 最后阅读日期。
  /// 历史初始化只能确认已读卷而不知章节时，对应卷保留空 Map。
  final Map<String, Map<String, String>> chapters;
  final int durationSeconds;
  final String? lastAt;
  final List<String> authors;

  /// 来源标识：`'online'` | `'local'`。
  final String source;

  const NovelStat({
    required this.name,
    required this.tags,
    required this.chapters,
    this.totalWords = 0,
    this.durationSeconds = 0,
    this.lastAt,
    this.authors = const [],
    this.source = 'online',
  });
}

class TagCount {
  final String name;
  final int count;

  const TagCount({required this.name, required this.count});
}

/// 按自然日与小时边界拆分 `[start, end]` 阅读时长切片，保证切片秒数之和严格等于 [totalSeconds]。
List<({String dayKey, int hour, int weekdayIndex, int seconds})>
splitDurationByHour(
  DateTime start,
  DateTime end,
  int totalSeconds,
  String Function(DateTime) dayKeyFor,
) {
  if (totalSeconds <= 0) return const [];
  if (!end.isAfter(start)) {
    return [
      (
        dayKey: dayKeyFor(end),
        hour: end.hour,
        weekdayIndex: end.weekday - 1,
        seconds: totalSeconds,
      ),
    ];
  }

  final rawSlices =
      <({String dayKey, int hour, int weekdayIndex, int durationMs})>[];
  var cursor = start;
  var totalMs = 0;
  var guard = 0;
  while (cursor.isBefore(end) && guard < 48) {
    guard++;
    final nextHour = DateTime(
      cursor.year,
      cursor.month,
      cursor.day,
      cursor.hour + 1,
    );
    final sliceEnd = nextHour.isBefore(end) ? nextHour : end;
    final ms = sliceEnd.difference(cursor).inMilliseconds;
    if (ms > 0) {
      rawSlices.add((
        dayKey: dayKeyFor(cursor),
        hour: cursor.hour,
        weekdayIndex: cursor.weekday - 1,
        durationMs: ms,
      ));
      totalMs += ms;
    }
    cursor = sliceEnd;
  }

  if (rawSlices.isEmpty || totalMs <= 0) {
    return [
      (
        dayKey: dayKeyFor(end),
        hour: end.hour,
        weekdayIndex: end.weekday - 1,
        seconds: totalSeconds,
      ),
    ];
  }
  if (rawSlices.length == 1) {
    final only = rawSlices.first;
    return [
      (
        dayKey: only.dayKey,
        hour: only.hour,
        weekdayIndex: only.weekdayIndex,
        seconds: totalSeconds,
      ),
    ];
  }

  // 最大余额法分配整秒，确保总和精准无丢秒。
  final floors = <int>[];
  final remainders = <({int index, double frac})>[];
  var assigned = 0;
  for (var i = 0; i < rawSlices.length; i++) {
    final exact = totalSeconds * rawSlices[i].durationMs / totalMs;
    final fl = exact.floor();
    floors.add(fl);
    assigned += fl;
    remainders.add((index: i, frac: exact - fl));
  }
  final leftover = totalSeconds - assigned;
  if (leftover > 0) {
    remainders.sort((a, b) => b.frac.compareTo(a.frac));
    for (var i = 0; i < leftover && i < remainders.length; i++) {
      floors[remainders[i].index] += 1;
    }
  }

  final result = <({String dayKey, int hour, int weekdayIndex, int seconds})>[];
  for (var i = 0; i < rawSlices.length; i++) {
    final sec = floors[i];
    if (sec <= 0) continue;
    final slice = rawSlices[i];
    result.add((
      dayKey: slice.dayKey,
      hour: slice.hour,
      weekdayIndex: slice.weekdayIndex,
      seconds: sec,
    ));
  }
  return result;
}
