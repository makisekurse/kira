import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models/reader_settings.dart';
import 'app_logger.dart';
import 'app_storage.dart';
import 'comic_theme_index.dart';
import 'download_manager.dart';
import 'novel_download_manager.dart';
import 'novel_reading_ranges.dart';
import 'novel_reading_store.dart';
import 'pica_id.dart';
import 'reading_history.dart';
import 'reading_stats_models.dart';

export 'reading_stats_models.dart';

/// 本地阅读统计引擎，与保存断点的阅读历史分离。
///
/// schemaVersion 2（单键 `reading_stats_v1`，100% 双向兼容 v1/v2 备份白名单）：
/// - 保留原 `comicMeta[pw].chapterImages: Map<String, int>` 与既有日统计字段；
/// - 漫画采集支持可见页按日去重（`dayPages`/`dayPageDay` 跨日自动清理），在线/缓存/离线/哔咔统一口径；
/// - 哔咔作品按 `PicaId.isPica` 写入独立 `pica*` 分桶，不混入表站日活与时长；
/// - 轻小说按当天展示字符区间去重，加载与落盘自动清理过期 `novel.ranges` 防止死数据膨胀；
/// - 新增近 180 天轻量日作品明细 `dailyWorks`（单日上限 30 部）、24 小时/星期节律桶及内置目标/隐私配置。
class ReadingStats {
  static const _dataKey = 'reading_stats_v1';
  static const currentSchemaVersion = 2;
  static const _dailyRetentionDays = 730;
  static const _dailyWorksRetentionDays = 180;
  static const _maxDailyWorksPerDay = 30;
  static const _debounceDelay = Duration(seconds: 2);
  static const _largeJsonThresholdChars = 32 * 1024;
  static const _maxDurationChunkSeconds = 3600;

  /// 统计数据或内部配置变更通知，供统计页与个人中心动态副标题实时刷新。
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static _StatsData? _cache;
  static bool _dirty = false;
  static Timer? _debounceTimer;
  static Future<void>? _flushing;
  static bool _restoring = false;
  static Future<void>? _clearing;
  static Future<void>? _initializingNovels;
  static Future<void>? _initializingComics;

  /// 清除/恢复会作废等待加载或写盘的旧记录。
  static int _generation = 0;

  static bool Function() _enabledGate = () =>
      ReaderSettings().readingStatsEnabled;

  @visibleForTesting
  static void setEnabledGate(bool Function() gate) => _enabledGate = gate;

  static bool get isEnabled => _enabledGate();

  /// 兼容旧埋点与单测：直接累加图片计数；新漫画阅读器请调用 [recordComicPageVisible]。
  static Future<void> recordImageLoad({
    required String pathWord,
    required String chapterUuid,
    String? comicName,
    List<String>? tags,
    List<String>? authors,
    String? source,
    DateTime? readAt,
  }) async {
    if (_restoring || _clearing != null || !isEnabled) return;
    if (pathWord.isEmpty || chapterUuid.isEmpty) return;
    final generation = _generation;
    final data = await _loadCache();
    if (_restoring ||
        _clearing != null ||
        !isEnabled ||
        generation != _generation) {
      return;
    }
    final today = _dayKey(readAt ?? DateTime.now());
    final isPica = PicaId.isPica(pathWord);
    final resolvedSource = isPica ? 'pica' : _normalizeComicSource(source);
    final comic = data.comicMeta.putIfAbsent(
      pathWord,
      () => _ComicStatData(
        name: '',
        tags: const [],
        chapterImages: {},
        source: resolvedSource,
      ),
    );
    _mergeComicMetadata(
      comic,
      name: comicName,
      tags: tags,
      authors: authors,
      source: resolvedSource,
      today: today,
    );
    final prevCount = comic.chapterImages[chapterUuid] ?? 0;
    comic.chapterImages[chapterUuid] = prevCount + 1;
    final isNewChapterToday = _markChapterSeenToday(
      comic,
      chapterUuid: chapterUuid,
      today: today,
    );
    if (isPica) {
      data.picaDaily[today] = (data.picaDaily[today] ?? 0) + 1;
      data.picaSplitSince ??= today;
      _pruneDaily(data.picaDaily, today);
    } else {
      data.daily[today] = (data.daily[today] ?? 0) + 1;
      data.since = _minDay(data.since, today);
      _pruneDaily(data.daily, today);
    }
    _recordDailyWork(
      data,
      dayKey: today,
      isNovel: false,
      pathWord: pathWord,
      primaryDelta: 1,
      durationDelta: 0,
      chaptersDelta: isNewChapterToday ? 1 : 0,
    );
    _scheduleFlush();
  }

  /// 漫画可见页停留达标后记录（同日按 `(chapterUuid, pageIndex)` 去重，隔天重读重新计数）。
  /// 统一覆盖在线、缓存、离线本地下载与哔咔漫画。
  static Future<void> recordComicPageVisible({
    required String pathWord,
    required String chapterUuid,
    required int pageIndex,
    String? comicName,
    List<String>? tags,
    List<String>? authors,
    String? source,
    DateTime? readAt,
  }) async {
    if (_restoring || _clearing != null || !isEnabled) return;
    if (pathWord.isEmpty || chapterUuid.isEmpty || pageIndex < 0) return;
    final generation = _generation;
    final data = await _loadCache();
    if (_restoring ||
        _clearing != null ||
        !isEnabled ||
        generation != _generation) {
      return;
    }
    final today = _dayKey(readAt ?? DateTime.now());
    final isPica = PicaId.isPica(pathWord);
    final resolvedSource = isPica ? 'pica' : _normalizeComicSource(source);
    final comic = data.comicMeta.putIfAbsent(
      pathWord,
      () => _ComicStatData(
        name: '',
        tags: const [],
        chapterImages: {},
        source: resolvedSource,
      ),
    );
    if (comic.dayPageDay != today) {
      comic.dayPages.clear();
      comic.dayPageDay = today;
    }
    final seenPages = comic.dayPages.putIfAbsent(chapterUuid, () => <int>{});
    final isNewChapterToday = seenPages.isEmpty;
    if (!seenPages.add(pageIndex)) {
      // 同日同页已记录；仅顺带补全此前缺失的元信息，不重复计数。
      final updatedMeta = _mergeComicMetadata(
        comic,
        name: comicName,
        tags: tags,
        authors: authors,
        source: resolvedSource,
        today: today,
      );
      if (updatedMeta) _scheduleFlush();
      return;
    }
    _mergeComicMetadata(
      comic,
      name: comicName,
      tags: tags,
      authors: authors,
      source: resolvedSource,
      today: today,
    );
    comic.chapterImages[chapterUuid] =
        (comic.chapterImages[chapterUuid] ?? 0) + 1;
    if (isPica) {
      data.picaDaily[today] = (data.picaDaily[today] ?? 0) + 1;
      data.picaSplitSince ??= today;
      _pruneDaily(data.picaDaily, today);
    } else {
      data.daily[today] = (data.daily[today] ?? 0) + 1;
      data.since = _minDay(data.since, today);
      _pruneDaily(data.daily, today);
    }
    _recordDailyWork(
      data,
      dayKey: today,
      isNovel: false,
      pathWord: pathWord,
      primaryDelta: 1,
      durationDelta: 0,
      chaptersDelta: isNewChapterToday ? 1 : 0,
    );
    _scheduleFlush();
  }

  static bool _markChapterSeenToday(
    _ComicStatData comic, {
    required String chapterUuid,
    required String today,
  }) {
    if (comic.dayPageDay != today) {
      comic.dayPages.clear();
      comic.dayPageDay = today;
    }
    if (comic.dayPages.containsKey(chapterUuid)) return false;
    // 用 -1 占位标记“今日该章已通过旧埋点计过章节”，不影响非负 pageIndex 去重。
    comic.dayPages[chapterUuid] = <int>{-1};
    return true;
  }

  static bool _mergeComicMetadata(
    _ComicStatData comic, {
    String? name,
    List<String>? tags,
    List<String>? authors,
    String? source,
    required String today,
  }) {
    var changed = false;
    final trimmedName = name?.trim() ?? '';
    if (trimmedName.isNotEmpty && comic.name.isEmpty) {
      comic.name = trimmedName;
      changed = true;
    }
    if (tags != null && tags.isNotEmpty && comic.tags.isEmpty) {
      final clean = _cleanStringList(tags);
      if (clean.isNotEmpty) {
        comic.tags = clean;
        changed = true;
      }
    }
    if (authors != null && authors.isNotEmpty && comic.authors.isEmpty) {
      final clean = _cleanStringList(authors);
      if (clean.isNotEmpty) {
        comic.authors = clean;
        changed = true;
      }
    }
    if (source != null && source.isNotEmpty && comic.source != source) {
      // 哔咔恒为 pica；离线阅读优先升级为 local，保留已有 local 不被空覆盖。
      if (source == 'pica' ||
          comic.source.isEmpty ||
          (comic.source == 'online' && source == 'local')) {
        comic.source = source;
        changed = true;
      }
    }
    final nextLastAt = _maxDay(comic.lastAt, today);
    if (comic.lastAt != nextLastAt) {
      comic.lastAt = nextLastAt;
      changed = true;
    }
    return changed;
  }

  static final Future<void> _done = Future<void>.value();

  /// 记录实际展示的段落字符区间，不复制正文，不额外排版。
  /// 同日重叠区间只扫描新覆盖的字符；跨日/重启/排版变化口径一致。
  static Future<void> recordNovelReading({
    required String pathWord,
    required String volumeId,
    required int entryIndex,
    required int paragraphIndex,
    required String text,
    required int start,
    required int end,
    String? novelName,
    List<String>? tags,
    List<String>? authors,
    String? source,
    DateTime? readAt,
  }) {
    if (_restoring || _clearing != null || !isEnabled) return _done;
    if (pathWord.isEmpty ||
        volumeId.isEmpty ||
        entryIndex < 0 ||
        paragraphIndex < 0 ||
        text.isEmpty ||
        end <= start) {
      return _done;
    }
    final cached = _cache;
    if (cached != null && _initializingNovels == null) {
      _applyNovelReading(
        cached,
        pathWord: pathWord,
        volumeId: volumeId,
        entryIndex: entryIndex,
        paragraphIndex: paragraphIndex,
        text: text,
        start: start,
        end: end,
        today: _dayKey(readAt ?? DateTime.now()),
        novelName: novelName,
        tags: tags,
        authors: authors,
        source: source,
      );
      return _done;
    }
    return _recordNovelReadingAsync(
      pathWord: pathWord,
      volumeId: volumeId,
      entryIndex: entryIndex,
      paragraphIndex: paragraphIndex,
      text: text,
      start: start,
      end: end,
      novelName: novelName,
      tags: tags,
      authors: authors,
      source: source,
      readAt: readAt,
    );
  }

  static Future<void> _recordNovelReadingAsync({
    required String pathWord,
    required String volumeId,
    required int entryIndex,
    required int paragraphIndex,
    required String text,
    required int start,
    required int end,
    String? novelName,
    List<String>? tags,
    List<String>? authors,
    String? source,
    DateTime? readAt,
  }) async {
    final generation = _generation;
    final today = _dayKey(readAt ?? DateTime.now());
    final initialization = _initializingNovels;
    if (initialization != null) await initialization;
    final data = await _loadCache();
    if (_restoring ||
        _clearing != null ||
        !isEnabled ||
        generation != _generation) {
      return;
    }
    _applyNovelReading(
      data,
      pathWord: pathWord,
      volumeId: volumeId,
      entryIndex: entryIndex,
      paragraphIndex: paragraphIndex,
      text: text,
      start: start,
      end: end,
      today: today,
      novelName: novelName,
      tags: tags,
      authors: authors,
      source: source,
    );
  }

  static void _applyNovelReading(
    _StatsData data, {
    required String pathWord,
    required String volumeId,
    required int entryIndex,
    required int paragraphIndex,
    required String text,
    required int start,
    required int end,
    required String today,
    String? novelName,
    List<String>? tags,
    List<String>? authors,
    String? source,
  }) {
    final resolvedSource = _normalizeNovelSource(source);
    final novel =
        data.novelMeta[pathWord] ??
        _NovelStatData(
          name: '',
          tags: const [],
          chapters: {},
          source: resolvedSource,
        );
    if (novel.rangeDay != today) {
      novel.ranges.clear();
      novel.rangeDay = today;
    }
    final key = _rangeKey(volumeId, entryIndex, paragraphIndex);
    final ranges = novel.ranges.putIfAbsent(key, NovelReadingRanges.new);
    final added = ranges.add(text, start, end);
    if (added == 0) return;
    data.novelMeta[pathWord] = novel;
    _mergeNovelMetadata(
      novel,
      name: novelName,
      tags: tags,
      authors: authors,
      source: resolvedSource,
      today: today,
    );
    final chapters = novel.chapters.putIfAbsent(volumeId, () => {});
    final entryKey = entryIndex.toString();
    final isNewChapterToday = chapters[entryKey] != today;
    chapters[entryKey] = today;
    novel.totalWords += added;
    data.novelDaily[today] = (data.novelDaily[today] ?? 0) + added;
    data.novelSince = _minDay(data.novelSince, today);
    _pruneDaily(data.novelDaily, today);
    _recordDailyWork(
      data,
      dayKey: today,
      isNovel: true,
      pathWord: pathWord,
      primaryDelta: added,
      durationDelta: 0,
      chaptersDelta: isNewChapterToday ? 1 : 0,
    );
    _scheduleFlush(novel: true);
  }

  static void _mergeNovelMetadata(
    _NovelStatData novel, {
    String? name,
    List<String>? tags,
    List<String>? authors,
    String? source,
    required String today,
  }) {
    final trimmedName = name?.trim() ?? '';
    if (trimmedName.isNotEmpty && novel.name.isEmpty) {
      novel.name = trimmedName;
    }
    if (tags != null && tags.isNotEmpty && novel.tags.isEmpty) {
      final clean = _cleanStringList(tags);
      if (clean.isNotEmpty) novel.tags = clean;
    }
    if (authors != null && authors.isNotEmpty && novel.authors.isEmpty) {
      final clean = _cleanStringList(authors);
      if (clean.isNotEmpty) novel.authors = clean;
    }
    if (source != null && source.isNotEmpty) {
      if (novel.source.isEmpty ||
          (novel.source == 'online' && source == 'local')) {
        novel.source = source;
      }
    }
    novel.lastAt = _maxDay(novel.lastAt, today);
  }

  /// 记录本次有效阅读时长（秒），支持传入 [startedAt] 按自然日与小时边界精准切分。
  /// 单次写入上限 1 小时，防止系统时钟跳变或异常回传污染统计。
  static Future<void> recordReadingDuration({
    required int seconds,
    required bool isNovel,
    DateTime? recordedAt,
    DateTime? startedAt,
    String? pathWord,
    String? workName,
    List<String>? tags,
    List<String>? authors,
    String? source,
  }) async {
    if (_restoring || _clearing != null || !isEnabled) return;
    if (seconds <= 0) return;
    final clamped = seconds > _maxDurationChunkSeconds
        ? _maxDurationChunkSeconds
        : seconds;
    final generation = _generation;
    final endTime = (recordedAt ?? DateTime.now()).toLocal();
    final slices = startedAt != null
        ? splitDurationByHour(startedAt.toLocal(), endTime, clamped, _dayKey)
        : [
            (
              dayKey: _dayKey(endTime),
              hour: endTime.hour,
              weekdayIndex: endTime.weekday - 1,
              seconds: clamped,
            ),
          ];
    if (slices.isEmpty) return;
    if (isNovel) {
      final initialization = _initializingNovels;
      if (initialization != null) await initialization;
    } else {
      final initialization = _initializingComics;
      if (initialization != null) await initialization;
    }
    final data = await _loadCache();
    if (_restoring ||
        _clearing != null ||
        !isEnabled ||
        generation != _generation) {
      return;
    }
    final cleanPath = pathWord?.trim() ?? '';
    final isPica = !isNovel && cleanPath.isNotEmpty && PicaId.isPica(cleanPath);

    for (final slice in slices) {
      final day = slice.dayKey;
      final sec = slice.seconds;
      final hour = slice.hour.clamp(0, 23);
      final wd = slice.weekdayIndex.clamp(0, 6);
      if (isNovel) {
        data.novelTotalDurationSeconds += sec;
        data.novelDurationDaily[day] =
            (data.novelDurationDaily[day] ?? 0) + sec;
        data.novelHourlySec[hour] += sec;
        data.novelWeekdaySec[wd] += sec;
        data.novelSince = _minDay(data.novelSince, day);
        if (cleanPath.isNotEmpty) {
          _recordDailyWork(
            data,
            dayKey: day,
            isNovel: true,
            pathWord: cleanPath,
            primaryDelta: 0,
            durationDelta: sec,
            chaptersDelta: 0,
          );
          final novel = data.novelMeta[cleanPath];
          if (novel != null) {
            novel.durationSeconds += sec;
            _mergeNovelMetadata(
              novel,
              name: workName,
              tags: tags,
              authors: authors,
              source: _normalizeNovelSource(source),
              today: day,
            );
          }
        }
      } else if (isPica) {
        data.picaTotalDurationSeconds += sec;
        data.picaDurationDaily[day] = (data.picaDurationDaily[day] ?? 0) + sec;
        data.picaHourlySec[hour] += sec;
        data.picaWeekdaySec[wd] += sec;
        data.picaSplitSince ??= day;
        _recordDailyWork(
          data,
          dayKey: day,
          isNovel: false,
          pathWord: cleanPath,
          primaryDelta: 0,
          durationDelta: sec,
          chaptersDelta: 0,
        );
        final comic = data.comicMeta[cleanPath];
        if (comic != null) {
          comic.durationSeconds += sec;
          _mergeComicMetadata(
            comic,
            name: workName,
            tags: tags,
            authors: authors,
            source: 'pica',
            today: day,
          );
        }
      } else {
        data.comicTotalDurationSeconds += sec;
        data.comicDurationDaily[day] =
            (data.comicDurationDaily[day] ?? 0) + sec;
        data.comicHourlySec[hour] += sec;
        data.comicWeekdaySec[wd] += sec;
        data.since = _minDay(data.since, day);
        if (cleanPath.isNotEmpty) {
          _recordDailyWork(
            data,
            dayKey: day,
            isNovel: false,
            pathWord: cleanPath,
            primaryDelta: 0,
            durationDelta: sec,
            chaptersDelta: 0,
          );
          final comic = data.comicMeta[cleanPath];
          if (comic != null) {
            comic.durationSeconds += sec;
            _mergeComicMetadata(
              comic,
              name: workName,
              tags: tags,
              authors: authors,
              source: _normalizeComicSource(source),
              today: day,
            );
          }
        }
      }
    }

    if (isNovel) {
      _pruneDaily(data.novelDurationDaily);
      _scheduleFlush(novel: true);
    } else if (isPica) {
      _pruneDaily(data.picaDurationDaily);
      _scheduleFlush();
    } else {
      _pruneDaily(data.comicDurationDaily);
      _scheduleFlush();
    }
  }

  /// 更新内部目标与隐私配置（存于 `reading_stats_v1` 可选字段内），立即落盘并通知监听者。
  static Future<ReadingStatsConfig> updateConfig({
    String? goalMode,
    int? dailyGoalMinutes,
    int? weeklyGoalDays,
    bool? goalEnabled,
    String? picaPrivacyMode,
    List<String>? shieldUsedDays,
  }) async {
    while (_clearing != null) {
      await _clearing;
    }
    if (_restoring) {
      return (await _loadCache()).config;
    }
    final data = await _loadCache();
    final next = data.config.copyWith(
      goalMode: goalMode,
      dailyGoalMinutes: dailyGoalMinutes,
      weeklyGoalDays: weeklyGoalDays,
      goalEnabled: goalEnabled,
      picaPrivacyMode: picaPrivacyMode,
      shieldUsedDays: shieldUsedDays,
    );
    data.config = next;
    _dirty = true;
    await _flush();
    changes.value++;
    return next;
  }

  /// 开启后仅在漫画统计全零时从本地阅读历史初始化；清除漫画后可再次初始化。
  /// 只补漫画名、已读章节集合、标签、作者与来源，不猜算历史页数或每日活跃度。
  static Future<void> initializeComicsFromHistory() {
    if (_restoring || _clearing != null || !isEnabled) return Future.value();
    final pending = _initializingComics;
    if (pending != null) return pending;
    final generation = _generation;
    late final Future<void> operation;
    operation = _initializeComicsFromHistory(generation).whenComplete(() {
      if (identical(_initializingComics, operation)) {
        _initializingComics = null;
      }
    });
    _initializingComics = operation;
    return operation;
  }

  static Future<void> _initializeComicsFromHistory(int generation) async {
    bool active() =>
        !_restoring &&
        _clearing == null &&
        isEnabled &&
        generation == _generation;
    final data = await _loadCache();
    if (!active()) return;
    if (data.comicHistoryInitialized && data.hasComicStats) {
      await _flush();
      return;
    }
    var changed = !data.comicHistoryInitialized;
    if (!data.hasComicStats) {
      final records = await ReadingHistory.readRecent();
      if (!active()) return;
      if (!data.hasComicStats && records.isNotEmpty) {
        final pathWords = [for (final item in records) item.pathWord];
        final summaries = await ReadingHistory.readBookshelfSummariesForComics(
          pathWords,
        );
        if (!active()) return;
        final downloads = DownloadManager();
        final themeIndex = ComicThemeIndex.instance;
        for (final item in records) {
          final pw = item.pathWord.trim();
          if (pw.isEmpty) continue;
          final uuids = <String>{
            ...?summaries.readChapterIds[pw],
            ...item.record.readChapterUuids,
            if (item.record.chapterUuid.isNotEmpty) item.record.chapterUuid,
          };
          if (uuids.isEmpty) continue;
          final local = downloads.getLocalComicInfo(pw);
          final name = item.record.comicName.trim().isNotEmpty
              ? item.record.comicName.trim()
              : (local?.comic.name.trim() ?? '');
          final tags = <String>[
            if (local != null)
              for (final t in local.comic.themes)
                if (t.name.trim().isNotEmpty) t.name.trim(),
          ];
          if (tags.isEmpty) {
            for (final themePw in themeIndex.themesFor(pw)) {
              final display = themeIndex.displayNameForTheme(themePw);
              if (display != null && display.trim().isNotEmpty) {
                tags.add(display.trim());
              }
            }
          }
          final authors = <String>[
            if (local != null)
              for (final a in local.comic.authors)
                if (a.name.trim().isNotEmpty) a.name.trim(),
          ];
          final src = PicaId.isPica(pw)
              ? 'pica'
              : (local != null ? 'local' : 'online');
          final lastAt = item.record.updatedAt == null
              ? null
              : _dayKey(item.record.updatedAt!.toLocal());
          data.comicMeta[pw] = _ComicStatData(
            name: name,
            tags: _cleanStringList(tags),
            authors: _cleanStringList(authors),
            source: src,
            lastAt: lastAt,
            // 不猜算历史页数：章节数可精确计入，页数留 0 保持口径诚实。
            chapterImages: {for (final uuid in uuids) uuid: 0},
          );
          changed = true;
        }
      }
    }
    if (changed && data.hasComicStats) {
      data.comicHistoryInitialized = true;
      _scheduleFlush();
    }
    await _flush();
  }

  /// 开启后仅在小说统计全零时从全部本地断点初始化；清除后可再次初始化。
  /// 只补书/已知卷/当前章节与本地下载元信息，不推算历史字数、其他章节或每日活跃度。
  static Future<void> initializeNovelsFromHistory() {
    if (_restoring || _clearing != null || !isEnabled) return Future.value();
    final pending = _initializingNovels;
    if (pending != null) return pending;
    final generation = _generation;
    late final Future<void> operation;
    operation = _initializeNovelsFromHistory(generation).whenComplete(() {
      if (identical(_initializingNovels, operation)) _initializingNovels = null;
    });
    _initializingNovels = operation;
    return operation;
  }

  static Future<void> _initializeNovelsFromHistory(int generation) async {
    bool active() =>
        !_restoring &&
        _clearing == null &&
        isEnabled &&
        generation == _generation;
    final data = await _loadCache();
    if (!active()) return;
    if (data.novelHistoryInitialized && data.hasNovelStats) {
      await _flush();
      return;
    }
    var changed = !data.novelHistoryInitialized;
    if (!data.hasNovelStats) {
      final records = await NovelReadingStore(
        prefs: AppStorage.sharedPreferences(),
      ).readRecent(limit: null);
      if (!active()) return;
      if (!data.hasNovelStats) {
        final localNovelsByPath = {
          for (final info in NovelDownloadManager().localNovels)
            info.pathWord: info,
        };
        for (final record in records) {
          final volumes = {
            ...record.readVolumeIds.where((id) => id.trim().isNotEmpty),
            record.volumeId,
          };
          final chapters = <String, Map<String, String>>{
            for (final volume in volumes) volume: {},
          };
          final day = _dayKey(record.updatedAt.toLocal());
          chapters[record.volumeId]![record.entryIndex.toString()] = day;
          final local = localNovelsByPath[record.pathWord];
          final tags = local == null
              ? const <String>[]
              : _cleanStringList(local.book.themes.map((t) => t.name));
          final authors = local == null
              ? const <String>[]
              : _cleanStringList(local.book.authors.map((a) => a.name));
          data.novelMeta[record.pathWord] = _NovelStatData(
            name: record.name,
            tags: tags,
            authors: authors,
            source: local != null ? 'local' : 'online',
            lastAt: day,
            chapters: chapters,
          );
          changed = true;
        }
      }
    }
    if (changed) {
      data.novelHistoryInitialized = true;
      _scheduleFlush(novel: true);
    }
    await _flush();
  }

  static void _scheduleFlush({bool novel = false}) {
    _dirty = true;
    if (novel && (_debounceTimer?.isActive ?? false)) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(
      novel ? const Duration(seconds: 5) : _debounceDelay,
      () {
        unawaited(
          _flush().catchError((Object error, StackTrace stack) {
            unawaited(
              AppLogger.instance.recordWarning(
                error,
                stackTrace: stack,
                source: 'reading_stats.flush',
              ),
            );
          }),
        );
      },
    );
  }

  /// 冲刷待写后返回不可变快照。
  static Future<ReadingStatsSnapshot> load() async {
    await flush();
    return (await _loadCache()).toSnapshot();
  }

  /// 导入/清除后丢弃缓存，避免旧快照覆盖刚恢复的记录。
  static void reloadFromPrefs() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _generation++;
    _cache = null;
    _dirty = false;
    _initializingNovels = null;
    _initializingComics = null;
    changes.value++;
  }

  static Future<void> flush() async {
    final initNovels = _initializingNovels;
    if (initNovels != null) await initNovels;
    final initComics = _initializingComics;
    if (initComics != null) await initComics;
    await _flush();
  }

  static Future<void> pauseForRestore() async {
    _restoring = true;
    await flush();
    _generation++;
  }

  static void resumeAfterRestore() => _restoring = false;

  /// [picaOnly] 为 true 时仅清空哔咔漫画记录；
  /// 否则 [novel] 为 true/false 时仅清除小说/漫画（含哔咔）；省略时清全部。
  /// 不改变总开关、阅读断点、另一类型统计或下载。
  static Future<void> clear({bool? novel, bool picaOnly = false}) async {
    while (_clearing != null) {
      await _clearing;
    }
    final operation = _clear(novel, picaOnly: picaOnly);
    _clearing = operation;
    try {
      await operation;
    } finally {
      _clearing = null;
    }
  }

  static Future<void> _clear(bool? novel, {required bool picaOnly}) async {
    await flush();
    final data = await _loadCache();
    reloadFromPrefs();
    final prefs = await AppStorage.sharedPreferences();
    try {
      final next = _buildClearedData(data, novel: novel, picaOnly: picaOnly);
      if (!await prefs.setString(_dataKey, jsonEncode(next.toJson()))) {
        throw StateError('reading_stats removal failed');
      }
      _cache = next;
      changes.value++;
    } catch (error, stack) {
      try {
        await prefs.reload();
      } catch (reloadError, reloadStack) {
        unawaited(
          AppLogger.instance.recordWarning(
            reloadError,
            stackTrace: reloadStack,
            source: 'reading_stats.clear_reload',
          ),
        );
      }
      _cache = data;
      Error.throwWithStackTrace(error, stack);
    }
  }

  static _StatsData _buildClearedData(
    _StatsData data, {
    required bool? novel,
    required bool picaOnly,
  }) {
    if (picaOnly) {
      final keptComics = <String, _ComicStatData>{
        for (final entry in data.comicMeta.entries)
          if (!PicaId.isPica(entry.key)) entry.key: entry.value,
      };
      final keptDailyWorks = <String, _DailyWorksDayData>{};
      for (final entry in data.dailyWorks.entries) {
        final keptDayComics = <String, DailyWorkEntry>{
          for (final c in entry.value.comics.entries)
            if (!PicaId.isPica(c.key)) c.key: c.value,
        };
        if (keptDayComics.isNotEmpty || entry.value.novels.isNotEmpty) {
          keptDailyWorks[entry.key] = _DailyWorksDayData(
            comics: keptDayComics,
            novels: Map<String, DailyWorkEntry>.of(entry.value.novels),
          );
        }
      }
      return _StatsData(
        comicMeta: keptComics,
        daily: Map<String, int>.of(data.daily),
        since: data.since,
        comicDurationDaily: Map<String, int>.of(data.comicDurationDaily),
        comicTotalDurationSeconds: data.comicTotalDurationSeconds,
        comicHistoryInitialized: data.comicHistoryInitialized,
        picaDaily: {},
        picaDurationDaily: {},
        picaHourlySec: List<int>.filled(24, 0),
        picaWeekdaySec: List<int>.filled(7, 0),
        picaSplitSince: data.picaSplitSince,
        novelMeta: data.novelMeta,
        novelDaily: data.novelDaily,
        novelSince: data.novelSince,
        novelDurationDaily: data.novelDurationDaily,
        novelTotalDurationSeconds: data.novelTotalDurationSeconds,
        novelHistoryInitialized: data.novelHistoryInitialized,
        comicHourlySec: List<int>.of(data.comicHourlySec),
        novelHourlySec: List<int>.of(data.novelHourlySec),
        comicWeekdaySec: List<int>.of(data.comicWeekdaySec),
        novelWeekdaySec: List<int>.of(data.novelWeekdaySec),
        dailyWorks: keptDailyWorks,
        config: data.config,
      );
    }

    final keepComics = novel == true;
    final keepNovels = novel == false;
    final nextDailyWorks = <String, _DailyWorksDayData>{};
    if (keepComics || keepNovels) {
      for (final entry in data.dailyWorks.entries) {
        final c = keepComics
            ? Map<String, DailyWorkEntry>.of(entry.value.comics)
            : <String, DailyWorkEntry>{};
        final n = keepNovels
            ? Map<String, DailyWorkEntry>.of(entry.value.novels)
            : <String, DailyWorkEntry>{};
        if (c.isNotEmpty || n.isNotEmpty) {
          nextDailyWorks[entry.key] = _DailyWorksDayData(comics: c, novels: n);
        }
      }
    }
    return _StatsData(
      comicMeta: keepComics ? data.comicMeta : {},
      daily: keepComics ? data.daily : {},
      since: keepComics ? data.since : null,
      comicDurationDaily: keepComics ? data.comicDurationDaily : {},
      comicTotalDurationSeconds: keepComics
          ? data.comicTotalDurationSeconds
          : 0,
      comicHistoryInitialized: keepComics && data.comicHistoryInitialized,
      picaDaily: keepComics ? data.picaDaily : {},
      picaDurationDaily: keepComics ? data.picaDurationDaily : {},
      picaTotalDurationSeconds: keepComics ? data.picaTotalDurationSeconds : 0,
      picaHourlySec: keepComics
          ? List<int>.of(data.picaHourlySec)
          : List<int>.filled(24, 0),
      picaWeekdaySec: keepComics
          ? List<int>.of(data.picaWeekdaySec)
          : List<int>.filled(7, 0),
      picaSplitSince: keepComics ? data.picaSplitSince : null,
      novelMeta: keepNovels ? data.novelMeta : {},
      novelDaily: keepNovels ? data.novelDaily : {},
      novelSince: keepNovels ? data.novelSince : null,
      novelDurationDaily: keepNovels ? data.novelDurationDaily : {},
      novelTotalDurationSeconds: keepNovels
          ? data.novelTotalDurationSeconds
          : 0,
      novelHistoryInitialized: keepNovels && data.novelHistoryInitialized,
      comicHourlySec: keepComics
          ? List<int>.of(data.comicHourlySec)
          : List<int>.filled(24, 0),
      novelHourlySec: keepNovels
          ? List<int>.of(data.novelHourlySec)
          : List<int>.filled(24, 0),
      comicWeekdaySec: keepComics
          ? List<int>.of(data.comicWeekdaySec)
          : List<int>.filled(7, 0),
      novelWeekdaySec: keepNovels
          ? List<int>.of(data.novelWeekdaySec)
          : List<int>.filled(7, 0),
      dailyWorks: nextDailyWorks,
      config: novel == null
          ? data.config.copyWith(shieldUsedDays: const [])
          : data.config,
    );
  }

  static Future<_StatsData> _loadCache() async {
    if (_cache != null) return _cache!;
    final generation = _generation;
    final prefs = await AppStorage.sharedPreferences();
    if (generation != _generation) return _StatsData.empty();
    if (_cache != null) return _cache!;
    final raw = prefs.getString(_dataKey);
    if (raw == null || raw.isEmpty) return _cache = _StatsData.empty();
    try {
      final json = raw.length >= _largeJsonThresholdChars
          ? await Isolate.run(() => jsonDecode(raw))
          : jsonDecode(raw);
      if (generation != _generation) return _StatsData.empty();
      if (_cache != null) return _cache!;
      if (json is! Map<String, dynamic>) {
        throw const FormatException('reading_stats 顶层不是 JSON 对象');
      }
      final loaded = _StatsData.fromJson(json);
      loaded.pruneStaleTransient(_dayKey(DateTime.now()));
      _cache = loaded;
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reading_stats.load_cache',
        ),
      );
      _cache = _StatsData.empty();
    }
    return _cache!;
  }

  static Future<void> _flush() async {
    while (_flushing != null) {
      await _flushing;
    }
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (!_dirty) return;
    final data = _cache;
    final gen = _generation;
    if (data == null) {
      _dirty = false;
      return;
    }
    final writing = _writeCache(data, gen);
    _flushing = writing;
    try {
      await writing;
    } finally {
      _flushing = null;
    }
  }

  static bool _shouldOffloadStatsEncode(_StatsData data) =>
      data.comicMeta.length + data.novelMeta.length >= 60 ||
      data.daily.length + data.novelDaily.length + data.dailyWorks.length >=
          180;

  static Future<void> _writeCache(_StatsData data, int gen) async {
    final prefs = await AppStorage.sharedPreferences();
    if (gen != _generation) return;
    _dirty = false;
    try {
      data.pruneStaleTransient(_dayKey(DateTime.now()));
      final payload = data.toJson();
      final encoded = _shouldOffloadStatsEncode(data)
          ? await Isolate.run(() => jsonEncode(payload))
          : jsonEncode(payload);
      if (gen != _generation) return;
      if (!await prefs.setString(_dataKey, encoded)) {
        throw StateError('reading_stats persistence failed');
      }
      changes.value++;
    } catch (_) {
      if (gen == _generation) _dirty = true;
      rethrow;
    }
  }

  static void _recordDailyWork(
    _StatsData data, {
    required String dayKey,
    required bool isNovel,
    required String pathWord,
    required int primaryDelta,
    required int durationDelta,
    required int chaptersDelta,
  }) {
    if (pathWord.isEmpty) return;
    if (primaryDelta <= 0 && durationDelta <= 0 && chaptersDelta <= 0) return;
    final day = data.dailyWorks.putIfAbsent(dayKey, _DailyWorksDayData.new);
    final map = isNovel ? day.novels : day.comics;
    final existing = map[pathWord] ?? const DailyWorkEntry();
    map[pathWord] = DailyWorkEntry(
      primaryCount: existing.primaryCount + primaryDelta,
      durationSeconds: existing.durationSeconds + durationDelta,
      chaptersCount: existing.chaptersCount + chaptersDelta,
    );
    _capDailyWorksDay(day);
    _pruneDailyWorks(data.dailyWorks, dayKey);
  }

  static void _capDailyWorksDay(_DailyWorksDayData day) {
    final totalWorks = day.comics.length + day.novels.length;
    if (totalWorks <= _maxDailyWorksPerDay) return;
    final candidates =
        <({bool isNovel, String key, DailyWorkEntry entry})>[
          for (final e in day.comics.entries)
            if (e.key != DailyWorksDay.otherBucketKey &&
                e.key != DailyWorksDay.picaOtherBucketKey)
              (isNovel: false, key: e.key, entry: e.value),
          for (final e in day.novels.entries)
            if (e.key != DailyWorksDay.otherBucketKey)
              (isNovel: true, key: e.key, entry: e.value),
        ]..sort((a, b) {
          final cmp = a.entry.weight.compareTo(b.entry.weight);
          return cmp != 0 ? cmp : a.key.compareTo(b.key);
        });
    var overflow = totalWorks - _maxDailyWorksPerDay;
    for (final item in candidates) {
      if (overflow <= 0) break;
      if (item.isNovel) {
        final removed = day.novels.remove(item.key);
        if (removed != null) {
          final prev =
              day.novels[DailyWorksDay.otherBucketKey] ??
              const DailyWorkEntry();
          final hadOther = day.novels.containsKey(DailyWorksDay.otherBucketKey);
          day.novels[DailyWorksDay.otherBucketKey] = prev.merge(removed);
          if (hadOther) overflow--;
        }
      } else {
        final removed = day.comics.remove(item.key);
        if (removed != null) {
          final bucketKey = PicaId.isPica(item.key)
              ? DailyWorksDay.picaOtherBucketKey
              : DailyWorksDay.otherBucketKey;
          final hadOther = day.comics.containsKey(bucketKey);
          final prev = day.comics[bucketKey] ?? const DailyWorkEntry();
          day.comics[bucketKey] = prev.merge(removed);
          if (hadOther) overflow--;
        }
      }
      if (day.comics.length + day.novels.length <= _maxDailyWorksPerDay) break;
    }
  }

  static void _pruneDailyWorks(
    Map<String, _DailyWorksDayData> dailyWorks, [
    String? referenceDay,
  ]) {
    if (dailyWorks.length <= _dailyWorksRetentionDays) return;
    final ref = referenceDay != null
        ? (DateTime.tryParse(referenceDay) ?? DateTime.now())
        : DateTime.now();
    final cutoff = ref.subtract(const Duration(days: _dailyWorksRetentionDays));
    final cutoffKey = _dayKey(cutoff);
    dailyWorks.removeWhere((k, v) => k.compareTo(cutoffKey) < 0 || v.isEmpty);
  }

  static final Expando<String> _prunedDayByMap = Expando<String>();

  static void _pruneDaily(Map<String, int> daily, [String? todayKey]) {
    if (daily.length <= _dailyRetentionDays) {
      if (daily.length < 200) return;
      final day = todayKey ?? _dayKey(DateTime.now());
      if (_prunedDayByMap[daily] == day) return;
      _prunedDayByMap[daily] = day;
    }
    final cutoff = DateTime.now().subtract(
      const Duration(days: _dailyRetentionDays),
    );
    final cutoffKey = _dayKey(cutoff);
    daily.removeWhere((k, _) => k.compareTo(cutoffKey) < 0);
  }

  static String _rangeKey(String volumeId, int entryIndex, int paragraphIndex) {
    for (var i = 0; i < volumeId.length; i++) {
      final u = volumeId.codeUnitAt(i);
      if (u < 0x20 || u == 0x22 || u == 0x5C) {
        return jsonEncode([volumeId, entryIndex, paragraphIndex]);
      }
    }
    return '["$volumeId",$entryIndex,$paragraphIndex]';
  }

  static String dayKeyFor(DateTime t) => _dayKey(t);

  static int _lastDayY = -1;
  static int _lastDayM = -1;
  static int _lastDayD = -1;
  static String _lastDayKey = '';

  static String _dayKey(DateTime t) {
    final y = t.year;
    final m = t.month;
    final d = t.day;
    if (y == _lastDayY && m == _lastDayM && d == _lastDayD) {
      return _lastDayKey;
    }
    final ys = y >= 1000 ? '$y' : y.toString().padLeft(4, '0');
    final ms = m >= 10 ? '$m' : '0$m';
    final ds = d >= 10 ? '$d' : '0$d';
    _lastDayY = y;
    _lastDayM = m;
    _lastDayD = d;
    return _lastDayKey = '$ys-$ms-$ds';
  }

  static String _normalizeComicSource(String? raw) => switch (raw?.trim()) {
    'pica' => 'pica',
    'local' => 'local',
    _ => 'online',
  };

  static String _normalizeNovelSource(String? raw) =>
      raw?.trim() == 'local' ? 'local' : 'online';

  static String _minDay(String? current, String candidate) {
    if (current == null || current.isEmpty) return candidate;
    return candidate.compareTo(current) < 0 ? candidate : current;
  }

  static String _maxDay(String? current, String candidate) {
    if (current == null || current.isEmpty) return candidate;
    return candidate.compareTo(current) > 0 ? candidate : current;
  }

  static List<String> _cleanStringList(Iterable<String> items) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in items) {
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return List<String>.unmodifiable(result);
  }
}

int comicsReadCount(ReadingStatsSnapshot s) => s.comicMeta.length;

int chaptersReadCount(ReadingStatsSnapshot s) =>
    s.comicMeta.values.fold<int>(0, (sum, c) => sum + c.chapterImages.length);

int pagesReadCount(ReadingStatsSnapshot s) => s.comicMeta.values.fold<int>(
  0,
  (sum, c) => sum + c.chapterImages.values.fold<int>(0, (a, b) => a + b),
);

int nonPicaComicDurationSeconds(ReadingStatsSnapshot s) =>
    s.comicTotalDurationSeconds > 0
    ? s.comicTotalDurationSeconds
    : s.comicDurationDaily.values.fold<int>(0, (a, b) => a + b);

int picaDurationSeconds(ReadingStatsSnapshot s) =>
    s.picaTotalDurationSeconds > 0
    ? s.picaTotalDurationSeconds
    : s.picaDurationDaily.values.fold<int>(0, (a, b) => a + b);

int comicDurationSeconds(ReadingStatsSnapshot s) =>
    nonPicaComicDurationSeconds(s) + picaDurationSeconds(s);

int novelsReadCount(ReadingStatsSnapshot s) => s.novelMeta.length;

int novelWordsReadCount(ReadingStatsSnapshot s) =>
    s.novelMeta.values.fold<int>(0, (sum, n) => sum + n.totalWords);

int novelVolumesReadCount(ReadingStatsSnapshot s) =>
    s.novelMeta.values.fold<int>(0, (sum, n) => sum + n.chapters.length);

int novelChaptersReadCount(ReadingStatsSnapshot s) =>
    s.novelMeta.values.fold<int>(
      0,
      (sum, n) => sum + n.chapters.values.fold<int>(0, (a, b) => a + b.length),
    );

int novelDurationSeconds(ReadingStatsSnapshot s) =>
    s.novelTotalDurationSeconds > 0
    ? s.novelTotalDurationSeconds
    : s.novelDurationDaily.values.fold<int>(0, (a, b) => a + b);

int todayDurationSeconds(Map<String, int> daily, {DateTime? now}) =>
    daily[ReadingStats.dayKeyFor(now ?? DateTime.now())] ?? 0;

/// 常看类型按累计已读章节数加权，每本书内的同名标签只计一次。
List<TagCount> topTags(ReadingStatsSnapshot s, {int limit = 10}) => _topTags(
  s.comicMeta.values.map((c) => (c.tags, c.chapterImages.length)),
  limit,
);

List<TagCount> topNovelTags(ReadingStatsSnapshot s, {int limit = 10}) =>
    _topTags(
      s.novelMeta.values.map(
        (n) => (
          n.tags,
          n.chapters.values.fold<int>(0, (sum, c) => sum + c.length),
        ),
      ),
      limit,
    );

List<TagCount> _topTags(Iterable<(List<String>, int)> books, int limit) {
  final counts = <String, int>{};
  for (final (tags, weight) in books) {
    if (weight <= 0) continue;
    for (final tag in tags.toSet()) {
      if (tag.isEmpty) continue;
      counts[tag] = (counts[tag] ?? 0) + weight;
    }
  }
  final list =
      counts.entries.map((e) => TagCount(name: e.key, count: e.value)).toList()
        ..sort((a, b) {
          final cmp = b.count.compareTo(a.count);
          return cmp != 0 ? cmp : a.name.compareTo(b.name);
        });
  return list.take(limit).toList();
}

class _DailyWorksDayData {
  final Map<String, DailyWorkEntry> comics;
  final Map<String, DailyWorkEntry> novels;

  _DailyWorksDayData({
    Map<String, DailyWorkEntry>? comics,
    Map<String, DailyWorkEntry>? novels,
  }) : comics = comics ?? {},
       novels = novels ?? {};

  bool get isEmpty => comics.isEmpty && novels.isEmpty;

  DailyWorksDay toSnapshot() => DailyWorksDay(
    comics: Map<String, DailyWorkEntry>.unmodifiable(comics),
    novels: Map<String, DailyWorkEntry>.unmodifiable(novels),
  );

  Map<String, dynamic> toJson() => {
    if (comics.isNotEmpty)
      'c': {for (final e in comics.entries) e.key: e.value.toJson()},
    if (novels.isNotEmpty)
      'n': {for (final e in novels.entries) e.key: e.value.toJson()},
  };
}

class _StatsData {
  final Map<String, _ComicStatData> comicMeta;
  final Map<String, int> daily;
  String? since;
  final Map<String, int> comicDurationDaily;
  int comicTotalDurationSeconds;
  bool comicHistoryInitialized;

  final Map<String, int> picaDaily;
  final Map<String, int> picaDurationDaily;
  int picaTotalDurationSeconds;
  final List<int> picaHourlySec;
  final List<int> picaWeekdaySec;
  String? picaSplitSince;

  final Map<String, _NovelStatData> novelMeta;
  final Map<String, int> novelDaily;
  String? novelSince;
  final Map<String, int> novelDurationDaily;
  int novelTotalDurationSeconds;
  bool novelHistoryInitialized;

  final List<int> comicHourlySec;
  final List<int> novelHourlySec;
  final List<int> comicWeekdaySec;
  final List<int> novelWeekdaySec;
  final Map<String, _DailyWorksDayData> dailyWorks;
  ReadingStatsConfig config;

  bool get hasComicStats =>
      comicMeta.isNotEmpty ||
      daily.values.any((count) => count != 0) ||
      comicTotalDurationSeconds > 0 ||
      comicDurationDaily.values.any((seconds) => seconds > 0) ||
      picaDaily.values.any((count) => count != 0) ||
      picaTotalDurationSeconds > 0 ||
      picaDurationDaily.values.any((seconds) => seconds > 0);

  /// 小说、卷、章节、字数或阅读时长非零时不合并历史；仅有零值日期不算阅读量。
  bool get hasNovelStats =>
      novelMeta.isNotEmpty ||
      novelDaily.values.any((count) => count != 0) ||
      novelTotalDurationSeconds > 0 ||
      novelDurationDaily.values.any((seconds) => seconds > 0);

  _StatsData({
    required this.comicMeta,
    required this.daily,
    this.since,
    Map<String, int>? comicDurationDaily,
    this.comicTotalDurationSeconds = 0,
    this.comicHistoryInitialized = false,
    Map<String, int>? picaDaily,
    Map<String, int>? picaDurationDaily,
    this.picaTotalDurationSeconds = 0,
    List<int>? picaHourlySec,
    List<int>? picaWeekdaySec,
    this.picaSplitSince,
    required this.novelMeta,
    required this.novelDaily,
    this.novelSince,
    Map<String, int>? novelDurationDaily,
    this.novelTotalDurationSeconds = 0,
    this.novelHistoryInitialized = false,
    List<int>? comicHourlySec,
    List<int>? novelHourlySec,
    List<int>? comicWeekdaySec,
    List<int>? novelWeekdaySec,
    Map<String, _DailyWorksDayData>? dailyWorks,
    this.config = ReadingStatsConfig.defaults,
  }) : comicDurationDaily = comicDurationDaily ?? {},
       picaDaily = picaDaily ?? {},
       picaDurationDaily = picaDurationDaily ?? {},
       picaHourlySec = picaHourlySec ?? List<int>.filled(24, 0),
       picaWeekdaySec = picaWeekdaySec ?? List<int>.filled(7, 0),
       novelDurationDaily = novelDurationDaily ?? {},
       comicHourlySec = comicHourlySec ?? List<int>.filled(24, 0),
       novelHourlySec = novelHourlySec ?? List<int>.filled(24, 0),
       comicWeekdaySec = comicWeekdaySec ?? List<int>.filled(7, 0),
       novelWeekdaySec = novelWeekdaySec ?? List<int>.filled(7, 0),
       dailyWorks = dailyWorks ?? {};

  factory _StatsData.empty() =>
      _StatsData(comicMeta: {}, daily: {}, novelMeta: {}, novelDaily: {});

  /// 清理已过期的当日去重瞬态（严格早于 [todayKey] 的 `novel.ranges` 与 `comic.dayPages`），
  /// 防止读完不再打开的作品永久滞留大体积段落区间。
  void pruneStaleTransient(String todayKey) {
    for (final novel in novelMeta.values) {
      final rangeDay = novel.rangeDay;
      if (rangeDay != null && rangeDay.compareTo(todayKey) < 0) {
        novel.ranges.clear();
        novel.rangeDay = null;
      }
    }
    for (final comic in comicMeta.values) {
      final dayPageDay = comic.dayPageDay;
      if (dayPageDay != null && dayPageDay.compareTo(todayKey) < 0) {
        comic.dayPages.clear();
        comic.dayPageDay = null;
      }
    }
  }

  factory _StatsData.fromJson(Map<String, dynamic> json) {
    final schemaVersion = _readNonNegativeInt(json['schemaVersion']);
    final comicMeta = <String, _ComicStatData>{};
    final metaRaw = json['comicMeta'];
    if (metaRaw is Map) {
      for (final entry in metaRaw.entries) {
        final m = entry.value;
        final pw = entry.key.toString();
        if (pw.isEmpty || m is! Map) continue;
        final rawSrc = m['src']?.toString();
        final resolvedSrc = PicaId.isPica(pw)
            ? 'pica'
            : (rawSrc == 'local' ? 'local' : 'online');
        comicMeta[pw] = _ComicStatData(
          name: m['name']?.toString() ?? '',
          tags: _readTags(m['tags']),
          chapterImages: _readIntMap(m['chapterImages']),
          durationSeconds: _readNonNegativeInt(m['dur']),
          lastAt: _readDateString(m['lastAt']),
          authors: _readTags(m['authors']),
          source: resolvedSrc,
          dayPageDay: _readDateString(m['dayPageDay']),
          dayPages: _readDayPages(m['dayPages']),
        );
      }
    }
    final novelMeta = <String, _NovelStatData>{};
    final novelRaw = json['novelMeta'];
    if (novelRaw is Map) {
      for (final entry in novelRaw.entries) {
        final m = entry.value;
        if (entry.key is! String || entry.key.toString().isEmpty || m is! Map) {
          continue;
        }
        final chapters = _readNovelChapters(m['chapters']);
        if (chapters.isEmpty) continue;
        final explicitLastAt = _readDateString(m['lastAt']);
        final derivedLastAt =
            explicitLastAt ?? _latestNovelChapterDay(chapters);
        final rawSrc = m['src']?.toString();
        novelMeta[entry.key.toString()] = _NovelStatData(
          name: m['name']?.toString() ?? '',
          tags: _readTags(m['tags']),
          chapters: chapters,
          totalWords: switch (m['totalWords']) {
            final int count when count > 0 => count,
            _ => 0,
          },
          rangeDay: m['rangeDay'] is String ? m['rangeDay'].toString() : null,
          ranges: _readRanges(m['ranges']),
          durationSeconds: _readNonNegativeInt(m['dur']),
          lastAt: derivedLastAt,
          authors: _readTags(m['authors']),
          source: rawSrc == 'local' ? 'local' : 'online',
        );
      }
    }
    final daily = _readIntMap(json['daily']);
    final comicDurationDaily = _readNonNegativeIntMap(
      json['comicDurationDaily'],
    );
    final comicDailySum = comicDurationDaily.values.fold<int>(
      0,
      (a, b) => a + b,
    );
    final rawComicTotal = _readNonNegativeInt(
      json['comicTotalDurationSeconds'],
    );
    final picaDaily = _readIntMap(json['picaDaily']);
    final picaDurationDaily = _readNonNegativeIntMap(json['picaDurationDaily']);
    final picaDailySum = picaDurationDaily.values.fold<int>(0, (a, b) => a + b);
    final rawPicaTotal = _readNonNegativeInt(json['picaTotalDurationSeconds']);

    final novelDurationDaily = _readNonNegativeIntMap(
      json['novelDurationDaily'],
    );
    final novelDailySum = novelDurationDaily.values.fold<int>(
      0,
      (a, b) => a + b,
    );
    final rawNovelTotal = _readNonNegativeInt(
      json['novelTotalDurationSeconds'],
    );

    final dailyWorks = <String, _DailyWorksDayData>{};
    final rawDailyWorks = json['dailyWorks'];
    if (rawDailyWorks is Map) {
      for (final entry in rawDailyWorks.entries) {
        final dayKey = entry.key.toString();
        if (dayKey.length != 10 || DateTime.tryParse(dayKey) == null) continue;
        final parsed = DailyWorksDay.fromJson(entry.value);
        if (!parsed.isEmpty) {
          dailyWorks[dayKey] = _DailyWorksDayData(
            comics: Map<String, DailyWorkEntry>.of(parsed.comics),
            novels: Map<String, DailyWorkEntry>.of(parsed.novels),
          );
        }
      }
    }

    var picaSplitSince = _readDateString(json['picaSplitSince']);
    // 升级自旧版 v1（无 schemaVersion 且存在旧漫画活跃度）时记录切分起点，
    // 便于统计视图诚实区分「升级前混存历史」与「升级后彻底分桶」。
    if (schemaVersion < 2 &&
        picaSplitSince == null &&
        (daily.isNotEmpty ||
            comicDurationDaily.isNotEmpty ||
            rawComicTotal > 0)) {
      picaSplitSince = ReadingStats.dayKeyFor(DateTime.now());
    }

    final comicWeekdaySec = _readFixedIntList(json['comicWeekdaySec'], 7);
    final novelWeekdaySec = _readFixedIntList(json['novelWeekdaySec'], 7);
    // 若仅写入了合并 weekdaySec（如旧/精简格式），按需补齐漫画侧供汇总展示。
    final rawCombinedWeekday = _readFixedIntList(json['weekdaySec'], 7);
    if (_isAllZero(comicWeekdaySec) &&
        _isAllZero(novelWeekdaySec) &&
        !_isAllZero(rawCombinedWeekday)) {
      for (var i = 0; i < 7; i++) {
        comicWeekdaySec[i] = rawCombinedWeekday[i];
      }
    }

    return _StatsData(
      comicMeta: comicMeta,
      daily: daily,
      since: json['since']?.toString(),
      comicDurationDaily: comicDurationDaily,
      comicTotalDurationSeconds: rawComicTotal >= comicDailySum
          ? rawComicTotal
          : comicDailySum,
      comicHistoryInitialized: json['comicHistoryInitialized'] == true,
      picaDaily: picaDaily,
      picaDurationDaily: picaDurationDaily,
      picaTotalDurationSeconds: rawPicaTotal >= picaDailySum
          ? rawPicaTotal
          : picaDailySum,
      picaHourlySec: _readFixedIntList(json['picaHourlySec'], 24),
      picaWeekdaySec: _readFixedIntList(json['picaWeekdaySec'], 7),
      picaSplitSince: picaSplitSince,
      novelMeta: novelMeta,
      novelDaily: _readIntMap(json['novelDaily']),
      novelSince: json['novelSince']?.toString(),
      novelDurationDaily: novelDurationDaily,
      novelTotalDurationSeconds: rawNovelTotal >= novelDailySum
          ? rawNovelTotal
          : novelDailySum,
      novelHistoryInitialized: json['novelHistoryInitialized'] == true,
      comicHourlySec: _readFixedIntList(json['comicHourlySec'], 24),
      novelHourlySec: _readFixedIntList(json['novelHourlySec'], 24),
      comicWeekdaySec: comicWeekdaySec,
      novelWeekdaySec: novelWeekdaySec,
      dailyWorks: dailyWorks,
      config: ReadingStatsConfig.fromJson(json),
    );
  }

  Map<String, dynamic> toJson() {
    final combinedWeekday = [
      for (var i = 0; i < 7; i++) comicWeekdaySec[i] + novelWeekdaySec[i],
    ];
    final result = <String, dynamic>{
      'schemaVersion': ReadingStats.currentSchemaVersion,
      'comicMeta': {
        for (final e in comicMeta.entries)
          e.key: {
            'name': e.value.name,
            'tags': e.value.tags,
            'chapterImages': e.value.chapterImages,
            if (e.value.durationSeconds > 0) 'dur': e.value.durationSeconds,
            if (e.value.lastAt != null) 'lastAt': e.value.lastAt,
            if (e.value.authors.isNotEmpty) 'authors': e.value.authors,
            if (e.value.source.isNotEmpty && e.value.source != 'online')
              'src': e.value.source,
            if (e.value.dayPageDay != null && e.value.dayPages.isNotEmpty) ...{
              'dayPageDay': e.value.dayPageDay,
              'dayPages': {
                for (final dp in e.value.dayPages.entries)
                  if (dp.value.isNotEmpty) dp.key: (dp.value.toList()..sort()),
              },
            },
          },
      },
      'daily': daily,
      if (since != null) 'since': since,
      if (comicDurationDaily.isNotEmpty)
        'comicDurationDaily': comicDurationDaily,
      if (comicTotalDurationSeconds > 0)
        'comicTotalDurationSeconds': comicTotalDurationSeconds,
      if (comicHistoryInitialized) 'comicHistoryInitialized': true,
      if (picaDaily.isNotEmpty) 'picaDaily': picaDaily,
      if (picaDurationDaily.isNotEmpty) 'picaDurationDaily': picaDurationDaily,
      if (picaTotalDurationSeconds > 0)
        'picaTotalDurationSeconds': picaTotalDurationSeconds,
      if (!_isAllZero(picaHourlySec)) 'picaHourlySec': picaHourlySec,
      if (!_isAllZero(picaWeekdaySec)) 'picaWeekdaySec': picaWeekdaySec,
      if (picaSplitSince != null) 'picaSplitSince': picaSplitSince,
      'novelMeta': {
        for (final e in novelMeta.entries)
          e.key: {
            'name': e.value.name,
            'tags': e.value.tags,
            'chapters': e.value.chapters,
            'totalWords': e.value.totalWords,
            if (e.value.durationSeconds > 0) 'dur': e.value.durationSeconds,
            if (e.value.lastAt != null) 'lastAt': e.value.lastAt,
            if (e.value.authors.isNotEmpty) 'authors': e.value.authors,
            if (e.value.source.isNotEmpty && e.value.source != 'online')
              'src': e.value.source,
            if (e.value.rangeDay != null && e.value.ranges.isNotEmpty) ...{
              'rangeDay': e.value.rangeDay,
              'ranges': {
                for (final r in e.value.ranges.entries) r.key: r.value.toJson(),
              },
            },
          },
      },
      'novelDaily': novelDaily,
      if (novelSince != null) 'novelSince': novelSince,
      if (novelDurationDaily.isNotEmpty)
        'novelDurationDaily': novelDurationDaily,
      if (novelTotalDurationSeconds > 0)
        'novelTotalDurationSeconds': novelTotalDurationSeconds,
      if (novelHistoryInitialized) 'novelHistoryInitialized': true,
      if (!_isAllZero(comicHourlySec)) 'comicHourlySec': comicHourlySec,
      if (!_isAllZero(novelHourlySec)) 'novelHourlySec': novelHourlySec,
      if (!_isAllZero(comicWeekdaySec)) 'comicWeekdaySec': comicWeekdaySec,
      if (!_isAllZero(novelWeekdaySec)) 'novelWeekdaySec': novelWeekdaySec,
      if (!_isAllZero(combinedWeekday)) 'weekdaySec': combinedWeekday,
      if (dailyWorks.isNotEmpty)
        'dailyWorks': {
          for (final e in dailyWorks.entries)
            if (!e.value.isEmpty) e.key: e.value.toJson(),
        },
    };
    config.writeToJson(result);
    return result;
  }

  ReadingStatsSnapshot toSnapshot() {
    final combinedWeekday = List<int>.unmodifiable([
      for (var i = 0; i < 7; i++) comicWeekdaySec[i] + novelWeekdaySec[i],
    ]);
    return ReadingStatsSnapshot(
      comicMeta: Map.unmodifiable(
        comicMeta.map(
          (k, v) => MapEntry(
            k,
            ComicStat(
              name: v.name,
              tags: List.unmodifiable(v.tags),
              chapterImages: Map.unmodifiable(v.chapterImages),
              durationSeconds: v.durationSeconds,
              lastAt: v.lastAt,
              authors: List.unmodifiable(v.authors),
              source: v.source,
            ),
          ),
        ),
      ),
      daily: Map.unmodifiable(daily),
      since: since == null ? null : DateTime.tryParse(since!),
      comicDurationDaily: Map.unmodifiable(comicDurationDaily),
      comicTotalDurationSeconds: comicTotalDurationSeconds,
      comicHistoryInitialized: comicHistoryInitialized,
      picaDaily: Map.unmodifiable(picaDaily),
      picaDurationDaily: Map.unmodifiable(picaDurationDaily),
      picaTotalDurationSeconds: picaTotalDurationSeconds,
      picaHourlySec: List<int>.unmodifiable(picaHourlySec),
      picaWeekdaySec: List<int>.unmodifiable(picaWeekdaySec),
      picaSplitSince: picaSplitSince,
      novelMeta: Map.unmodifiable(
        novelMeta.map(
          (k, v) => MapEntry(
            k,
            NovelStat(
              name: v.name,
              tags: List.unmodifiable(v.tags),
              totalWords: v.totalWords,
              chapters: Map.unmodifiable(
                v.chapters.map(
                  (volume, chapters) => MapEntry(
                    volume,
                    Map<String, String>.unmodifiable(chapters),
                  ),
                ),
              ),
              durationSeconds: v.durationSeconds,
              lastAt: v.lastAt,
              authors: List.unmodifiable(v.authors),
              source: v.source,
            ),
          ),
        ),
      ),
      novelDaily: Map.unmodifiable(novelDaily),
      novelSince: novelSince == null ? null : DateTime.tryParse(novelSince!),
      novelDurationDaily: Map.unmodifiable(novelDurationDaily),
      novelTotalDurationSeconds: novelTotalDurationSeconds,
      novelHistoryInitialized: novelHistoryInitialized,
      comicHourlySec: List<int>.unmodifiable(comicHourlySec),
      novelHourlySec: List<int>.unmodifiable(novelHourlySec),
      comicWeekdaySec: List<int>.unmodifiable(comicWeekdaySec),
      novelWeekdaySec: List<int>.unmodifiable(novelWeekdaySec),
      weekdaySec: combinedWeekday,
      dailyWorks: Map.unmodifiable(
        dailyWorks.map((day, v) => MapEntry(day, v.toSnapshot())),
      ),
      config: config,
    );
  }
}

class _ComicStatData {
  String name;
  List<String> tags;
  final Map<String, int> chapterImages;
  int durationSeconds;
  String? lastAt;
  List<String> authors;
  String source;
  String? dayPageDay;
  final Map<String, Set<int>> dayPages;

  _ComicStatData({
    required this.name,
    required this.tags,
    required this.chapterImages,
    this.durationSeconds = 0,
    this.lastAt,
    this.authors = const [],
    this.source = 'online',
    this.dayPageDay,
    Map<String, Set<int>>? dayPages,
  }) : dayPages = dayPages ?? {};
}

class _NovelStatData {
  String name;
  List<String> tags;
  final Map<String, Map<String, String>> chapters;
  int totalWords;
  String? rangeDay;
  final Map<String, NovelReadingRanges> ranges;
  int durationSeconds;
  String? lastAt;
  List<String> authors;
  String source;

  _NovelStatData({
    required this.name,
    required this.tags,
    required this.chapters,
    this.totalWords = 0,
    this.rangeDay,
    Map<String, NovelReadingRanges>? ranges,
    this.durationSeconds = 0,
    this.lastAt,
    this.authors = const [],
    this.source = 'online',
  }) : ranges = ranges ?? {};
}

Map<String, Set<int>> _readDayPages(Object? value) {
  if (value is! Map) return {};
  final result = <String, Set<int>>{};
  for (final entry in value.entries) {
    final key = entry.key.toString();
    final rawList = entry.value;
    if (key.isEmpty || rawList is! List) continue;
    final pages = <int>{};
    for (final item in rawList) {
      if (item is int && item >= -1) {
        pages.add(item);
      } else if (item is num && item.isFinite && item.toInt() >= -1) {
        pages.add(item.toInt());
      }
    }
    if (pages.isNotEmpty) result[key] = pages;
  }
  return result;
}

String? _readDateString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.length != 10 || DateTime.tryParse(trimmed) == null) return null;
  return trimmed;
}

String? _latestNovelChapterDay(Map<String, Map<String, String>> chapters) {
  String? latest;
  for (final vol in chapters.values) {
    for (final day in vol.values) {
      if (latest == null || day.compareTo(latest) > 0) {
        latest = day;
      }
    }
  }
  return latest;
}

List<int> _readFixedIntList(Object? value, int length) {
  final result = List<int>.filled(length, 0);
  if (value is List) {
    final count = value.length < length ? value.length : length;
    for (var i = 0; i < count; i++) {
      result[i] = _readNonNegativeInt(value[i]);
    }
  }
  return result;
}

bool _isAllZero(List<int> list) {
  for (final v in list) {
    if (v != 0) return false;
  }
  return true;
}

Map<String, NovelReadingRanges> _readRanges(Object? value) {
  if (value is! Map) return {};
  return {
    for (final entry in value.entries)
      if (entry.key is String)
        entry.key.toString(): NovelReadingRanges.fromJson(entry.value),
  };
}

Map<String, Map<String, String>> _readNovelChapters(Object? value) {
  final result = <String, Map<String, String>>{};
  if (value is! Map) return result;
  for (final volume in value.entries) {
    final raw = volume.value;
    if (volume.key is! String || volume.key.toString().isEmpty || raw is! Map) {
      continue;
    }
    final chapters = <String, String>{};
    for (final chapter in raw.entries) {
      final index = int.tryParse(chapter.key.toString());
      final date = chapter.value;
      if (index == null || index < 0 || date is! String) continue;
      if (DateTime.tryParse(date) == null) continue;
      chapters[index.toString()] = date;
    }
    if (chapters.isNotEmpty || raw.isEmpty) {
      result[volume.key.toString()] = chapters;
    }
  }
  return result;
}

int _readNonNegativeInt(Object? value) {
  if (value is int) return value > 0 ? value : 0;
  if (value is num && value.isFinite && value > 0) return value.toInt();
  return 0;
}

Map<String, int> _readNonNegativeIntMap(Object? value) {
  if (value is! Map) return {};
  final result = <String, int>{};
  for (final entry in value.entries) {
    final n = _readNonNegativeInt(entry.value);
    if (n > 0) {
      result[entry.key.toString()] = n;
    }
  }
  return result;
}

Map<String, int> _readIntMap(Object? value) {
  if (value is Map) {
    final result = <String, int>{};
    for (final entry in value.entries) {
      final v = entry.value;
      if (v is int) {
        result[entry.key.toString()] = v;
      } else if (v is num && v.isFinite) {
        result[entry.key.toString()] = v.toInt();
      }
    }
    return result;
  }
  return {};
}

List<String> _readTags(Object? value) {
  if (value is List) {
    return value.whereType<String>().where((t) => t.isNotEmpty).toList();
  }
  return const [];
}

/// 漫画/小说阅读页共用的有效阅读时长计时器。
///
/// - 仅在阅读页处于激活态（正文已加载、应用在前台、统计开关已开启且非无痕）时计时；
/// - 单段无交互超过 [idleTimeout] 后自动封顶，避免亮屏挂机虚增；
/// - 落账时按真实有效阅读区间 `[startedAt, effectiveEnd]` 写入 [ReadingStats]，
///   跨零点与休眠唤醒均可按自然日与小时桶精准归账，不误将历史时长记到当前时刻；
/// - 每 [flushInterval]（默认 60 秒）及暂停/离开页面时将累计整秒写入 [ReadingStats]。
class ReadingDurationTracker {
  ReadingDurationTracker({
    required this.isNovel,
    this.idleTimeout = const Duration(minutes: 5),
    this.flushInterval = const Duration(seconds: 60),
    DateTime Function()? clock,
    Future<void> Function(int seconds, DateTime recordedAt)? onRecord,
    Future<void> Function(int seconds, DateTime startedAt, DateTime endedAt)?
    onRecordInterval,
  }) : _clock = clock ?? DateTime.now,
       _legacyOnRecord = onRecord,
       _onRecordInterval =
           onRecordInterval ??
           (onRecord == null
               ? ((seconds, startedAt, endedAt) =>
                     ReadingStats.recordReadingDuration(
                       seconds: seconds,
                       isNovel: isNovel,
                       startedAt: startedAt,
                       recordedAt: endedAt,
                     ))
               : null);

  final bool isNovel;
  final Duration idleTimeout;
  final Duration flushInterval;
  final DateTime Function() _clock;
  final Future<void> Function(int seconds, DateTime recordedAt)?
  _legacyOnRecord;
  final Future<void> Function(
    int seconds,
    DateTime startedAt,
    DateTime endedAt,
  )?
  _onRecordInterval;

  bool _active = false;
  bool _disposed = false;
  DateTime? _segmentStart;
  DateTime? _lastActivityAt;
  int _carryMs = 0;
  Timer? _flushTimer;

  final List<({DateTime start, DateTime end, int seconds})> _pendingIntervals =
      [];

  bool get isActive => _active;

  /// 当前是否已进入无交互空闲封顶状态（激活态下超过 [idleTimeout] 未有真实交互）。
  bool get isIdle => isIdleAt(_clock());

  bool isIdleAt(DateTime now) {
    final last = _lastActivityAt;
    if (!_active || last == null) return false;
    return !now.isBefore(last.add(idleTimeout));
  }

  void setActive(bool active) {
    if (_disposed || _active == active) return;
    final now = _clock();
    if (active) {
      _active = true;
      _segmentStart = now;
      _lastActivityAt = now;
      _flushTimer?.cancel();
      _flushTimer = Timer.periodic(flushInterval, (_) {
        unawaited(flush());
      });
    } else {
      _accrue(now);
      _active = false;
      _segmentStart = null;
      _lastActivityAt = null;
      _flushTimer?.cancel();
      _flushTimer = null;
      unawaited(flush());
    }
  }

  /// 记录一次翻页/真实手势滚动/点按交互，刷新无操作封顶窗口并恢复挂起后的计时。
  void markActivity() {
    if (_disposed || !_active) return;
    final now = _clock();
    _accrue(now);
    _lastActivityAt = now;
    _segmentStart = now;
  }

  void _accrue(DateTime now) {
    final start = _segmentStart;
    final lastActivity = _lastActivityAt;
    if (!_active || start == null || lastActivity == null) return;
    final idleCap = lastActivity.add(idleTimeout);
    final effectiveEnd = now.isBefore(idleCap) ? now : idleCap;
    if (effectiveEnd.isAfter(start)) {
      final deltaMs = effectiveEnd.difference(start).inMilliseconds + _carryMs;
      final addedSeconds = deltaMs ~/ 1000;
      _carryMs = deltaMs % 1000;
      if (addedSeconds > 0) {
        if (_pendingIntervals.isNotEmpty) {
          final prev = _pendingIntervals.last;
          if (!start.isAfter(prev.end.add(const Duration(seconds: 1)))) {
            _pendingIntervals[_pendingIntervals.length - 1] = (
              start: prev.start,
              end: effectiveEnd,
              seconds: prev.seconds + addedSeconds,
            );
          } else {
            _pendingIntervals.add((
              start: start,
              end: effectiveEnd,
              seconds: addedSeconds,
            ));
          }
        } else {
          _pendingIntervals.add((
            start: start,
            end: effectiveEnd,
            seconds: addedSeconds,
          ));
        }
      }
      _segmentStart = effectiveEnd;
    }
  }

  Future<void> _emitIntervals(
    List<({DateTime start, DateTime end, int seconds})> intervals, {
    required String logSource,
  }) async {
    if (intervals.isEmpty) return;
    final legacy = _legacyOnRecord;
    if (legacy != null) {
      final totalSeconds = intervals.fold<int>(
        0,
        (s, item) => s + item.seconds,
      );
      final recordedAt = intervals.last.end;
      if (totalSeconds > 0) {
        try {
          await legacy(totalSeconds, recordedAt);
        } catch (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: logSource,
            ),
          );
        }
      }
      return;
    }
    final recorder = _onRecordInterval;
    if (recorder == null) return;
    for (final interval in intervals) {
      if (interval.seconds <= 0) continue;
      try {
        await recorder(interval.seconds, interval.start, interval.end);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: logSource,
          ),
        );
      }
    }
  }

  Future<void> flush() async {
    final now = _clock();
    _accrue(now);
    if (_pendingIntervals.isEmpty) return;
    final batch = List<({DateTime start, DateTime end, int seconds})>.of(
      _pendingIntervals,
    );
    _pendingIntervals.clear();
    await _emitIntervals(batch, logSource: 'reading_stats.duration_flush');
  }

  Future<void> dispose() async {
    if (_disposed) return;
    final now = _clock();
    _accrue(now);
    _disposed = true;
    _active = false;
    _segmentStart = null;
    _lastActivityAt = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pendingIntervals.isEmpty) return;
    final batch = List<({DateTime start, DateTime end, int seconds})>.of(
      _pendingIntervals,
    );
    _pendingIntervals.clear();
    await _emitIntervals(batch, logSource: 'reading_stats.duration_dispose');
  }
}
