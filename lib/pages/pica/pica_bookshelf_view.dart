import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/app_logger.dart';
import '../../utils/cover_brightness_filter.dart';
import '../../utils/screen_layout.dart';
import '../../utils/time_format.dart';
import '../../utils/zh_search_normalizer.dart';
import '../../widgets/app_hero.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/back_to_top_button.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_card_skeleton.dart';
import '../../widgets/comic_card_surface.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/load_more_footer.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../bookshelf_page.dart' show BookshelfViewMode;
import '../home_page.dart' show ComicCard;
import 'pica_ui_helpers.dart';

/// 书架「哔咔收藏」视图：直接同步哔咔官方云端收藏（`users/favourite`）。
///
/// 顶部栏结构与高度与表站书架保持一致（搜索框 + 切换收藏夹 + 排序/视图 + 刷新），
/// 共享 3 列标准网格 / 4 列紧凑网格 / 详细列表视图模式。
class PicaBookshelfView extends StatefulWidget {
  const PicaBookshelfView({
    super.key,
    this.shelfSwitcher,
    this.viewMode = BookshelfViewMode.grid3,
    this.onViewModeChanged,
    this.onTotalChanged,
  });

  /// 与表站书架同位置的「切换收藏夹」按钮。
  final Widget? shelfSwitcher;
  final BookshelfViewMode viewMode;
  final ValueChanged<BookshelfViewMode>? onViewModeChanged;
  final ValueChanged<int>? onTotalChanged;

  @override
  State<PicaBookshelfView> createState() => _PicaBookshelfViewState();
}

class _PicaBookshelfViewState extends State<PicaBookshelfView> {
  static const _toolbarHeight = 6.0 + 40.0 + 8.0 + 36.0 + 6.0;

  final _api = PicaApi();
  final _pica = PicaSettings();
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  PicaSortType _sort = PicaSortType.dd;
  List<PicaComicSummary> _items = [];
  String _query = '';
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String? _loadMoreError;
  int _page = 1;
  int _totalPages = 1;
  int _total = 0;
  int _epoch = 0;
  bool _canScrollUp = false;
  late bool _wasLoggedIn;
  late String _lastToken;

  bool get _hasMore => _page < _totalPages;

  @override
  void initState() {
    super.initState();
    _wasLoggedIn = _pica.isLoggedIn;
    _lastToken = _pica.token;
    _pica.addListener(_onPicaChanged);
    PicaApi.favouriteChanges.addListener(_onFavouriteChanged);
    _searchController.addListener(() {
      final next = _searchController.text.trim();
      if (next != _query && mounted) setState(() => _query = next);
    });
    if (_pica.isLoggedIn) {
      unawaited(_loadFirst());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    PicaApi.favouriteChanges.removeListener(_onFavouriteChanged);
    _pica.removeListener(_onPicaChanged);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onPicaChanged() {
    if (!mounted) return;
    final loggedIn = _pica.isLoggedIn;
    final token = _pica.token;
    final sessionChanged = loggedIn != _wasLoggedIn || token != _lastToken;
    _wasLoggedIn = loggedIn;
    _lastToken = token;
    if (sessionChanged) {
      if (loggedIn) {
        unawaited(_loadFirst());
      } else {
        ++_epoch;
        setState(() {
          _items = [];
          _page = 1;
          _totalPages = 1;
          _total = 0;
          _loading = false;
          _loadingMore = false;
          _error = null;
          _loadMoreError = null;
        });
        widget.onTotalChanged?.call(0);
      }
      return;
    }
    setState(() {});
  }

  void _onFavouriteChanged() {
    if (!mounted || !_pica.isLoggedIn) return;
    final change = PicaApi.favouriteChanges.value;
    if (change == null) return;
    final idx = _items.indexWhere((item) => item.id == change.comicId);
    if (!change.isFavourite) {
      if (idx < 0) return;
      setState(() {
        _items.removeAt(idx);
        if (_total > 0) _total--;
      });
      widget.onTotalChanged?.call(_total);
      return;
    }
    if (idx >= 0) return;
    final summary = change.comic;
    if (summary != null && _sort == PicaSortType.dd && !_loading) {
      setState(() {
        _items.insert(0, summary);
        _total++;
      });
      widget.onTotalChanged?.call(_total);
      return;
    }
    if (!_loading) {
      unawaited(_loadFirst());
    }
  }

  Future<void> _loadFirst() async {
    if (!_pica.isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
      _loadMoreError = null;
      _page = 1;
      _totalPages = 1;
    });
    try {
      final res = await _api.getFavouriteComics(sort: _sort);
      if (!mounted || epoch != _epoch) return;
      final nextTotal = res.total < res.items.length
          ? res.items.length
          : res.total;
      setState(() {
        _items = List.of(res.items);
        _page = res.page;
        _totalPages = res.totalPages;
        _total = nextTotal;
        _loading = false;
      });
      widget.onTotalChanged?.call(nextTotal);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_bookshelf.load_first',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final epoch = _epoch;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final res = await _api.getFavouriteComics(sort: _sort, page: _page + 1);
      if (!mounted || epoch != _epoch) return;
      final existingIds = {for (final item in _items) item.id};
      final fresh = [
        for (final item in res.items)
          if (existingIds.add(item.id)) item,
      ];
      setState(() {
        _items.addAll(fresh);
        _page = res.page;
        _totalPages = res.totalPages;
        if (res.total > _total) _total = res.total;
        _loadingMore = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_bookshelf.load_more',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = e.toString();
      });
    }
  }

  void _selectSort(PicaSortType next) {
    if (_sort == next) return;
    setState(() => _sort = next);
    unawaited(_loadFirst());
  }

  void _showSortAndViewSheet(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    var currentViewMode = widget.viewMode;
    showAppSheet<void>(
      context,
      child: StatefulBuilder(
        builder: (sheetContext, setSheetState) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Text(l10n.sortMethod, style: tt.titleMedium),
              ),
              for (final sort in PicaSortType.values)
                ListTile(
                  leading: Icon(switch (sort) {
                    PicaSortType.dd => Icons.schedule,
                    PicaSortType.da => Icons.history,
                    PicaSortType.ld => Icons.favorite_border,
                    PicaSortType.vd => Icons.whatshot,
                  }, color: _sort == sort ? cs.primary : null),
                  title: Text(picaSortLabel(l10n, sort)),
                  trailing: _sort == sort
                      ? Icon(Icons.check, color: cs.primary)
                      : null,
                  selected: _sort == sort,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _selectSort(sort);
                  },
                ),
              if (widget.onViewModeChanged != null) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: SegmentedButton<BookshelfViewMode>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: BookshelfViewMode.grid3,
                        icon: const Icon(Icons.grid_view_rounded, size: 18),
                        label: Text(l10n.bookshelfViewGrid3),
                      ),
                      ButtonSegment(
                        value: BookshelfViewMode.grid4,
                        icon: const Icon(Icons.apps_rounded, size: 18),
                        label: Text(l10n.bookshelfViewGrid4),
                      ),
                      ButtonSegment(
                        value: BookshelfViewMode.list,
                        icon: const Icon(Icons.view_agenda_outlined, size: 18),
                        label: Text(l10n.bookshelfViewList),
                      ),
                    ],
                    selected: {currentViewMode},
                    onSelectionChanged: (selection) {
                      if (selection.isEmpty) return;
                      final next = selection.first;
                      setSheetState(() => currentViewMode = next);
                      widget.onViewModeChanged?.call(next);
                    },
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        ),
      ),
    );
  }

  int _compactColumnCount(double screenWidth) {
    final width = ScreenLayout.contentWidth(screenWidth);
    if (width >= 960) return 6;
    if (width >= 600) return 5;
    return 4;
  }

  Widget _buildToolbar(BuildContext context, double hp) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(hp, 6, hp, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('pica-bookshelf-search-field'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    style: tt.bodyMedium,
                    decoration: InputDecoration(
                      hintText: l10n.bookshelfSearchHint,
                      hintStyle: tt.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: AppIconSize.md,
                        color: cs.onSurfaceVariant,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              tooltip: l10n.searchClearTooltip,
                              iconSize: AppIconSize.md,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _searchController.clear();
                                FocusManager.instance.primaryFocus?.unfocus();
                              },
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: cs.surfaceContainerHighest.withValues(
                        alpha: 0.65,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.sm,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: AppRadius.fullR,
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                if (widget.shelfSwitcher != null) widget.shelfSwitcher!,
                IconButton(
                  key: const ValueKey('pica-bookshelf-sort-btn'),
                  tooltip: l10n.sortMethod,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: const Icon(Icons.sort_rounded, size: AppIconSize.lg),
                  onPressed: () => _showSortAndViewSheet(context),
                ),
                IconButton(
                  tooltip: l10n.refreshButton,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: AppIconSize.lg),
                  onPressed: _loading ? null : () => unawaited(_loadFirst()),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 36,
            child: PicaSortChipsRow(selected: _sort, onSelected: _selectSort),
          ),
        ],
      ),
    );
  }

  Widget _buildCollectionSliver(
    BuildContext context,
    double hp,
    double screenWidth,
    double cardExtent,
    List<PicaComicSummary> filtered,
    PicaApiRoute route,
  ) {
    if (widget.viewMode == BookshelfViewMode.list) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(hp, AppSpacing.xs, hp, 0),
        sliver: SliverList.separated(
          itemCount: filtered.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (_, i) {
            final item = filtered[i];
            final comic = item.toKiraComic(route);
            final heroBase = ComicHeroTags.base(
              scope: 'pica-shelf-list',
              pathWord: comic.pathWord,
              index: i,
            );
            return _PicaBookshelfListCard(
              item: item,
              coverUrl: comic.cover,
              heroTagBase: heroBase,
              onTap: () =>
                  openPicaComicDetail(context, item, heroTagBase: heroBase),
            );
          },
        ),
      );
    }

    final compact = widget.viewMode == BookshelfViewMode.grid4;
    final delegate = compact
        ? SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _compactColumnCount(screenWidth),
            childAspectRatio: 0.56,
            mainAxisSpacing: AppSpacing.sm,
            crossAxisSpacing: AppSpacing.sm,
          )
        : SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: cardExtent,
            childAspectRatio: 0.55,
            mainAxisSpacing: AppSpacing.md,
            crossAxisSpacing: AppSpacing.md,
          );

    return SliverPadding(
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.xs, hp, 0),
      sliver: SliverGrid(
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            if (i >= filtered.length) {
              return const ComicCardSkeleton();
            }
            final item = filtered[i];
            final comic = item.toKiraComic(route);
            final heroBase = ComicHeroTags.base(
              scope: 'pica-shelf',
              pathWord: comic.pathWord,
              index: i,
            );
            return ComicCard(
              comic: comic,
              heroTagBase: heroBase,
              onTap: () =>
                  openPicaComicDetail(context, item, heroTagBase: heroBase),
            );
          },
          childCount: filtered.length + (_loadingMore ? (compact ? 8 : 6) : 0),
        ),
        gridDelegate: delegate,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);
    final route = _pica.effectiveImageRoute;

    if (!_pica.isLoggedIn) {
      return SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (widget.shelfSwitcher != null)
              Padding(
                padding: EdgeInsets.fromLTRB(hp, 6, hp, 6),
                child: SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.picaBookshelfTab,
                          style: tt.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      widget.shelfSwitcher!,
                    ],
                  ),
                ),
              ),
            Expanded(child: PicaLoginPromptView(onAfterLogin: _loadFirst)),
          ],
        ),
      );
    }

    final normQuery = ZhSearchNormalizer.normalize(_query);
    final filtered = normQuery.isEmpty
        ? _items
        : _items.where((item) {
            final hay = ZhSearchNormalizer.normalize(
              '${item.title} ${item.author}',
            );
            return hay.contains(normQuery);
          }).toList();

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _loadFirst,
          edgeOffset: MediaQuery.paddingOf(context).top,
          child: ResultScrollListener(
            canScrollUp: _canScrollUp,
            onCanScrollUpChanged: (v) => setState(() => _canScrollUp = v),
            onLoadMore:
                (!_loading &&
                    !_loadingMore &&
                    _hasMore &&
                    _loadMoreError == null)
                ? _loadMore
                : null,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverAppBar(
                  floating: true,
                  snap: true,
                  automaticallyImplyLeading: false,
                  toolbarHeight: 0,
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(_toolbarHeight),
                    child: _buildToolbar(context, hp),
                  ),
                ),
                if (_loading)
                  SliverComicGridSkeleton(
                    horizontalPadding: hp,
                    cardExtent: cardExtent,
                  )
                else if (_error != null)
                  SliverErrorRetryView(message: _error, onRetry: _loadFirst)
                else if (filtered.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Text(
                        l10n.searchEmptyResults,
                        style: tt.bodyLarge?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else ...[
                  _buildCollectionSliver(
                    context,
                    hp,
                    screenWidth,
                    cardExtent,
                    filtered,
                    route,
                  ),
                  if (_hasMore || _loadingMore)
                    SliverToBoxAdapter(
                      child: LoadMoreFooter(
                        loading: _loadingMore,
                        onPressed: _loadMore,
                        label: _loadMoreError != null
                            ? l10n.retryButton
                            : l10n.loadMoreProgress(_page, _totalPages),
                        detail: _loadMoreError,
                        horizontalPadding: hp,
                      ),
                    ),
                ],
                const SliverToBoxAdapter(
                  child: BranchBottomSlack(extra: AppSpacing.lg),
                ),
              ],
            ),
          ),
        ),
        if (_canScrollUp)
          Positioned(
            right: AppSpacing.lg,
            bottom: 84,
            child: BackToTopButton(
              onPressed: () {
                if (_scrollController.hasClients) {
                  unawaited(
                    _scrollController.animateTo(
                      0,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                    ),
                  );
                }
              },
            ),
          ),
      ],
    );
  }
}

class _PicaBookshelfListCard extends StatelessWidget {
  const _PicaBookshelfListCard({
    required this.item,
    required this.coverUrl,
    required this.heroTagBase,
    required this.onTap,
  });

  final PicaComicSummary item;
  final String coverUrl;
  final String heroTagBase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final updatedTime = item.updatedAt.isNotEmpty
        ? TimeFormat.relativeOf(item.updatedAt, l10n)
        : '';

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 72,
                height: 98,
                child: AppHero(
                  tag: ComicHeroTags.cover(heroTagBase),
                  createRectTween: ComicHeroTags.createRectTween,
                  child: ComicCardSurface(
                    child: CoverBrightnessFilter(
                      child: CoverImage(url: coverUrl, width: 72, height: 98),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (item.author.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.author.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                    if (item.epsCount > 0 || item.pagesCount > 0) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        item.epsCount > 0 && item.pagesCount > 0
                            ? '${item.epsCount} 话 · ${item.pagesCount} 页'
                            : item.epsCount > 0
                            ? '${item.epsCount} 话'
                            : '${item.pagesCount} 页',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (item.totalViews > 0 || item.displayLikes > 0)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.local_fire_department,
                                size: AppIconSize.xs,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                ComicCard.formatPopular(
                                  item.totalViews > 0
                                      ? item.totalViews
                                      : item.displayLikes,
                                  l10n,
                                ),
                                style: AppTypography.meta(
                                  tt,
                                )?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        if (updatedTime.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.schedule,
                                size: AppIconSize.xs,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                updatedTime,
                                style: AppTypography.meta(
                                  tt,
                                )?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
