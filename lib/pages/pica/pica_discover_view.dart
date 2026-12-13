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
import '../../utils/screen_layout.dart';
import '../../widgets/back_to_top_button.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_card_skeleton.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/load_more_footer.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../home_page.dart' show ComicCard;
import 'pica_ui_helpers.dart';

/// 「发现」标签页切换到「哔咔」源时的分区浏览视图。
class PicaDiscoverView extends StatefulWidget {
  const PicaDiscoverView({super.key, this.sourceSwitcher});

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

  bool get _hasMore => _page < _totalPages;

  @override
  void initState() {
    super.initState();
    _pica.addListener(_onFilterChanged);
    _general.addListener(_onFilterChanged);
    if (_pica.isLoggedIn) {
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
    setState(_recomputeVisible);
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
          _raw.addAll(next.items);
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
        _raw.addAll(res.items);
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);
    final route = _pica.effectiveImageRoute;

    final visibleCats = [
      for (final c in kPicaBuiltInCategories)
        if (!_pica.isCategoryBlocked(c) && !_pica.isCategoryHidden(c)) c,
    ];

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
              child: PicaSortChipsRow(
                selected: _sort,
                onSelected: (sort) {
                  setState(() => _sort = sort);
                  unawaited(_loadFirstPage());
                },
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: l10n.comicFilterTitle,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.filter_alt_outlined, size: 20),
                      onPressed: () => unawaited(showComicFilterSheet(context)),
                    ),
                    if (widget.sourceSwitcher != null) ...[
                      const SizedBox(width: AppSpacing.xs),
                      widget.sourceSwitcher!,
                    ],
                  ],
                ),
              ),
            ),
            if (_pica.isLoggedIn)
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: hp),
                  children: [
                    ChoiceChip(
                      label: Text(l10n.searchFilterAll),
                      selected: _selectedCategory == null,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) {
                        if (_selectedCategory != null) {
                          setState(() => _selectedCategory = null);
                          unawaited(_loadFirstPage());
                        }
                      },
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    for (final cat in visibleCats) ...[
                      ChoiceChip(
                        label: Text(cat),
                        selected: _selectedCategory == cat,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) {
                          final next = _selectedCategory == cat ? null : cat;
                          setState(() => _selectedCategory = next);
                          unawaited(_loadFirstPage());
                        },
                      ),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: AppSpacing.xs),
            Expanded(
              child: !_pica.isLoggedIn
                  ? PicaLoginPromptView(onAfterLogin: _loadFirstPage)
                  : RefreshIndicator(
                      onRefresh: _loadFirstPage,
                      child: ResultScrollListener(
                        canScrollUp: _canScrollUp,
                        onCanScrollUpChanged: (v) =>
                            setState(() => _canScrollUp = v),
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
                            if (_loading)
                              SliverComicGridSkeleton(
                                horizontalPadding: hp,
                                cardExtent: cardExtent,
                              )
                            else if (_error != null)
                              SliverErrorRetryView(
                                message: _error,
                                onRetry: _loadFirstPage,
                              )
                            else if (_raw.isEmpty)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: Center(
                                  child: Text(l10n.searchEmptyResults),
                                ),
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
                                    childCount:
                                        _visible.length +
                                        (_loadingMore ? 6 : 0),
                                  ),
                                  gridDelegate:
                                      SliverGridDelegateWithMaxCrossAxisExtent(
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
                                        : l10n.loadMoreProgress(
                                            _page,
                                            _totalPages,
                                          ),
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
            ),
          ],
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
