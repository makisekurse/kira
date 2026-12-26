import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/download_manager.dart';
import '../../utils/pica_id.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_detailed_list_card.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/filter_chip_row.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/section_header.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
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

class _PicaDiscoverViewState extends State<PicaDiscoverView>
    with PicaPagedListMixin {
  String? _selectedCategory;
  PicaSortType _sort = PicaSortType.dd;
  bool _tagsExpanded = false;
  List<PicaCategory> _apiCategories = const [];
  bool _loading = true;

  bool get _canResetFilters =>
      _selectedCategory != null || _sort != PicaSortType.dd;

  @override
  Set<String> get exemptPicaCategories =>
      _selectedCategory == null ? const {} : {_selectedCategory!};

  @override
  void initState() {
    super.initState();
    initPicaPaging();
    if (picaSettings.isLoggedIn) {
      final cachedCats = picaApi.cachedCategories;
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
    disposePicaPaging();
    super.dispose();
  }

  @override
  void onPicaSessionLogin() {
    unawaited(_loadCategories());
    unawaited(_loadFirstPage());
  }

  @override
  void onPicaSessionLogout() {
    setState(() {
      resetPicaListFields();
      _loading = false;
    });
  }

  Future<void> _loadCategories() async {
    try {
      final list = await picaApi.getCategories();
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
      if (title.isEmpty || picaSettings.isCategoryHidden(title)) return;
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
      if (_selectedCategory == cat || !picaSettings.isCategoryBlocked(cat))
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

  Future<PicaComicPage> _fetchDiscoverPage(int targetPage) => picaApi.getComics(
    category: _selectedCategory,
    sort: _sort,
    page: targetPage,
  );

  Future<void> _loadFirstPage() async {
    if (!picaSettings.isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    final epoch = ++requestEpoch;
    setState(() {
      resetPicaListFields();
      _loading = true;
    });
    try {
      final res = await _fetchDiscoverPage(1);
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        rawItems = List.of(res.items);
        page = res.page;
        totalPages = res.totalPages;
        recomputeVisiblePicaItems();
        _loading = false;
      });
      await autoFillPicaPages(
        epoch,
        _fetchDiscoverPage,
        logSource: 'pica_discover.auto_fill',
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_discover.load_first',
        ),
      );
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        _loading = false;
        loadError = e.toString();
      });
    }
  }

  Future<void> _loadMore() => loadMorePicaPage(
    _fetchDiscoverPage,
    logSource: 'pica_discover.load_more',
    canLoad: !_loading,
  );

  Widget _buildSortRow(AppLocalizations l10n) {
    final viewSwitcher =
        widget.viewModeSwitcher ??
        DiscoverViewModeButton(
          isListView: generalSettings.discoverListView,
          onToggle: () => unawaited(
            generalSettings.setDiscoverListView(
              !generalSettings.discoverListView,
            ),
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
        if (picaSettings.isCategoryBlocked(cat)) cat.trim().toLowerCase(),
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
    final route = picaSettings.effectiveImageRoute;
    final isListView = generalSettings.discoverListView;

    if (!picaSettings.isLoggedIn) {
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
    final comics = resolveKiraComics(route);

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _loadFirstPage,
          child: ResultScrollListener(
            canScrollUpNotifier: canScrollUp,
            onLoadMore:
                (!_loading &&
                    !loadingMore &&
                    hasMorePages &&
                    loadMoreError == null)
                ? _loadMore
                : null,
            child: CustomScrollView(
              controller: scrollController,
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
                else if (loadError != null)
                  SliverErrorRetryView(
                    message: loadError,
                    onRetry: _loadFirstPage,
                  )
                else if (rawItems.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text(l10n.searchEmptyResults)),
                  )
                else if (visibleItems.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: ComicAllHiddenView(
                      hasMore: hasMorePages,
                      loadingMore: loadingMore,
                      onLoadMore: _loadMore,
                    ),
                  )
                else ...[
                  if (isListView)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hp, 8, hp, 0),
                      sliver: SliverList.separated(
                        itemCount: visibleItems.length + (loadingMore ? 3 : 0),
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (_, i) {
                          if (i >= visibleItems.length) {
                            return const ComicDetailedListCardSkeleton();
                          }
                          final item = visibleItems[i];
                          final comic = comics[i];
                          final heroBase = ComicHeroTags.base(
                            scope: 'pica-discover-list',
                            pathWord: comic.pathWord,
                            index: i,
                          );
                          final downloadedCount =
                              downloads.hasDownloadedChapters(comic.pathWord)
                              ? downloads
                                    .downloadedChapterIds(comic.pathWord)
                                    .length
                              : 0;
                          return ComicDetailedListCard(
                            comic: comic,
                            heroTagBase: heroBase,
                            extraSubtitle: picaEpisodeSummary(item),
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
                    PicaComicGridSliver(
                      items: visibleItems,
                      comics: comics,
                      horizontalPadding: hp,
                      cardExtent: cardExtent,
                      heroScope: 'pica-discover',
                      loadingMore: loadingMore,
                    ),
                  if (hasMorePages || loadingMore)
                    buildPicaLoadMoreSliver(
                      context,
                      loadingMore: loadingMore,
                      onLoadMore: _loadMore,
                      loadMoreError: loadMoreError,
                      page: page,
                      totalPages: totalPages,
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
          scrollController: scrollController,
          visible: canScrollUp,
        ),
      ],
    );
  }
}
