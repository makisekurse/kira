import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../models/comic.dart' hide Theme;
import '../models/general_settings.dart';
import '../routing/app_router.dart';
import '../utils/app_logger.dart';
import '../utils/comic_blocked_theme_syncer.dart';
import '../utils/comic_content_filter.dart';
import '../utils/comic_theme_index.dart';
import '../utils/network_error.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_hero_tags.dart';

/// 漫画分页列表页公共状态与过滤/补页/滚动逻辑，供排行、推荐、COPY 列表与专题详情页复用。
mixin ComicPagedListMixin<T extends StatefulWidget> on State<T> {
  final GeneralSettings filterSettings = GeneralSettings();
  final ComicThemeIndex themeIndex = ComicThemeIndex.instance;
  final ScrollController listScrollController = ScrollController();

  final List<Comic> rawComics = [];
  List<Comic> visibleComics = const [];
  bool listLoading = true;
  bool loadingMore = false;
  bool hasMorePages = true;
  int listOffset = 0;
  int listTotal = 0;
  int listLoadEpoch = 0;
  String? listError;
  String? loadMoreError;
  bool showBackToTop = false;

  String get filterScope;
  String get filterPreferredSource => 'copy';
  ApiClient? get filterApi => null;
  Set<String> get filterExemptThemes => const <String>{};
  String? get listLogSourcePrefix => null;

  /// 拉取一页漫画；`total == null` 表示接口不返回总数（空页即到底）。
  Future<({List<Comic> list, int? total})> fetchComicPage(int offset);

  void initComicPagedList() {
    filterSettings.addListener(_onFilterChanged);
    themeIndex.addListener(_onFilterChanged);
    unawaited(themeIndex.ensureLoaded());
    kickFilterIndexing();
  }

  void disposeComicPagedList() {
    themeIndex.removeListener(_onFilterChanged);
    filterSettings.removeListener(_onFilterChanged);
    listScrollController.dispose();
  }

  void recomputeFilteredComics() {
    final filtered = ComicContentFilter.filterComics(
      rawComics,
      settings: filterSettings,
      themeIndex: themeIndex,
      exemptThemePathWords: filterExemptThemes,
    );
    visibleComics = filtered.visible;
  }

  void kickFilterIndexing() {
    ComicBlockedThemeSyncer.instance.kickIndexing(
      settings: filterSettings,
      api: filterApi,
      themeIndex: themeIndex,
      visibleComics: visibleComics,
      scope: filterScope,
      preferredSource: filterPreferredSource,
      exemptThemes: filterExemptThemes,
    );
  }

  void _onFilterChanged() {
    if (!mounted) return;
    setState(recomputeFilteredComics);
    kickFilterIndexing();
  }

  void _logError(String stage, Object error, StackTrace stack) {
    final prefix = listLogSourcePrefix;
    if (prefix == null) return;
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: '$prefix.$stage',
      ),
    );
  }

  void _applyFetchedPage(
    ({List<Comic> list, int? total}) data, {
    required bool reset,
  }) {
    if (reset) {
      rawComics
        ..clear()
        ..addAll(data.list);
      listOffset = data.list.length;
    } else {
      rawComics.addAll(data.list);
      listOffset += data.list.length;
    }
    final total = data.total;
    if (total == null) {
      listTotal = listOffset;
      hasMorePages = data.list.isNotEmpty;
    } else {
      listTotal = data.list.isEmpty ? listOffset : total;
      hasMorePages = data.list.isNotEmpty && listOffset < listTotal;
    }
    recomputeFilteredComics();
  }

  Future<void> _autoFillRemaining({
    required int epoch,
    required int targetVisibleCount,
  }) async {
    if (!filterSettings.isComicFilterActive) return;
    var extraPages = 0;
    while (extraPages < ComicContentFilter.maxAutoFillPages &&
        hasMorePages &&
        visibleComics.length < targetVisibleCount) {
      if (ComicContentFilter.autoFillDelay > Duration.zero) {
        await Future<void>.delayed(ComicContentFilter.autoFillDelay);
      }
      if (!mounted || epoch != listLoadEpoch) return;
      extraPages++;
      try {
        final data = await fetchComicPage(listOffset);
        if (!mounted || epoch != listLoadEpoch) return;
        themeIndex.recordComics(data.list);
        setState(() => _applyFetchedPage(data, reset: false));
        kickFilterIndexing();
      } catch (e, stack) {
        _logError('auto_fill', e, stack);
        if (mounted && epoch == listLoadEpoch) {
          setState(() => loadMoreError = NetworkError.message(e));
        }
        return;
      }
    }
  }

  Future<void> loadInitialComicPage({
    bool resetBeforeFetch = true,
    Future<void> Function()? beforeFetch,
  }) async {
    final epoch = ++listLoadEpoch;
    if (resetBeforeFetch) {
      setState(() {
        listLoading = true;
        loadingMore = false;
        hasMorePages = true;
        listError = null;
        loadMoreError = null;
        rawComics.clear();
        visibleComics = const [];
        listOffset = 0;
        listTotal = 0;
      });
    } else if (listError != null || loadMoreError != null) {
      setState(() {
        listError = null;
        loadMoreError = null;
      });
    }
    try {
      if (beforeFetch != null) {
        await beforeFetch();
        if (!mounted || epoch != listLoadEpoch) return;
      }
      final data = await fetchComicPage(0);
      if (!mounted || epoch != listLoadEpoch) return;
      themeIndex.recordComics(data.list);
      setState(() {
        _applyFetchedPage(data, reset: true);
        listLoading = false;
      });
      kickFilterIndexing();
      await _autoFillRemaining(
        epoch: epoch,
        targetVisibleCount: ComicContentFilter.minInitialVisibleCount,
      );
    } catch (e, stack) {
      _logError('load', e, stack);
      if (!mounted || epoch != listLoadEpoch) return;
      setState(() {
        listLoading = false;
        listError = NetworkError.message(e);
        if (resetBeforeFetch) hasMorePages = false;
      });
    }
  }

  Future<void> loadMoreComicPage() async {
    if (listLoading || loadingMore || !hasMorePages) return;
    final epoch = listLoadEpoch;
    final visibleBefore = visibleComics.length;
    setState(() {
      loadingMore = true;
      loadMoreError = null;
    });
    try {
      final data = await fetchComicPage(listOffset);
      if (!mounted || epoch != listLoadEpoch) return;
      themeIndex.recordComics(data.list);
      setState(() => _applyFetchedPage(data, reset: false));
      kickFilterIndexing();
      if (visibleComics.length <= visibleBefore) {
        await _autoFillRemaining(
          epoch: epoch,
          targetVisibleCount: visibleBefore + 1,
        );
      }
    } catch (e, stack) {
      _logError('load_more', e, stack);
      if (mounted && epoch == listLoadEpoch) {
        setState(() => loadMoreError = NetworkError.message(e));
      }
    }
    if (mounted) {
      setState(() => loadingMore = false);
    } else {
      loadingMore = false;
    }
  }

  Future<void> scrollComicListToTop() async {
    if (!listScrollController.hasClients) return;
    await listScrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  bool handleComicListScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final shouldShow = notification.metrics.pixels > 400;
    if (shouldShow != showBackToTop) {
      setState(() => showBackToTop = shouldShow);
    }
    // pixels > 0：只在用户确实滚动过后才自动翻页，避免宽屏首屏不满一页时立刻连发第二页。
    if (notification.metrics.pixels > 0 &&
        notification.metrics.extentAfter < 300) {
      loadMoreComicPage();
    }
    return false;
  }

  void openComicDetail(Comic comic, String heroTagBase) {
    context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': comic.pathWord},
      extra: ComicDetailExtra(initialComic: comic, heroTagBase: heroTagBase),
    );
  }

  SliverGridDelegateWithMaxCrossAxisExtent comicGridDelegate(
    double cardExtent,
  ) => SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: cardExtent,
    childAspectRatio: 0.55,
    mainAxisSpacing: 12,
    crossAxisSpacing: 12,
  );

  Widget buildComicGridSliver({
    required EdgeInsetsGeometry padding,
    required SliverGridDelegateWithMaxCrossAxisExtent gridDelegate,
    required Widget Function(Comic comic, String heroTagBase) cardBuilder,
  }) => SliverPadding(
    padding: padding,
    sliver: SliverGrid(
      gridDelegate: gridDelegate,
      delegate: SliverChildBuilderDelegate((_, index) {
        if (index >= visibleComics.length) {
          return const ComicCardSkeleton();
        }
        final comic = visibleComics[index];
        final heroTagBase = ComicHeroTags.base(
          scope: filterScope,
          pathWord: comic.pathWord,
          index: index,
        );
        return cardBuilder(comic, heroTagBase);
      }, childCount: visibleComics.length + (loadingMore ? 6 : 0)),
    ),
  );
}
