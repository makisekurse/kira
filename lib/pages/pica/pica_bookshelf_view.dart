import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/comic.dart' hide Theme;
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/screen_layout.dart';
import '../../utils/zh_search_normalizer.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_detailed_list_card.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../bookshelf_page.dart' show BookshelfViewMode;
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
  final ValueNotifier<bool> _canScrollUp = ValueNotifier<bool>(false);

  PicaSortType _sort = PicaSortType.dd;
  List<PicaComicSummary> _items = [];
  String _query = '';
  String _normQuery = '';
  final Map<String, String> _searchIndex = {};
  List<PicaComicSummary>? _cachedComicSource;
  PicaApiRoute? _cachedComicRoute;
  List<Comic> _cachedComics = const [];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String? _loadMoreError;
  int _page = 1;
  int _totalPages = 1;
  int _total = 0;
  int _epoch = 0;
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
      if (next != _query && mounted) {
        setState(() {
          _query = next;
          _normQuery = ZhSearchNormalizer.normalize(next);
        });
      }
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
    _canScrollUp.dispose();
    super.dispose();
  }

  String _normalizedSearchHay(PicaComicSummary item) =>
      _searchIndex.putIfAbsent(
        item.id,
        () => ZhSearchNormalizer.normalize('${item.title} ${item.author}'),
      );

  List<Comic> _resolveComics(
    List<PicaComicSummary> filtered,
    PicaApiRoute route,
  ) {
    if (identical(_cachedComicSource, filtered) && _cachedComicRoute == route) {
      return _cachedComics;
    }
    _cachedComicSource = filtered;
    _cachedComicRoute = route;
    return _cachedComics = [
      for (final item in filtered) item.toKiraComic(route),
    ];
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
                      border: const OutlineInputBorder(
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
    List<Comic> comics,
  ) {
    if (widget.viewMode == BookshelfViewMode.list) {
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(hp, AppSpacing.xs, hp, 0),
        sliver: SliverList.separated(
          itemCount: filtered.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (_, i) {
            final item = filtered[i];
            final comic = comics[i];
            final heroBase = ComicHeroTags.base(
              scope: 'pica-shelf-list',
              pathWord: comic.pathWord,
              index: i,
            );
            return ComicDetailedListCard(
              comic: comic,
              heroTagBase: heroBase,
              extraSubtitle: picaEpisodeSummary(item),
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

    return PicaComicGridSliver(
      items: filtered,
      comics: comics,
      horizontalPadding: hp,
      cardExtent: cardExtent,
      heroScope: 'pica-shelf',
      loadingMore: _loadingMore,
      skeletonCount: compact ? 8 : 6,
      topPadding: AppSpacing.xs,
      gridDelegate: delegate,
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

    final filtered = _normQuery.isEmpty
        ? _items
        : _items
              .where((item) => _normalizedSearchHay(item).contains(_normQuery))
              .toList(growable: false);
    final comics = _resolveComics(filtered, route);

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _loadFirst,
          edgeOffset: MediaQuery.paddingOf(context).top,
          child: ResultScrollListener(
            canScrollUpNotifier: _canScrollUp,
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
                    comics,
                  ),
                  if (_hasMore || _loadingMore)
                    buildPicaLoadMoreSliver(
                      context,
                      loadingMore: _loadingMore,
                      onLoadMore: _loadMore,
                      loadMoreError: _loadMoreError,
                      page: _page,
                      totalPages: _totalPages,
                      horizontalPadding: hp,
                    ),
                ],
                const SliverToBoxAdapter(
                  child: BranchBottomSlack(extra: AppSpacing.lg),
                ),
              ],
            ),
          ),
        ),
        PicaBackToTopOverlay(
          scrollController: _scrollController,
          visible: _canScrollUp,
        ),
      ],
    );
  }
}
