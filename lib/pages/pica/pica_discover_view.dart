import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/general_settings.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/comic_content_filter.dart';
import '../../utils/download_manager.dart';
import '../../utils/pica_id.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/back_to_top_button.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_card_skeleton.dart';
import '../../widgets/comic_detailed_list_card.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/filter_chip_row.dart';
import '../../widgets/load_more_footer.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/section_header.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../home_page.dart' show ComicCard;
import 'pica_ui_helpers.dart';

/// 「发现」标签页切换到「哔咔」源时的分区浏览视图。
///
/// 排序行、标签折叠横向滚动行与展开态「全部标签」内联网格均与表站发现页保持一致。
class PicaDiscoverView extends StatefulWidget {
  const PicaDiscoverView({
    super.key,
    this.viewModeSwitcher,
    this.sourceSwitcher,
  });

  /// 排序行行尾视图模式切换按钮（网格 ↔ 详细列表）。
  final Widget? viewModeSwitcher;

  /// 排序行行尾切回表站源的操作组件。
  final Widget? sourceSwitcher;

  @override
  State<PicaDiscoverView> createState() => _PicaDiscoverViewState();
}

class _PicaDiscoverViewState extends State<PicaDiscoverView> {
  final _api = PicaApi();
  final _pica = PicaSettings();
  final _general = GeneralSettings();
  final _scrollController = ScrollController();

  String? _selectedCategory;
  PicaSortType _sort = PicaSortType.dd;
  bool _tagsExpanded = false;
  List<PicaCategory> _apiCategories = const [];
  List<PicaComicSummary> _raw = [];
  List<PicaComicSummary> _visible = const [];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String? _loadMoreError;
  int _page = 1;
  int _totalPages = 1;
  int _epoch = 0;
  bool _canScrollUp = false;
  late bool _wasLoggedIn;
  late String _lastToken;

  bool get _hasMore => _page < _totalPages;
  bool get _canResetFilters =>
      _selectedCategory != null || _sort != PicaSortType.dd;

  @override
  void initState() {
    super.initState();
    _wasLoggedIn = _pica.isLoggedIn;
    _lastToken = _pica.token;
    _pica.addListener(_onFilterChanged);
    _general.addListener(_onFilterChanged);
    if (_pica.isLoggedIn) {
      final cachedCats = _api.cachedCategories;
      if (cachedCats != null) {
        _apiCategories = List.of(cachedCats);
      } else {
        unawaited(_loadCategories());
      }
      unawaited(_loadFirstPage());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _pica.removeListener(_onFilterChanged);
    _general.removeListener(_onFilterChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onFilterChanged() {
    if (!mounted) return;
    final loggedIn = _pica.isLoggedIn;
    final token = _pica.token;
    final sessionChanged = loggedIn != _wasLoggedIn || token != _lastToken;
    _wasLoggedIn = loggedIn;
    _lastToken = token;
    if (sessionChanged) {
      if (loggedIn) {
        unawaited(_loadCategories());
        unawaited(_loadFirstPage());
      } else {
        ++_epoch;
        setState(() {
          _raw = [];
          _visible = const [];
          _loading = false;
          _loadingMore = false;
          _error = null;
          _loadMoreError = null;
          _page = 1;
          _totalPages = 1;
        });
      }
      return;
    }
    setState(_recomputeVisible);
  }

  void _appendUniqueRaw(Iterable<PicaComicSummary> incoming) {
    final existing = {for (final item in _raw) item.id};
    for (final item in incoming) {
      if (existing.add(item.id)) _raw.add(item);
    }
  }

  void _recomputeVisible() {
    _visible = ComicContentFilter.filterPicaComics(
      _raw,
      settings: _general,
      picaSettings: _pica,
      exemptCategories: _selectedCategory == null
          ? const {}
          : {_selectedCategory!},
    ).visible;
  }

  Future<void> _loadCategories() async {
    try {
      final list = await _api.getCategories();
      if (!mounted) return;
      setState(() => _apiCategories = List.of(list));
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_discover.categories',
        ),
      );
    }
  }

  List<String> _allVisibleCategories() {
    final seen = <String>{};
    final result = <String>[];
    void addTitle(String raw) {
      final title = raw.trim();
      if (title.isEmpty || _pica.isCategoryHidden(title)) return;
      if (seen.add(title.toLowerCase())) {
        result.add(title);
      }
    }

    for (final c in kPicaBuiltInCategories) {
      addTitle(c);
    }
    for (final c in _apiCategories) {
      addTitle(c.title);
    }
    return result;
  }

  List<FilterChipOption> _sortOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: picaSortLabel(l10n, PicaSortType.dd),
      value: PicaSortType.dd.apiValue,
      icon: Icons.schedule,
      selected: _sort == PicaSortType.dd,
    ),
    FilterChipOption(
      label: picaSortLabel(l10n, PicaSortType.da),
      value: PicaSortType.da.apiValue,
      icon: Icons.history,
      selected: _sort == PicaSortType.da,
    ),
    FilterChipOption(
      label: picaSortLabel(l10n, PicaSortType.ld),
      value: PicaSortType.ld.apiValue,
      icon: Icons.favorite_border,
      selected: _sort == PicaSortType.ld,
    ),
    FilterChipOption(
      label: picaSortLabel(l10n, PicaSortType.vd),
      value: PicaSortType.vd.apiValue,
      icon: Icons.whatshot,
      selected: _sort == PicaSortType.vd,
    ),
  ];

  List<FilterChipOption> _collapsedCategoryOptions(
    AppLocalizations l10n,
    List<String> allCategories,
  ) => [
    FilterChipOption(
      label: l10n.searchFilterAll,
      value: '',
      icon: Icons.local_offer_outlined,
      selected: _selectedCategory == null,
    ),
    for (final cat in allCategories)
      if (_selectedCategory == cat || !_pica.isCategoryBlocked(cat))
        FilterChipOption(
          label: cat,
          value: cat,
          selected: _selectedCategory == cat,
        ),
  ];

  void _selectCategory(String? category) {
    final normalized = (category == null || category.trim().isEmpty)
        ? null
        : category.trim();
    if (_selectedCategory == normalized) return;
    setState(() => _selectedCategory = normalized);
    unawaited(_loadFirstPage());
  }

  void _setSort(PicaSortType sort) {
    if (_sort == sort) return;
    setState(() => _sort = sort);
    unawaited(_loadFirstPage());
  }

  void _resetFilters() {
    if (!_canResetFilters) return;
    setState(() {
      _selectedCategory = null;
      _sort = PicaSortType.dd;
    });
    unawaited(_loadFirstPage());
  }

  Future<void> _handleLongPressCategory(String category) async {
    final trimmed = category.trim();
    if (trimmed.isEmpty) return;
    final nowBlocked = await confirmToggleComicThemeBlock(
      context,
      pathWord: PicaId.categoryThemePathWord(trimmed),
      displayName: trimmed,
    );
    if (!mounted) return;
    if (nowBlocked && _selectedCategory == trimmed) {
      _selectCategory(null);
    }
  }

  Future<void> _loadFirstPage() async {
    if (!_pica.isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
      _loadMoreError = null;
      _raw = [];
      _visible = const [];
      _page = 1;
      _totalPages = 1;
    });
    try {
      final res = await _api.getComics(
        category: _selectedCategory,
        sort: _sort,
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _raw = List.of(res.items);
        _page = res.page;
        _totalPages = res.totalPages;
        _recomputeVisible();
        _loading = false;
      });
      await _autoFillIfNeeded(epoch);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_discover.load_first',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _autoFillIfNeeded(int epoch) async {
    var used = 0;
    while (used < ComicContentFilter.maxAutoFillPages &&
        _hasMore &&
        _visible.length < ComicContentFilter.minInitialVisibleCount) {
      used++;
      try {
        final next = await _api.getComics(
          category: _selectedCategory,
          sort: _sort,
          page: _page + 1,
        );
        if (!mounted || epoch != _epoch) return;
        setState(() {
          _appendUniqueRaw(next.items);
          _page = next.page;
          _totalPages = next.totalPages;
          _recomputeVisible();
        });
        if (next.items.isEmpty) break;
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'pica_discover.auto_fill',
          ),
        );
        break;
      }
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
      final res = await _api.getComics(
        category: _selectedCategory,
        sort: _sort,
        page: _page + 1,
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _appendUniqueRaw(res.items);
        _page = res.page;
        _totalPages = res.totalPages;
        _recomputeVisible();
        _loadingMore = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_discover.load_more',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = e.toString();
      });
    }
  }

  Widget _buildSortRow(AppLocalizations l10n) {
    final viewSwitcher =
        widget.viewModeSwitcher ??
        DiscoverViewModeButton(
          isListView: _general.discoverListView,
          onToggle: () => unawaited(
            _general.setDiscoverListView(!_general.discoverListView),
          ),
        );
    return FilterChipRow(
      options: _sortOptions(l10n),
      // 哔咔有 4 项排序，横向滚动并将视图切换/切源固定在同行右侧，
      // 与热辣/拷贝保持单行对齐、不挤占排序选项宽度。
      onTap: (o) => _setSort(PicaSortType.fromStorage(o.value)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          viewSwitcher,
          if (widget.sourceSwitcher != null) ...[
            const SizedBox(width: AppSpacing.xs),
            widget.sourceSwitcher!,
          ],
        ],
      ),
    );
  }

  Widget _buildFilters(BuildContext context, double hp) {
    final l10n = AppLocalizations.of(context)!;
    final allCategories = _allVisibleCategories();
    final blockedForGrid = <String>{
      for (final cat in allCategories)
        if (_pica.isCategoryBlocked(cat)) cat.trim().toLowerCase(),
    };

    return Padding(
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSortRow(l10n),
          if (allCategories.isNotEmpty && !_tagsExpanded) ...[
            const SizedBox(height: AppSpacing.sm),
            FilterChipRow(
              options: _collapsedCategoryOptions(l10n, allCategories),
              onTap: (o) => _selectCategory(o.value.isEmpty ? null : o.value),
              onLongPress: (o) => unawaited(_handleLongPressCategory(o.value)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_canResetFilters) ...[
                    filterRowButton(
                      onPressed: _resetFilters,
                      icon: Icons.restart_alt,
                      label: l10n.resetButton,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  FilterTagsToggleButton(
                    expanded: false,
                    onPressed: () => setState(() => _tagsExpanded = true),
                  ),
                ],
              ),
            ),
          ],
          if (_tagsExpanded && allCategories.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            SectionHeader(
              title: l10n.allTagsTitle,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_canResetFilters) ...[
                    filterRowButton(
                      onPressed: _resetFilters,
                      icon: Icons.restart_alt,
                      label: l10n.resetButton,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  FilterTagsToggleButton(
                    expanded: true,
                    onPressed: () => setState(() => _tagsExpanded = false),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AllTagsGrid(
              tags: [
                for (final cat in allCategories)
                  FilterTagOption(name: cat, pathWord: cat),
              ],
              selectedTag: _selectedCategory,
              blockedTags: blockedForGrid,
              onSelected: _selectCategory,
              onLongPressTag: (t) =>
                  unawaited(_handleLongPressCategory(t.name)),
            ),
          ],
          if (allCategories.isEmpty && _canResetFilters) ...[
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: Alignment.centerRight,
              child: filterRowButton(
                onPressed: _resetFilters,
                icon: Icons.restart_alt,
                label: l10n.resetButton,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);
    final route = _pica.effectiveImageRoute;
    final isListView = _general.discoverListView;

    if (!_pica.isLoggedIn) {
      return Column(
        children: [
          if (widget.sourceSwitcher != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.md,
                hp,
                AppSpacing.sm,
              ),
              child: Align(
                alignment: Alignment.centerRight,
                child: widget.sourceSwitcher!,
              ),
            ),
          Expanded(
            child: PicaLoginPromptView(
              onAfterLogin: () {
                unawaited(_loadCategories());
                unawaited(_loadFirstPage());
              },
            ),
          ),
        ],
      );
    }

    final downloads = DownloadManager();

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _loadFirstPage,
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
                SliverToBoxAdapter(child: _buildFilters(context, hp)),
                if (_loading)
                  isListView
                      ? SliverComicDetailedListSkeleton(horizontalPadding: hp)
                      : SliverComicGridSkeleton(
                          horizontalPadding: hp,
                          cardExtent: cardExtent,
                        )
                else if (_error != null)
                  SliverErrorRetryView(message: _error, onRetry: _loadFirstPage)
                else if (_raw.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text(l10n.searchEmptyResults)),
                  )
                else if (_visible.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: ComicAllHiddenView(
                      hasMore: _hasMore,
                      loadingMore: _loadingMore,
                      onLoadMore: _loadMore,
                    ),
                  )
                else ...[
                  if (isListView)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hp, 8, hp, 0),
                      sliver: SliverList.separated(
                        itemCount: _visible.length + (_loadingMore ? 3 : 0),
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (_, i) {
                          if (i >= _visible.length) {
                            return const ComicDetailedListCardSkeleton();
                          }
                          final item = _visible[i];
                          final comic = item.toKiraComic(route);
                          final heroBase = ComicHeroTags.base(
                            scope: 'pica-discover-list',
                            pathWord: comic.pathWord,
                            index: i,
                          );
                          final episodeSummary =
                              item.epsCount > 0 && item.pagesCount > 0
                              ? '${item.epsCount} 话 · ${item.pagesCount} 页'
                              : item.epsCount > 0
                              ? '${item.epsCount} 话'
                              : item.pagesCount > 0
                              ? '${item.pagesCount} 页'
                              : null;
                          final downloadedCount =
                              downloads.hasDownloadedChapters(comic.pathWord)
                              ? downloads
                                    .downloadedChapterIds(comic.pathWord)
                                    .length
                              : 0;
                          return ComicDetailedListCard(
                            comic: comic,
                            heroTagBase: heroBase,
                            extraSubtitle: episodeSummary,
                            statusLabel: item.finished ? '已完结' : null,
                            downloadedCount: downloadedCount,
                            onTap: () => openPicaComicDetail(
                              context,
                              item,
                              heroTagBase: heroBase,
                            ),
                          );
                        },
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hp, 8, hp, 0),
                      sliver: SliverGrid(
                        delegate: SliverChildBuilderDelegate(
                          (_, i) {
                            if (i >= _visible.length) {
                              return const ComicCardSkeleton();
                            }
                            final item = _visible[i];
                            final comic = item.toKiraComic(route);
                            final heroBase = ComicHeroTags.base(
                              scope: 'pica-discover',
                              pathWord: comic.pathWord,
                              index: i,
                            );
                            return ComicCard(
                              comic: comic,
                              heroTagBase: heroBase,
                              onTap: () => openPicaComicDetail(
                                context,
                                item,
                                heroTagBase: heroBase,
                              ),
                            );
                          },
                          childCount: _visible.length + (_loadingMore ? 6 : 0),
                        ),
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: cardExtent,
                          childAspectRatio: 0.55,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                        ),
                      ),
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
