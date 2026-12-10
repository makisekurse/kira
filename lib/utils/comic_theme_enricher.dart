import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/comic.dart' hide Theme;
import '../models/general_settings.dart';
import 'app_logger.dart';
import 'app_storage.dart';
import 'comic_content_filter.dart';
import 'comic_theme_index.dart';

class _EnrichTask {
  _EnrichTask({
    required this.scope,
    required this.rawPathWord,
    required this.normalizedKey,
    required this.api,
    required this.index,
  });

  final String scope;
  final String rawPathWord;
  final String normalizedKey;
  final ApiClient api;
  final ComicThemeIndex index;
}

/// 页面可见漫画的轻量后台标签补查器（Layer 2 精准兜底引擎）。
///
/// 适用场景：
/// - **搜索页**（`alwaysEnrich: true`）：搜索接口返回空 `theme: []` 且可能命中
///   反向题材索引外的冷门/新上架漫画；对当前可见的一页结果（通常 ≤ 20 部）先查
///   本地详情缓存再以低并发补查详情题材，记入 [ComicThemeIndex]（30 天缓存），
///   之后刷新或再次搜到均 0 网络秒屏蔽。
/// - **发现/首页/榜单等**（`alwaysEnrich: false`）：仅在反向题材索引尚未完成或
///   命中超大题材（> 5,000 部）时兜底运行；反向索引一旦就绪即自动静默（0 请求）。
class ComicThemeEnricher {
  static final ComicThemeEnricher instance = ComicThemeEnricher._();
  factory ComicThemeEnricher() => instance;
  ComicThemeEnricher._();

  @visibleForTesting
  static bool enabled = true;

  @visibleForTesting
  static int maxConcurrency = 2;

  @visibleForTesting
  static Duration pacingDelay = const Duration(milliseconds: 120);

  @visibleForTesting
  static Duration rateLimitCooldown = const Duration(seconds: 60);

  static const int maxTasksPerScope = 24;
  static const Duration _failureRetryCooldown = Duration(minutes: 5);

  final Queue<_EnrichTask> _queue = Queue<_EnrichTask>();
  final Set<String> _queuedOrInFlight = <String>{};
  final Map<String, DateTime> _failedAt = <String, DateTime>{};

  int _activeWorkers = 0;
  DateTime? _cooldownUntil;

  /// 将当前页面仍可见、缺少题材且尚未查证的漫画入队补查。
  ///
  /// 同一 `scope` 再次入队（如切换搜索词、切换筛选或刷新）会替换掉该 `scope`
  /// 尚未开始的旧队列项，保证优先服务用户眼前正在看的作品。
  void enqueue(
    Iterable<Comic> comics, {
    required String scope,
    required bool alwaysEnrich,
    ApiClient? api,
    GeneralSettings? settings,
    ComicThemeIndex? themeIndex,
  }) {
    if (!enabled) return;
    final store = settings ?? GeneralSettings();
    if (!store.isComicFilterActive || store.comicBlockedThemes.isEmpty) return;

    final index = themeIndex ?? ComicThemeIndex.instance;
    if (!alwaysEnrich &&
        index.areBlockedThemesFullyCovered(store.comicBlockedThemes)) {
      return;
    }

    final now = DateTime.now();
    if (_cooldownUntil != null && now.isBefore(_cooldownUntil!)) return;

    final client = api ?? ApiClient();
    final targetKeys = <String>{};
    final batch = <_EnrichTask>[];
    for (final comic in comics) {
      if (targetKeys.length >= maxTasksPerScope) break;
      final rawPw = comic.pathWord.trim();
      final key = ComicThemeIndex.normalizeComicPathWord(rawPw);
      if (key.isEmpty || comic.themes.isNotEmpty) continue;
      if (index.hasComic(key)) continue;
      if (ComicContentFilter.matchComic(
            comic,
            settings: store,
            themeIndex: index,
          ) !=
          null) {
        continue;
      }
      final lastFail = _failedAt[key];
      if (lastFail != null &&
          now.difference(lastFail) < _failureRetryCooldown) {
        continue;
      }
      if (!targetKeys.add(key)) continue;
      if (_queuedOrInFlight.contains(key)) continue;
      batch.add(
        _EnrichTask(
          scope: scope,
          rawPathWord: rawPw,
          normalizedKey: key,
          api: client,
          index: index,
        ),
      );
    }

    // 只移除同一 scope 下已不在当前可见列表中的旧待查项，避免进度通知反复洗牌。
    if (_queue.isNotEmpty) {
      final kept = <_EnrichTask>[];
      while (_queue.isNotEmpty) {
        final item = _queue.removeFirst();
        if (item.scope == scope && !targetKeys.contains(item.normalizedKey)) {
          _queuedOrInFlight.remove(item.normalizedKey);
        } else {
          kept.add(item);
        }
      }
      _queue.addAll(kept);
    }

    if (batch.isEmpty) return;
    // 最新页面新任务插到队首（LIFO 批次优先，批次内保持页面顺序）。
    for (var i = batch.length - 1; i >= 0; i--) {
      _queuedOrInFlight.add(batch[i].normalizedKey);
      _queue.addFirst(batch[i]);
    }
    _pump(store);
  }

  void _pump(GeneralSettings settings) {
    while (_activeWorkers < maxConcurrency && _queue.isNotEmpty) {
      if (!settings.isComicFilterActive ||
          settings.comicBlockedThemes.isEmpty) {
        _clearPendingQueue();
        return;
      }
      final now = DateTime.now();
      if (_cooldownUntil != null && now.isBefore(_cooldownUntil!)) {
        _clearPendingQueue();
        return;
      }
      final task = _queue.removeFirst();
      _activeWorkers++;
      unawaited(_runTask(task, settings));
    }
  }

  Future<void> _runTask(_EnrichTask task, GeneralSettings settings) async {
    try {
      await task.index.ensureLoaded();
      if (!task.index.hasComic(task.normalizedKey)) {
        // 优先命中本地详情缓存（0 网络请求）。
        Comic? resolved;
        try {
          final raw = await AppStorage.cache.get(
            'comic_detail_${task.rawPathWord}',
          );
          if (raw is Map && raw['comic'] is Map) {
            resolved = Comic.fromJson(
              Map<String, dynamic>.from(raw['comic'] as Map),
            );
          }
        } catch (e, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              e,
              stackTrace: stack,
              source: 'comic_theme_enricher.read_detail_cache',
            ),
          );
        }

        if (resolved == null) {
          if (pacingDelay > Duration.zero) {
            await Future<void>.delayed(pacingDelay);
          }
          if (!settings.isComicFilterActive ||
              settings.comicBlockedThemes.isEmpty) {
            return;
          }
          resolved = await task.api.manga.getComicDetail(task.rawPathWord);
        }

        task.index.recordComic(
          resolved,
          allowEmpty: true,
          fallbackPathWord: task.rawPathWord,
        );
      }
    } catch (e, stack) {
      _failedAt[task.normalizedKey] = DateTime.now();
      final msg = e.toString().toLowerCase();
      if (msg.contains('429') ||
          msg.contains('210') ||
          msg.contains('频繁') ||
          msg.contains('rate limit')) {
        _cooldownUntil = DateTime.now().add(rateLimitCooldown);
        _clearPendingQueue();
      }
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_theme_enricher.fetch',
        ),
      );
    } finally {
      _queuedOrInFlight.remove(task.normalizedKey);
      _activeWorkers--;
      _pump(settings);
    }
  }

  void _clearPendingQueue() {
    while (_queue.isNotEmpty) {
      final item = _queue.removeFirst();
      _queuedOrInFlight.remove(item.normalizedKey);
    }
  }

  @visibleForTesting
  void resetForTest() {
    _clearPendingQueue();
    _queuedOrInFlight.clear();
    _failedAt.clear();
    _cooldownUntil = null;
  }
}
