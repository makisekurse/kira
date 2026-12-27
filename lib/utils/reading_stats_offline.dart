import 'dart:async';
import 'dart:math' as math;

import '../models/favorite_image.dart';
import '../models/pica_settings.dart';
import '../models/reader_settings.dart';
import 'app_logger.dart';
import 'download_manager.dart';
import 'favorite_image_store.dart';
import 'novel_download_manager.dart';
import 'novel_reading_store.dart';
import 'pica_id.dart';
import 'reading_history.dart';
import 'reading_stats.dart';
import 'reading_stats_analytics.dart';

enum OfflineWorkProgressState { unread, reading, completed }

class OfflineWorkDigestItem {
  final String pathWord;
  final String name;
  final bool isNovel;

  /// `'local'` | `'pica'` | `'online'`
  final String source;
  final String? localCoverPath;
  final String? cacheCoverUrl;
  final int downloadedUnits;
  final int readUnits;
  final OfflineWorkProgressState state;
  final DateTime? lastReadAt;
  final int? inactiveDays;

  const OfflineWorkDigestItem({
    required this.pathWord,
    required this.name,
    required this.isNovel,
    required this.source,
    this.localCoverPath,
    this.cacheCoverUrl,
    this.downloadedUnits = 0,
    this.readUnits = 0,
    required this.state,
    this.lastReadAt,
    this.inactiveDays,
  });
}

class OfflineDigestSummary {
  final int unreadCount;
  final int readingCount;
  final int completedCount;

  const OfflineDigestSummary({
    this.unreadCount = 0,
    this.readingCount = 0,
    this.completedCount = 0,
  });

  static const OfflineDigestSummary empty = OfflineDigestSummary();

  int get totalCount => unreadCount + readingCount + completedCount;
  double get completionRatio =>
      totalCount == 0 ? 0.0 : completedCount / totalCount;

  OfflineDigestSummary merge(OfflineDigestSummary other) =>
      OfflineDigestSummary(
        unreadCount: unreadCount + other.unreadCount,
        readingCount: readingCount + other.readingCount,
        completedCount: completedCount + other.completedCount,
      );
}

/// 100% 离线阅读资产汇总（本地下载消化、弃坑预警、安全封面映射与名场面画廊）。
class OfflineStatsBundle {
  final OfflineDigestSummary comicDigest;
  final OfflineDigestSummary novelDigest;
  final List<OfflineWorkDigestItem> dustyDownloadWorks;
  final List<OfflineWorkDigestItem> abandonedHistoryWorks;
  final Map<String, ({String? localPath, String? cacheUrl})> coverLookup;
  final List<String> safeFavoriteImagePaths;
  final int safeFavoriteCount;
  final int totalFavoriteCount;

  const OfflineStatsBundle({
    this.comicDigest = OfflineDigestSummary.empty,
    this.novelDigest = OfflineDigestSummary.empty,
    this.dustyDownloadWorks = const [],
    this.abandonedHistoryWorks = const [],
    this.coverLookup = const {},
    this.safeFavoriteImagePaths = const [],
    this.safeFavoriteCount = 0,
    this.totalFavoriteCount = 0,
  });

  static const OfflineStatsBundle empty = OfflineStatsBundle();

  OfflineDigestSummary digestFor(StatsDomain domain) => switch (domain) {
    StatsDomain.all => comicDigest.merge(novelDigest),
    StatsDomain.comic => comicDigest,
    StatsDomain.novel => novelDigest,
  };

  /// 随机翻牌一部“吃灰/搁置”作品（自动尊重域筛选与哔咔隐私开关）。
  OfflineWorkDigestItem? pickRandomDustyWork({
    required StatsDomain domain,
    required bool hidePica,
    String? excludeId,
    math.Random? random,
  }) {
    final seen = <String>{};
    final pool = <OfflineWorkDigestItem>[];
    void addCandidate(OfflineWorkDigestItem item) {
      if (domain == StatsDomain.comic && item.isNovel) return;
      if (domain == StatsDomain.novel && !item.isNovel) return;
      if (hidePica && PicaId.isPica(item.pathWord)) return;
      final dedupKey = '${item.isNovel ? 'n' : 'c'}:${item.pathWord}';
      if (seen.add(dedupKey)) pool.add(item);
    }

    for (final item in dustyDownloadWorks) {
      addCandidate(item);
    }
    for (final item in abandonedHistoryWorks) {
      addCandidate(item);
    }
    if (pool.isEmpty) return null;
    final filtered = excludeId != null && pool.length > 1
        ? pool.where((item) => item.pathWord != excludeId).toList()
        : pool;
    final candidates = filtered.isNotEmpty ? filtered : pool;
    final rng = random ?? math.Random();
    return candidates[rng.nextInt(candidates.length)];
  }
}

/// 100% 离线加载本地下载库、阅读历史与收藏画廊，绝不发起任何网络请求。
Future<OfflineStatsBundle> loadOfflineStatsBundle({
  required bool hidePica,
  DateTime? now,
}) async {
  final clockNow = (now ?? DateTime.now()).toLocal();
  final downloads = DownloadManager();
  final novelDownloads = NovelDownloadManager();
  final favorites = FavoriteImageStore();

  await Future.wait([
    _safeRun(() => downloads.init(), 'reading_stats_offline.downloads_init'),
    _safeRun(
      () => novelDownloads.init(),
      'reading_stats_offline.novel_downloads_init',
    ),
    _safeRun(
      () => favorites.ensureLoaded(),
      'reading_stats_offline.favorites_init',
    ),
  ]);

  final comicHistory = await _safeRead(
    ReadingHistory.readRecent,
    const <({String pathWord, ReadingRecord record})>[],
    'reading_stats_offline.comic_history',
  );
  final novelHistory = await _safeRead(
    () => NovelReadingStore().readRecent(limit: null),
    const [],
    'reading_stats_offline.novel_history',
  );

  final localComics = downloads.localComics();
  final localComicPathWords = [
    for (final entry in localComics) entry.info.comic.pathWord,
  ];
  final comicReadMap = localComicPathWords.isEmpty
      ? const <String, Set<String>>{}
      : await _safeRead(
          () => ReadingHistory.readChapterUuidsForComics(localComicPathWords),
          const <String, Set<String>>{},
          'reading_stats_offline.comic_read_map',
        );

  final coverLookup = <String, ({String? localPath, String? cacheUrl})>{};
  void registerCover(String pw, {String? localPath, String? cacheUrl}) {
    final trimmedPw = pw.trim();
    if (trimmedPw.isEmpty) return;
    final prev = coverLookup[trimmedPw];
    final cleanLocal = localPath?.trim();
    final cleanUrl = cacheUrl?.trim();
    coverLookup[trimmedPw] = (
      localPath: (prev?.localPath != null && prev!.localPath!.isNotEmpty)
          ? prev.localPath
          : (cleanLocal != null && cleanLocal.isNotEmpty ? cleanLocal : null),
      cacheUrl: (prev?.cacheUrl != null && prev!.cacheUrl!.isNotEmpty)
          ? prev.cacheUrl
          : (cleanUrl != null && cleanUrl.isNotEmpty ? cleanUrl : null),
    );
  }

  // 1. 漫画离线下载消化统计。
  var cUnread = 0;
  var cReading = 0;
  var cCompleted = 0;
  final dustyDownloads = <OfflineWorkDigestItem>[];
  final comicHistoryByPw = {
    for (final item in comicHistory) item.pathWord: item.record,
  };

  for (final entry in localComics) {
    final comic = entry.info.comic;
    final pw = comic.pathWord;
    if (pw.isEmpty) continue;
    final isPica = PicaId.isPica(pw);
    if (hidePica && isPica) continue;

    registerCover(pw, localPath: entry.info.coverPath, cacheUrl: comic.cover);

    final downloadedIds = downloads.downloadedChapterIds(pw);
    final totalDownloaded = downloadedIds.isNotEmpty
        ? downloadedIds.length
        : entry.downloadedCount;
    final readIds = comicReadMap[pw] ?? const <String>{};
    final readDownloaded = downloadedIds.isEmpty
        ? readIds.length
        : downloadedIds.intersection(readIds).length;

    final OfflineWorkProgressState state;
    if (readDownloaded <= 0) {
      state = OfflineWorkProgressState.unread;
      cUnread++;
    } else if (totalDownloaded > 0 && readDownloaded >= totalDownloaded) {
      state = OfflineWorkProgressState.completed;
      cCompleted++;
    } else {
      state = OfflineWorkProgressState.reading;
      cReading++;
    }

    if (state != OfflineWorkProgressState.completed) {
      final hist = comicHistoryByPw[pw];
      dustyDownloads.add(
        OfflineWorkDigestItem(
          pathWord: pw,
          name: comic.name.trim().isNotEmpty ? comic.name.trim() : pw,
          isNovel: false,
          source: isPica ? 'pica' : 'local',
          localCoverPath: entry.info.coverPath,
          cacheCoverUrl: comic.cover,
          downloadedUnits: totalDownloaded,
          readUnits: readDownloaded,
          state: state,
          lastReadAt: hist?.updatedAt?.toLocal(),
        ),
      );
    }
  }

  // 2. 轻小说离线下载消化统计。
  var nUnread = 0;
  var nReading = 0;
  var nCompleted = 0;
  final novelHistoryByPw = {
    for (final item in novelHistory) item.pathWord: item,
  };

  for (final info in novelDownloads.localNovels) {
    final pw = info.pathWord;
    if (pw.isEmpty) continue;
    registerCover(pw, localPath: info.coverPath, cacheUrl: info.book.cover);
    final downloadedVols = info.downloadedVolumeIds;
    final totalDownloaded = downloadedVols.length;
    if (totalDownloaded == 0) continue;
    final progress = novelHistoryByPw[pw];
    final readVols = progress == null
        ? const <String>{}
        : {...progress.readVolumeIds, progress.volumeId};
    final readDownloaded = downloadedVols.intersection(readVols).length;

    final OfflineWorkProgressState state;
    if (readDownloaded <= 0) {
      state = OfflineWorkProgressState.unread;
      nUnread++;
    } else if (readDownloaded >= totalDownloaded &&
        (progress == null || progress.progress >= 0.9 || totalDownloaded > 1)) {
      state = OfflineWorkProgressState.completed;
      nCompleted++;
    } else {
      state = OfflineWorkProgressState.reading;
      nReading++;
    }

    if (state != OfflineWorkProgressState.completed) {
      dustyDownloads.add(
        OfflineWorkDigestItem(
          pathWord: pw,
          name: info.name.trim().isNotEmpty ? info.name.trim() : pw,
          isNovel: true,
          source: 'local',
          localCoverPath: info.coverPath,
          cacheCoverUrl: info.book.cover,
          downloadedUnits: totalDownloaded,
          readUnits: readDownloaded,
          state: state,
          lastReadAt: progress?.updatedAt.toLocal(),
        ),
      );
    }
  }

  // 3. 弃坑预警（本地阅读历史 > 30 天未翻开）。
  const abandonThresholdDays = 30;
  final abandoned = <OfflineWorkDigestItem>[];
  for (final item in comicHistory) {
    final pw = item.pathWord;
    if (pw.isEmpty) continue;
    final isPica = PicaId.isPica(pw);
    if (hidePica && isPica) continue;
    final updatedAt = item.record.updatedAt?.toLocal();
    if (updatedAt == null) continue;
    final inactiveDays = clockNow.difference(updatedAt).inDays;
    if (inactiveDays < abandonThresholdDays) continue;
    final cover = coverLookup[pw];
    abandoned.add(
      OfflineWorkDigestItem(
        pathWord: pw,
        name: item.record.comicName.trim().isNotEmpty
            ? item.record.comicName.trim()
            : pw,
        isNovel: false,
        source: isPica
            ? 'pica'
            : (cover?.localPath != null ? 'local' : 'online'),
        localCoverPath: cover?.localPath,
        cacheCoverUrl: cover?.cacheUrl,
        readUnits: item.record.readChapterUuids.length,
        state: OfflineWorkProgressState.reading,
        lastReadAt: updatedAt,
        inactiveDays: inactiveDays,
      ),
    );
  }
  for (final progress in novelHistory) {
    final pw = progress.pathWord;
    if (pw.isEmpty) continue;
    registerCover(pw, cacheUrl: progress.cover);
    final updatedAt = progress.updatedAt.toLocal();
    final inactiveDays = clockNow.difference(updatedAt).inDays;
    if (inactiveDays < abandonThresholdDays) continue;
    final cover = coverLookup[pw];
    abandoned.add(
      OfflineWorkDigestItem(
        pathWord: pw,
        name: progress.name.trim().isNotEmpty ? progress.name.trim() : pw,
        isNovel: true,
        source: cover?.localPath != null ? 'local' : 'online',
        localCoverPath: cover?.localPath,
        cacheCoverUrl: cover?.cacheUrl ?? progress.cover,
        readUnits: {...progress.readVolumeIds, progress.volumeId}.length,
        state: OfflineWorkProgressState.reading,
        lastReadAt: updatedAt,
        inactiveDays: inactiveDays,
      ),
    );
  }
  abandoned.sort(
    (a, b) => (b.inactiveDays ?? 0).compareTo(a.inactiveDays ?? 0),
  );

  // 4. 收藏画廊本地图与离线封面补齐（严格过滤哔咔）。
  final safeFavoritePaths = <String>[];
  var safeFavCount = 0;
  final allFavs = favorites.images;
  for (final img in allFavs) {
    final isPica = PicaId.isPica(img.workPathWord);
    final groupKey =
        '${img.sourceKind == FavoriteImageSourceKind.novel ? 'novel' : 'comic'}:${img.workPathWord}';
    if (!hidePica || !isPica) {
      safeFavCount++;
      final cachedCover = favorites.resolveCachedWorkCoverSync(groupKey);
      registerCover(
        img.workPathWord,
        localPath: cachedCover?.path,
        cacheUrl: img.workCover,
      );
      final file = favorites.resolveFile(img);
      if (file != null && safeFavoritePaths.length < 24) {
        safeFavoritePaths.add(file.path);
      }
    }
  }

  return OfflineStatsBundle(
    comicDigest: OfflineDigestSummary(
      unreadCount: cUnread,
      readingCount: cReading,
      completedCount: cCompleted,
    ),
    novelDigest: OfflineDigestSummary(
      unreadCount: nUnread,
      readingCount: nReading,
      completedCount: nCompleted,
    ),
    dustyDownloadWorks: List<OfflineWorkDigestItem>.unmodifiable(
      dustyDownloads,
    ),
    abandonedHistoryWorks: List<OfflineWorkDigestItem>.unmodifiable(abandoned),
    coverLookup:
        Map<String, ({String? localPath, String? cacheUrl})>.unmodifiable(
          coverLookup,
        ),
    safeFavoriteImagePaths: List<String>.unmodifiable(safeFavoritePaths),
    safeFavoriteCount: safeFavCount,
    totalFavoriteCount: allFavs.length,
  );
}

/// 个人中心「阅读统计」入口的轻量动态副标题摘要（严格联动 `PicaSettings.hideEntry`）。
class ProfileStatsSummary {
  final bool enabled;
  final int todayDurationSeconds;
  final int currentStreakDays;
  final bool hasAnyData;

  const ProfileStatsSummary({
    required this.enabled,
    this.todayDurationSeconds = 0,
    this.currentStreakDays = 0,
    this.hasAnyData = false,
  });
}

Future<ProfileStatsSummary> computeProfileStatsSummary({DateTime? now}) async {
  final enabled = ReaderSettings().readingStatsEnabled;
  if (!enabled) {
    return const ProfileStatsSummary(enabled: false);
  }
  final snapshot = await ReadingStats.load();
  final pica = PicaSettings();
  final privacy = StatsPrivacyContext(
    hidePicaEntry: pica.hideEntry,
    picaPrivacyMode: PicaPrivacyMode.fromWire(snapshot.config.picaPrivacyMode),
  );
  final view = StatsViewData.compute(
    snapshot: snapshot,
    domain: StatsDomain.all,
    range: StatsRange.days7,
    privacy: privacy,
    now: now,
  );
  return ProfileStatsSummary(
    enabled: true,
    todayDurationSeconds: view.todayDurationSeconds,
    currentStreakDays: view.currentStreakDays,
    hasAnyData: view.hasAnyVisibleData,
  );
}

Future<void> _safeRun(Future<void> Function() action, String source) async {
  try {
    await action();
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: source,
      ),
    );
  }
}

Future<T> _safeRead<T>(
  Future<T> Function() action,
  T fallback,
  String source,
) async {
  try {
    return await action();
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: source,
      ),
    );
    return fallback;
  }
}
