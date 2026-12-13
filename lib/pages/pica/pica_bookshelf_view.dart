import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/screen_layout.dart';
import '../../utils/zh_search_normalizer.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_card_skeleton.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/load_more_footer.dart';
import '../../widgets/result_scroll_listener.dart';
import '../../widgets/sliver_comic_grid_skeleton.dart';
import '../home_page.dart' show ComicCard;
import 'pica_ui_helpers.dart';

/// 书架「哔咔收藏」视图：直接同步哔咔官方云端收藏（`users/favourite`）。
class PicaBookshelfView extends StatefulWidget {
  const PicaBookshelfView({super.key, this.onTotalChanged});

  final ValueChanged<int>? onTotalChanged;

  @override
  State<PicaBookshelfView> createState() => _PicaBookshelfViewState();
}

class _PicaBookshelfViewState extends State<PicaBookshelfView> {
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
  int _epoch = 0;

  bool get _hasMore => _page < _totalPages;

  @override
  void initState() {
    super.initState();
    _pica.addListener(_onPicaChanged);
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
    _pica.removeListener(_onPicaChanged);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onPicaChanged() {
    if (!mounted) return;
    setState(() {});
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
      setState(() {
        _items = List.of(res.items);
        _page = res.page;
        _totalPages = res.totalPages;
        _loading = false;
      });
      widget.onTotalChanged?.call(res.total);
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
      setState(() {
        _items.addAll(res.items);
        _page = res.page;
        _totalPages = res.totalPages;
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
      return PicaLoginPromptView(onAfterLogin: _loadFirst);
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

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(hp, AppSpacing.xs, hp, AppSpacing.xs),
          child: Column(
            children: [
              SizedBox(
                height: 40,
                child: TextField(
                  controller: _searchController,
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
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: _searchController.clear,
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
              const SizedBox(height: AppSpacing.xs),
              PicaSortChipsRow(
                selected: _sort,
                onSelected: (next) {
                  setState(() => _sort = next);
                  unawaited(_loadFirst());
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadFirst,
            child: ResultScrollListener(
              canScrollUp: false,
              onCanScrollUpChanged: (_) {},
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
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(hp, 8, hp, 0),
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
                              onTap: () => openPicaComicDetail(
                                context,
                                item,
                                heroTagBase: heroBase,
                              ),
                            );
                          },
                          childCount: filtered.length + (_loadingMore ? 6 : 0),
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
        ),
      ],
    );
  }
}
