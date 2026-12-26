import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import 'pica_ui_helpers.dart';

/// 哔咔漫画列表页模式：普通分区/标签列表、完整排行榜、随机本子。
enum PicaComicListMode { comics, leaderboard, random }

/// 哔咔分区 / 标签 / 作者 / 汉化组 / 完整排行榜 / 随机本子漫画列表页。
class PicaComicListPage extends StatefulWidget {
  const PicaComicListPage({
    super.key,
    this.mode = PicaComicListMode.comics,
    this.title,
    this.category,
    this.tag,
    this.author,
    this.chineseTeam,
    this.initialSort = PicaSortType.dd,
    this.initialPeriod = PicaLeaderboardPeriod.h24,
  });

  final PicaComicListMode mode;
  final String? title;
  final String? category;
  final String? tag;
  final String? author;
  final String? chineseTeam;
  final PicaSortType initialSort;
  final PicaLeaderboardPeriod initialPeriod;

  @override
  State<PicaComicListPage> createState() => _PicaComicListPageState();
}

class _PicaComicListPageState extends State<PicaComicListPage>
    with PicaPagedListMixin {
  late PicaSortType _sort = widget.initialSort;
  late PicaLeaderboardPeriod _period = widget.initialPeriod;
  bool _loading = true;

  bool get _isLeaderboard => widget.mode == PicaComicListMode.leaderboard;
  bool get _isRandom => widget.mode == PicaComicListMode.random;

  @override
  bool get supportsPicaPaging => widget.mode == PicaComicListMode.comics;

  @override
  Set<String> get exemptPicaCategories =>
      widget.category != null && widget.category!.trim().isNotEmpty
      ? {widget.category!.trim()}
      : const {};

  @override
  Set<String> get exemptPicaTags =>
      widget.tag != null && widget.tag!.trim().isNotEmpty
      ? {widget.tag!.trim()}
      : const {};

  @override
  void initState() {
    super.initState();
    initPicaPaging();
    if (picaSettings.isLoggedIn) {
      if (!_hydrateFromMemoryCache()) {
        unawaited(_loadFirstPage());
      }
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
    if (!_hydrateFromMemoryCache()) {
      unawaited(_loadFirstPage(forceRefresh: true));
    } else {
      setState(() {});
    }
  }

  @override
  void onPicaSessionLogout() {
    setState(() {
      resetPicaListFields();
      _loading = false;
    });
  }

  /// 榜单与随机本子优先命中首页已拉取的内存缓存，秒开完整页并减少重复请求。
  bool _hydrateFromMemoryCache() {
    final cached = _isLeaderboard
        ? picaApi.cachedLeaderboard(_period)
        : _isRandom
        ? picaApi.cachedRandomComics
        : null;
    if (cached != null && cached.isNotEmpty) {
      rawItems = List.of(cached);
      recomputeVisiblePicaItems();
      _loading = false;
      return true;
    }
    return false;
  }

  Future<PicaComicPage> _fetchComicsPage(int targetPage) => picaApi.getComics(
    category: widget.category,
    tag: widget.tag,
    author: widget.author,
    chineseTeam: widget.chineseTeam,
    sort: _sort,
    page: targetPage,
  );

  Future<void> _loadFirstPage({bool forceRefresh = false}) async {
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
      if (_isLeaderboard || _isRandom) {
        final items = _isLeaderboard
            ? await picaApi.getLeaderboard(_period, forceRefresh: forceRefresh)
            : await picaApi.getRandomComics(forceRefresh: forceRefresh);
        if (!mounted || epoch != requestEpoch) return;
        setState(() {
          rawItems = List.of(items);
          page = 1;
          totalPages = 1;
          recomputeVisiblePicaItems();
          _loading = false;
        });
        return;
      }
      final res = await _fetchComicsPage(1);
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
        _fetchComicsPage,
        logSource: 'pica_comic_list.auto_fill',
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_comic_list.load_first',
        ),
      );
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        _loading = false;
        loadError = e.toString();
      });
    }
  }

  void _switchPeriod(PicaLeaderboardPeriod next) {
    if (next == _period) return;
    _period = next;
    final cached = picaApi.cachedLeaderboard(next);
    if (cached != null && cached.isNotEmpty) {
      setState(() {
        loadError = null;
        rawItems = List.of(cached);
        recomputeVisiblePicaItems();
        _loading = false;
      });
      return;
    }
    unawaited(_loadFirstPage());
  }

  Future<void> _loadMore() => loadMorePicaPage(
    _fetchComicsPage,
    logSource: 'pica_comic_list.load_more',
    canLoad: !_loading,
  );

  String _resolvedTitle(AppLocalizations l10n) {
    if (widget.title != null && widget.title!.trim().isNotEmpty) {
      return widget.title!.trim();
    }
    if (_isLeaderboard) return l10n.picaLeaderboardTitle;
    if (_isRandom) return l10n.picaRandomTitle;
    return widget.category ??
        widget.tag ??
        widget.author ??
        widget.chineseTeam ??
        l10n.homeSourcePica;
  }

  Widget _buildRankBadge(BuildContext context, int rank) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final (bg, fg) = switch (rank) {
      1 => (cs.primary, cs.onPrimary),
      2 => (cs.secondary, cs.onSecondary),
      _ => (cs.tertiary, cs.onTertiary),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg.withValues(alpha: 0.92),
        borderRadius: AppRadius.xsR,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          '#$rank',
          style: tt.labelSmall?.copyWith(
            color: fg,
            fontWeight: FontWeight.bold,
            fontSize: 11,
          ),
        ),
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
    final route = picaSettings.effectiveImageRoute;
    final viewingBlockedCategory =
        widget.category != null &&
        picaSettings.isCategoryBlocked(widget.category!);
    final viewingBlockedTag =
        widget.tag != null && picaSettings.isTagBlocked(widget.tag!);

    return Scaffold(
      appBar: AppBar(
        title: Text(_resolvedTitle(l10n)),
        actions: [
          if (_isRandom && picaSettings.isLoggedIn)
            TextButton.icon(
              key: const ValueKey('pica-random-page-refresh'),
              onPressed: _loading
                  ? null
                  : () => unawaited(_loadFirstPage(forceRefresh: true)),
              icon: const Icon(Icons.refresh_rounded, size: AppIconSize.md),
              label: Text(l10n.picaRandomRefresh),
            ),
          IconButton(
            tooltip: l10n.comicFilterTitle,
            icon: const Icon(Icons.filter_alt_outlined),
            onPressed: () => unawaited(showComicFilterSheet(context)),
          ),
        ],
      ),
      body: !picaSettings.isLoggedIn
          ? PicaLoginPromptView(
              onAfterLogin: () => unawaited(_loadFirstPage(forceRefresh: true)),
            )
          : Stack(
              children: [
                Column(
                  children: [
                    if (_isLeaderboard)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          hp,
                          AppSpacing.sm,
                          hp,
                          AppSpacing.xs,
                        ),
                        child: SizedBox(
                          width: double.infinity,
                          child: SegmentedButton<PicaLeaderboardPeriod>(
                            key: const ValueKey('pica-leaderboard-period-bar'),
                            showSelectedIcon: false,
                            segments: [
                              for (final p in PicaLeaderboardPeriod.values)
                                ButtonSegment(
                                  value: p,
                                  label: Text(picaPeriodLabel(l10n, p)),
                                ),
                            ],
                            selected: {_period},
                            onSelectionChanged: (v) {
                              if (v.isNotEmpty) _switchPeriod(v.first);
                            },
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ),
                      )
                    else if (supportsPicaPaging)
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
                                      picaSettings.toggleBlockedCategory(
                                        widget.category!,
                                      ),
                                    );
                                  } else {
                                    unawaited(
                                      picaSettings.toggleBlockedTag(
                                        widget.tag!,
                                      ),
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
                        onRefresh: () => _loadFirstPage(forceRefresh: true),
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
                              if (_loading)
                                SliverComicGridSkeleton(
                                  horizontalPadding: hp,
                                  cardExtent: cardExtent,
                                )
                              else if (loadError != null)
                                SliverErrorRetryView(
                                  message: loadError,
                                  onRetry: () => unawaited(
                                    _loadFirstPage(forceRefresh: true),
                                  ),
                                )
                              else if (rawItems.isEmpty)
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
                                  heroScope: _isLeaderboard
                                      ? 'pica-rank-page-${_period.apiValue}'
                                      : _isRandom
                                      ? 'pica-random-page'
                                      : 'pica-list',
                                  loadingMore: loadingMore,
                                  itemWrapper: _isLeaderboard
                                      ? (ctx, i, card) => i < 3
                                            ? Stack(
                                                children: [
                                                  card,
                                                  Positioned(
                                                    top: AppSpacing.xs,
                                                    left: AppSpacing.xs,
                                                    child: _buildRankBadge(
                                                      ctx,
                                                      i + 1,
                                                    ),
                                                  ),
                                                ],
                                              )
                                            : card
                                      : null,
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
                                child: SizedBox(height: AppSpacing.xxl),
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
                  bottom: AppSpacing.lg,
                ),
              ],
            ),
    );
  }
}
