import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/api_ordering.dart';
import '../models/comic.dart' hide Theme;
import '../models/general_settings.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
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

/// 漫画排行完整列表页，支持排序切换
class RankingPage extends StatefulWidget {
  final String? authorPathWord;
  final String? authorName;
  final String? themePathWord;
  final String? themeName;

  const RankingPage({
    super.key,
    this.authorPathWord,
    this.authorName,
    this.themePathWord,
    this.themeName,
  });

  const RankingPage.author({
    super.key,
    required this.authorPathWord,
    required this.authorName,
  }) : themePathWord = null,
       themeName = null;

  const RankingPage.theme({
    super.key,
    required this.themePathWord,
    required this.themeName,
  }) : authorPathWord = null,
       authorName = null;

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  final _api = ApiClient();
  final _settings = GeneralSettings();
  final _themeIndex = ComicThemeIndex.instance;
  List<Comic> _comics = [];
  List<Comic> _visibleComics = const [];
  int _hiddenCount = 0;
  bool _loading = true;
  String? _error;
  int _offset = 0;
  int _total = 0;
  bool _loadingMore = false;
  String? _loadMoreError;
  int _loadEpoch = 0;
  late String _ordering;

  final _scrollController = ScrollController();
  bool _showBackToTop = false;

  @override
  void dispose() {
    _themeIndex.removeListener(_onFilterChanged);
    _settings.removeListener(_onFilterChanged);
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  bool get _isAuthorMode => widget.authorPathWord?.isNotEmpty == true;
  bool get _isThemeMode => widget.themePathWord?.isNotEmpty == true;
  String _title(AppLocalizations l10n) => _isAuthorMode
      ? (widget.authorName?.isNotEmpty == true
            ? widget.authorName!
            : l10n.rankingAuthorWorks)
      : _isThemeMode
      ? (widget.themeName?.isNotEmpty == true
            ? widget.themeName!
            : l10n.rankingThemeWorks)
      : l10n.comicRanking;
  String get _scope => _isAuthorMode
      ? 'author-${widget.authorPathWord}'
      : _isThemeMode
      ? 'theme-${widget.themePathWord}'
      : 'ranking';
  String _emptyText(AppLocalizations l10n) => _isAuthorMode
      ? l10n.rankingNoAuthorWorks
      : _isThemeMode
      ? l10n.rankingNoThemeWorks
      : l10n.rankingNoComics;

  Set<String> get _exemptThemes =>
      _isThemeMode ? {widget.themePathWord!} : const <String>{};

  void _recomputeFiltered() {
    final filtered = ComicContentFilter.filterComics(
      _comics,
      settings: _settings,
      themeIndex: _themeIndex,
      exemptThemePathWords: _exemptThemes,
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
    final exemptNormalized = _exemptThemes
        .map(GeneralSettings.normalizeThemePathWord)
        .toSet();
    final hasNonExempt = _settings.comicBlockedThemeSet.any(
      (pw) => !exemptNormalized.contains(pw),
    );
    if (!hasNonExempt || _visibleComics.isEmpty) return;
    ComicThemeEnricher.instance.enqueue(
      _visibleComics,
      scope: _scope,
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

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onFilterChanged);
    _themeIndex.addListener(_onFilterChanged);
    unawaited(_themeIndex.ensureLoaded());
    _kickFilterIndexing();
    _ordering = _isFilteredMode
        ? ApiOrdering.popular
        : ApiOrdering.datetimeUpdated;
    _load();
  }

  bool get _isFilteredMode => _isAuthorMode || _isThemeMode;

  Future<void> _autoFillRemaining({
    required int epoch,
    required int targetVisibleCount,
  }) async {
    if (!_settings.isComicFilterActive) return;
    var extraPages = 0;
    while (extraPages < ComicContentFilter.maxAutoFillPages &&
        _offset < _total &&
        _visibleComics.length < targetVisibleCount) {
      if (ComicContentFilter.autoFillDelay > Duration.zero) {
        await Future<void>.delayed(ComicContentFilter.autoFillDelay);
      }
      if (!mounted || epoch != _loadEpoch) return;
      extraPages++;
      try {
        final data = await _api.manga.getComicList(
          ordering: _ordering,
          offset: _offset,
          author: widget.authorPathWord,
          theme: widget.themePathWord,
        );
        if (!mounted || epoch != _loadEpoch) return;
        if (data.list.isEmpty) {
          setState(() => _total = _offset);
          return;
        }
        _themeIndex.recordComics(data.list);
        setState(() {
          _comics.addAll(data.list);
          _offset += data.list.length;
          _total = data.total;
          _recomputeFiltered();
        });
        _kickFilterIndexing();
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'ranking_page.auto_fill',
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
    setState(() {
      _loading = true;
      _error = null;
      _loadMoreError = null;
      _comics = [];
      _visibleComics = const [];
      _hiddenCount = 0;
      _offset = 0;
    });
    try {
      final data = await _api.manga.getComicList(
        ordering: _ordering,
        author: widget.authorPathWord,
        theme: widget.themePathWord,
      );
      if (!mounted || epoch != _loadEpoch) return;
      _themeIndex.recordComics(data.list);
      setState(() {
        _comics = List.of(data.list);
        _total = data.total;
        _offset = data.list.length;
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
          source: 'ranking_page.load',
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
    if (_loadingMore || _offset >= _total) return;
    final epoch = _loadEpoch;
    final visibleBefore = _visibleComics.length;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final data = await _api.manga.getComicList(
        ordering: _ordering,
        offset: _offset,
        author: widget.authorPathWord,
        theme: widget.themePathWord,
      );
      if (!mounted || epoch != _loadEpoch) return;
      _themeIndex.recordComics(data.list);
      setState(() {
        _comics.addAll(data.list);
        _offset += data.list.length;
        _total = data.list.isEmpty ? _offset : data.total;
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
          source: 'ranking_page.load_more',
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
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);

    final gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: cardExtent,
      childAspectRatio: 0.55,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
    );

    final viewingBlockedTheme =
        _isThemeMode &&
        _settings.comicFilterEnabled &&
        ComicContentFilter.isThemeInBlocklist(
          widget.themePathWord!,
          settings: _settings,
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(_title(l10n), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: ApiOrdering.popular,
                  label: Text(l10n.popularOrder),
                  icon: const Icon(Icons.whatshot, size: 16),
                ),
                ButtonSegment(
                  value: ApiOrdering.datetimeUpdated,
                  label: Text(l10n.updateOrder),
                  icon: const Icon(Icons.schedule, size: 16),
                ),
              ],
              selected: {_ordering},
              onSelectionChanged: (v) {
                _ordering = v.first;
                _load();
              },
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: _showBackToTop
          ? BackToTopButton(onPressed: _scrollToTop)
          : null,
      body: _loading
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
                  if (viewingBlockedTheme)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          hp,
                          AppSpacing.sm,
                          hp,
                          AppSpacing.xs,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: cs.secondaryContainer.withValues(alpha: 0.7),
                            borderRadius: AppRadius.mdR,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: AppIconSize.sm,
                                color: cs.onSecondaryContainer,
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: Text(
                                  l10n.comicFilterViewingBlockedThemeNotice(
                                    _title(l10n),
                                  ),
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => unawaited(
                                  _settings.removeComicBlockedTheme(
                                    widget.themePathWord!,
                                  ),
                                ),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm,
                                  ),
                                ),
                                child: Text(l10n.comicFilterUnblockTagAction),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_comics.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _error == null
                          ? Center(child: Text(_emptyText(l10n)))
                          : ErrorRetryView(message: _error, onRetry: _load),
                    )
                  else if (_visibleComics.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: ComicAllHiddenView(
                        hiddenCount: _hiddenCount,
                        hasMore: _offset < _total,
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
                              scope: _scope,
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
                  ],
                  if (_visibleComics.isNotEmpty && _offset < _total)
                    SliverToBoxAdapter(
                      child: LoadMoreFooter(
                        loading: _loadingMore,
                        onPressed: _loadMore,
                        label: l10n.loadMoreProgress(_offset, _total),
                        detail: _loadMoreError,
                        horizontalPadding: hp,
                      ),
                    ),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
                ],
              ),
            ),
    );
  }
}
