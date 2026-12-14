import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/general_settings.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_icon_sizes.dart';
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
import '../../widgets/section_header.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../home_page.dart' show ComicCard;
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

class _PicaSearchBodyState extends State<PicaSearchBody> {
  final _api = PicaApi();
  final _pica = PicaSettings();
  final _general = GeneralSettings();
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  PicaSortType _sort = PicaSortType.dd;
  List<String> _selectedCategories = const [];
  List<String> _hotKeywords = const [];
  List<PicaComicSummary> _raw = [];
  List<PicaComicSummary> _visible = const [];

  bool _loadingKeywords = false;
  bool _searching = false;
  bool _loadingMore = false;
  String? _searchQuery;
  String? _error;
  String? _loadMoreError;
  int _page = 1;
  int _totalPages = 1;
  int _epoch = 0;
  bool _canScrollUp = false;
  late bool _wasLoggedIn;
  late String _lastToken;

  bool get _hasMore => _page < _totalPages;
  bool get _idle => _searchQuery == null;

  @override
  void initState() {
    super.initState();
    _wasLoggedIn = _pica.isLoggedIn;
    _lastToken = _pica.token;
    _pica.addListener(_onFilterChanged);
    _general.addListener(_onFilterChanged);
    if (_pica.isLoggedIn) {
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
    _pica.removeListener(_onFilterChanged);
    _general.removeListener(_onFilterChanged);
    _searchController.dispose();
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
        unawaited(_loadHotKeywords(forceRefresh: true));
        final activeQuery = _searchQuery ?? widget.initialQuery?.trim() ?? '';
        if (activeQuery.isNotEmpty) {
          _searchController.text = activeQuery;
          unawaited(_doSearch(activeQuery));
        } else {
          setState(() {});
        }
      } else {
        ++_epoch;
        setState(() {
          _hotKeywords = const [];
          _raw = [];
          _visible = const [];
          _searching = false;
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
      exemptCategories: _selectedCategories.toSet(),
    ).visible;
  }

  Future<void> _loadHotKeywords({bool forceRefresh = false}) async {
    if (!_pica.isLoggedIn) return;
    setState(() => _loadingKeywords = true);
    try {
      final list = await _api.getHotKeywords(forceRefresh: forceRefresh);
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

  Future<void> _doSearch(String rawQuery) async {
    final keyword = rawQuery.trim();
    if (keyword.isEmpty || !_pica.isLoggedIn) return;
    FocusScope.of(context).unfocus();
    final epoch = ++_epoch;
    setState(() {
      _searchQuery = keyword;
      _searching = true;
      _error = null;
      _loadMoreError = null;
      _raw = [];
      _visible = const [];
      _page = 1;
      _totalPages = 1;
    });
    try {
      final res = await _api.searchComics(
        keyword: keyword,
        categories: _selectedCategories,
        sort: _sort,
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _raw = List.of(res.items);
        _page = res.page;
        _totalPages = res.totalPages;
        _recomputeVisible();
        _searching = false;
      });
      await _autoFillIfNeeded(epoch, keyword);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_search.search',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _searching = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _autoFillIfNeeded(int epoch, String keyword) async {
    var used = 0;
    while (used < ComicContentFilter.maxAutoFillPages &&
        _hasMore &&
        _visible.length < ComicContentFilter.minInitialVisibleCount) {
      used++;
      try {
        final next = await _api.searchComics(
          keyword: keyword,
          categories: _selectedCategories,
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
            source: 'pica_search.auto_fill',
          ),
        );
        break;
      }
    }
  }

  Future<void> _loadMore() async {
    final keyword = _searchQuery;
    if (keyword == null || _searching || _loadingMore || !_hasMore) return;
    final epoch = _epoch;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final res = await _api.searchComics(
        keyword: keyword,
        categories: _selectedCategories,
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
          source: 'pica_search.load_more',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = e.toString();
      });
    }
  }

  void _clear() {
    _epoch++;
    _searchController.clear();
    setState(() {
      _searchQuery = null;
      _raw = [];
      _visible = const [];
      _searching = false;
      _loadingMore = false;
      _error = null;
      _loadMoreError = null;
      _page = 1;
      _totalPages = 1;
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
    final route = _pica.effectiveImageRoute;

    if (!_pica.isLoggedIn) {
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
                  canScrollUp: _canScrollUp,
                  onCanScrollUpChanged: (v) => setState(() => _canScrollUp = v),
                  onLoadMore:
                      (!_idle &&
                          !_searching &&
                          !_loadingMore &&
                          _hasMore &&
                          _loadMoreError == null)
                      ? _loadMore
                      : null,
                  child: CustomScrollView(
                    controller: _scrollController,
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
                      ] else if (_error != null)
                        SliverErrorRetryView(
                          message: _error,
                          onRetry: () => unawaited(_doSearch(_searchQuery!)),
                        )
                      else if (_raw.isEmpty)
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
                                  scope: 'pica-search',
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
                                  _visible.length + (_loadingMore ? 6 : 0),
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
                                  : l10n.loadMoreProgress(_page, _totalPages),
                              detail: _loadMoreError,
                              horizontalPadding: hp,
                            ),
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
        if (_canScrollUp)
          Positioned(
            right: AppSpacing.lg,
            bottom: widget.inShellBranch ? 84 : AppSpacing.lg,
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
