import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../providers/repository_providers.dart';
import '../repositories/copy_topic_repository.dart';
import '../utils/screen_layout.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_filter_widgets.dart';
import '../widgets/comic_paged_list_mixin.dart';
import '../widgets/cover_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import 'home_page.dart' show ComicCard;

/// COPY 专题详情及其漫画列表。
class CopyTopicDetailPage extends ConsumerStatefulWidget {
  final String pathWord;

  const CopyTopicDetailPage({super.key, required this.pathWord});

  @override
  ConsumerState<CopyTopicDetailPage> createState() =>
      _CopyTopicDetailPageState();
}

class _CopyTopicDetailPageState extends ConsumerState<CopyTopicDetailPage>
    with ComicPagedListMixin<CopyTopicDetailPage> {
  static const _pageSize = 20;

  CopyTopicRepository get _repository => ref.read(copyTopicRepositoryProvider);
  MangaTopic? _topic;
  bool _forceRefreshInitial = false;

  @override
  String get filterScope => 'copy-topic-${widget.pathWord}';

  @override
  String get listLogSourcePrefix => 'copy_topic_detail_page';

  @override
  Future<({List<Comic> list, int? total})> fetchComicPage(int offset) async {
    final force = offset == 0 && _forceRefreshInitial;
    if (offset == 0) _forceRefreshInitial = false;
    final data = await _repository.loadTopicComics(
      widget.pathWord,
      offset: offset,
      forceRefresh: force,
    );
    return (list: data.list, total: data.total);
  }

  @override
  void initState() {
    super.initState();
    initComicPagedList();
    _load();
  }

  @override
  void dispose() {
    disposeComicPagedList();
    super.dispose();
  }

  Future<void> _load({bool forceRefresh = false}) {
    _topic = null;
    _forceRefreshInitial = forceRefresh;
    return loadInitialComicPage(
      beforeFetch: () async {
        _topic = await _repository.loadTopic(
          widget.pathWord,
          forceRefresh: forceRefresh,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final gridDelegate = comicGridDelegate(
      ScreenLayout.cardExtent(screenWidth),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _topic?.title ?? l10n.copyTopicComics,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      floatingActionButton: showBackToTop
          ? BackToTopButton(onPressed: scrollComicListToTop)
          : null,
      body: listLoading
          ? _buildLoading(hp, gridDelegate)
          : RefreshIndicator(
              onRefresh: () => _load(forceRefresh: true),
              child: NotificationListener<ScrollNotification>(
                onNotification: handleComicListScroll,
                child: _buildContent(hp, gridDelegate),
              ),
            ),
    );
  }

  Widget _buildLoading(
    double hp,
    SliverGridDelegateWithMaxCrossAxisExtent gridDelegate,
  ) {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hp, 12, hp, 12),
          sliver: const SliverToBoxAdapter(child: _CopyTopicHeaderSkeleton()),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(hp, 0, hp, 0),
          sliver: SliverGrid(
            gridDelegate: gridDelegate,
            delegate: SliverChildBuilderDelegate(
              (_, _) => const ComicCardSkeleton(),
              childCount: _pageSize,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildContent(
    double hp,
    SliverGridDelegateWithMaxCrossAxisExtent gridDelegate,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return CustomScrollView(
      controller: listScrollController,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (listError != null && _topic == null && rawComics.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: ErrorRetryView(message: listError, onRetry: _load),
          )
        else ...[
          if (_topic != null)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(hp, 12, hp, 12),
              sliver: SliverToBoxAdapter(
                child: _CopyTopicHeader(topic: _topic!),
              ),
            ),
          if (rawComics.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Text(l10n.noContent)),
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
              padding: EdgeInsets.fromLTRB(hp, 0, hp, 0),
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
      ],
    );
  }
}

class _CopyTopicHeader extends StatelessWidget {
  final MangaTopic topic;

  const _CopyTopicHeader({required this.topic});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(aspectRatio: 3.72, child: CoverImage(url: topic.cover)),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  topic.title,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                if (topic.period.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    topic.period,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
                if (topic.brief.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    topic.brief,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyTopicHeaderSkeleton extends StatelessWidget {
  const _CopyTopicHeaderSkeleton();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 3.72,
            child: ColoredBox(color: cs.surfaceContainerHighest),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.72,
                  child: SizedBox(
                    height: 18,
                    child: ColoredBox(color: cs.surfaceContainerHighest),
                  ),
                ),
                const SizedBox(height: 8),
                FractionallySizedBox(
                  widthFactor: 0.32,
                  child: SizedBox(
                    height: 14,
                    child: ColoredBox(color: cs.surfaceContainerHighest),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
