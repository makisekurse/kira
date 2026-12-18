import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/api_ordering.dart';
import '../models/comic.dart' hide Theme;
import '../models/general_settings.dart';
import 'app_logger.dart';
import 'comic_theme_enricher.dart';
import 'comic_theme_index.dart';

/// 已屏蔽题材反向索引同步器（Layer 1 主力引擎）。
///
/// 由于 HOT 与 COPY 的 `/api/v3/comics`、`/api/v3/search/comic`、`/api/v3/ranks`
/// 与 `/api/v3/h5/homeIndex2` 均返回空 `theme: []`，无法从普通列表中直接读出题材；
/// 但按单个已屏蔽题材请求 `/api/v3/comics?theme=<tag>&limit=50` 每次可批量拿回 50 部
/// 明确属于该题材的漫画 `pathWord`（效率比逐本查详情高 50 倍）。
///
/// 策略：
/// - **首波速筛**：先拉当前源 + 另一源前 3 页最热（150 部）与前 2 页最新（100 部），
///   每页回包立刻合并并通知列表页，1–3 秒内即可隐藏绝大多数热门/新更屏蔽漫。
/// - **后台补全**：以温和节奏继续翻完剩余页（单源上限 5,000 部，覆盖全站 66/72 完整题材），
///   每 5 页持久化一次到 `AppStorage.cache`（7 天 TTL），断点续传、取消屏蔽即停。
/// - **增量更新**：已完成全量同步的标签在超过 6 小时后只静默补拉前 2 页最新更新。
class ComicBlockedThemeSyncer {
  static final ComicBlockedThemeSyncer instance = ComicBlockedThemeSyncer._();
  factory ComicBlockedThemeSyncer() => instance;
  ComicBlockedThemeSyncer._();

  /// 测试中可关闭自动同步以隔离页面自身分页请求断言。
  @visibleForTesting
  static bool autoSyncEnabled = true;

  /// 后台补全阶段的温和页间节流间隔；测试可置为 [Duration.zero]。
  @visibleForTesting
  static Duration pageDelay = const Duration(milliseconds: 280);

  static const int pageLimit = 50;
  static const int fastPopularPages = 3;
  static const int fastRecentPages = 2;
  static const Duration recentRefreshInterval = Duration(hours: 6);
  static const Duration fullRefreshInterval = Duration(days: 3);

  final Map<String, Future<void>> _inFlightByTheme = <String, Future<void>>{};
  final Map<String, int> _tokensByTheme = <String, int>{};

  /// 按当前屏蔽配置按需启动反向索引同步；同时清理已取消屏蔽的题材缓存。
  Future<void> syncBlockedThemes(
    Iterable<String> blockedThemes, {
    ApiClient? api,
    GeneralSettings? settings,
    ComicThemeIndex? themeIndex,
    String preferredSource = 'copy',
    bool forceRefresh = false,
  }) async {
    final store = settings ?? GeneralSettings();
    final index = themeIndex ?? ComicThemeIndex.instance;

    final normalizedSet = blockedThemes
        .map(GeneralSettings.normalizeThemePathWord)
        .where((s) => s.isNotEmpty)
        .toSet();

    // 取消已移除标签的在途同步并清理残留缓存。
    for (final existing in _tokensByTheme.keys.toList(growable: false)) {
      if (!normalizedSet.contains(existing)) {
        _tokensByTheme[existing] = (_tokensByTheme[existing] ?? 0) + 1;
      }
    }
    unawaited(index.pruneUnblockedThemes(normalizedSet));

    if (!autoSyncEnabled && !forceRefresh) return;
    if (!store.comicFilterEnabled || normalizedSet.isEmpty) return;

    await index.ensureLoaded(blockedThemes: normalizedSet);
    final client = api ?? ApiClient();

    for (final theme in normalizedSet) {
      if (!forceRefresh && _inFlightByTheme.containsKey(theme)) continue;
      final token = (_tokensByTheme[theme] ?? 0) + 1;
      _tokensByTheme[theme] = token;
      final future = _syncSingleTheme(
        theme: theme,
        token: token,
        api: client,
        settings: store,
        index: index,
        preferredSource: preferredSource,
        forceRefresh: forceRefresh,
      );
      _inFlightByTheme[theme] = future;
      unawaited(
        future.whenComplete(() {
          if (identical(_inFlightByTheme[theme], future)) {
            _inFlightByTheme.remove(theme);
          }
        }),
      );
    }
  }

  bool _isStillValid(String theme, int token, GeneralSettings settings) =>
      _tokensByTheme[theme] == token &&
      settings.comicFilterEnabled &&
      settings.comicBlockedThemeSet.contains(theme);

  Future<void> _syncSingleTheme({
    required String theme,
    required int token,
    required ApiClient api,
    required GeneralSettings settings,
    required ComicThemeIndex index,
    required String preferredSource,
    required bool forceRefresh,
  }) async {
    final bucket = await index.ensureBlockedThemeLoaded(theme);
    if (bucket == null || !_isStillValid(theme, token, settings)) return;

    final now = DateTime.now();
    final fullFresh =
        !forceRefresh &&
        bucket.hotCompleted &&
        bucket.copyCompleted &&
        bucket.lastFullSyncedAt != null &&
        now.difference(bucket.lastFullSyncedAt!) < fullRefreshInterval;

    if (fullFresh) {
      final recentStale =
          bucket.lastRecentSyncedAt == null ||
          now.difference(bucket.lastRecentSyncedAt!) >= recentRefreshInterval;
      if (!recentStale) return;

      index.updateBlockedBucketState(theme, (b) {
        b.syncing = true;
        b.lastError = null;
      });
      try {
        final sources = preferredSource == 'hot'
            ? const ['hot', 'copy']
            : const ['copy', 'hot'];
        for (final source in sources) {
          if (!_isStillValid(theme, token, settings)) return;
          await _fetchRecentHead(
            source: source,
            theme: theme,
            token: token,
            api: api,
            settings: settings,
            index: index,
            pages: 1,
          );
        }
        if (!_isStillValid(theme, token, settings)) return;
        index.updateBlockedBucketState(theme, (b) {
          b.lastRecentSyncedAt = DateTime.now();
          b.syncing = false;
        }, persist: true);
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'comic_blocked_theme_syncer.recent',
          ),
        );
        index.updateBlockedBucketState(theme, (b) {
          b.syncing = false;
          b.lastError = e.toString();
        });
      }
      return;
    }

    if (forceRefresh) {
      index.updateBlockedBucketState(theme, (b) {
        b.hotSyncedOffset = 0;
        b.hotCompleted = false;
        b.copySyncedOffset = 0;
        b.copyCompleted = false;
      });
    }

    index.updateBlockedBucketState(theme, (b) {
      b.syncing = true;
      b.lastError = null;
    });

    final sources = preferredSource == 'hot'
        ? const ['hot', 'copy']
        : const ['copy', 'hot'];
    String? firstError;

    try {
      // Wave 1: 优先覆盖两端最热 + 最新前几页，几秒内快速止血。
      for (final source in sources) {
        if (!_isStillValid(theme, token, settings)) return;
        final err = await _syncSourcePopular(
          source: source,
          theme: theme,
          token: token,
          api: api,
          settings: settings,
          index: index,
          maxPages: fastPopularPages,
        );
        firstError ??= err;
        if (!_isStillValid(theme, token, settings)) return;
        await _fetchRecentHead(
          source: source,
          theme: theme,
          token: token,
          api: api,
          settings: settings,
          index: index,
          pages: fastRecentPages,
        );
      }
      if (!_isStillValid(theme, token, settings)) return;
      index.updateBlockedBucketState(theme, (b) {
        b.lastRecentSyncedAt = DateTime.now();
      }, persist: true);

      // Wave 2: 后台温和补全剩余页（单源上限 5,000 部）。
      for (final source in sources) {
        if (!_isStillValid(theme, token, settings)) return;
        final err = await _syncSourcePopular(
          source: source,
          theme: theme,
          token: token,
          api: api,
          settings: settings,
          index: index,
          maxPages: null,
        );
        firstError ??= err;
      }
    } finally {
      if (_tokensByTheme[theme] == token) {
        index.updateBlockedBucketState(theme, (b) {
          b.syncing = false;
          b.lastError = firstError;
          if (b.hotCompleted && b.copyCompleted) {
            b.lastFullSyncedAt = DateTime.now();
          }
        }, persist: true);
      }
    }
  }

  Future<({List<Comic> list, int total})> _fetchPage({
    required ApiClient api,
    required String source,
    required String theme,
    required String ordering,
    required int offset,
  }) => source == 'copy'
      ? api.manga.getCopyComicList(
          ordering: ordering,
          limit: pageLimit,
          offset: offset,
          theme: theme,
        )
      : api.manga.getComicList(
          ordering: ordering,
          limit: pageLimit,
          offset: offset,
          theme: theme,
        );

  Future<void> _fetchRecentHead({
    required String source,
    required String theme,
    required int token,
    required ApiClient api,
    required GeneralSettings settings,
    required ComicThemeIndex index,
    required int pages,
  }) async {
    var offset = 0;
    for (var i = 0; i < pages; i++) {
      if (!_isStillValid(theme, token, settings)) return;
      try {
        final page = await _fetchPage(
          api: api,
          source: source,
          theme: theme,
          ordering: ApiOrdering.datetimeUpdated,
          offset: offset,
        );
        if (!_isStillValid(theme, token, settings)) return;
        if (page.list.isEmpty) break;
        index.mergeBlockedThemeComics(theme, page.list.map((c) => c.pathWord));
        offset += page.list.length;
        if (offset >= page.total) break;
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'comic_blocked_theme_syncer.recent_$source',
          ),
        );
        return;
      }
      if (i + 1 < pages && pageDelay > Duration.zero) {
        await Future<void>.delayed(pageDelay);
      }
    }
  }

  Future<String?> _syncSourcePopular({
    required String source,
    required String theme,
    required int token,
    required ApiClient api,
    required GeneralSettings settings,
    required ComicThemeIndex index,
    required int? maxPages,
  }) async {
    final bucket = index.bucketFor(theme);
    if (bucket == null) return null;
    if (source == 'hot' && bucket.hotCompleted) return null;
    if (source == 'copy' && bucket.copyCompleted) return null;

    var offset = source == 'hot'
        ? bucket.hotSyncedOffset
        : bucket.copySyncedOffset;
    var pagesFetched = 0;

    while (maxPages == null || pagesFetched < maxPages) {
      if (!_isStillValid(theme, token, settings)) return null;
      if (offset >= ComicThemeIndex.maxPerSourceBlockedComics) {
        index.updateBlockedBucketState(theme, (b) {
          if (source == 'hot') {
            b.hotSyncedOffset = offset;
            b.hotCompleted = true;
          } else {
            b.copySyncedOffset = offset;
            b.copyCompleted = true;
          }
        }, persist: true);
        return null;
      }
      if (pagesFetched > 0 && pageDelay > Duration.zero) {
        await Future<void>.delayed(pageDelay);
        if (!_isStillValid(theme, token, settings)) return null;
      }
      try {
        final page = await _fetchPage(
          api: api,
          source: source,
          theme: theme,
          ordering: ApiOrdering.popular,
          offset: offset,
        );
        if (!_isStillValid(theme, token, settings)) return null;
        pagesFetched++;
        final nextOffset = offset + page.list.length;
        final reachedEnd =
            page.list.isEmpty ||
            nextOffset >= page.total ||
            nextOffset >= ComicThemeIndex.maxPerSourceBlockedComics;
        final isBackgroundWave = maxPages == null;
        final shouldPersist =
            reachedEnd ||
            (isBackgroundWave ? pagesFetched % 15 == 0 : pagesFetched % 5 == 0);
        final shouldNotify =
            reachedEnd || !isBackgroundWave || pagesFetched % 4 == 0;
        index.mergeBlockedThemeComics(
          theme,
          page.list.map((c) => c.pathWord),
          notify: false,
        );
        index.updateBlockedBucketState(
          theme,
          (b) {
            if (source == 'hot') {
              b.hotTotal = page.total;
              b.hotSyncedOffset = nextOffset;
              if (reachedEnd) b.hotCompleted = true;
            } else {
              b.copyTotal = page.total;
              b.copySyncedOffset = nextOffset;
              if (reachedEnd) b.copyCompleted = true;
            }
          },
          persist: shouldPersist,
          notify: shouldNotify,
        );
        offset = nextOffset;
        if (reachedEnd) return null;
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'comic_blocked_theme_syncer.popular_$source',
          ),
        );
        return e.toString();
      }
    }
    return null;
  }

  /// 统一的漫画列表过滤索引触发入口（供首页/发现/搜索/排行/推荐/专题等页面共用）：
  /// 同步已屏蔽题材的反向索引，并在存在非豁免屏蔽题材时把当前可见漫画送入补全队列。
  void kickIndexing({
    required GeneralSettings settings,
    ApiClient? api,
    required ComicThemeIndex themeIndex,
    required Iterable<Comic> visibleComics,
    required String scope,
    String preferredSource = 'copy',
    Set<String> exemptThemes = const <String>{},
    bool alwaysEnrich = false,
  }) {
    if (!settings.isComicFilterActive || settings.comicBlockedThemes.isEmpty) {
      return;
    }
    unawaited(
      syncBlockedThemes(
        settings.comicBlockedThemes,
        api: api,
        settings: settings,
        themeIndex: themeIndex,
        preferredSource: preferredSource,
      ),
    );
    if (exemptThemes.isNotEmpty) {
      final exemptNormalized = exemptThemes
          .map(GeneralSettings.normalizeThemePathWord)
          .toSet();
      final hasNonExempt = settings.comicBlockedThemeSet.any(
        (pw) => !exemptNormalized.contains(pw),
      );
      if (!hasNonExempt) return;
    }
    if (visibleComics.isEmpty) return;
    ComicThemeEnricher.instance.enqueue(
      visibleComics,
      scope: scope,
      alwaysEnrich: alwaysEnrich,
      api: api,
      settings: settings,
      themeIndex: themeIndex,
    );
  }

  @visibleForTesting
  void resetForTest() {
    for (final key in _tokensByTheme.keys.toList(growable: false)) {
      _tokensByTheme[key] = (_tokensByTheme[key] ?? 0) + 1;
    }
    _inFlightByTheme.clear();
    _tokensByTheme.clear();
  }
}
