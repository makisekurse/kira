import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/api_ordering.dart';
import '../models/comic.dart' hide Theme;
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/comic_content_filter.dart';
import '../utils/screen_layout.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_filter_widgets.dart';
import '../widgets/comic_paged_list_mixin.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import 'home_page.dart';

/// 漫画排行完整列表页，支持排序切换
class RankingPage extends StatefulWidget {
  final String? authorPathWord;
  final String? authorName;
  final String? themePathWord;
  final String? themeName;

  const RankingPage({
    super.key,
    this.authorPathWord,
    this.authorName,
    this.themePathWord,
    this.themeName,
  });

  const RankingPage.author({
    super.key,
    required this.authorPathWord,
    required this.authorName,
  }) : themePathWord = null,
       themeName = null;

  const RankingPage.theme({
    super.key,
    required this.themePathWord,
    required this.themeName,
  }) : authorPathWord = null,
       authorName = null;

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage>
    with ComicPagedListMixin<RankingPage> {
  final _api = ApiClient();
  late String _ordering;

  bool get _isAuthorMode => widget.authorPathWord?.isNotEmpty == true;
  bool get _isThemeMode => widget.themePathWord?.isNotEmpty == true;
  bool get _isFilteredMode => _isAuthorMode || _isThemeMode;

  @override
  ApiClient? get filterApi => _api;

  @override
  String get filterPreferredSource => 'hot';

  @override
  String get filterScope => _isAuthorMode
      ? 'author-${widget.authorPathWord}'
      : _isThemeMode
      ? 'theme-${widget.themePathWord}'
      : 'ranking';

  @override
  Set<String> get filterExemptThemes =>
      _isThemeMode ? {widget.themePathWord!} : const <String>{};

  @override
  String get listLogSourcePrefix => 'ranking_page';

  @override
  Future<({List<Comic> list, int? total})> fetchComicPage(int offset) async {
    final data = await _api.manga.getComicList(
      ordering: _ordering,
      offset: offset,
      author: widget.authorPathWord,
      theme: widget.themePathWord,
    );
    return (list: data.list, total: data.total);
  }

  String _title(AppLocalizations l10n) => _isAuthorMode
      ? (widget.authorName?.isNotEmpty == true
            ? widget.authorName!
            : l10n.rankingAuthorWorks)
      : _isThemeMode
      ? (widget.themeName?.isNotEmpty == true
            ? widget.themeName!
            : l10n.rankingThemeWorks)
      : l10n.comicRanking;

  String _emptyText(AppLocalizations l10n) => _isAuthorMode
      ? l10n.rankingNoAuthorWorks
      : _isThemeMode
      ? l10n.rankingNoThemeWorks
      : l10n.rankingNoComics;

  @override
  void initState() {
    super.initState();
    initComicPagedList();
    _ordering = _isFilteredMode
        ? ApiOrdering.popular
        : ApiOrdering.datetimeUpdated;
    loadInitialComicPage();
  }

  @override
  void dispose() {
    disposeComicPagedList();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final gridDelegate = comicGridDelegate(
      ScreenLayout.cardExtent(screenWidth),
    );

    final viewingBlockedTheme =
        _isThemeMode &&
        filterSettings.comicFilterEnabled &&
        ComicContentFilter.isThemeInBlocklist(
          widget.themePathWord!,
          settings: filterSettings,
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(_title(l10n), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: ApiOrdering.popular,
                  label: Text(l10n.popularOrder),
                  icon: const Icon(Icons.whatshot, size: 16),
                ),
                ButtonSegment(
                  value: ApiOrdering.datetimeUpdated,
                  label: Text(l10n.updateOrder),
                  icon: const Icon(Icons.schedule, size: 16),
                ),
              ],
              selected: {_ordering},
              onSelectionChanged: (v) {
                _ordering = v.first;
                loadInitialComicPage();
              },
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: showBackToTop
          ? BackToTopButton(onPressed: scrollComicListToTop)
          : null,
      body: listLoading
          ? GridView.builder(
              padding: EdgeInsets.symmetric(horizontal: hp, vertical: 12),
              itemCount: 21,
              gridDelegate: gridDelegate,
              itemBuilder: (_, _) => const ComicCardSkeleton(),
            )
          : NotificationListener<ScrollNotification>(
              onNotification: handleComicListScroll,
              child: CustomScrollView(
                controller: listScrollController,
                slivers: [
                  if (viewingBlockedTheme)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          hp,
                          AppSpacing.sm,
                          hp,
                          AppSpacing.xs,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: cs.secondaryContainer.withValues(alpha: 0.7),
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
                                    _title(l10n),
                                  ),
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () => unawaited(
                                  filterSettings.removeComicBlockedTheme(
                                    widget.themePathWord!,
                                  ),
                                ),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.sm,
                                  ),
                                ),
                                child: Text(l10n.comicFilterUnblockTagAction),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (rawComics.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: listError == null
                          ? Center(child: Text(_emptyText(l10n)))
                          : ErrorRetryView(
                              message: listError,
                              onRetry: loadInitialComicPage,
                            ),
                    )
                  else if (visibleComics.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: ComicAllHiddenView(
                        hasMore: hasMorePages,
                        loadingMore: loadingMore,
                        onLoadMore: loadMoreComicPage,
                      ),
                    )
                  else
                    buildComicGridSliver(
                      padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
                      gridDelegate: gridDelegate,
                      cardBuilder: (comic, heroTagBase) => ComicCard(
                        comic: comic,
                        heroTagBase: heroTagBase,
                        onTap: () => openComicDetail(comic, heroTagBase),
                      ),
                    ),
                  if (visibleComics.isNotEmpty && hasMorePages)
                    SliverToBoxAdapter(
                      child: LoadMoreFooter(
                        loading: loadingMore,
                        onPressed: loadMoreComicPage,
                        label: l10n.loadMoreProgress(listOffset, listTotal),
                        detail: loadMoreError,
                        horizontalPadding: hp,
                      ),
                    ),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
                ],
              ),
            ),
    );
  }
}
