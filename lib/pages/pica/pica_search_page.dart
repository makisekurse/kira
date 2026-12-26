import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/section_header.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import 'pica_search_filter_dialog.dart';
import 'pica_ui_helpers.dart';

/// 独立路由页（供表站详情页「去哔咔搜同名」直达，返回后自然回到原详情页）。
class PicaSearchPage extends StatelessWidget {
  const PicaSearchPage({super.key, this.initialQuery, this.rawTitle});

  final String? initialQuery;
  final String? rawTitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.picaCrossSearchAction)),
      body: PicaSearchBody(
        initialQuery: initialQuery,
        rawTitle: rawTitle,
        inShellBranch: false,
      ),
    );
  }
}

/// 哔咔高级搜索主体，供独立路由页与搜索标签页复用。
class PicaSearchBody extends StatefulWidget {
  const PicaSearchBody({
    super.key,
    this.initialQuery,
    this.rawTitle,
    this.inShellBranch = true,
  });

  final String? initialQuery;
  final String? rawTitle;
  final bool inShellBranch;

  @override
  State<PicaSearchBody> createState() => _PicaSearchBodyState();
}

class _PicaSearchBodyState extends State<PicaSearchBody>
    with PicaPagedListMixin {
  final _searchController = TextEditingController();

  PicaSortType _sort = PicaSortType.dd;
  List<String> _selectedCategories = const [];
  List<String> _hotKeywords = const [];

  bool _loadingKeywords = false;
  bool _searching = false;
  String? _searchQuery;

  bool get _idle => _searchQuery == null;

  @override
  Set<String> get exemptPicaCategories => _selectedCategories.toSet();

  @override
  void initState() {
    super.initState();
    initPicaPaging();
    if (picaSettings.isLoggedIn) {
      unawaited(_loadHotKeywords());
      final initial = widget.initialQuery?.trim() ?? '';
      if (initial.isNotEmpty) {
        _searchController.text = initial;
        unawaited(_doSearch(initial));
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    disposePicaPaging();
    super.dispose();
  }

  @override
  void onPicaSessionLogin() {
    unawaited(_loadHotKeywords(forceRefresh: true));
    final activeQuery = _searchQuery ?? widget.initialQuery?.trim() ?? '';
    if (activeQuery.isNotEmpty) {
      _searchController.text = activeQuery;
      unawaited(_doSearch(activeQuery));
    } else {
      setState(() {});
    }
  }

  @override
  void onPicaSessionLogout() {
    setState(() {
      _hotKeywords = const [];
      resetPicaListFields();
      _searching = false;
    });
  }

  Future<void> _loadHotKeywords({bool forceRefresh = false}) async {
    if (!picaSettings.isLoggedIn) return;
    setState(() => _loadingKeywords = true);
    try {
      final list = await picaApi.getHotKeywords(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _hotKeywords = list;
        _loadingKeywords = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_search.keywords',
        ),
      );
      if (mounted) setState(() => _loadingKeywords = false);
    }
  }

  Future<void> _openFilterSheet() async {
    final res = await showPicaSearchFilterSheet(
      context,
      initialSort: _sort,
      initialCategories: _selectedCategories,
    );
    if (res == null || !mounted) return;
    setState(() {
      _sort = res.sort;
      _selectedCategories = res.categories;
    });
    if (_searchQuery != null) {
      unawaited(_doSearch(_searchQuery!));
    }
  }

  Future<PicaComicPage> _fetchSearchPage(String keyword, int targetPage) =>
      picaApi.searchComics(
        keyword: keyword,
        categories: _selectedCategories,
        sort: _sort,
        page: targetPage,
      );

  Future<void> _doSearch(String rawQuery) async {
    final keyword = rawQuery.trim();
    if (keyword.isEmpty || !picaSettings.isLoggedIn) return;
    FocusScope.of(context).unfocus();
    final epoch = ++requestEpoch;
    setState(() {
      resetPicaListFields();
      _searchQuery = keyword;
      _searching = true;
    });
    try {
      final res = await _fetchSearchPage(keyword, 1);
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        rawItems = List.of(res.items);
        page = res.page;
        totalPages = res.totalPages;
        recomputeVisiblePicaItems();
        _searching = false;
      });
      await autoFillPicaPages(
        epoch,
        (nextPage) => _fetchSearchPage(keyword, nextPage),
        logSource: 'pica_search.auto_fill',
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_search.search',
        ),
      );
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        _searching = false;
        loadError = e.toString();
      });
    }
  }

  Future<void> _loadMore() {
    final keyword = _searchQuery;
    if (keyword == null) return Future.value();
    return loadMorePicaPage(
      (nextPage) => _fetchSearchPage(keyword, nextPage),
      logSource: 'pica_search.load_more',
      canLoad: !_searching,
    );
  }

  void _clear() {
    requestEpoch++;
    _searchController.clear();
    setState(() {
      _searchQuery = null;
      resetPicaListFields();
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);
    final route = picaSettings.effectiveImageRoute;

    if (!picaSettings.isLoggedIn) {
      return PicaLoginPromptView(
        onAfterLogin: () {
          unawaited(_loadHotKeywords(forceRefresh: true));
          final initial = widget.initialQuery?.trim() ?? '';
          if (initial.isNotEmpty) {
            _searchController.text = initial;
            unawaited(_doSearch(initial));
          }
        },
      );
    }

    final rawTitle = widget.rawTitle?.trim();
    final initialQuery = widget.initialQuery?.trim();
    final showRawSwitchChip =
        rawTitle != null &&
        rawTitle.isNotEmpty &&
        initialQuery != null &&
        rawTitle != initialQuery;
    final usingRaw = showRawSwitchChip && _searchQuery == rawTitle;

    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.sm,
                hp,
                AppSpacing.xs,
              ),
              child: SearchBar(
                controller: _searchController,
                hintText: l10n.picaSearchHint,
                leading: const Padding(
                  padding: EdgeInsets.only(left: AppSpacing.sm),
                  child: Icon(Icons.search),
                ),
                trailing: [
                  Badge(
                    isLabelVisible: _selectedCategories.isNotEmpty,
                    label: Text('${_selectedCategories.length}'),
                    child: IconButton(
                      tooltip: l10n.picaSearchFilterTitle,
                      icon: const Icon(Icons.tune_rounded),
                      onPressed: _openFilterSheet,
                    ),
                  ),
                  if (_searchController.text.isNotEmpty || !_idle)
                    IconButton(
                      tooltip: l10n.searchClearTooltip,
                      icon: const Icon(Icons.clear),
                      onPressed: _clear,
                    ),
                ],
                onChanged: (_) => setState(() {}),
                onSubmitted: _doSearch,
              ),
            ),
            if (showRawSwitchChip || _selectedCategories.isNotEmpty || !_idle)
              Padding(
                padding: EdgeInsets.fromLTRB(hp, 0, hp, AppSpacing.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (showRawSwitchChip) ...[
                          ActionChip(
                            avatar: const Icon(Icons.swap_horiz, size: 16),
                            label: Text(
                              usingRaw
                                  ? l10n.picaSearchUseCleanTitle(initialQuery)
                                  : l10n.picaSearchUseRawTitle(rawTitle),
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              final next = usingRaw ? initialQuery : rawTitle;
                              _searchController.text = next;
                              unawaited(_doSearch(next));
                            },
                          ),
                          const SizedBox(width: AppSpacing.xs),
                        ],
                        if (!_idle) ...[
                          for (final s in PicaSortType.values) ...[
                            ChoiceChip(
                              label: Text(picaSortLabel(l10n, s)),
                              selected: _sort == s,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              onSelected: (_) {
                                if (s != _sort) {
                                  setState(() => _sort = s);
                                  unawaited(_doSearch(_searchQuery!));
                                }
                              },
                            ),
                            const SizedBox(width: AppSpacing.xs),
                          ],
                        ],
                        for (final cat in _selectedCategories) ...[
                          InputChip(
                            label: Text(cat),
                            visualDensity: VisualDensity.compact,
                            onDeleted: () {
                              setState(() {
                                _selectedCategories = _selectedCategories
                                    .where((c) => c != cat)
                                    .toList();
                              });
                              if (_searchQuery != null) {
                                unawaited(_doSearch(_searchQuery!));
                              }
                            },
                          ),
                          const SizedBox(width: AppSpacing.xs),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  if (_searchQuery != null) {
                    await _doSearch(_searchQuery!);
                  } else {
                    await _loadHotKeywords(forceRefresh: true);
                  }
                },
                child: ResultScrollListener(
                  canScrollUpNotifier: canScrollUp,
                  onLoadMore:
                      (!_idle &&
                          !_searching &&
                          !loadingMore &&
                          hasMorePages &&
                          loadMoreError == null)
                      ? _loadMore
                      : null,
                  child: CustomScrollView(
                    controller: scrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (_searching)
                        SliverComicGridSkeleton(
                          horizontalPadding: hp,
                          cardExtent: cardExtent,
                        )
                      else if (_idle) ...[
                        if (_loadingKeywords && _hotKeywords.isEmpty)
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.all(AppSpacing.xl),
                              child: Center(
                                child: ExpressiveLoadingIndicator(),
                              ),
                            ),
                          )
                        else if (_hotKeywords.isNotEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                hp,
                                AppSpacing.sm,
                                hp,
                                AppSpacing.md,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SectionHeader(
                                    icon: Icons.local_fire_department,
                                    title: l10n.hotSearchTitle,
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  Wrap(
                                    spacing: AppSpacing.sm,
                                    runSpacing: AppSpacing.sm,
                                    children: [
                                      for (final kw in _hotKeywords)
                                        ActionChip(
                                          label: Text(kw),
                                          materialTapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          onPressed: () {
                                            _searchController.text = kw;
                                            unawaited(_doSearch(kw));
                                          },
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ] else if (loadError != null)
                        SliverErrorRetryView(
                          message: loadError,
                          onRetry: () => unawaited(_doSearch(_searchQuery!)),
                        )
                      else if (rawItems.isEmpty)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search_off_rounded,
                                  size: AppIconSize.empty,
                                  color: cs.onSurfaceVariant,
                                ),
                                const SizedBox(height: AppSpacing.md),
                                Text(
                                  l10n.searchEmptyResults,
                                  style: tt.titleMedium,
                                ),
                              ],
                            ),
                          ),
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
                        PicaComicGridSliver(
                          items: visibleItems,
                          comics: resolveKiraComics(route),
                          horizontalPadding: hp,
                          cardExtent: cardExtent,
                          heroScope: 'pica-search',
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
                      SliverToBoxAdapter(
                        child: widget.inShellBranch
                            ? const BranchBottomSlack(extra: AppSpacing.lg)
                            : const SizedBox(height: AppSpacing.xxl),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        PicaBackToTopOverlay(
          scrollController: scrollController,
          visible: canScrollUp,
          bottom: widget.inShellBranch ? 84 : AppSpacing.lg,
        ),
      ],
    );
  }
}
