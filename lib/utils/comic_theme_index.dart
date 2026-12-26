import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../models/comic.dart' as comic_model;
import '../models/general_settings.dart';
import 'app_logger.dart';
import 'app_storage.dart';

/// 单个已屏蔽题材的反向漫画索引桶（以官方题材筛查结果构建的 `pathWord` 集合）。
class BlockedThemeBucket {
  BlockedThemeBucket(this.themePathWord);

  final String themePathWord;
  final Set<String> comicPathWords = <String>{};

  int hotTotal = 0;
  int hotSyncedOffset = 0;
  bool hotCompleted = false;

  int copyTotal = 0;
  int copySyncedOffset = 0;
  bool copyCompleted = false;

  DateTime? lastFullSyncedAt;
  DateTime? lastRecentSyncedAt;
  bool syncing = false;
  String? lastError;

  bool _loadedFromDisk = false;
  Future<void>? _diskLoadFuture;

  /// 是否已完整覆盖 HOT 与 COPY 两端且未触及单源上限。
  bool isFullyCovered(int maxPerSourceComics) {
    final hotOk = hotCompleted && hotTotal <= maxPerSourceComics;
    final copyOk = copyCompleted && copyTotal <= maxPerSourceComics;
    return hotOk && copyOk;
  }
}

/// 供管理页/弹层展示的屏蔽索引同步状态摘要。
class ComicBlockedThemeSyncStatus {
  const ComicBlockedThemeSyncStatus({
    required this.syncing,
    required this.indexedComicCount,
    required this.totalKnownCount,
    required this.allCompleted,
    required this.hasError,
  });

  final bool syncing;
  final int indexedComicCount;
  final int totalKnownCount;
  final bool allCompleted;
  final bool hasError;
}

/// 轻量本地漫画标签索引缓存（持久化在 `AppStorage.cache`）。
///
/// 实测 HOT / COPY 的发现列表、搜索、排行与拷贝首页接口返回的 `theme` 均为空数组，
/// 因此本类同时维护两类轻量缓存：
/// 1. **按漫画维度的标签缓存**（`cache_comic_theme_index_v1`，LRU 上限 2,500 部，30 天 TTL）：
///    记录详情页、推荐接口或后台补查拿到的真实题材（含“已查证为空”标记，避免重复拉取）。
/// 2. **按已屏蔽题材维度的反向集合**（`cache_comic_blocked_theme_idx_<theme>`，7 天 TTL）：
///    由 `ComicBlockedThemeSyncer` 按 `/api/v3/comics?theme=<tag>&limit=50` 批量拉取并持久化，
///    让发现/搜索/首页/排行无需逐本查详情即可在 O(1) 内秒级屏蔽。
class ComicThemeIndex extends ChangeNotifier {
  static final ComicThemeIndex instance = ComicThemeIndex._();
  factory ComicThemeIndex() => instance;
  ComicThemeIndex._();

  static const cacheKey = 'comic_theme_index_v1';
  static const blockedThemeCachePrefix = 'comic_blocked_theme_idx_';
  static const cacheTtl = Duration(days: 30);
  static const blockedThemeCacheTtl = Duration(days: 7);
  static const maxComicEntries = 2500;
  static const maxThemeNameEntries = 500;
  static const maxPerSourceBlockedComics = 5000;
  static const defaultSaveDebounce = Duration(milliseconds: 1500);

  @visibleForTesting
  static Duration? debugSaveDebounceOverride;

  static Duration get _effectiveSaveDebounce =>
      debugSaveDebounceOverride ??
      (Platform.environment.containsKey('FLUTTER_TEST')
          ? Duration.zero
          : defaultSaveDebounce);

  final LinkedHashMap<String, List<String>> _themesByComic =
      LinkedHashMap<String, List<String>>();
  final Map<String, String> _themeNames = <String, String>{};
  final Map<String, BlockedThemeBucket> _blockedBuckets =
      <String, BlockedThemeBucket>{};
  final Set<String> _dirtyBuckets = <String>{};

  bool _loaded = false;
  Future<void>? _loadFuture;
  bool _writeScheduled = false;
  Timer? _saveTimer;
  bool _flushing = false;
  bool _dirty = false;
  int _revision = 0;

  int get revision => _revision;

  static String normalizeComicPathWord(String raw) => raw.trim().toLowerCase();

  static String blockedThemeCacheKey(String themePathWord) =>
      '$blockedThemeCachePrefix${GeneralSettings.normalizeThemePathWord(themePathWord)}';

  /// 异步惰性加载本地标签索引与当前已屏蔽题材的反向索引；不阻塞首帧，并发复用同一 Future。
  Future<void> ensureLoaded({Iterable<String>? blockedThemes}) async {
    if (!_loaded) {
      await (_loadFuture ??= _loadFromCache());
    }
    final themes = blockedThemes ?? GeneralSettings().comicBlockedThemes;
    if (themes.isNotEmpty) {
      await Future.wait([
        for (final theme in themes) ensureBlockedThemeLoaded(theme),
      ]);
    }
  }

  Future<void> _loadFromCache() async {
    try {
      final raw = await AppStorage.cache.get(cacheKey);
      if (raw is Map) {
        var addedAny = false;
        final rawNames = raw['names'];
        if (rawNames is Map) {
          for (final entry in rawNames.entries) {
            final pw = GeneralSettings.normalizeThemePathWord(
              entry.key.toString(),
            );
            final name = entry.value?.toString().trim() ?? '';
            if (pw.isEmpty || name.isEmpty) continue;
            if (!_themeNames.containsKey(pw)) {
              _themeNames[pw] = name;
            }
          }
        }
        final rawComics = raw['comics'];
        if (rawComics is Map) {
          for (final entry in rawComics.entries) {
            final comicKey = normalizeComicPathWord(entry.key.toString());
            if (comicKey.isEmpty || entry.value is! List) continue;
            // 内存里已有的（本次会话新记录的）优先，不被旧盘数据覆盖。
            if (_themesByComic.containsKey(comicKey)) continue;
            final themes = _normalizeThemeList(
              (entry.value as List).map((e) => e.toString()),
            );
            _themesByComic[comicKey] = themes;
            addedAny = true;
          }
          _trimToCapacity();
        }
        if (addedAny) {
          _revision++;
          notifyListeners();
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_theme_index.load',
        ),
      );
    } finally {
      _loaded = true;
      _loadFuture = null;
    }
  }

  /// 确保单个已屏蔽题材的反向索引桶已从磁盘恢复。
  Future<BlockedThemeBucket?> ensureBlockedThemeLoaded(
    String themePathWord,
  ) async {
    final theme = GeneralSettings.normalizeThemePathWord(themePathWord);
    if (theme.isEmpty) return null;
    final bucket = _blockedBuckets.putIfAbsent(
      theme,
      () => BlockedThemeBucket(theme),
    );
    if (bucket._loadedFromDisk) return bucket;
    await (bucket._diskLoadFuture ??= _loadBlockedBucketFromDisk(bucket));
    return bucket;
  }

  Future<void> _loadBlockedBucketFromDisk(BlockedThemeBucket bucket) async {
    try {
      final raw = await AppStorage.cache.get(
        blockedThemeCacheKey(bucket.themePathWord),
      );
      if (raw is Map) {
        final rawComics = raw['comics'];
        var added = 0;
        if (rawComics is List) {
          for (final item in rawComics) {
            final pw = normalizeComicPathWord(item.toString());
            if (pw.isNotEmpty && bucket.comicPathWords.add(pw)) {
              added++;
            }
          }
        }
        bucket.hotTotal = (raw['hotTotal'] as num?)?.toInt() ?? bucket.hotTotal;
        bucket.hotSyncedOffset =
            (raw['hotSyncedOffset'] as num?)?.toInt() ?? bucket.hotSyncedOffset;
        bucket.hotCompleted =
            raw['hotCompleted'] == true || bucket.hotCompleted;
        bucket.copyTotal =
            (raw['copyTotal'] as num?)?.toInt() ?? bucket.copyTotal;
        bucket.copySyncedOffset =
            (raw['copySyncedOffset'] as num?)?.toInt() ??
            bucket.copySyncedOffset;
        bucket.copyCompleted =
            raw['copyCompleted'] == true || bucket.copyCompleted;
        final fullMs = (raw['lastFullSyncedAt'] as num?)?.toInt();
        if (fullMs != null && bucket.lastFullSyncedAt == null) {
          bucket.lastFullSyncedAt = DateTime.fromMillisecondsSinceEpoch(fullMs);
        }
        final recentMs = (raw['lastRecentSyncedAt'] as num?)?.toInt();
        if (recentMs != null && bucket.lastRecentSyncedAt == null) {
          bucket.lastRecentSyncedAt = DateTime.fromMillisecondsSinceEpoch(
            recentMs,
          );
        }
        if (added > 0) {
          _revision++;
          notifyListeners();
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_theme_index.load_bucket',
        ),
      );
    } finally {
      bucket._loadedFromDisk = true;
      bucket._diskLoadFuture = null;
    }
  }

  /// 是否已记录过该漫画（含已通过详情确认题材为空的情况，防止重复查详情）。
  bool hasComic(String pathWord) {
    final key = normalizeComicPathWord(pathWord);
    if (key.isEmpty) return false;
    return _themesByComic.containsKey(key);
  }

  /// 查询某部漫画缓存的题材 `pathWord` 列表（O(1)，大小写不敏感）。
  List<String> themesFor(String pathWord) {
    final key = normalizeComicPathWord(pathWord);
    if (key.isEmpty) return const [];
    return _themesByComic[key] ?? const [];
  }

  /// 检查某部漫画是否命中已屏蔽题材的反向索引集合（O(|activeBlockedThemes|)）。
  List<String> blockedThemesContainingComic(
    String comicPathWord,
    Set<String> activeBlockedThemes,
  ) {
    final key = normalizeComicPathWord(comicPathWord);
    if (key.isEmpty || activeBlockedThemes.isEmpty) return const [];
    List<String>? matched;
    for (final theme in activeBlockedThemes) {
      final bucket = _blockedBuckets[theme];
      if (bucket != null && bucket.comicPathWords.contains(key)) {
        (matched ??= <String>[]).add(theme);
      }
    }
    return matched ?? const [];
  }

  /// 当前所有已屏蔽题材是否均已在反向索引中完整覆盖（未触及单源上限）。
  bool areBlockedThemesFullyCovered(Iterable<String> blockedThemes) {
    var hasAny = false;
    for (final raw in blockedThemes) {
      final theme = GeneralSettings.normalizeThemePathWord(raw);
      if (theme.isEmpty) continue;
      hasAny = true;
      final bucket = _blockedBuckets[theme];
      if (bucket == null || !bucket.isFullyCovered(maxPerSourceBlockedComics)) {
        return false;
      }
    }
    return hasAny;
  }

  /// 获取某组已屏蔽题材的同步进度摘要，供设置页与屏蔽弹层展示。
  ComicBlockedThemeSyncStatus statusForBlockedThemes(
    Iterable<String> blockedThemes,
  ) {
    var syncing = false;
    var allCompleted = true;
    var hasError = false;
    var totalKnown = 0;
    var count = 0;
    Set<String>? singleBucketSet;
    Set<String>? unionComics;

    for (final raw in blockedThemes) {
      final theme = GeneralSettings.normalizeThemePathWord(raw);
      if (theme.isEmpty) continue;
      count++;
      final bucket = _blockedBuckets[theme];
      if (bucket == null) {
        allCompleted = false;
        continue;
      }
      if (bucket.syncing) syncing = true;
      if (bucket.lastError != null) hasError = true;
      if (!bucket.hotCompleted || !bucket.copyCompleted) {
        allCompleted = false;
      }
      if (unionComics != null) {
        unionComics.addAll(bucket.comicPathWords);
      } else if (singleBucketSet == null) {
        singleBucketSet = bucket.comicPathWords;
      } else {
        unionComics = <String>{...singleBucketSet, ...bucket.comicPathWords};
      }
      final estimate = bucket.copyTotal > bucket.hotTotal
          ? bucket.copyTotal
          : bucket.hotTotal;
      totalKnown += estimate;
    }

    final indexedCount = unionComics?.length ?? singleBucketSet?.length ?? 0;
    return ComicBlockedThemeSyncStatus(
      syncing: syncing,
      indexedComicCount: indexedCount,
      totalKnownCount: totalKnown > indexedCount ? totalKnown : indexedCount,
      allCompleted: count > 0 && allCompleted,
      hasError: hasError,
    );
  }

  BlockedThemeBucket? bucketFor(String themePathWord) =>
      _blockedBuckets[GeneralSettings.normalizeThemePathWord(themePathWord)];

  /// 供 `ComicBlockedThemeSyncer` 批量写入反向索引并按需通知监听者与落盘。
  int mergeBlockedThemeComics(
    String themePathWord,
    Iterable<String> comicPathWords, {
    bool persistNow = false,
    bool notify = true,
  }) {
    final theme = GeneralSettings.normalizeThemePathWord(themePathWord);
    if (theme.isEmpty) return 0;
    final bucket = _blockedBuckets.putIfAbsent(
      theme,
      () => BlockedThemeBucket(theme),
    );
    var added = 0;
    for (final raw in comicPathWords) {
      final key = normalizeComicPathWord(raw);
      if (key.isNotEmpty && bucket.comicPathWords.add(key)) {
        added++;
      }
    }
    if (added > 0 || persistNow) {
      _dirtyBuckets.add(theme);
      if (added > 0) {
        _revision++;
        if (notify) notifyListeners();
      }
      if (persistNow) {
        _scheduleSave(core: false);
      }
    }
    return added;
  }

  /// 更新反向索引桶的同步元数据并按需通知 UI 刷新状态文案。
  void updateBlockedBucketState(
    String themePathWord,
    void Function(BlockedThemeBucket bucket) mutate, {
    bool persist = false,
    bool notify = true,
  }) {
    final theme = GeneralSettings.normalizeThemePathWord(themePathWord);
    if (theme.isEmpty) return;
    final bucket = _blockedBuckets.putIfAbsent(
      theme,
      () => BlockedThemeBucket(theme),
    );
    mutate(bucket);
    if (persist) {
      _dirtyBuckets.add(theme);
      _scheduleSave(core: false);
    }
    if (notify) notifyListeners();
  }

  /// 清理已取消屏蔽题材的反向索引内存与磁盘缓存，避免遗留无用缓存。
  Future<void> pruneUnblockedThemes(Set<String> activeBlockedThemes) async {
    final removed = _blockedBuckets.keys
        .where((theme) => !activeBlockedThemes.contains(theme))
        .toList(growable: false);
    if (removed.isEmpty) return;
    for (final theme in removed) {
      _blockedBuckets.remove(theme);
      _dirtyBuckets.remove(theme);
      unawaited(AppStorage.cache.remove(blockedThemeCacheKey(theme)));
    }
    _revision++;
    notifyListeners();
  }

  /// 根据 `pathWord` 反查已知中文展示名，用于已屏蔽芯片展示与关键词匹配。
  String? displayNameForTheme(String pathWord) {
    final normalized = GeneralSettings.normalizeThemePathWord(pathWord);
    if (normalized.isEmpty) return null;
    return _themeNames[normalized];
  }

  /// 记录官方题材字典（如来自发现页 `SearchInitRepository`）。
  void recordKnownThemes(Iterable<comic_model.Theme> themes) {
    var changed = false;
    for (final theme in themes) {
      final pw = GeneralSettings.normalizeThemePathWord(theme.pathWord);
      final name = theme.name.trim();
      if (pw.isEmpty || name.isEmpty) continue;
      if (_themeNames[pw] != name) {
        _themeNames[pw] = name;
        changed = true;
      }
    }
    if (!changed) return;
    _trimThemeNames();
    _scheduleSave();
  }

  /// 记录单部漫画的题材标签。
  ///
  /// 详情页/后台补查传 `allowEmpty: true` 以标记“已确认无标签”；列表页保持
  /// `allowEmpty: false`，防止上游列表返回的空 `theme: []` 覆盖真实标签。
  void recordComic(
    comic_model.Comic comic, {
    bool allowEmpty = false,
    String? fallbackPathWord,
  }) {
    recordComics([comic], allowEmpty: allowEmpty);
    if (fallbackPathWord != null) {
      final fbKey = normalizeComicPathWord(fallbackPathWord);
      final mainKey = normalizeComicPathWord(comic.pathWord);
      if (fbKey.isNotEmpty && fbKey != mainKey) {
        recordComics([comic.copyWith(pathWord: fbKey)], allowEmpty: allowEmpty);
      }
    }
  }

  /// 批量记录漫画列表的题材标签；有实质新增/变化时合并落盘并通知监听者。
  void recordComics(
    Iterable<comic_model.Comic> comics, {
    bool allowEmpty = false,
  }) {
    var changed = false;
    for (final comic in comics) {
      final comicKey = normalizeComicPathWord(comic.pathWord);
      if (comicKey.isEmpty) continue;
      if (!allowEmpty && comic.themes.isEmpty) continue;

      final pathWords = <String>[];
      final seen = <String>{};
      for (final theme in comic.themes) {
        final pw = GeneralSettings.normalizeThemePathWord(theme.pathWord);
        if (pw.isEmpty || !seen.add(pw)) continue;
        pathWords.add(pw);
        final name = theme.name.trim();
        if (name.isNotEmpty && _themeNames[pw] != name) {
          _themeNames[pw] = name;
          changed = true;
        }
      }
      if (!allowEmpty && pathWords.isEmpty) continue;

      final existing = _themesByComic.remove(comicKey);
      final immutable = List<String>.unmodifiable(pathWords);
      _themesByComic[comicKey] = immutable;
      if (existing == null || !_listEquals(existing, immutable)) {
        changed = true;
      }
    }

    if (!changed) return;
    _trimToCapacity();
    _trimThemeNames();
    _revision++;
    _scheduleSave();
    notifyListeners();
  }

  void _trimToCapacity() {
    while (_themesByComic.length > maxComicEntries) {
      _themesByComic.remove(_themesByComic.keys.first);
    }
  }

  void _trimThemeNames() {
    while (_themeNames.length > maxThemeNameEntries) {
      _themeNames.remove(_themeNames.keys.first);
    }
  }

  void _scheduleSave({bool core = true}) {
    if (core) _dirty = true;
    final delay = _effectiveSaveDebounce;
    if (delay <= Duration.zero) {
      if (_writeScheduled) return;
      _writeScheduled = true;
      scheduleMicrotask(() {
        _writeScheduled = false;
        unawaited(flush());
      });
      return;
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(delay, () {
      _saveTimer = null;
      unawaited(flush());
    });
  }

  /// 立即将未落盘的变更串行写入 `AppStorage.cache`。
  ///
  /// 写盘前强制等待初始磁盘读取完成，彻底杜绝冷启动竞态用空内存覆盖旧缓存。
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_flushing || (!_dirty && _dirtyBuckets.isEmpty)) return;
    _flushing = true;
    try {
      if (!_loaded) {
        await (_loadFuture ??= _loadFromCache());
      }
      while (_dirty || _dirtyBuckets.isNotEmpty) {
        if (_dirty) {
          _dirty = false;
          try {
            await AppStorage.cache.put(cacheKey, <String, dynamic>{
              'comics': <String, List<String>>{
                for (final entry in _themesByComic.entries)
                  entry.key: List<String>.of(entry.value),
              },
              'names': Map<String, String>.of(_themeNames),
            }, ttl: cacheTtl);
          } catch (e, stack) {
            _dirty = true;
            unawaited(
              AppLogger.instance.recordWarning(
                e,
                stackTrace: stack,
                source: 'comic_theme_index.flush',
              ),
            );
            break;
          }
        }
        if (_dirtyBuckets.isNotEmpty) {
          final toWrite = _dirtyBuckets.toList(growable: false);
          _dirtyBuckets.clear();
          var bucketFailed = false;
          for (final theme in toWrite) {
            final bucket = _blockedBuckets[theme];
            if (bucket == null) continue;
            if (!bucket._loadedFromDisk) {
              await (bucket._diskLoadFuture ??= _loadBlockedBucketFromDisk(
                bucket,
              ));
            }
            try {
              await AppStorage.cache.put(
                blockedThemeCacheKey(theme),
                <String, dynamic>{
                  'comics': bucket.comicPathWords.toList(growable: false),
                  'hotTotal': bucket.hotTotal,
                  'hotSyncedOffset': bucket.hotSyncedOffset,
                  'hotCompleted': bucket.hotCompleted,
                  'copyTotal': bucket.copyTotal,
                  'copySyncedOffset': bucket.copySyncedOffset,
                  'copyCompleted': bucket.copyCompleted,
                  if (bucket.lastFullSyncedAt != null)
                    'lastFullSyncedAt':
                        bucket.lastFullSyncedAt!.millisecondsSinceEpoch,
                  if (bucket.lastRecentSyncedAt != null)
                    'lastRecentSyncedAt':
                        bucket.lastRecentSyncedAt!.millisecondsSinceEpoch,
                },
                ttl: blockedThemeCacheTtl,
              );
            } catch (e, stack) {
              _dirtyBuckets.add(theme);
              bucketFailed = true;
              unawaited(
                AppLogger.instance.recordWarning(
                  e,
                  stackTrace: stack,
                  source: 'comic_theme_index.flush_bucket',
                ),
              );
              break;
            }
          }
          if (bucketFailed) break;
        }
      }
    } finally {
      _flushing = false;
    }
  }

  static List<String> _normalizeThemeList(Iterable<String> raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      final pw = GeneralSettings.normalizeThemePathWord(item);
      if (pw.isEmpty || !seen.add(pw)) continue;
      result.add(pw);
    }
    return List<String>.unmodifiable(result);
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @visibleForTesting
  void resetForTest() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _themesByComic.clear();
    _themeNames.clear();
    _blockedBuckets.clear();
    _dirtyBuckets.clear();
    _loaded = false;
    _loadFuture = null;
    _writeScheduled = false;
    _flushing = false;
    _dirty = false;
    _revision = 0;
  }
}
