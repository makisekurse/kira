import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../models/general_settings.dart';
import '../routing/app_router.dart';
import '../theme/app_spacing.dart';
import '../utils/comic_blocked_theme_syncer.dart';
import '../utils/comic_content_filter.dart';
import '../utils/comic_theme_enricher.dart';
import '../utils/comic_theme_index.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/network_error.dart';
import '../utils/screen_layout.dart';
import '../utils/time_format.dart';
import '../widgets/app_hero.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_card_surface.dart';
import '../widgets/comic_filter_widgets.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/cover_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';

enum CopyMangaListKind { recommendations, ranking, newest, finished }

class CopyMangaListPage extends StatefulWidget {
  final CopyMangaListKind kind;

  const CopyMangaListPage({super.key, required this.kind});

  const CopyMangaListPage.recommendations({super.key})
    : kind = CopyMangaListKind.recommendations;

  const CopyMangaListPage.ranking({super.key})
    : kind = CopyMangaListKind.ranking;

  const CopyMangaListPage.newest({super.key}) : kind = CopyMangaListKind.newest;

  const CopyMangaListPage.finished({super.key})
    : kind = CopyMangaListKind.finished;

  @override
  State<CopyMangaListPage> createState() => _CopyMangaListPageState();
}

class _CopyMangaListPageState extends State<CopyMangaListPage> {
  static const _pageSize = 21;

  final _api = ApiClient();
  final _settings = GeneralSettings();
  final _themeIndex = ComicThemeIndex.instance;
  final List<Comic> _comics = [];
  List<Comic> _visibleComics = const [];
  int _hiddenCount = 0;
  bool _loading = true;
  bool _loadingMore = false;
  int _offset = 0;
  int _total = 0;
  String? _error;
  String? _loadMoreError;
  int _loadEpoch = 0;
  String _rankDateType = 'day';
  String _rankAudienceType = 'male';

  final _scrollController = ScrollController();
  bool _showBackToTop = false;

  String _title(AppLocalizations l10n) {
    switch (widget.kind) {
      case CopyMangaListKind.recommendations:
        return l10n.copyRecommend;
      case CopyMangaListKind.ranking:
        return l10n.copyRanking;
      case CopyMangaListKind.newest:
        return l10n.copyNewArrival;
      case CopyMangaListKind.finished:
        return l10n.copyFinished;
    }
  }

  String get _scope {
    switch (widget.kind) {
      case CopyMangaListKind.recommendations:
        return 'copy-more-rec';
      case CopyMangaListKind.ranking:
        return 'copy-more-rank-$_rankDateType-$_rankAudienceType';
      case CopyMangaListKind.newest:
        return 'copy-more-new';
      case CopyMangaListKind.finished:
        return 'copy-more-finish';
    }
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
      ),
    );
    if (_visibleComics.isEmpty) return;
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
    _load();
  }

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

  Future<({List<Comic> list, int total})> _fetch(int offset) {
    switch (widget.kind) {
      case CopyMangaListKind.recommendations:
        return _api.manga.getCopyRecommendations(offset: offset);
      case CopyMangaListKind.ranking:
        return _api.manga.getCopyRankComics(
          dateType: _rankDateType,
          audienceType: _rankAudienceType,
          offset: offset,
        );
      case CopyMangaListKind.newest:
        return _api.manga.getCopyNewestComics(offset: offset);
      case CopyMangaListKind.finished:
        return _api.manga.getCopyFinishedComics(offset: offset);
    }
  }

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
        final data = await _fetch(_offset);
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
      } catch (e) {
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
      _comics.clear();
      _visibleComics = const [];
      _hiddenCount = 0;
      _offset = 0;
      _total = 0;
    });
    try {
      final data = await _fetch(0);
      if (!mounted || epoch != _loadEpoch) return;
      _themeIndex.recordComics(data.list);
      setState(() {
        _comics.addAll(data.list);
        _offset = data.list.length;
        _total = data.total;
        _loading = false;
        _recomputeFiltered();
      });
      _kickFilterIndexing();
      await _autoFillRemaining(
        epoch: epoch,
        targetVisibleCount: ComicContentFilter.minInitialVisibleCount,
      );
    } catch (e) {
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _error = NetworkError.message(e);
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _offset >= _total) return;
    final epoch = _loadEpoch;
    final visibleBefore = _visibleComics.length;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final data = await _fetch(_offset);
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
    } catch (e) {
      // Keep the current list visible; the next scroll can retry.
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

  void _setRankDateType(String value) {
    if (_rankDateType == value) return;
    _rankDateType = value;
    _load();
  }

  void _setRankAudienceType(String value) {
    if (_rankAudienceType == value) return;
    _rankAudienceType = value;
    _load();
  }

  void _openComic(Comic comic, String heroTagBase) {
    context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': comic.pathWord},
      extra: ComicDetailExtra(initialComic: comic, heroTagBase: heroTagBase),
    );
  }

  @override
  Widget build(BuildContext context) {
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
      appBar: AppBar(title: Text(_title(AppLocalizations.of(context)!))),
      floatingActionButton: _showBackToTop
          ? BackToTopButton(
              onPressed: _scrollToTop,
              tooltip: AppLocalizations.of(context)!.backToTop,
            )
          : null,
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis != Axis.vertical) return false;
          final shouldShow = notification.metrics.pixels > 400;
          if (shouldShow != _showBackToTop) {
            setState(() => _showBackToTop = shouldShow);
          }
          // pixels > 0：只在用户确实滚动过后才自动翻页，
          // 否则宽屏首屏不满一页时会立刻连发第二页。
          if (notification.metrics.pixels > 0 &&
              notification.metrics.extentAfter < 300) {
            _loadMore();
          }
          return false;
        },
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            if (widget.kind == CopyMangaListKind.ranking)
              SliverToBoxAdapter(
                child: _CopyRankControls(
                  hp: hp,
                  dateType: _rankDateType,
                  audienceType: _rankAudienceType,
                  onDateTypeChanged: _setRankDateType,
                  onAudienceTypeChanged: _setRankAudienceType,
                ),
              ),
            if (_loading)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
                sliver: SliverGrid(
                  gridDelegate: gridDelegate,
                  delegate: SliverChildBuilderDelegate(
                    (_, _) => const ComicCardSkeleton(),
                    childCount: _pageSize,
                  ),
                ),
              )
            else if (_error != null && _comics.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _CopyListError(message: _error, onRetry: _load),
              )
            else if (_comics.isNotEmpty && _visibleComics.isEmpty)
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
                      return _CopyListComicCard(
                        comic: comic,
                        heroTagBase: heroTagBase,
                        onTap: () => _openComic(comic, heroTagBase),
                      );
                    },
                    childCount: _visibleComics.length + (_loadingMore ? 6 : 0),
                  ),
                ),
              ),
              if (_visibleComics.isNotEmpty && _offset < _total)
                SliverToBoxAdapter(
                  child: LoadMoreFooter(
                    loading: _loadingMore,
                    onPressed: _loadMore,
                    label: AppLocalizations.of(
                      context,
                    )!.loadMoreProgress(_offset, _total),
                    detail: _loadMoreError,
                    horizontalPadding: hp,
                  ),
                ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
            ],
          ],
        ),
      ),
    );
  }
}

class _CopyRankControls extends StatelessWidget {
  final double hp;
  final String dateType;
  final String audienceType;
  final ValueChanged<String> onDateTypeChanged;
  final ValueChanged<String> onAudienceTypeChanged;

  const _CopyRankControls({
    required this.hp,
    required this.dateType,
    required this.audienceType,
    required this.onDateTypeChanged,
    required this.onAudienceTypeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              selected: {dateType},
              onSelectionChanged: (value) => onDateTypeChanged(value.first),
              segments: [
                ButtonSegment(
                  value: 'day',
                  label: Text(AppLocalizations.of(context)!.dayRank),
                ),
                ButtonSegment(
                  value: 'week',
                  label: Text(AppLocalizations.of(context)!.weekRank),
                ),
                ButtonSegment(
                  value: 'month',
                  label: Text(AppLocalizations.of(context)!.monthRank),
                ),
                ButtonSegment(
                  value: 'total',
                  label: Text(AppLocalizations.of(context)!.totalRank),
                ),
              ],
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              selected: {audienceType},
              onSelectionChanged: (value) => onAudienceTypeChanged(value.first),
              segments: [
                ButtonSegment(
                  value: 'male',
                  label: Text(AppLocalizations.of(context)!.maleAudience),
                ),
                ButtonSegment(
                  value: 'female',
                  label: Text(AppLocalizations.of(context)!.femaleAudience),
                ),
              ],
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyListError extends StatelessWidget {
  final String? message;
  final VoidCallback onRetry;

  const _CopyListError({this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ErrorRetryView(message: message, onRetry: onRetry);
  }
}

class _CopyListComicCard extends StatelessWidget {
  final Comic comic;
  final String heroTagBase;
  final VoidCallback onTap;

  const _CopyListComicCard({
    required this.comic,
    required this.heroTagBase,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AppHero(
              tag: ComicHeroTags.cover(heroTagBase),
              createRectTween: ComicHeroTags.createRectTween,
              placeholderBuilder: (_, heroSize, _) =>
                  SizedBox(width: heroSize.width, height: heroSize.height),
              child: ComicCardSurface(
                child: CoverBrightnessFilter(
                  child: CoverImage(
                    url: comic.cover,
                    width: double.infinity,
                    height: double.infinity,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            comic.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodySmall,
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Icon(Icons.local_fire_department, size: 12, color: cs.primary),
              const SizedBox(width: 2),
              Flexible(
                child: Text(
                  _formatPopular(context, comic.popular),
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
              if (comic.datetimeUpdated != null) ...[
                const SizedBox(width: AppSpacing.xs),
                Text(
                  TimeFormat.relativeOf(comic.datetimeUpdated!, l10n),
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static String _formatPopular(BuildContext context, int n) {
    final l10n = AppLocalizations.of(context)!;
    if (n >= 100000000) {
      return l10n.hundredMillionUnit((n / 100000000).toStringAsFixed(1));
    }
    if (n >= 10000) {
      return l10n.tenThousandUnit((n / 10000).toStringAsFixed(1));
    }
    return n.toString();
  }
}
