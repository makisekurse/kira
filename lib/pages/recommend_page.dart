import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../utils/screen_layout.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_filter_widgets.dart';
import '../widgets/comic_paged_list_mixin.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import 'home_page.dart';

/// 推荐漫画完整列表页
class RecommendPage extends StatefulWidget {
  const RecommendPage({super.key});

  @override
  State<RecommendPage> createState() => _RecommendPageState();
}

class _RecommendPageState extends State<RecommendPage>
    with ComicPagedListMixin<RecommendPage> {
  final _api = ApiClient();

  @override
  ApiClient? get filterApi => _api;

  @override
  String get filterPreferredSource => 'hot';

  @override
  String get filterScope => 'recommend';

  @override
  String get listLogSourcePrefix => 'recommend_page';

  // 推荐接口不返回 total：total 为 null，以「某页返回空列表」作为到底标志。
  @override
  Future<({List<Comic> list, int? total})> fetchComicPage(int offset) async {
    final data = await _api.manga.getRecommendations(limit: 21, offset: offset);
    return (list: data, total: null);
  }

  @override
  void initState() {
    super.initState();
    initComicPagedList();
    loadInitialComicPage(resetBeforeFetch: false);
  }

  @override
  void dispose() {
    disposeComicPagedList();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final screenWidth = MediaQuery.of(context).size.width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final gridDelegate = comicGridDelegate(
      ScreenLayout.cardExtent(screenWidth),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.hotRecommend)),
      floatingActionButton: showBackToTop
          ? BackToTopButton(onPressed: scrollComicListToTop)
          : null,
      body: listError != null && rawComics.isEmpty
          ? ErrorRetryView(
              message: listError,
              onRetry: () => loadInitialComicPage(resetBeforeFetch: false),
            )
          : listLoading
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
                  if (rawComics.isNotEmpty && visibleComics.isEmpty)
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
                      cardBuilder: (comic, heroTagBase) => ComicCard(
                        comic: comic,
                        heroTagBase: heroTagBase,
                        onTap: () => openComicDetail(comic, heroTagBase),
                      ),
                    ),
                    if (!listLoading &&
                        visibleComics.isNotEmpty &&
                        hasMorePages)
                      SliverToBoxAdapter(
                        child: LoadMoreFooter(
                          loading: loadingMore,
                          onPressed: loadMoreComicPage,
                          label: l10n.loadMore,
                          detail: loadMoreError,
                          horizontalPadding: hp,
                        ),
                      ),
                  ],
                  const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
                ],
              ),
            ),
    );
  }
}
