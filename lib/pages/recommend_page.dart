import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../models/general_settings.dart';
import '../routing/app_router.dart';
import '../utils/app_logger.dart';
import '../utils/comic_blocked_theme_syncer.dart';
import '../utils/comic_content_filter.dart';
import '../utils/comic_theme_enricher.dart';
import '../utils/comic_theme_index.dart';
import '../utils/network_error.dart';
import '../utils/screen_layout.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_filter_widgets.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import 'home_page.dart';

/// 推荐漫画完整列表页
class RecommendPage extends StatefulWidget {
  const RecommendPage({super.key});

  @override
  State<RecommendPage> createState() => _RecommendPageState();
}

class _RecommendPageState extends State<RecommendPage> {
  final _api = ApiClient();
  final _settings = GeneralSettings();
  final _themeIndex = ComicThemeIndex.instance;
  List<Comic> _comics = [];
  List<Comic> _visibleComics = const [];
  int _hiddenCount = 0;
  bool _loading = true;
  String? _error;
  int _offset = 0;
  bool _loadingMore = false;
  String? _loadMoreError;
  int _loadEpoch = 0;
  // 推荐接口不返回 total：以「某页返回空列表」作为到底标志。
  bool _hasMore = true;

  final _scrollController = ScrollController();
  bool _showBackToTop = false;

  @override
  void dispose() {
    _themeIndex.removeListener(_onFilterChanged);
    _settings.removeListener(_onFilterChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _recomputeFiltered() {
    final filtered = ComicContentFilter.filterComics(
      _comics,
      settings: _settings,
      themeIndex: _themeIndex,
    );
    _visibleComics = filtered.visible;
    _hiddenCount = filtered.hiddenCount;
  }

  void _kickFilterIndexing() {
    if (!_settings.isComicFilterActive ||
        _settings.comicBlockedThemes.isEmpty) {
      return;
    }
    unawaited(
      ComicBlockedThemeSyncer.instance.syncBlockedThemes(
        _settings.comicBlockedThemes,
        api: _api,
        settings: _settings,
        themeIndex: _themeIndex,
        preferredSource: 'hot',
      ),
    );
    if (_visibleComics.isEmpty) return;
    ComicThemeEnricher.instance.enqueue(
      _visibleComics,
      scope: 'recommend',
      alwaysEnrich: false,
      api: _api,
      settings: _settings,
      themeIndex: _themeIndex,
    );
  }

  void _onFilterChanged() {
    if (!mounted) return;
    setState(_recomputeFiltered);
    _kickFilterIndexing();
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onFilterChanged);
    _themeIndex.addListener(_onFilterChanged);
    unawaited(_themeIndex.ensureLoaded());
    _kickFilterIndexing();
    _load();
  }

  Future<void> _autoFillRemaining({
    required int epoch,
    required int targetVisibleCount,
  }) async {
    if (!_settings.isComicFilterActive) return;
    var extraPages = 0;
    while (extraPages < ComicContentFilter.maxAutoFillPages &&
        _hasMore &&
        _visibleComics.length < targetVisibleCount) {
      if (ComicContentFilter.autoFillDelay > Duration.zero) {
        await Future<void>.delayed(ComicContentFilter.autoFillDelay);
      }
      if (!mounted || epoch != _loadEpoch) return;
      extraPages++;
      try {
        final data = await _api.manga.getRecommendations(
          limit: 21,
          offset: _offset,
        );
        if (!mounted || epoch != _loadEpoch) return;
        _themeIndex.recordComics(data);
        setState(() {
          _comics.addAll(data);
          _offset += data.length;
          _hasMore = data.isNotEmpty;
          _recomputeFiltered();
        });
        _kickFilterIndexing();
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'recommend_page.auto_fill',
          ),
        );
        if (mounted && epoch == _loadEpoch) {
          setState(() => _loadMoreError = NetworkError.message(e));
        }
        return;
      }
    }
  }

  Future<void> _load() async {
    final epoch = ++_loadEpoch;
    if (_error != null || _loadMoreError != null) {
      setState(() {
        _error = null;
        _loadMoreError = null;
      });
    }
    try {
      final data = await _api.manga.getRecommendations(limit: 21);
      if (!mounted || epoch != _loadEpoch) return;
      _themeIndex.recordComics(data);
      setState(() {
        _comics = List.of(data);
        _offset = data.length;
        _hasMore = data.isNotEmpty;
        _loading = false;
        _recomputeFiltered();
      });
      _kickFilterIndexing();
      await _autoFillRemaining(
        epoch: epoch,
        targetVisibleCount: ComicContentFilter.minInitialVisibleCount,
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'recommend_page.load',
        ),
      );
      if (mounted && epoch == _loadEpoch) {
        setState(() {
          _loading = false;
          _error = NetworkError.message(e);
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final epoch = _loadEpoch;
    final visibleBefore = _visibleComics.length;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final data = await _api.manga.getRecommendations(
        limit: 21,
        offset: _offset,
      );
      if (!mounted || epoch != _loadEpoch) return;
      _themeIndex.recordComics(data);
      setState(() {
        _comics.addAll(data);
        _offset += data.length;
        _hasMore = data.isNotEmpty;
        _recomputeFiltered();
      });
      _kickFilterIndexing();
      if (_visibleComics.length <= visibleBefore) {
        await _autoFillRemaining(
          epoch: epoch,
          targetVisibleCount: visibleBefore + 1,
        );
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'recommend_page.load_more',
        ),
      );
      if (mounted && epoch == _loadEpoch) {
        setState(() => _loadMoreError = NetworkError.message(e));
      }
    }
    if (mounted) {
      setState(() => _loadingMore = false);
    } else {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);

    final gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: cardExtent,
      childAspectRatio: 0.55,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.hotRecommend)),
      floatingActionButton: _showBackToTop
          ? BackToTopButton(onPressed: _scrollToTop)
          : null,
      body: _error != null && _comics.isEmpty
          ? ErrorRetryView(message: _error, onRetry: _load)
          : _loading
          ? GridView.builder(
              padding: EdgeInsets.symmetric(horizontal: hp, vertical: 12),
              itemCount: 21,
              gridDelegate: gridDelegate,
              itemBuilder: (_, _) => const ComicCardSkeleton(),
            )
          : NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.axis == Axis.vertical) {
                  final shouldShow = n.metrics.pixels > 400;
                  if (shouldShow != _showBackToTop) {
                    setState(() => _showBackToTop = shouldShow);
                  }
                }
                // pixels > 0：只在用户确实滚动过后才自动翻页，
                // 否则宽屏首屏不满一页时会立刻连发第二页。
                if (n.metrics.pixels > 0 &&
                    n.metrics.pixels > n.metrics.maxScrollExtent - 300) {
                  _loadMore();
                }
                return false;
              },
              child: CustomScrollView(
                controller: _scrollController,
                slivers: [
                  if (_comics.isNotEmpty && _visibleComics.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: ComicAllHiddenView(
                        hiddenCount: _hiddenCount,
                        hasMore: _hasMore,
                        loadingMore: _loadingMore,
                        onLoadMore: _loadMore,
                      ),
                    )
                  else ...[
                    if (_hiddenCount > 0)
                      SliverToBoxAdapter(
                        child: ComicHiddenNoticeBar(
                          hiddenCount: _hiddenCount,
                          horizontalPadding: hp,
                        ),
                      ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
                      sliver: SliverGrid(
                        gridDelegate: gridDelegate,
                        delegate: SliverChildBuilderDelegate(
                          (_, i) {
                            if (i >= _visibleComics.length) {
                              return const ComicCardSkeleton();
                            }
                            final comic = _visibleComics[i];
                            final heroTagBase = ComicHeroTags.base(
                              scope: 'recommend',
                              pathWord: comic.pathWord,
                              index: i,
                            );
                            return ComicCard(
                              comic: comic,
                              heroTagBase: heroTagBase,
                              onTap: () => context.pushNamed(
                                AppRoutes.comicDetail,
                                pathParameters: {'pathWord': comic.pathWord},
                                extra: ComicDetailExtra(
                                  initialComic: comic,
                                  heroTagBase: heroTagBase,
                                ),
                              ),
                            );
                          },
                          childCount:
                              _visibleComics.length + (_loadingMore ? 6 : 0),
                        ),
                      ),
                    ),
                    if (!_loading && _visibleComics.isNotEmpty && _hasMore)
                      SliverToBoxAdapter(
                        child: LoadMoreFooter(
                          loading: _loadingMore,
                          onPressed: _loadMore,
                          label: l10n.loadMore,
                          detail: _loadMoreError,
                          horizontalPadding: hp,
                        ),
                      ),
                  ],
                  const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
                ],
              ),
            ),
    );
  }
}
