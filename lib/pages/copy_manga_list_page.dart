import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../theme/app_spacing.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/screen_layout.dart';
import '../utils/time_format.dart';
import '../widgets/app_hero.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_card_surface.dart';
import '../widgets/comic_filter_widgets.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/comic_info_chips.dart';
import '../widgets/comic_paged_list_mixin.dart';
import '../widgets/cover_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';

enum CopyMangaListKind { recommendations, ranking, newest, finished }

class CopyMangaListPage extends StatefulWidget {
  final CopyMangaListKind kind;

  const CopyMangaListPage({super.key, required this.kind});

  const CopyMangaListPage.recommendations({super.key})
    : kind = CopyMangaListKind.recommendations;

  const CopyMangaListPage.ranking({super.key})
    : kind = CopyMangaListKind.ranking;

  const CopyMangaListPage.newest({super.key}) : kind = CopyMangaListKind.newest;

  const CopyMangaListPage.finished({super.key})
    : kind = CopyMangaListKind.finished;

  @override
  State<CopyMangaListPage> createState() => _CopyMangaListPageState();
}

class _CopyMangaListPageState extends State<CopyMangaListPage>
    with ComicPagedListMixin<CopyMangaListPage> {
  static const _pageSize = 21;

  final _api = ApiClient();
  String _rankDateType = 'day';
  String _rankAudienceType = 'male';

  @override
  ApiClient? get filterApi => _api;

  @override
  String get filterScope => switch (widget.kind) {
    CopyMangaListKind.recommendations => 'copy-more-rec',
    CopyMangaListKind.ranking =>
      'copy-more-rank-$_rankDateType-$_rankAudienceType',
    CopyMangaListKind.newest => 'copy-more-new',
    CopyMangaListKind.finished => 'copy-more-finish',
  };

  String _title(AppLocalizations l10n) => switch (widget.kind) {
    CopyMangaListKind.recommendations => l10n.copyRecommend,
    CopyMangaListKind.ranking => l10n.copyRanking,
    CopyMangaListKind.newest => l10n.copyNewArrival,
    CopyMangaListKind.finished => l10n.copyFinished,
  };

  @override
  void initState() {
    super.initState();
    initComicPagedList();
    loadInitialComicPage();
  }

  @override
  void dispose() {
    disposeComicPagedList();
    super.dispose();
  }

  @override
  Future<({List<Comic> list, int? total})> fetchComicPage(int offset) async {
    final data = await switch (widget.kind) {
      CopyMangaListKind.recommendations => _api.manga.getCopyRecommendations(
        offset: offset,
      ),
      CopyMangaListKind.ranking => _api.manga.getCopyRankComics(
        dateType: _rankDateType,
        audienceType: _rankAudienceType,
        offset: offset,
      ),
      CopyMangaListKind.newest => _api.manga.getCopyNewestComics(
        offset: offset,
      ),
      CopyMangaListKind.finished => _api.manga.getCopyFinishedComics(
        offset: offset,
      ),
    };
    return (list: data.list, total: data.total);
  }

  void _setRankDateType(String value) {
    if (_rankDateType == value) return;
    _rankDateType = value;
    loadInitialComicPage();
  }

  void _setRankAudienceType(String value) {
    if (_rankAudienceType == value) return;
    _rankAudienceType = value;
    loadInitialComicPage();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final gridDelegate = comicGridDelegate(
      ScreenLayout.cardExtent(screenWidth),
    );

    return Scaffold(
      appBar: AppBar(title: Text(_title(AppLocalizations.of(context)!))),
      floatingActionButton: showBackToTop
          ? BackToTopButton(
              onPressed: scrollComicListToTop,
              tooltip: AppLocalizations.of(context)!.backToTop,
            )
          : null,
      body: NotificationListener<ScrollNotification>(
        onNotification: handleComicListScroll,
        child: CustomScrollView(
          controller: listScrollController,
          slivers: [
            if (widget.kind == CopyMangaListKind.ranking)
              SliverToBoxAdapter(
                child: _CopyRankControls(
                  hp: hp,
                  dateType: _rankDateType,
                  audienceType: _rankAudienceType,
                  onDateTypeChanged: _setRankDateType,
                  onAudienceTypeChanged: _setRankAudienceType,
                ),
              ),
            if (listLoading)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
                sliver: SliverGrid(
                  gridDelegate: gridDelegate,
                  delegate: SliverChildBuilderDelegate(
                    (_, _) => const ComicCardSkeleton(),
                    childCount: _pageSize,
                  ),
                ),
              )
            else if (listError != null && rawComics.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _CopyListError(
                  message: listError,
                  onRetry: loadInitialComicPage,
                ),
              )
            else if (rawComics.isNotEmpty && visibleComics.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ComicAllHiddenView(
                  hasMore: hasMorePages,
                  loadingMore: loadingMore,
                  onLoadMore: loadMoreComicPage,
                ),
              )
            else ...[
              buildComicGridSliver(
                padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
                gridDelegate: gridDelegate,
                cardBuilder: (comic, heroTagBase) => _CopyListComicCard(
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
                    label: AppLocalizations.of(
                      context,
                    )!.loadMoreProgress(listOffset, listTotal),
                    detail: loadMoreError,
                    horizontalPadding: hp,
                  ),
                ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
            ],
          ],
        ),
      ),
    );
  }
}

class _CopyRankControls extends StatelessWidget {
  final double hp;
  final String dateType;
  final String audienceType;
  final ValueChanged<String> onDateTypeChanged;
  final ValueChanged<String> onAudienceTypeChanged;

  const _CopyRankControls({
    required this.hp,
    required this.dateType,
    required this.audienceType,
    required this.onDateTypeChanged,
    required this.onAudienceTypeChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(hp, 12, hp, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              selected: {dateType},
              onSelectionChanged: (value) => onDateTypeChanged(value.first),
              segments: [
                ButtonSegment(
                  value: 'day',
                  label: Text(AppLocalizations.of(context)!.dayRank),
                ),
                ButtonSegment(
                  value: 'week',
                  label: Text(AppLocalizations.of(context)!.weekRank),
                ),
                ButtonSegment(
                  value: 'month',
                  label: Text(AppLocalizations.of(context)!.monthRank),
                ),
                ButtonSegment(
                  value: 'total',
                  label: Text(AppLocalizations.of(context)!.totalRank),
                ),
              ],
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              selected: {audienceType},
              onSelectionChanged: (value) => onAudienceTypeChanged(value.first),
              segments: [
                ButtonSegment(
                  value: 'male',
                  label: Text(AppLocalizations.of(context)!.maleAudience),
                ),
                ButtonSegment(
                  value: 'female',
                  label: Text(AppLocalizations.of(context)!.femaleAudience),
                ),
              ],
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyListError extends StatelessWidget {
  final String? message;
  final VoidCallback onRetry;

  const _CopyListError({this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return ErrorRetryView(message: message, onRetry: onRetry);
  }
}

class _CopyListComicCard extends StatelessWidget {
  final Comic comic;
  final String heroTagBase;
  final VoidCallback onTap;

  const _CopyListComicCard({
    required this.comic,
    required this.heroTagBase,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: AppHero(
              tag: ComicHeroTags.cover(heroTagBase),
              createRectTween: ComicHeroTags.createRectTween,
              placeholderBuilder: (_, heroSize, _) =>
                  SizedBox(width: heroSize.width, height: heroSize.height),
              child: ComicCardSurface(
                child: CoverBrightnessFilter(
                  child: CoverImage(
                    url: comic.cover,
                    width: double.infinity,
                    height: double.infinity,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            comic.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.bodySmall,
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Icon(Icons.local_fire_department, size: 12, color: cs.primary),
              const SizedBox(width: 2),
              Flexible(
                child: Text(
                  _formatPopular(context, comic.popular),
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ),
              if (comic.datetimeUpdated != null) ...[
                const SizedBox(width: AppSpacing.xs),
                Text(
                  TimeFormat.relativeOf(comic.datetimeUpdated!, l10n),
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static String _formatPopular(BuildContext context, int n) =>
      formatPopularCount(context, n);
}
