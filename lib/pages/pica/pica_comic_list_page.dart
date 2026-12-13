import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/general_settings.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/comic_content_filter.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/back_to_top_button.dart';
import '../../widgets/comic_card_skeleton.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/load_more_footer.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../home_page.dart' show ComicCard;
import 'pica_ui_helpers.dart';

/// 哔咔分区 / 标签 / 作者 / 汉化组漫画列表页。
class PicaComicListPage extends StatefulWidget {
  const PicaComicListPage({
    super.key,
    this.title,
    this.category,
    this.tag,
    this.author,
    this.chineseTeam,
    this.initialSort = PicaSortType.dd,
  });

  final String? title;
  final String? category;
  final String? tag;
  final String? author;
  final String? chineseTeam;
  final PicaSortType initialSort;

  @override
  State<PicaComicListPage> createState() => _PicaComicListPageState();
}

class _PicaComicListPageState extends State<PicaComicListPage> {
  final _api = PicaApi();
  final _pica = PicaSettings();
  final _general = GeneralSettings();
  final _scrollController = ScrollController();

  late PicaSortType _sort = widget.initialSort;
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

  Set<String> get _exemptCategories =>
      widget.category != null && widget.category!.trim().isNotEmpty
      ? {widget.category!.trim()}
      : const {};

  Set<String> get _exemptTags =>
      widget.tag != null && widget.tag!.trim().isNotEmpty
      ? {widget.tag!.trim()}
      : const {};

  bool get _hasMore => _page < _totalPages;

  @override
  void initState() {
    super.initState();
    _pica.addListener(_onFilterChanged);
    _general.addListener(_onFilterChanged);
    unawaited(_loadFirstPage());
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
      exemptCategories: _exemptCategories,
      exemptTags: _exemptTags,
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
        category: widget.category,
        tag: widget.tag,
        author: widget.author,
        chineseTeam: widget.chineseTeam,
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
          source: 'pica_comic_list.load_first',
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
          category: widget.category,
          tag: widget.tag,
          author: widget.author,
          chineseTeam: widget.chineseTeam,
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
            source: 'pica_comic_list.auto_fill',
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
        category: widget.category,
        tag: widget.tag,
        author: widget.author,
        chineseTeam: widget.chineseTeam,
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
          source: 'pica_comic_list.load_more',
        ),
      );
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = e.toString();
      });
    }
  }

  String _resolvedTitle(AppLocalizations l10n) {
    if (widget.title != null && widget.title!.trim().isNotEmpty) {
      return widget.title!.trim();
    }
    return widget.category ??
        widget.tag ??
        widget.author ??
        widget.chineseTeam ??
        l10n.homeSourcePica;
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

    final viewingBlockedCategory =
        widget.category != null && _pica.isCategoryBlocked(widget.category!);
    final viewingBlockedTag =
        widget.tag != null && _pica.isTagBlocked(widget.tag!);

    return Scaffold(
      appBar: AppBar(
        title: Text(_resolvedTitle(l10n)),
        actions: [
          IconButton(
            tooltip: l10n.comicFilterTitle,
            icon: const Icon(Icons.filter_alt_outlined),
            onPressed: () => unawaited(showComicFilterSheet(context)),
          ),
        ],
      ),
      body: !_pica.isLoggedIn
          ? PicaLoginPromptView(onAfterLogin: _loadFirstPage)
          : Stack(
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
                      ),
                    ),
                    if (viewingBlockedCategory || viewingBlockedTag)
                      Padding(
                        padding: EdgeInsets.fromLTRB(hp, 0, hp, AppSpacing.xs),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: cs.secondaryContainer.withValues(
                              alpha: 0.65,
                            ),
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
                                    viewingBlockedCategory
                                        ? widget.category!
                                        : widget.tag!,
                                  ),
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  if (viewingBlockedCategory) {
                                    unawaited(
                                      _pica.toggleBlockedCategory(
                                        widget.category!,
                                      ),
                                    );
                                  } else {
                                    unawaited(
                                      _pica.toggleBlockedTag(widget.tag!),
                                    );
                                  }
                                },
                                child: Text(l10n.comicFilterUnblockTagAction),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(
                      child: RefreshIndicator(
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
                                    child: Text(
                                      l10n.searchEmptyResults,
                                      style: tt.titleMedium?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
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
                                          scope: 'pica-list',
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
                                child: SizedBox(height: AppSpacing.xxl),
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
                    bottom: AppSpacing.lg,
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
            ),
    );
  }
}
