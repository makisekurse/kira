import 'dart:math' as math;

import '../models/general_settings.dart';
import '../models/pica_settings.dart';
import 'comic_theme_index.dart';
import 'pica_id.dart';
import 'reading_stats.dart';
import 'zh_search_normalizer.dart';

enum StatsDomain { all, comic, novel }

enum StatsRange { days7, days30, year, all }

enum StatsTagSort { duration, count }

enum PicaPrivacyMode {
  full,
  durationOnly;

  static PicaPrivacyMode fromWire(String raw) =>
      raw == ReadingStatsConfig.picaPrivacyDurationOnly
      ? PicaPrivacyMode.durationOnly
      : PicaPrivacyMode.full;

  String get wireValue => this == PicaPrivacyMode.durationOnly
      ? ReadingStatsConfig.picaPrivacyDurationOnly
      : ReadingStatsConfig.picaPrivacyFull;
}

enum StatsGoalMode {
  daily,
  weekly;

  static StatsGoalMode fromWire(String raw) =>
      raw == ReadingStatsConfig.goalModeWeekly
      ? StatsGoalMode.weekly
      : StatsGoalMode.daily;

  String get wireValue => this == StatsGoalMode.weekly
      ? ReadingStatsConfig.goalModeWeekly
      : ReadingStatsConfig.goalModeDaily;
}

/// 统计视图的隐私脱敏与屏蔽词上下文。
class StatsPrivacyContext {
  final bool hidePicaEntry;
  final bool safeMode;
  final PicaPrivacyMode picaPrivacyMode;
  final bool comicFilterEnabled;
  final Set<String> blockedThemeNamesNormalized;
  final List<({String kw, bool isAscii, String display})> blockedKeywords;
  final Set<String> picaBlockedCategoriesNorm;
  final Set<String> picaBlockedTagsNorm;

  const StatsPrivacyContext({
    this.hidePicaEntry = false,
    this.safeMode = false,
    this.picaPrivacyMode = PicaPrivacyMode.full,
    this.comicFilterEnabled = false,
    this.blockedThemeNamesNormalized = const {},
    this.blockedKeywords = const [],
    this.picaBlockedCategoriesNorm = const {},
    this.picaBlockedTagsNorm = const {},
  });

  factory StatsPrivacyContext.fromSettings({
    bool safeMode = false,
    PicaPrivacyMode picaPrivacyMode = PicaPrivacyMode.full,
    GeneralSettings? general,
    PicaSettings? pica,
    ComicThemeIndex? themeIndex,
  }) {
    final g = general ?? GeneralSettings();
    final p = pica ?? PicaSettings();
    final idx = themeIndex ?? ComicThemeIndex.instance;
    final blockedThemeNames = <String>{};
    if (g.comicFilterEnabled) {
      for (final themePw in g.comicBlockedThemeSet) {
        final normPw = ZhSearchNormalizer.normalize(themePw);
        if (normPw.isNotEmpty) blockedThemeNames.add(normPw);
        final display = idx.displayNameForTheme(themePw);
        if (display != null && display.trim().isNotEmpty) {
          final normDisplay = ZhSearchNormalizer.normalize(display);
          if (normDisplay.isNotEmpty) blockedThemeNames.add(normDisplay);
        }
      }
    }
    return StatsPrivacyContext(
      hidePicaEntry: p.hideEntry,
      safeMode: safeMode,
      picaPrivacyMode: picaPrivacyMode,
      comicFilterEnabled: g.comicFilterEnabled,
      blockedThemeNamesNormalized: blockedThemeNames,
      blockedKeywords: g.comicFilterEnabled
          ? g.comicBlockedCompiledKeywords
          : const [],
      picaBlockedCategoriesNorm: g.comicFilterEnabled
          ? p.blockedCategoryNormSet
          : const {},
      picaBlockedTagsNorm: g.comicFilterEnabled
          ? p.blockedTagNormSet
          : const {},
    );
  }

  /// 是否应隐藏所有哔咔作品名、标签与明细。
  bool get hidePicaWorks => hidePicaEntry || safeMode;

  /// 是否应连同哔咔产生的总时长、热力图与节律一并彻底隐藏。
  bool get hidePicaTotals =>
      hidePicaWorks && picaPrivacyMode == PicaPrivacyMode.full;

  bool isWorkHidden(String pathWord) =>
      hidePicaWorks && PicaId.isPica(pathWord);

  bool isTagBlocked(String rawTag) {
    final trimmed = rawTag.trim();
    if (trimmed.isEmpty) return true;
    if (!comicFilterEnabled) return false;
    final norm = ZhSearchNormalizer.normalize(trimmed);
    if (norm.isEmpty) return true;
    if (blockedThemeNamesNormalized.contains(norm) ||
        picaBlockedCategoriesNorm.contains(norm) ||
        picaBlockedTagsNorm.contains(norm)) {
      return true;
    }
    for (final item in blockedKeywords) {
      if (item.kw.isEmpty) continue;
      if (item.isAscii) {
        if (_containsAsciiWord(norm, item.kw)) return true;
      } else if (norm.contains(item.kw)) {
        return true;
      }
    }
    return false;
  }

  static bool _containsAsciiWord(String haystack, String needle) {
    var start = 0;
    while (true) {
      final idx = haystack.indexOf(needle, start);
      if (idx < 0) return false;
      final beforeOk =
          idx == 0 || !_isAsciiAlphaNum(haystack.codeUnitAt(idx - 1));
      final afterPos = idx + needle.length;
      final afterOk =
          afterPos >= haystack.length ||
          !_isAsciiAlphaNum(haystack.codeUnitAt(afterPos));
      if (beforeOk && afterOk) return true;
      start = idx + 1;
    }
  }

  static bool _isAsciiAlphaNum(int code) =>
      (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A);
}

class DailyPoint {
  final String dayKey;
  final DateTime date;
  final int comicDurationSeconds;
  final int novelDurationSeconds;
  final int comicPages;
  final int novelWords;

  const DailyPoint({
    required this.dayKey,
    required this.date,
    required this.comicDurationSeconds,
    required this.novelDurationSeconds,
    required this.comicPages,
    required this.novelWords,
  });

  int get totalDurationSeconds => comicDurationSeconds + novelDurationSeconds;
}

class DailyWorkSummary {
  final String pathWord;
  final String name;
  final bool isNovel;
  final String source;
  final int primaryCount;
  final int durationSeconds;
  final int chaptersCount;
  final bool isOtherBucket;

  const DailyWorkSummary({
    required this.pathWord,
    required this.name,
    required this.isNovel,
    required this.source,
    required this.primaryCount,
    required this.durationSeconds,
    required this.chaptersCount,
    this.isOtherBucket = false,
  });
}

class TopWorkStat {
  final String pathWord;
  final String name;
  final bool isNovel;
  final String source;
  final int durationSeconds;
  final int primaryCount;
  final int chaptersCount;
  final int volumesCount;
  final String? lastAt;
  final List<String> authors;
  final List<String> tags;
  final double shareRatio;

  const TopWorkStat({
    required this.pathWord,
    required this.name,
    required this.isNovel,
    required this.source,
    required this.durationSeconds,
    required this.primaryCount,
    required this.chaptersCount,
    this.volumesCount = 0,
    this.lastAt,
    this.authors = const [],
    this.tags = const [],
    this.shareRatio = 0,
  });
}

class TagStat {
  final String name;
  final int worksCount;
  final int chaptersCount;
  final int durationSeconds;
  final double shareRatio;
  final List<TopWorkStat> matchingWorks;

  const TagStat({
    required this.name,
    required this.worksCount,
    required this.chaptersCount,
    required this.durationSeconds,
    required this.shareRatio,
    this.matchingWorks = const [],
  });
}

class AuthorStat {
  final String name;
  final String normalizedKey;
  final int worksCount;
  final int durationSeconds;
  final double shareRatio;
  final List<TopWorkStat> works;

  const AuthorStat({
    required this.name,
    required this.normalizedKey,
    required this.worksCount,
    required this.durationSeconds,
    required this.shareRatio,
    this.works = const [],
  });
}

class SourceShareStat {
  /// `'online_comic'` | `'pica'` | `'local_comic'` | `'online_novel'` | `'local_novel'`
  final String sourceKey;
  final int worksCount;
  final int durationSeconds;
  final double shareRatio;

  const SourceShareStat({
    required this.sourceKey,
    required this.worksCount,
    required this.durationSeconds,
    required this.shareRatio,
  });
}

class ReadingPersona {
  final String title;
  final String scheduleBadge;
  final String commentary;
  final int peakHour;
  final int peakWeekday;

  const ReadingPersona({
    required this.title,
    required this.scheduleBadge,
    required this.commentary,
    required this.peakHour,
    required this.peakWeekday,
  });
}

class ReadingMilestone {
  final String id;
  final String iconKey;
  final String title;
  final String description;
  final bool unlocked;
  final double progress;
  final String currentLabel;
  final String targetLabel;
  final String? heroWorkName;

  const ReadingMilestone({
    required this.id,
    required this.iconKey,
    required this.title,
    required this.description,
    required this.unlocked,
    required this.progress,
    required this.currentLabel,
    required this.targetLabel,
    this.heroWorkName,
  });
}

/// 一次性面向 UI 算好的全量阅读统计视图模型（纯内存计算，零 I/O）。
class StatsViewData {
  final StatsDomain domain;
  final StatsRange range;
  final DateTime computedAt;

  final int totalDurationSeconds;
  final int comicDurationSeconds;
  final int novelDurationSeconds;
  final double comicDurationRatio;
  final double novelDurationRatio;
  final double? durationDeltaRatio;
  final int previousPeriodDurationSeconds;

  final int comicsCount;
  final int comicChaptersCount;
  final int comicPagesCount;
  final int novelsCount;
  final int novelVolumesCount;
  final int novelChaptersCount;
  final int novelWordsCount;
  final double? comicPagesPerHour;
  final double? novelWordsPerMinute;
  final double equivalentMangaVolumes;
  final double equivalentLightNovels;
  final int activeDaysCount;
  final DateTime? recordingSince;

  final ReadingStatsConfig config;
  final int todayDurationSeconds;
  final double dailyGoalProgress;
  final int weekActiveDays;
  final int weekDurationSeconds;
  final double weeklyGoalProgress;
  final int currentStreakDays;
  final int longestStreakDays;
  final int availableShields;
  final int consumedShieldsInStreak;
  final List<String> autoShieldDates;

  final bool isPurePicaLegacyHidden;
  final bool hasLegacyMixedPica;

  final List<DailyPoint> dailySeries;
  final Map<String, int> heatmapDurationDaily;
  final Map<String, int> heatmapPrimaryDaily;
  final Map<String, List<DailyWorkSummary>> dailyWorksByDay;

  final bool isTopWorksPeriodExact;
  final List<TopWorkStat> topWorks;
  final List<TagStat> topTagsByDuration;
  final List<TagStat> topTagsByCount;
  final List<AuthorStat> topAuthors;
  final List<SourceShareStat> sourceShares;

  final List<int> hourlySeconds;
  final List<int> comicHourlySeconds;
  final List<int> novelHourlySeconds;
  final List<int> weekdaySeconds;

  final ReadingPersona persona;
  final List<ReadingMilestone> milestones;

  const StatsViewData({
    required this.domain,
    required this.range,
    required this.computedAt,
    required this.totalDurationSeconds,
    required this.comicDurationSeconds,
    required this.novelDurationSeconds,
    required this.comicDurationRatio,
    required this.novelDurationRatio,
    required this.durationDeltaRatio,
    required this.previousPeriodDurationSeconds,
    required this.comicsCount,
    required this.comicChaptersCount,
    required this.comicPagesCount,
    required this.novelsCount,
    required this.novelVolumesCount,
    required this.novelChaptersCount,
    required this.novelWordsCount,
    required this.comicPagesPerHour,
    required this.novelWordsPerMinute,
    required this.equivalentMangaVolumes,
    required this.equivalentLightNovels,
    required this.activeDaysCount,
    required this.recordingSince,
    required this.config,
    required this.todayDurationSeconds,
    required this.dailyGoalProgress,
    required this.weekActiveDays,
    required this.weekDurationSeconds,
    required this.weeklyGoalProgress,
    required this.currentStreakDays,
    required this.longestStreakDays,
    required this.availableShields,
    required this.consumedShieldsInStreak,
    required this.autoShieldDates,
    required this.isPurePicaLegacyHidden,
    required this.hasLegacyMixedPica,
    required this.dailySeries,
    required this.heatmapDurationDaily,
    required this.heatmapPrimaryDaily,
    required this.dailyWorksByDay,
    required this.isTopWorksPeriodExact,
    required this.topWorks,
    required this.topTagsByDuration,
    required this.topTagsByCount,
    required this.topAuthors,
    required this.sourceShares,
    required this.hourlySeconds,
    required this.comicHourlySeconds,
    required this.novelHourlySeconds,
    required this.weekdaySeconds,
    required this.persona,
    required this.milestones,
  });

  bool get hasAnyVisibleData =>
      totalDurationSeconds > 0 ||
      comicsCount > 0 ||
      comicPagesCount > 0 ||
      novelsCount > 0 ||
      novelWordsCount > 0 ||
      heatmapDurationDaily.isNotEmpty ||
      heatmapPrimaryDaily.isNotEmpty;

  List<DailyWorkSummary> worksForDay(String dayKey) =>
      dailyWorksByDay[dayKey] ?? const [];

  List<TagStat> tagsForSort(StatsTagSort sort) =>
      sort == StatsTagSort.duration ? topTagsByDuration : topTagsByCount;

  static StatsViewData compute({
    required ReadingStatsSnapshot snapshot,
    required StatsDomain domain,
    required StatsRange range,
    required StatsPrivacyContext privacy,
    int safeFavoriteImageCount = 0,
    int offlineCompletedWorksCount = 0,
    DateTime? now,
  }) {
    final clockNow = (now ?? DateTime.now()).toLocal();
    final todayDate = DateTime(clockNow.year, clockNow.month, clockNow.day);
    final todayKey = ReadingStats.dayKeyFor(todayDate);

    final includeComics = domain != StatsDomain.novel;
    final includeNovels = domain != StatsDomain.comic;

    // 1. 哔咔隐私边界判定（区分纯哔咔老数据隐藏 vs 混合老数据提示）。
    final hasAnyPicaWork =
        snapshot.comicMeta.keys.any(PicaId.isPica) ||
        snapshot.picaDaily.isNotEmpty ||
        snapshot.picaDurationDaily.isNotEmpty ||
        snapshot.picaTotalDurationSeconds > 0;
    final hasNonPicaComicWork = snapshot.comicMeta.keys.any(
      (pw) => !PicaId.isPica(pw),
    );
    final splitSince = snapshot.picaSplitSince;
    final hasLegacyComicDailyBeforeSplit =
        splitSince != null &&
        (snapshot.daily.keys.any((d) => d.compareTo(splitSince) < 0) ||
            snapshot.comicDurationDaily.keys.any(
              (d) => d.compareTo(splitSince) < 0,
            ));

    final isPurePicaLegacyHidden =
        privacy.hidePicaTotals &&
        !hasNonPicaComicWork &&
        hasAnyPicaWork &&
        (snapshot.daily.isNotEmpty ||
            snapshot.comicDurationDaily.isNotEmpty ||
            snapshot.comicTotalDurationSeconds > 0);
    final hasLegacyMixedPica =
        privacy.hidePicaWorks &&
        hasNonPicaComicWork &&
        hasAnyPicaWork &&
        hasLegacyComicDailyBeforeSplit;

    // 2. 构建隐私过滤后的日级映射与累计节律桶。
    final visibleComicPagesDaily = <String, int>{};
    final visibleComicDurationDaily = <String, int>{};
    var visibleComicTotalDurationAllTime = 0;

    if (includeComics && !isPurePicaLegacyHidden) {
      visibleComicPagesDaily.addAll(snapshot.daily);
      visibleComicDurationDaily.addAll(snapshot.comicDurationDaily);
      visibleComicTotalDurationAllTime += nonPicaComicDurationSeconds(snapshot);
    }
    if (includeComics && !privacy.hidePicaTotals) {
      if (!privacy.hidePicaWorks) {
        snapshot.picaDaily.forEach((day, count) {
          visibleComicPagesDaily[day] =
              (visibleComicPagesDaily[day] ?? 0) + count;
        });
      }
      snapshot.picaDurationDaily.forEach((day, sec) {
        visibleComicDurationDaily[day] =
            (visibleComicDurationDaily[day] ?? 0) + sec;
      });
      visibleComicTotalDurationAllTime += picaDurationSeconds(snapshot);
    }

    final visibleNovelWordsDaily = includeNovels
        ? Map<String, int>.of(snapshot.novelDaily)
        : const <String, int>{};
    final visibleNovelDurationDaily = includeNovels
        ? Map<String, int>.of(snapshot.novelDurationDaily)
        : const <String, int>{};
    final visibleNovelTotalDurationAllTime = includeNovels
        ? _novelTotalDuration(snapshot)
        : 0;

    // 累计节律桶（小时 24 + 星期 7）
    final comicHourly = List<int>.filled(24, 0);
    final novelHourly = List<int>.filled(24, 0);
    final combinedHourly = List<int>.filled(24, 0);
    final combinedWeekday = List<int>.filled(7, 0);
    if (includeComics && !isPurePicaLegacyHidden) {
      for (var h = 0; h < 24; h++) {
        comicHourly[h] += snapshot.comicHourlySec[h];
      }
      for (var w = 0; w < 7; w++) {
        combinedWeekday[w] += snapshot.comicWeekdaySec[w];
      }
    }
    if (includeComics && !privacy.hidePicaTotals) {
      for (var h = 0; h < 24; h++) {
        comicHourly[h] += snapshot.picaHourlySec[h];
      }
      for (var w = 0; w < 7; w++) {
        combinedWeekday[w] += snapshot.picaWeekdaySec[w];
      }
    }
    if (includeNovels) {
      for (var h = 0; h < 24; h++) {
        novelHourly[h] += snapshot.novelHourlySec[h];
      }
      for (var w = 0; w < 7; w++) {
        combinedWeekday[w] += snapshot.novelWeekdaySec[w];
      }
    }
    for (var h = 0; h < 24; h++) {
      combinedHourly[h] = comicHourly[h] + novelHourly[h];
    }
    // 若星期桶尚全零但存在日时长数据（旧版升级数据），按日时长回推星期节律。
    if (_isAllZero(combinedWeekday)) {
      void foldDailyToWeekday(Map<String, int> map) {
        for (final e in map.entries) {
          final dt = DateTime.tryParse(e.key);
          if (dt != null && e.value > 0) {
            combinedWeekday[dt.weekday - 1] += e.value;
          }
        }
      }

      foldDailyToWeekday(visibleComicDurationDaily);
      foldDailyToWeekday(visibleNovelDurationDaily);
    }

    // 3. 热力图按日字典（全历史 730 天，严格按域与隐私过滤）。
    final heatmapDurationDaily = <String, int>{};
    final heatmapPrimaryDaily = <String, int>{};
    void addToMap(Map<String, int> target, Map<String, int> source) {
      source.forEach((day, val) {
        if (val > 0) target[day] = (target[day] ?? 0) + val;
      });
    }

    addToMap(heatmapDurationDaily, visibleComicDurationDaily);
    addToMap(heatmapDurationDaily, visibleNovelDurationDaily);
    if (domain == StatsDomain.comic) {
      addToMap(heatmapPrimaryDaily, visibleComicPagesDaily);
    } else if (domain == StatsDomain.novel) {
      addToMap(heatmapPrimaryDaily, visibleNovelWordsDaily);
    } else {
      // 全部域的主指标热力图优先展示阅读分钟数，时长为 0 但有页/字时按活跃=1 兜底。
      final allDays = <String>{
        ...heatmapDurationDaily.keys,
        ...visibleComicPagesDaily.keys,
        ...visibleNovelWordsDaily.keys,
      };
      for (final day in allDays) {
        final sec = heatmapDurationDaily[day] ?? 0;
        if (sec > 0) {
          heatmapPrimaryDaily[day] = math.max(1, (sec / 60).round());
        } else {
          final activity =
              (visibleComicPagesDaily[day] ?? 0) +
              (visibleNovelWordsDaily[day] ?? 0);
          if (activity > 0) heatmapPrimaryDaily[day] = 1;
        }
      }
    }

    // 4. 计算所选时间范围与上周期边界。
    final rangeBounds = _resolveRangeBounds(
      range: range,
      todayDate: todayDate,
      allActiveDayKeys: {
        ...visibleComicPagesDaily.keys,
        ...visibleComicDurationDaily.keys,
        ...visibleNovelWordsDaily.keys,
        ...visibleNovelDurationDaily.keys,
      },
    );
    final startKey = rangeBounds.startKey;
    final prevStartKey = rangeBounds.prevStartKey;
    final prevEndKey = rangeBounds.prevEndKey;

    bool inCurrentRange(String dayKey) =>
        dayKey.compareTo(startKey) >= 0 && dayKey.compareTo(todayKey) <= 0;
    bool inPrevRange(String dayKey) =>
        prevStartKey != null &&
        prevEndKey != null &&
        dayKey.compareTo(prevStartKey) >= 0 &&
        dayKey.compareTo(prevEndKey) <= 0;

    // 5. 构建趋势序列 dailySeries（连续补齐空白日）。
    final dailySeries = <DailyPoint>[];
    final seriesDays = todayDate.difference(rangeBounds.seriesStart).inDays + 1;
    final activeDaysInRange = <String>{};
    for (var i = 0; i < seriesDays; i++) {
      final d = rangeBounds.seriesStart.add(Duration(days: i));
      final key = ReadingStats.dayKeyFor(d);
      final cDur = visibleComicDurationDaily[key] ?? 0;
      final nDur = visibleNovelDurationDaily[key] ?? 0;
      final cPages = visibleComicPagesDaily[key] ?? 0;
      final nWords = visibleNovelWordsDaily[key] ?? 0;
      if (cDur > 0 || nDur > 0 || cPages > 0 || nWords > 0) {
        activeDaysInRange.add(key);
      }
      dailySeries.add(
        DailyPoint(
          dayKey: key,
          date: d,
          comicDurationSeconds: cDur,
          novelDurationSeconds: nDur,
          comicPages: cPages,
          novelWords: nWords,
        ),
      );
    }

    // 6. 汇总周期内核心数字与环比。
    int sumInRange(Map<String, int> map) {
      var total = 0;
      map.forEach((day, val) {
        if (val > 0 && inCurrentRange(day)) total += val;
      });
      return total;
    }

    int sumInPrev(Map<String, int> map) {
      var total = 0;
      map.forEach((day, val) {
        if (val > 0 && inPrevRange(day)) total += val;
      });
      return total;
    }

    final comicDur = range == StatsRange.all
        ? visibleComicTotalDurationAllTime
        : sumInRange(visibleComicDurationDaily);
    final novelDur = range == StatsRange.all
        ? visibleNovelTotalDurationAllTime
        : sumInRange(visibleNovelDurationDaily);
    final totalDur = comicDur + novelDur;
    final comicDurRatio = totalDur > 0 ? comicDur / totalDur : 0.0;
    final novelDurRatio = totalDur > 0 ? novelDur / totalDur : 0.0;

    final prevDuration = range == StatsRange.all
        ? 0
        : sumInPrev(visibleComicDurationDaily) +
              sumInPrev(visibleNovelDurationDaily);
    final double? durationDeltaRatio =
        (range != StatsRange.all && prevDuration > 0)
        ? (totalDur - prevDuration) / prevDuration
        : null;

    // 7. 过滤可见作品元数据，并构建当日阅读账单 dailyWorksByDay。
    final visibleComicMeta = <String, ComicStat>{
      if (includeComics)
        for (final entry in snapshot.comicMeta.entries)
          if (!privacy.isWorkHidden(entry.key)) entry.key: entry.value,
    };
    final visibleNovelMeta = includeNovels
        ? snapshot.novelMeta
        : const <String, NovelStat>{};

    final dailyWorksByDay = <String, List<DailyWorkSummary>>{};
    snapshot.dailyWorks.forEach((dayKey, dayData) {
      final list = <DailyWorkSummary>[];
      if (includeComics) {
        dayData.comics.forEach((pw, item) {
          if (privacy.isWorkHidden(pw)) return;
          final isOther =
              pw == DailyWorksDay.otherBucketKey ||
              pw == DailyWorksDay.picaOtherBucketKey;
          final meta = visibleComicMeta[pw];
          final source = PicaId.isPica(pw)
              ? 'pica'
              : (meta?.source ?? 'online');
          list.add(
            DailyWorkSummary(
              pathWord: pw,
              name: isOther
                  ? '其他漫画'
                  : (meta != null && meta.name.isNotEmpty ? meta.name : pw),
              isNovel: false,
              source: source,
              primaryCount: item.primaryCount,
              durationSeconds: item.durationSeconds,
              chaptersCount: item.chaptersCount,
              isOtherBucket: isOther,
            ),
          );
        });
      }
      if (includeNovels) {
        dayData.novels.forEach((pw, item) {
          final isOther = pw == DailyWorksDay.otherBucketKey;
          final meta = visibleNovelMeta[pw];
          list.add(
            DailyWorkSummary(
              pathWord: pw,
              name: isOther
                  ? '其他轻小说'
                  : (meta != null && meta.name.isNotEmpty ? meta.name : pw),
              isNovel: true,
              source: meta?.source ?? 'online',
              primaryCount: item.primaryCount,
              durationSeconds: item.durationSeconds,
              chaptersCount: item.chaptersCount,
              isOtherBucket: isOther,
            ),
          );
        });
      }
      if (list.isNotEmpty) {
        list.sort((a, b) {
          if (a.isOtherBucket != b.isOtherBucket) {
            return a.isOtherBucket ? 1 : -1;
          }
          final durCmp = b.durationSeconds.compareTo(a.durationSeconds);
          if (durCmp != 0) return durCmp;
          final chCmp = b.chaptersCount.compareTo(a.chaptersCount);
          if (chCmp != 0) return chCmp;
          return b.primaryCount.compareTo(a.primaryCount);
        });
        dailyWorksByDay[dayKey] = List<DailyWorkSummary>.unmodifiable(list);
      }
    });

    // 8. 构建 Top Works、周期内/全量作品数/话数/页字数。
    final isTopWorksPeriodExact =
        range == StatsRange.days7 || range == StatsRange.days30;
    final allRankedWorks = _buildWorksList(
      isPeriodExact: isTopWorksPeriodExact,
      inCurrentRange: inCurrentRange,
      dailyWorksByDay: dailyWorksByDay,
      visibleComicMeta: visibleComicMeta,
      visibleNovelMeta: visibleNovelMeta,
      privacy: privacy,
    );

    final int comicsCount;
    final int comicChaptersCount;
    final int comicPagesCount;
    final int novelsCount;
    final int novelVolumesCount;
    final int novelChaptersCount;
    final int novelWordsCount;

    if (range == StatsRange.all) {
      comicsCount = visibleComicMeta.length;
      comicChaptersCount = visibleComicMeta.values.fold<int>(
        0,
        (sum, c) => sum + c.chapterImages.length,
      );
      comicPagesCount = visibleComicMeta.values.fold<int>(
        0,
        (sum, c) =>
            sum + c.chapterImages.values.fold<int>(0, (acc, n) => acc + n),
      );
      novelsCount = visibleNovelMeta.length;
      novelVolumesCount = visibleNovelMeta.values.fold<int>(
        0,
        (sum, n) => sum + n.chapters.length,
      );
      novelChaptersCount = visibleNovelMeta.values.fold<int>(
        0,
        (sum, n) =>
            sum + n.chapters.values.fold<int>(0, (acc, v) => acc + v.length),
      );
      novelWordsCount = visibleNovelMeta.values.fold<int>(
        0,
        (sum, n) => sum + n.totalWords,
      );
    } else {
      comicPagesCount = sumInRange(visibleComicPagesDaily);
      novelWordsCount = sumInRange(visibleNovelWordsDaily);
      // 周期内本数与话数从 dailyWorks 聚合（若无明细则优雅为 0）。
      final comicIds = <String>{};
      final novelIds = <String>{};
      var cCh = 0;
      var nCh = 0;
      dailyWorksByDay.forEach((day, items) {
        if (!inCurrentRange(day)) return;
        for (final item in items) {
          if (item.isNovel) {
            if (!item.isOtherBucket) novelIds.add(item.pathWord);
            nCh += item.chaptersCount;
          } else {
            if (!item.isOtherBucket) comicIds.add(item.pathWord);
            cCh += item.chaptersCount;
          }
        }
      });
      comicsCount = comicIds.length;
      comicChaptersCount = cCh;
      novelsCount = novelIds.length;
      // 周期内无独立卷明细，统计当期读过的新小说卷以 chapters 日期为准。
      var nVol = 0;
      for (final novel in visibleNovelMeta.values) {
        for (final vol in novel.chapters.values) {
          if (vol.values.any(inCurrentRange)) nVol++;
        }
      }
      novelVolumesCount = nVol;
      novelChaptersCount = nCh;
    }

    // 阅读速度（低样本噪声门控）
    final double? comicPagesPerHour = (comicDur >= 60 && comicPagesCount >= 3)
        ? comicPagesCount * 3600.0 / comicDur
        : null;
    final double? novelWordsPerMinute =
        (novelDur >= 60 && novelWordsCount >= 50)
        ? novelWordsCount * 60.0 / novelDur
        : null;

    // 9. 标签、作者、来源分布。
    final topTagsByDuration = _buildTopTags(
      works: allRankedWorks,
      byDuration: true,
      privacy: privacy,
    );
    final topTagsByCount = _buildTopTags(
      works: allRankedWorks,
      byDuration: false,
      privacy: privacy,
    );
    final topAuthors = _buildTopAuthors(allRankedWorks);
    final sourceShares = _buildSourceShares(
      works: allRankedWorks,
      includeComics: includeComics,
      includeNovels: includeNovels,
      hidePicaWorks: privacy.hidePicaWorks,
    );

    // 10. 今日/本周目标与宽容 Streak（含「富坚休刊护盾」）。
    final todayDur = heatmapDurationDaily[todayKey] ?? 0;
    final goalMinutes = snapshot.config.dailyGoalMinutes;
    final dailyGoalProgress = goalMinutes > 0
        ? todayDur / (goalMinutes * 60.0)
        : 0.0;

    final weekStart = todayDate.subtract(Duration(days: todayDate.weekday - 1));
    var weekActiveDays = 0;
    var weekDurationSeconds = 0;
    for (var i = 0; i < 7; i++) {
      final d = weekStart.add(Duration(days: i));
      if (d.isAfter(todayDate)) break;
      final key = ReadingStats.dayKeyFor(d);
      final dur = heatmapDurationDaily[key] ?? 0;
      final primary = heatmapPrimaryDaily[key] ?? 0;
      if (dur > 0 || primary > 0) weekActiveDays++;
      weekDurationSeconds += dur;
    }
    final weeklyGoalProgress = snapshot.config.weeklyGoalDays > 0
        ? weekActiveDays / snapshot.config.weeklyGoalDays
        : 0.0;

    final activeDaysAll = <String>{
      for (final e in heatmapDurationDaily.entries)
        if (e.value > 0) e.key,
      for (final e in heatmapPrimaryDaily.entries)
        if (e.value > 0) e.key,
    };
    final streak = _computeStreakWithShields(
      activeDays: activeDaysAll,
      today: todayDate,
      manualShieldDays: snapshot.config.shieldUsedDays,
    );

    // 11. 记录起始日（严格只看可见域，不泄露隐藏哔咔起始日）。
    DateTime? recordingSince;
    void considerDate(DateTime? dt) {
      if (dt == null) return;
      if (recordingSince == null || dt.isBefore(recordingSince!)) {
        recordingSince = dt;
      }
    }

    if (includeComics && !isPurePicaLegacyHidden) {
      considerDate(snapshot.since);
    }
    if (includeNovels) {
      considerDate(snapshot.novelSince);
    }
    for (final day in activeDaysAll) {
      considerDate(DateTime.tryParse(day));
    }

    // 12. 本地规则人设 & 静默里程碑徽章。
    final persona = _buildPersona(
      hourlySeconds: combinedHourly,
      weekdaySeconds: combinedWeekday,
      comicDuration: comicDur,
      novelDuration: novelDur,
      topTags: topTagsByDuration.isNotEmpty
          ? topTagsByDuration
          : topTagsByCount,
      streakDays: streak.current,
    );
    final milestones = _buildMilestones(
      snapshot: snapshot,
      privacy: privacy,
      isPurePicaLegacyHidden: isPurePicaLegacyHidden,
      longestStreak: streak.longest,
      safeFavoriteImageCount: safeFavoriteImageCount,
      offlineCompletedWorksCount: offlineCompletedWorksCount,
      topWorks: allRankedWorks,
    );

    return StatsViewData(
      domain: domain,
      range: range,
      computedAt: clockNow,
      totalDurationSeconds: totalDur,
      comicDurationSeconds: comicDur,
      novelDurationSeconds: novelDur,
      comicDurationRatio: comicDurRatio,
      novelDurationRatio: novelDurRatio,
      durationDeltaRatio: durationDeltaRatio,
      previousPeriodDurationSeconds: prevDuration,
      comicsCount: comicsCount,
      comicChaptersCount: comicChaptersCount,
      comicPagesCount: comicPagesCount,
      novelsCount: novelsCount,
      novelVolumesCount: novelVolumesCount,
      novelChaptersCount: novelChaptersCount,
      novelWordsCount: novelWordsCount,
      comicPagesPerHour: comicPagesPerHour,
      novelWordsPerMinute: novelWordsPerMinute,
      equivalentMangaVolumes: comicPagesCount / 200.0,
      equivalentLightNovels: novelWordsCount / 100000.0,
      activeDaysCount: range == StatsRange.all
          ? activeDaysAll.length
          : activeDaysInRange.length,
      recordingSince: recordingSince,
      config: snapshot.config,
      todayDurationSeconds: todayDur,
      dailyGoalProgress: dailyGoalProgress,
      weekActiveDays: weekActiveDays,
      weekDurationSeconds: weekDurationSeconds,
      weeklyGoalProgress: weeklyGoalProgress,
      currentStreakDays: streak.current,
      longestStreakDays: streak.longest,
      availableShields: streak.availableShields,
      consumedShieldsInStreak: streak.consumedInCurrent,
      autoShieldDates: streak.shieldDates,
      isPurePicaLegacyHidden: isPurePicaLegacyHidden,
      hasLegacyMixedPica: hasLegacyMixedPica,
      dailySeries: List<DailyPoint>.unmodifiable(dailySeries),
      heatmapDurationDaily: Map<String, int>.unmodifiable(heatmapDurationDaily),
      heatmapPrimaryDaily: Map<String, int>.unmodifiable(heatmapPrimaryDaily),
      dailyWorksByDay: Map<String, List<DailyWorkSummary>>.unmodifiable(
        dailyWorksByDay,
      ),
      isTopWorksPeriodExact: isTopWorksPeriodExact,
      topWorks: List<TopWorkStat>.unmodifiable(allRankedWorks.take(15)),
      topTagsByDuration: List<TagStat>.unmodifiable(topTagsByDuration),
      topTagsByCount: List<TagStat>.unmodifiable(topTagsByCount),
      topAuthors: List<AuthorStat>.unmodifiable(topAuthors),
      sourceShares: List<SourceShareStat>.unmodifiable(sourceShares),
      hourlySeconds: List<int>.unmodifiable(combinedHourly),
      comicHourlySeconds: List<int>.unmodifiable(comicHourly),
      novelHourlySeconds: List<int>.unmodifiable(novelHourly),
      weekdaySeconds: List<int>.unmodifiable(combinedWeekday),
      persona: persona,
      milestones: List<ReadingMilestone>.unmodifiable(milestones),
    );
  }

  static ({
    String startKey,
    DateTime seriesStart,
    String? prevStartKey,
    String? prevEndKey,
  })
  _resolveRangeBounds({
    required StatsRange range,
    required DateTime todayDate,
    required Set<String> allActiveDayKeys,
  }) {
    switch (range) {
      case StatsRange.days7:
        final start = todayDate.subtract(const Duration(days: 6));
        final prevEnd = start.subtract(const Duration(days: 1));
        final prevStart = prevEnd.subtract(const Duration(days: 6));
        return (
          startKey: ReadingStats.dayKeyFor(start),
          seriesStart: start,
          prevStartKey: ReadingStats.dayKeyFor(prevStart),
          prevEndKey: ReadingStats.dayKeyFor(prevEnd),
        );
      case StatsRange.days30:
        final start = todayDate.subtract(const Duration(days: 29));
        final prevEnd = start.subtract(const Duration(days: 1));
        final prevStart = prevEnd.subtract(const Duration(days: 29));
        return (
          startKey: ReadingStats.dayKeyFor(start),
          seriesStart: start,
          prevStartKey: ReadingStats.dayKeyFor(prevStart),
          prevEndKey: ReadingStats.dayKeyFor(prevEnd),
        );
      case StatsRange.year:
        final start = DateTime(todayDate.year);
        final prevStart = DateTime(todayDate.year - 1);
        final prevEnd = DateTime(
          todayDate.year - 1,
          todayDate.month,
          todayDate.day,
        );
        return (
          startKey: ReadingStats.dayKeyFor(start),
          seriesStart: start,
          prevStartKey: ReadingStats.dayKeyFor(prevStart),
          prevEndKey: ReadingStats.dayKeyFor(prevEnd),
        );
      case StatsRange.all:
        DateTime? earliest;
        for (final key in allActiveDayKeys) {
          final dt = DateTime.tryParse(key);
          if (dt != null && (earliest == null || dt.isBefore(earliest))) {
            earliest = dt;
          }
        }
        final minStart = todayDate.subtract(const Duration(days: 364));
        final defaultStart = todayDate.subtract(const Duration(days: 29));
        final seriesStart = earliest == null
            ? defaultStart
            : (earliest.isBefore(minStart) ? minStart : earliest);
        return (
          startKey: '0000-00-00',
          seriesStart: seriesStart.isAfter(todayDate) ? todayDate : seriesStart,
          prevStartKey: null,
          prevEndKey: null,
        );
    }
  }

  static List<TopWorkStat> _buildWorksList({
    required bool isPeriodExact,
    required bool Function(String) inCurrentRange,
    required Map<String, List<DailyWorkSummary>> dailyWorksByDay,
    required Map<String, ComicStat> visibleComicMeta,
    required Map<String, NovelStat> visibleNovelMeta,
    required StatsPrivacyContext privacy,
  }) {
    final raw = <TopWorkStat>[];

    if (isPeriodExact) {
      final comicAgg =
          <String, ({int primary, int dur, int ch, String? lastAt})>{};
      final novelAgg =
          <String, ({int primary, int dur, int ch, String? lastAt})>{};
      dailyWorksByDay.forEach((day, items) {
        if (!inCurrentRange(day)) return;
        for (final item in items) {
          if (item.isOtherBucket) continue;
          final target = item.isNovel ? novelAgg : comicAgg;
          final prev = target[item.pathWord];
          final nextLast =
              prev?.lastAt == null || day.compareTo(prev!.lastAt!) > 0
              ? day
              : prev.lastAt;
          target[item.pathWord] = (
            primary: (prev?.primary ?? 0) + item.primaryCount,
            dur: (prev?.dur ?? 0) + item.durationSeconds,
            ch: (prev?.ch ?? 0) + item.chaptersCount,
            lastAt: nextLast,
          );
        }
      });

      comicAgg.forEach((pw, agg) {
        final meta = visibleComicMeta[pw];
        final visibleTags = [
          for (final t in meta?.tags ?? const <String>[])
            if (!privacy.isTagBlocked(t)) t,
        ];
        raw.add(
          TopWorkStat(
            pathWord: pw,
            name: meta != null && meta.name.isNotEmpty ? meta.name : pw,
            isNovel: false,
            source: PicaId.isPica(pw) ? 'pica' : (meta?.source ?? 'online'),
            durationSeconds: agg.dur,
            primaryCount: agg.primary,
            chaptersCount: agg.ch,
            lastAt: agg.lastAt ?? meta?.lastAt,
            authors: meta?.authors ?? const [],
            tags: visibleTags,
          ),
        );
      });

      novelAgg.forEach((pw, agg) {
        final meta = visibleNovelMeta[pw];
        final visibleTags = [
          for (final t in meta?.tags ?? const <String>[])
            if (!privacy.isTagBlocked(t)) t,
        ];
        raw.add(
          TopWorkStat(
            pathWord: pw,
            name: meta != null && meta.name.isNotEmpty ? meta.name : pw,
            isNovel: true,
            source: meta?.source ?? 'online',
            durationSeconds: agg.dur,
            primaryCount: agg.primary,
            chaptersCount: agg.ch,
            volumesCount: meta?.chapters.length ?? 0,
            lastAt: agg.lastAt ?? meta?.lastAt,
            authors: meta?.authors ?? const [],
            tags: visibleTags,
          ),
        );
      });
    } else {
      visibleComicMeta.forEach((pw, meta) {
        final pages = meta.chapterImages.values.fold<int>(0, (a, b) => a + b);
        final visibleTags = [
          for (final t in meta.tags)
            if (!privacy.isTagBlocked(t)) t,
        ];
        raw.add(
          TopWorkStat(
            pathWord: pw,
            name: meta.name.isNotEmpty ? meta.name : pw,
            isNovel: false,
            source: PicaId.isPica(pw) ? 'pica' : meta.source,
            durationSeconds: meta.durationSeconds,
            primaryCount: pages,
            chaptersCount: meta.chapterImages.length,
            lastAt: meta.lastAt,
            authors: meta.authors,
            tags: visibleTags,
          ),
        );
      });
      visibleNovelMeta.forEach((pw, meta) {
        final chCount = meta.chapters.values.fold<int>(
          0,
          (sum, v) => sum + v.length,
        );
        final visibleTags = [
          for (final t in meta.tags)
            if (!privacy.isTagBlocked(t)) t,
        ];
        raw.add(
          TopWorkStat(
            pathWord: pw,
            name: meta.name.isNotEmpty ? meta.name : pw,
            isNovel: true,
            source: meta.source,
            durationSeconds: meta.durationSeconds,
            primaryCount: meta.totalWords,
            chaptersCount: chCount,
            volumesCount: meta.chapters.length,
            lastAt: meta.lastAt,
            authors: meta.authors,
            tags: visibleTags,
          ),
        );
      });
    }

    raw.sort((a, b) {
      final durCmp = b.durationSeconds.compareTo(a.durationSeconds);
      if (durCmp != 0) return durCmp;
      final chCmp = b.chaptersCount.compareTo(a.chaptersCount);
      if (chCmp != 0) return chCmp;
      final primaryCmp = b.primaryCount.compareTo(a.primaryCount);
      if (primaryCmp != 0) return primaryCmp;
      return a.name.compareTo(b.name);
    });

    final totalDur = raw.fold<int>(0, (s, w) => s + w.durationSeconds);
    final totalCh = raw.fold<int>(
      0,
      (s, w) => s + math.max(1, w.chaptersCount),
    );
    return [
      for (final w in raw)
        TopWorkStat(
          pathWord: w.pathWord,
          name: w.name,
          isNovel: w.isNovel,
          source: w.source,
          durationSeconds: w.durationSeconds,
          primaryCount: w.primaryCount,
          chaptersCount: w.chaptersCount,
          volumesCount: w.volumesCount,
          lastAt: w.lastAt,
          authors: w.authors,
          tags: w.tags,
          shareRatio: totalDur > 0
              ? w.durationSeconds / totalDur
              : (totalCh > 0 ? math.max(1, w.chaptersCount) / totalCh : 0.0),
        ),
    ];
  }

  static List<TagStat> _buildTopTags({
    required List<TopWorkStat> works,
    required bool byDuration,
    required StatsPrivacyContext privacy,
    int limit = 12,
  }) {
    final buckets =
        <
          String,
          ({int works, int chapters, int dur, List<TopWorkStat> list})
        >{};
    for (final work in works) {
      final seen = <String>{};
      for (final tag in work.tags) {
        if (privacy.isTagBlocked(tag) || !seen.add(tag)) continue;
        final prev = buckets[tag];
        final list = prev?.list ?? <TopWorkStat>[];
        if (list.length < 10) list.add(work);
        buckets[tag] = (
          works: (prev?.works ?? 0) + 1,
          chapters: (prev?.chapters ?? 0) + work.chaptersCount,
          dur: (prev?.dur ?? 0) + work.durationSeconds,
          list: list,
        );
      }
    }
    if (buckets.isEmpty) return const [];
    final entries = buckets.entries.toList()
      ..sort((a, b) {
        if (byDuration) {
          final durCmp = b.value.dur.compareTo(a.value.dur);
          if (durCmp != 0) return durCmp;
        }
        final chCmp = b.value.chapters.compareTo(a.value.chapters);
        if (chCmp != 0) return chCmp;
        final wCmp = b.value.works.compareTo(a.value.works);
        if (wCmp != 0) return wCmp;
        return a.key.compareTo(b.key);
      });
    final top = entries.take(limit).toList();
    final maxScore = top.first.value;
    final denom = byDuration && maxScore.dur > 0
        ? maxScore.dur
        : math.max(
            1,
            maxScore.chapters > 0 ? maxScore.chapters : maxScore.works,
          );
    return [
      for (final e in top)
        TagStat(
          name: e.key,
          worksCount: e.value.works,
          chaptersCount: e.value.chapters,
          durationSeconds: e.value.dur,
          shareRatio:
              ((byDuration && maxScore.dur > 0
                          ? e.value.dur
                          : (maxScore.chapters > 0
                                ? e.value.chapters
                                : e.value.works)) /
                      denom)
                  .clamp(0.0, 1.0),
          matchingWorks: List<TopWorkStat>.unmodifiable(e.value.list),
        ),
    ];
  }

  static List<AuthorStat> _buildTopAuthors(
    List<TopWorkStat> works, {
    int limit = 5,
  }) {
    final buckets =
        <
          String,
          ({String display, int worksCount, int dur, List<TopWorkStat> list})
        >{};
    for (final work in works) {
      final seenNorm = <String>{};
      for (final rawAuthor in work.authors) {
        final display = rawAuthor.trim();
        final norm = ZhSearchNormalizer.normalize(display);
        if (norm.isEmpty || !seenNorm.add(norm)) continue;
        final prev = buckets[norm];
        final list = prev?.list ?? <TopWorkStat>[];
        if (list.length < 10) list.add(work);
        buckets[norm] = (
          display: prev?.display ?? display,
          worksCount: (prev?.worksCount ?? 0) + 1,
          dur: (prev?.dur ?? 0) + work.durationSeconds,
          list: list,
        );
      }
    }
    if (buckets.isEmpty) return const [];
    final entries = buckets.entries.toList()
      ..sort((a, b) {
        final durCmp = b.value.dur.compareTo(a.value.dur);
        if (durCmp != 0) return durCmp;
        final wCmp = b.value.worksCount.compareTo(a.value.worksCount);
        if (wCmp != 0) return wCmp;
        return a.value.display.compareTo(b.value.display);
      });
    final top = entries.take(limit).toList();
    final totalDur = top.fold<int>(0, (s, e) => s + e.value.dur);
    final totalWorks = top.fold<int>(0, (s, e) => s + e.value.worksCount);
    return [
      for (final e in top)
        AuthorStat(
          name: e.value.display,
          normalizedKey: e.key,
          worksCount: e.value.worksCount,
          durationSeconds: e.value.dur,
          shareRatio: totalDur > 0
              ? e.value.dur / totalDur
              : (totalWorks > 0 ? e.value.worksCount / totalWorks : 0.0),
          works: List<TopWorkStat>.unmodifiable(e.value.list),
        ),
    ];
  }

  static List<SourceShareStat> _buildSourceShares({
    required List<TopWorkStat> works,
    required bool includeComics,
    required bool includeNovels,
    required bool hidePicaWorks,
  }) {
    final counts = <String, ({int works, int dur})>{};
    for (final w in works) {
      final String key;
      if (w.isNovel) {
        if (!includeNovels) continue;
        key = w.source == 'local' ? 'local_novel' : 'online_novel';
      } else {
        if (!includeComics) continue;
        if (w.source == 'pica') {
          if (hidePicaWorks) continue;
          key = 'pica';
        } else if (w.source == 'local') {
          key = 'local_comic';
        } else {
          key = 'online_comic';
        }
      }
      final prev = counts[key];
      counts[key] = (
        works: (prev?.works ?? 0) + 1,
        dur: (prev?.dur ?? 0) + w.durationSeconds,
      );
    }
    if (counts.isEmpty) return const [];
    final totalDur = counts.values.fold<int>(0, (s, v) => s + v.dur);
    final totalWorks = counts.values.fold<int>(0, (s, v) => s + v.works);
    final list =
        [
          for (final e in counts.entries)
            SourceShareStat(
              sourceKey: e.key,
              worksCount: e.value.works,
              durationSeconds: e.value.dur,
              shareRatio: totalDur > 0
                  ? e.value.dur / totalDur
                  : (totalWorks > 0 ? e.value.works / totalWorks : 0.0),
            ),
        ]..sort((a, b) {
          final cmp = b.shareRatio.compareTo(a.shareRatio);
          return cmp != 0 ? cmp : b.worksCount.compareTo(a.worksCount);
        });
    return list;
  }

  /// 计算宽容连续阅读 Streak 与「富坚休刊护盾」（每连读 7 天攒 1 张，上限 2 张，单日断档自动保连击）。
  static ({
    int current,
    int longest,
    int availableShields,
    int consumedInCurrent,
    List<String> shieldDates,
  })
  _computeStreakWithShields({
    required Set<String> activeDays,
    required DateTime today,
    required List<String> manualShieldDays,
  }) {
    if (activeDays.isEmpty) {
      return (
        current: 0,
        longest: 0,
        availableShields: 0,
        consumedInCurrent: 0,
        shieldDates: const [],
      );
    }
    final sortedDates = <DateTime>[];
    for (final key in activeDays) {
      final dt = DateTime.tryParse(key);
      if (dt == null) continue;
      final d = DateTime(dt.year, dt.month, dt.day);
      if (!d.isAfter(today)) sortedDates.add(d);
    }
    if (sortedDates.isEmpty) {
      return (
        current: 0,
        longest: 0,
        availableShields: 0,
        consumedInCurrent: 0,
        shieldDates: const [],
      );
    }
    sortedDates.sort();

    final manualSet = manualShieldDays.toSet();
    var streak = 1;
    var longest = 1;
    var shields = 0;
    var earnedSinceReset = 0;
    var consumedInCurrent = 0;
    final usedShieldDates = <String>[];

    void checkEarnShield() {
      final shouldHaveEarned = streak ~/ 7;
      if (shouldHaveEarned > earnedSinceReset) {
        final delta = shouldHaveEarned - earnedSinceReset;
        shields = math.min(2, shields + delta);
        earnedSinceReset = shouldHaveEarned;
      }
    }

    for (var i = 1; i < sortedDates.length; i++) {
      final prev = sortedDates[i - 1];
      final cur = sortedDates[i];
      final gap = cur.difference(prev).inDays;
      if (gap <= 0) continue;
      if (gap == 1) {
        streak++;
        checkEarnShield();
      } else if (gap == 2) {
        final missedDay = prev.add(const Duration(days: 1));
        final missedKey = ReadingStats.dayKeyFor(missedDay);
        if (shields > 0 || manualSet.contains(missedKey)) {
          if (shields > 0) shields--;
          consumedInCurrent++;
          usedShieldDates.add(missedKey);
          // 护盾保住连击，当天本身不额外 +1，仅本次回归日 +1。
          streak++;
          checkEarnShield();
        } else {
          streak = 1;
          earnedSinceReset = 0;
          consumedInCurrent = 0;
        }
      } else {
        streak = 1;
        earnedSinceReset = 0;
        consumedInCurrent = 0;
      }
      if (streak > longest) longest = streak;
    }

    final lastActive = sortedDates.last;
    final daysSinceLast = today.difference(lastActive).inDays;
    final bool alive =
        daysSinceLast <= 1 || (daysSinceLast == 2 && shields > 0);
    final currentStreak = alive ? streak : 0;
    return (
      current: currentStreak,
      longest: longest,
      availableShields: alive ? shields : 0,
      consumedInCurrent: alive ? consumedInCurrent : 0,
      shieldDates: List<String>.unmodifiable(usedShieldDates),
    );
  }

  static ReadingPersona _buildPersona({
    required List<int> hourlySeconds,
    required List<int> weekdaySeconds,
    required int comicDuration,
    required int novelDuration,
    required List<TagStat> topTags,
    required int streakDays,
  }) {
    var peakHour = 21;
    var maxHourSec = 0;
    var totalHourSec = 0;
    for (var h = 0; h < 24; h++) {
      totalHourSec += hourlySeconds[h];
      if (hourlySeconds[h] > maxHourSec) {
        maxHourSec = hourlySeconds[h];
        peakHour = h;
      }
    }
    var peakWeekday = 6;
    var maxWdSec = 0;
    var totalWdSec = 0;
    var weekendSec = 0;
    for (var w = 0; w < 7; w++) {
      totalWdSec += weekdaySeconds[w];
      if (w >= 5) weekendSec += weekdaySeconds[w];
      if (weekdaySeconds[w] > maxWdSec) {
        maxWdSec = weekdaySeconds[w];
        peakWeekday = w + 1;
      }
    }

    final weekendShare = totalWdSec > 0 ? weekendSec / totalWdSec : 0.0;
    final String scheduleBadge;
    final String schedulePrefix;
    if (totalHourSec == 0 && totalWdSec == 0) {
      scheduleBadge = '待解锁作息';
      schedulePrefix = '初见';
    } else if (weekendShare >= 0.55 && totalWdSec >= 1800) {
      scheduleBadge = '周末爆肝怪';
      schedulePrefix = '周末';
    } else if (peakHour <= 4) {
      scheduleBadge = '深夜修仙党';
      schedulePrefix = '深夜';
    } else if (peakHour <= 9) {
      scheduleBadge = '地铁通勤侠';
      schedulePrefix = '晨间';
    } else if (peakHour <= 14) {
      scheduleBadge = '午休摸鱼手';
      schedulePrefix = '午间';
    } else if (peakHour <= 19) {
      scheduleBadge = '傍晚漫游者';
      schedulePrefix = '傍晚';
    } else {
      scheduleBadge = '晚间沉浸派';
      schedulePrefix = '夜读';
    }

    final totalDur = comicDuration + novelDuration;
    final comicRatio = totalDur > 0 ? comicDuration / totalDur : 0.5;
    final String roleSuffix;
    if (comicDuration > 0 &&
        novelDuration > 0 &&
        comicRatio >= 0.25 &&
        comicRatio <= 0.75) {
      roleSuffix = '双修旅人';
    } else if (novelDuration > comicDuration) {
      roleSuffix = '轻小说旅人';
    } else {
      roleSuffix = '追漫达人';
    }

    final favTag = topTags.isNotEmpty ? topTags.first.name : '';
    final shortTag = favTag.length > 4 ? favTag.substring(0, 4) : favTag;
    final title = shortTag.isNotEmpty
        ? '$schedulePrefix$shortTag$roleSuffix'
        : '$schedulePrefix$roleSuffix';

    final String commentary;
    if (totalDur <= 0) {
      commentary = '翻开几话漫画或一章轻小说，Kira 就会为你勾勒专属二次元阅读画像。';
    } else {
      final peakLabel = '${peakHour.toString().padLeft(2, '0')}:00';
      final tagHint = favTag.isNotEmpty ? '对「$favTag」题材情有独钟，' : '';
      final streakHint = streakDays >= 3
          ? '已连续打卡 $streakDays 天。'
          : '保持舒适的阅读节奏吧。';
      commentary = '最常在 $peakLabel 前后沉浸阅读，$tagHint$streakHint';
    }

    return ReadingPersona(
      title: title,
      scheduleBadge: scheduleBadge,
      commentary: commentary,
      peakHour: peakHour,
      peakWeekday: peakWeekday,
    );
  }

  static List<ReadingMilestone> _buildMilestones({
    required ReadingStatsSnapshot snapshot,
    required StatsPrivacyContext privacy,
    required bool isPurePicaLegacyHidden,
    required int longestStreak,
    required int safeFavoriteImageCount,
    required int offlineCompletedWorksCount,
    required List<TopWorkStat> topWorks,
  }) {
    final visibleComicMeta = [
      for (final e in snapshot.comicMeta.entries)
        if (!privacy.isWorkHidden(e.key)) e.value,
    ];
    final comicPages = visibleComicMeta.fold<int>(
      0,
      (s, c) => s + c.chapterImages.values.fold<int>(0, (a, b) => a + b),
    );
    final novelWords = snapshot.novelMeta.values.fold<int>(
      0,
      (s, n) => s + n.totalWords,
    );
    var comicDur = isPurePicaLegacyHidden
        ? 0
        : nonPicaComicDurationSeconds(snapshot);
    if (!privacy.hidePicaTotals) comicDur += picaDurationSeconds(snapshot);
    final novelDur = _novelTotalDuration(snapshot);
    final totalDur = comicDur + novelDur;

    var nightSec = 0;
    for (var h = 0; h < 5; h++) {
      if (!isPurePicaLegacyHidden) nightSec += snapshot.comicHourlySec[h];
      if (!privacy.hidePicaTotals) nightSec += snapshot.picaHourlySec[h];
      nightSec += snapshot.novelHourlySec[h];
    }

    final heroOverall = topWorks.isNotEmpty ? topWorks.first.name : null;
    final heroComic = topWorks
        .where((w) => !w.isNovel)
        .map((w) => w.name)
        .firstOrNull;
    final heroNovel = topWorks
        .where((w) => w.isNovel)
        .map((w) => w.name)
        .firstOrNull;

    final dualMinSec = math.min(comicDur, novelDur);

    ReadingMilestone make({
      required String id,
      required String iconKey,
      required String title,
      required String description,
      required num current,
      required num target,
      required String currentLabel,
      required String targetLabel,
      String? hero,
    }) {
      final ratio = target > 0 ? (current / target).clamp(0.0, 1.0) : 0.0;
      return ReadingMilestone(
        id: id,
        iconKey: iconKey,
        title: title,
        description: description,
        unlocked: current >= target,
        progress: ratio,
        currentLabel: currentLabel,
        targetLabel: targetLabel,
        heroWorkName: current >= target ? hero : null,
      );
    }

    return [
      make(
        id: 'first_step',
        iconKey: 'sparkle',
        title: '初入二次元',
        description: '累计有效阅读满 10 分钟',
        current: totalDur,
        target: 600,
        currentLabel: '${(totalDur / 60).floor()} 分钟',
        targetLabel: '10 分钟',
        hero: heroOverall,
      ),
      make(
        id: 'ten_volumes',
        iconKey: 'manga',
        title: '单行本十卷',
        description: '累计阅读漫画满 2,000 页（约 10 卷）',
        current: comicPages,
        target: 2000,
        currentLabel: '$comicPages 页',
        targetLabel: '2,000 页',
        hero: heroComic,
      ),
      make(
        id: 'million_words',
        iconKey: 'novel',
        title: '百万字旅人',
        description: '累计阅读轻小说满 100 万字',
        current: novelWords,
        target: 1000000,
        currentLabel: '${(novelWords / 10000).toStringAsFixed(1)} 万字',
        targetLabel: '100 万字',
        hero: heroNovel,
      ),
      make(
        id: 'dual_master',
        iconKey: 'dual',
        title: '漫文双修',
        description: '漫画与轻小说各自累计阅读满 2 小时',
        current: dualMinSec,
        target: 7200,
        currentLabel: '${(dualMinSec / 3600).toStringAsFixed(1)}h',
        targetLabel: '各 2.0h',
        hero: heroOverall,
      ),
      make(
        id: 'scene_catcher',
        iconKey: 'photo',
        title: '名场面捕手',
        description: '收藏画廊累计留存满 20 张精彩画面',
        current: safeFavoriteImageCount,
        target: 20,
        currentLabel: '$safeFavoriteImageCount 张',
        targetLabel: '20 张',
        hero: heroOverall,
      ),
      make(
        id: 'offline_hoarder',
        iconKey: 'download',
        title: '离线囤货官',
        description: '读完 5 部本地离线下载作品',
        current: offlineCompletedWorksCount,
        target: 5,
        currentLabel: '$offlineCompletedWorksCount 部',
        targetLabel: '5 部',
        hero: heroOverall,
      ),
      make(
        id: 'night_owl',
        iconKey: 'moon',
        title: '深夜修仙者',
        description: '00:00–05:00 累计深夜阅读满 10 小时',
        current: nightSec,
        target: 36000,
        currentLabel: '${(nightSec / 3600).toStringAsFixed(1)}h',
        targetLabel: '10.0h',
        hero: heroOverall,
      ),
      make(
        id: 'streak_7',
        iconKey: 'flame',
        title: '七日连读',
        description: '最长连续阅读达到 7 天',
        current: longestStreak,
        target: 7,
        currentLabel: '$longestStreak 天',
        targetLabel: '7 天',
        hero: heroOverall,
      ),
      make(
        id: 'streak_30',
        iconKey: 'crown',
        title: '三十日坚守',
        description: '最长连续阅读达到 30 天',
        current: longestStreak,
        target: 30,
        currentLabel: '$longestStreak 天',
        targetLabel: '30 天',
        hero: heroOverall,
      ),
    ];
  }

  static int _novelTotalDuration(ReadingStatsSnapshot s) =>
      s.novelTotalDurationSeconds > 0
      ? s.novelTotalDurationSeconds
      : s.novelDurationDaily.values.fold<int>(0, (a, b) => a + b);

  static bool _isAllZero(List<int> list) {
    for (final v in list) {
      if (v != 0) return false;
    }
    return true;
  }
}

/// 生成隐私脱敏后的阅读档案 Prompt，便于用户一键复制到外部大模型生成年度点评与书荒推书。
/// 默认强制剔除所有 `pica:` 作品与用户勾选的 [excludedWorkPathWords]。
String buildSanitizedAiPrompt({
  required StatsViewData viewData,
  Set<String> excludedWorkPathWords = const {},
  bool includeWorks = true,
  bool includeTags = true,
  bool includeSchedule = true,
  int? offlineUnreadCount,
  int? abandonedCount,
}) {
  final rangeLabel = switch (viewData.range) {
    StatsRange.days7 => '近 7 天',
    StatsRange.days30 => '近 30 天',
    StatsRange.year => '今年至今',
    StatsRange.all => '累计全部',
  };
  final domainLabel = switch (viewData.domain) {
    StatsDomain.all => '漫画 + 轻小说',
    StatsDomain.comic => '漫画',
    StatsDomain.novel => '轻小说',
  };
  final hours = (viewData.totalDurationSeconds / 3600).toStringAsFixed(1);
  final buf = StringBuffer()
    ..writeln(
      '请作为一名资深二次元漫画与轻小说编辑，根据下面这份脱敏阅读档案为我写一份有趣的阅读年鉴点评，并按我的口味推荐 5 部冷门或高口碑作品（附推荐理由）：',
    )
    ..writeln()
    ..writeln('【基础概览（$rangeLabel · $domainLabel）】')
    ..writeln(
      '- 有效阅读时长：$hours 小时（活跃 ${viewData.activeDaysCount} 天，当前连读 ${viewData.currentStreakDays} 天，最长连读 ${viewData.longestStreakDays} 天）',
    );

  if (viewData.comicPagesCount > 0 || viewData.comicsCount > 0) {
    buf.writeln(
      '- 漫画：${viewData.comicsCount} 部 / ${viewData.comicChaptersCount} 话 / ${viewData.comicPagesCount} 页（约 ${viewData.equivalentMangaVolumes.toStringAsFixed(1)} 卷单行本）',
    );
  }
  if (viewData.novelWordsCount > 0 || viewData.novelsCount > 0) {
    buf.writeln(
      '- 轻小说：${viewData.novelsCount} 部 / ${viewData.novelVolumesCount} 卷 / ${(viewData.novelWordsCount / 10000).toStringAsFixed(1)} 万字（约 ${viewData.equivalentLightNovels.toStringAsFixed(1)} 本文库本）',
    );
  }
  if (includeSchedule) {
    buf.writeln(
      '- 阅读作息：${viewData.persona.scheduleBadge}（高峰时段 ${viewData.persona.peakHour.toString().padLeft(2, '0')}:00，人设「${viewData.persona.title}」）',
    );
  }
  if (offlineUnreadCount != null || abandonedCount != null) {
    buf.writeln(
      '- 囤货与清坑：本地待读 ${offlineUnreadCount ?? 0} 部，超过 30 天未翻开的搁置作品 ${abandonedCount ?? 0} 部',
    );
  }

  if (includeTags) {
    final tags = viewData.topTagsByDuration.isNotEmpty
        ? viewData.topTagsByDuration
        : viewData.topTagsByCount;
    if (tags.isNotEmpty) {
      final tagNames = tags.take(8).map((t) => t.name).join('、');
      buf.writeln('- 偏好题材：$tagNames');
    }
  }

  if (includeWorks) {
    final safeWorks = [
      for (final w in viewData.topWorks)
        if (!PicaId.isPica(w.pathWord) &&
            !excludedWorkPathWords.contains(w.pathWord))
          w,
    ].take(10);
    if (safeWorks.isNotEmpty) {
      buf.writeln();
      buf.writeln('【近期/常读代表作品】');
      for (final w in safeWorks) {
        final kind = w.isNovel ? '轻小说' : '漫画';
        final durMin = (w.durationSeconds / 60).round();
        final detail = durMin > 0
            ? '约 $durMin 分钟'
            : (w.isNovel
                  ? '${(w.primaryCount / 10000).toStringAsFixed(1)} 万字'
                  : '${w.chaptersCount} 话');
        buf.writeln('- 《${w.name}》（$kind，$detail）');
      }
    }
  }

  buf
    ..writeln()
    ..writeln(
      '输出要求：1) 犀利幽默的口味成分分析；2) 针对我的作息与囤货习惯给一句彩蛋吐槽；3) 推荐 5 部高匹配作品并说明避雷点。',
    );
  return buf.toString().trim();
}
