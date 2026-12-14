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

class _PicaComicListPageState extends State<PicaComicListPage> {
  final _api = PicaApi();
  final _pica = PicaSettings();
  final _general = GeneralSettings();
  final _scrollController = ScrollController();

  late PicaSortType _sort = widget.initialSort;
  late PicaLeaderboardPeriod _period = widget.initialPeriod;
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

  bool get _isLeaderboard => widget.mode == PicaComicListMode.leaderboard;
  bool get _isRandom => widget.mode == PicaComicListMode.random;
  bool get _supportsPaging => widget.mode == PicaComicListMode.comics;

  Set<String> get _exemptCategories =>
      widget.category != null && widget.category!.trim().isNotEmpty
      ? {widget.category!.trim()}
      : const {};

  Set<String> get _exemptTags =>
      widget.tag != null && widget.tag!.trim().isNotEmpty
      ? {widget.tag!.trim()}
      : const {};

  bool get _hasMore => _supportsPaging && _page < _totalPages;

  @override
  void initState() {
    super.initState();
    _wasLoggedIn = _pica.isLoggedIn;
    _lastToken = _pica.token;
    _pica.addListener(_onFilterChanged);
    _general.addListener(_onFilterChanged);
    if (_pica.isLoggedIn) {
      if (!_hydrateFromMemoryCache()) {
        unawaited(_loadFirstPage());
      }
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

  /// 榜单与随机本子优先命中首页已拉取的内存缓存，秒开完整页并减少重复请求。
  bool _hydrateFromMemoryCache() {
    if (_isLeaderboard) {
      final cached = _api.cachedLeaderboard(_period);
      if (cached != null && cached.isNotEmpty) {
        _raw = List.of(cached);
        _recomputeVisible();
        _loading = false;
        return true;
      }
    } else if (_isRandom) {
      final cached = _api.cachedRandomComics;
      if (cached != null && cached.isNotEmpty) {
        _raw = List.of(cached);
        _recomputeVisible();
        _loading = false;
        return true;
      }
    }
    return false;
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
        if (!_hydrateFromMemoryCache()) {
          unawaited(_loadFirstPage(forceRefresh: true));
        } else {
          setState(() {});
        }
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
      exemptCategories: _exemptCategories,
      exemptTags: _exemptTags,
    ).visible;
  }

  Future<void> _loadFirstPage({bool forceRefresh = false}) async {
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
      if (_isLeaderboard) {
        final items = await _api.getLeaderboard(
          _period,
          forceRefresh: forceRefresh,
        );
        if (!mounted || epoch != _epoch) return;
        setState(() {
          _raw = List.of(items);
          _page = 1;
          _totalPages = 1;
          _recomputeVisible();
          _loading = false;
        });
        return;
      }
      if (_isRandom) {
        final items = await _api.getRandomComics(forceRefresh: forceRefresh);
        if (!mounted || epoch != _epoch) return;
        setState(() {
          _raw = List.of(items);
          _page = 1;
          _totalPages = 1;
          _recomputeVisible();
          _loading = false;
        });
        return;
      }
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

  void _switchPeriod(PicaLeaderboardPeriod next) {
    if (next == _period) return;
    _period = next;
    final cached = _api.cachedLeaderboard(next);
    if (cached != null && cached.isNotEmpty) {
      setState(() {
        _error = null;
        _raw = List.of(cached);
        _recomputeVisible();
        _loading = false;
      });
      return;
    }
    unawaited(_loadFirstPage());
  }

  Future<void> _autoFillIfNeeded(int epoch) async {
    if (!_supportsPaging) return;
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
            source: 'pica_comic_list.auto_fill',
          ),
        );
        break;
      }
    }
  }

  Future<void> _loadMore() async {
    if (!_supportsPaging || _loading || _loadingMore || !_hasMore) return;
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
    final route = _pica.effectiveImageRoute;

    final viewingBlockedCategory =
        widget.category != null && _pica.isCategoryBlocked(widget.category!);
    final viewingBlockedTag =
        widget.tag != null && _pica.isTagBlocked(widget.tag!);

    return Scaffold(
      appBar: AppBar(
        title: Text(_resolvedTitle(l10n)),
        actions: [
          if (_isRandom && _pica.isLoggedIn)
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
      body: !_pica.isLoggedIn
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
                    else if (_supportsPaging)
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
                        onRefresh: () => _loadFirstPage(forceRefresh: true),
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
                                  onRetry: () => unawaited(
                                    _loadFirstPage(forceRefresh: true),
                                  ),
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
                                          scope: _isLeaderboard
                                              ? 'pica-rank-page-${_period.apiValue}'
                                              : _isRandom
                                              ? 'pica-random-page'
                                              : 'pica-list',
                                          pathWord: comic.pathWord,
                                          index: i,
                                        );
                                        final card = ComicCard(
                                          comic: comic,
                                          heroTagBase: heroBase,
                                          onTap: () => openPicaComicDetail(
                                            context,
                                            item,
                                            heroTagBase: heroBase,
                                          ),
                                        );
                                        if (_isLeaderboard && i < 3) {
                                          return Stack(
                                            children: [
                                              card,
                                              Positioned(
                                                top: AppSpacing.xs,
                                                left: AppSpacing.xs,
                                                child: _buildRankBadge(
                                                  context,
                                                  i + 1,
                                                ),
                                              ),
                                            ],
                                          );
                                        }
                                        return card;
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
