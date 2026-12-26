import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/comic.dart' hide Theme;
import '../../models/general_settings.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../routing/app_router.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/comic_content_filter.dart';
import '../../utils/pica_id.dart';
import '../../widgets/back_to_top_button.dart';
import '../../widgets/comic_card_skeleton.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/load_more_footer.dart';
import '../home_page.dart' show ComicCard;

/// 哔咔路由名称（供网络页、首页状态条与账号页共享）。
String picaRouteShortLabel(AppLocalizations l10n, PicaApiRoute route) =>
    switch (route) {
      PicaApiRoute.go2778 => 'go2778',
      PicaApiRoute.picacomic => 'picacomic',
      PicaApiRoute.custom => l10n.picaRouteCustom,
    };

String picaQualityLabel(AppLocalizations l10n, PicaImageQuality quality) =>
    switch (quality) {
      PicaImageQuality.original => l10n.picaQualityOriginal,
      PicaImageQuality.high => l10n.picaQualityHigh,
      PicaImageQuality.medium => l10n.picaQualityMedium,
      PicaImageQuality.low => l10n.picaQualityLow,
    };

String picaSortLabel(AppLocalizations l10n, PicaSortType sort) =>
    switch (sort) {
      PicaSortType.dd => l10n.picaSortNewest,
      PicaSortType.da => l10n.picaSortOldest,
      PicaSortType.ld => l10n.picaSortMostLiked,
      PicaSortType.vd => l10n.picaSortMostViewed,
    };

String picaPeriodLabel(AppLocalizations l10n, PicaLeaderboardPeriod period) =>
    switch (period) {
      PicaLeaderboardPeriod.h24 => l10n.picaLeaderboardH24,
      PicaLeaderboardPeriod.d7 => l10n.picaLeaderboardD7,
      PicaLeaderboardPeriod.d30 => l10n.picaLeaderboardD30,
    };

String? picaEpisodeSummary(PicaComicSummary item) {
  if (item.epsCount > 0 && item.pagesCount > 0) {
    return '${item.epsCount} 话 · ${item.pagesCount} 页';
  }
  if (item.epsCount > 0) return '${item.epsCount} 话';
  if (item.pagesCount > 0) return '${item.pagesCount} 页';
  return null;
}

void openPicaComicDetail(
  BuildContext context,
  PicaComicSummary comic, {
  String? heroTagBase,
}) {
  final pathWord = PicaId.comicPathWord(comic.id);
  if (pathWord.isEmpty) return;
  final route = PicaSettings().effectiveImageRoute;
  context.pushNamed(
    AppRoutes.comicDetail,
    pathParameters: {'pathWord': pathWord},
    extra: ComicDetailExtra(
      initialComic: comic.toKiraComic(route),
      heroTagBase: heroTagBase,
    ),
  );
}

/// 哔咔未登录时的统一引导卡片。
class PicaLoginPromptView extends StatelessWidget {
  const PicaLoginPromptView({super.key, this.onAfterLogin});

  final VoidCallback? onAfterLogin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final pica = PicaSettings();

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Card(
            color: cs.surfaceBright,
            shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgR),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: AppRadius.lgR,
                    ),
                    child: Icon(
                      Icons.lock_person_outlined,
                      size: AppIconSize.xl,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    l10n.picaLoginPromptTitle,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    l10n.picaLoginPromptDesc,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    alignment: WrapAlignment.center,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.dns_outlined, size: 16),
                        label: Text(picaRouteShortLabel(l10n, pica.apiRoute)),
                        visualDensity: VisualDensity.compact,
                      ),
                      Chip(
                        avatar: const Icon(Icons.hd_outlined, size: 16),
                        label: Text(picaQualityLabel(l10n, pica.imageQuality)),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  FilledButton.icon(
                    onPressed: () async {
                      await context.pushNamed(AppRoutes.picaAccount);
                      if (PicaSettings().isLoggedIn) {
                        onAfterLogin?.call();
                      }
                    },
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: Text(l10n.picaLoginAction),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 哔咔 4 档排序横向胶囊行。
class PicaSortChipsRow extends StatelessWidget {
  const PicaSortChipsRow({
    super.key,
    required this.selected,
    required this.onSelected,
    this.trailing,
  });

  final PicaSortType selected;
  final ValueChanged<PicaSortType> onSelected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final sort in PicaSortType.values) ...[
                  ChoiceChip(
                    label: Text(picaSortLabel(l10n, sort)),
                    selected: selected == sort,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (_) {
                      if (sort != selected) onSelected(sort);
                    },
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
              ],
            ),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: AppSpacing.xs),
          trailing!,
        ],
      ],
    );
  }
}

/// 哔咔页面统一悬浮「返回顶部」按钮，仅订阅局部 [ValueListenable] 避免触发整页重建。
class PicaBackToTopOverlay extends StatelessWidget {
  const PicaBackToTopOverlay({
    super.key,
    required this.scrollController,
    required this.visible,
    this.bottom = 84,
  });

  final ScrollController scrollController;
  final ValueListenable<bool> visible;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (_, show, _) {
        if (!show) return const SizedBox.shrink();
        return Positioned(
          right: AppSpacing.lg,
          bottom: bottom,
          child: BackToTopButton(
            onPressed: () {
              if (scrollController.hasClients) {
                unawaited(
                  scrollController.animateTo(
                    0,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                  ),
                );
              }
            },
          ),
        );
      },
    );
  }
}

/// 哔咔网格展示 Sliver（复用已缓存的 [Comic] 映射结果，避免滚动时重复构造对象树）。
class PicaComicGridSliver extends StatelessWidget {
  const PicaComicGridSliver({
    super.key,
    required this.items,
    required this.comics,
    required this.horizontalPadding,
    required this.cardExtent,
    required this.heroScope,
    this.loadingMore = false,
    this.skeletonCount = 6,
    this.topPadding = 8,
    this.gridDelegate,
    this.itemWrapper,
  });

  final List<PicaComicSummary> items;
  final List<Comic> comics;
  final double horizontalPadding;
  final double cardExtent;
  final String heroScope;
  final bool loadingMore;
  final int skeletonCount;
  final double topPadding;
  final SliverGridDelegate? gridDelegate;
  final Widget Function(BuildContext context, int index, Widget card)?
  itemWrapper;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding,
        horizontalPadding,
        0,
      ),
      sliver: SliverGrid(
        delegate: SliverChildBuilderDelegate((context, i) {
          if (i >= items.length) {
            return const ComicCardSkeleton();
          }
          final item = items[i];
          final comic = comics[i];
          final heroBase = ComicHeroTags.base(
            scope: heroScope,
            pathWord: comic.pathWord,
            index: i,
          );
          final card = ComicCard(
            comic: comic,
            heroTagBase: heroBase,
            onTap: () =>
                openPicaComicDetail(context, item, heroTagBase: heroBase),
          );
          return itemWrapper?.call(context, i, card) ?? card;
        }, childCount: items.length + (loadingMore ? skeletonCount : 0)),
        gridDelegate:
            gridDelegate ??
            SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: cardExtent,
              childAspectRatio: 0.55,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
            ),
      ),
    );
  }
}

Widget buildPicaLoadMoreSliver(
  BuildContext context, {
  required bool loadingMore,
  required VoidCallback onLoadMore,
  required String? loadMoreError,
  required int page,
  required int totalPages,
  required double horizontalPadding,
}) {
  final l10n = AppLocalizations.of(context)!;
  return SliverToBoxAdapter(
    child: LoadMoreFooter(
      loading: loadingMore,
      onPressed: onLoadMore,
      label: loadMoreError != null
          ? l10n.retryButton
          : l10n.loadMoreProgress(page, totalPages),
      detail: loadMoreError,
      horizontalPadding: horizontalPadding,
    ),
  );
}

/// 哔咔漫画分页返回类型别名。
typedef PicaComicPage = PicaPagedResult<PicaComicSummary>;

/// 哔咔分页列表公共状态与过滤/补页/对象缓存 Mixin（供发现、分类列表与搜索共用）。
mixin PicaPagedListMixin<T extends StatefulWidget> on State<T> {
  final PicaApi picaApi = PicaApi();
  final PicaSettings picaSettings = PicaSettings();
  final GeneralSettings generalSettings = GeneralSettings();
  final ScrollController scrollController = ScrollController();
  final ValueNotifier<bool> canScrollUp = ValueNotifier<bool>(false);

  List<PicaComicSummary> rawItems = [];
  List<PicaComicSummary> visibleItems = const [];
  bool loadingMore = false;
  String? loadError;
  String? loadMoreError;
  int page = 1;
  int totalPages = 1;
  int requestEpoch = 0;

  bool _wasLoggedIn = false;
  String _lastToken = '';
  List<PicaComicSummary>? _cachedComicSource;
  PicaApiRoute? _cachedComicRoute;
  List<Comic> _cachedComics = const [];

  bool get supportsPicaPaging => true;
  bool get hasMorePages => supportsPicaPaging && page < totalPages;
  Set<String> get exemptPicaCategories => const {};
  Set<String> get exemptPicaTags => const {};

  void onPicaSessionLogin();
  void onPicaSessionLogout();

  void initPicaPaging() {
    _wasLoggedIn = picaSettings.isLoggedIn;
    _lastToken = picaSettings.token;
    picaSettings.addListener(_handlePicaSettingsChanged);
    generalSettings.addListener(_handlePicaSettingsChanged);
  }

  void disposePicaPaging() {
    picaSettings.removeListener(_handlePicaSettingsChanged);
    generalSettings.removeListener(_handlePicaSettingsChanged);
    scrollController.dispose();
    canScrollUp.dispose();
  }

  void _handlePicaSettingsChanged() {
    if (!mounted) return;
    final loggedIn = picaSettings.isLoggedIn;
    final token = picaSettings.token;
    final sessionChanged = loggedIn != _wasLoggedIn || token != _lastToken;
    _wasLoggedIn = loggedIn;
    _lastToken = token;
    if (sessionChanged) {
      if (loggedIn) {
        onPicaSessionLogin();
      } else {
        ++requestEpoch;
        onPicaSessionLogout();
      }
      return;
    }
    setState(recomputeVisiblePicaItems);
  }

  void resetPicaListFields() {
    rawItems = [];
    visibleItems = const [];
    loadingMore = false;
    loadError = null;
    loadMoreError = null;
    page = 1;
    totalPages = 1;
  }

  void appendUniquePicaRaw(Iterable<PicaComicSummary> incoming) {
    final existing = {for (final item in rawItems) item.id};
    for (final item in incoming) {
      if (existing.add(item.id)) rawItems.add(item);
    }
  }

  void recomputeVisiblePicaItems() {
    visibleItems = ComicContentFilter.filterPicaComics(
      rawItems,
      settings: generalSettings,
      picaSettings: picaSettings,
      exemptCategories: exemptPicaCategories,
      exemptTags: exemptPicaTags,
    ).visible;
  }

  /// 按当前可见列表与图片线路缓存 [Comic] 映射，避免滚动和重建重复执行 `toKiraComic`。
  List<Comic> resolveKiraComics(PicaApiRoute route) {
    if (identical(_cachedComicSource, visibleItems) &&
        _cachedComicRoute == route) {
      return _cachedComics;
    }
    _cachedComicSource = visibleItems;
    _cachedComicRoute = route;
    return _cachedComics = [
      for (final item in visibleItems) item.toKiraComic(route),
    ];
  }

  Future<void> autoFillPicaPages(
    int epoch,
    Future<PicaComicPage> Function(int nextPage) fetchPage, {
    required String logSource,
  }) async {
    if (!supportsPicaPaging) return;
    var used = 0;
    while (used < ComicContentFilter.maxAutoFillPages &&
        hasMorePages &&
        visibleItems.length < ComicContentFilter.minInitialVisibleCount) {
      used++;
      try {
        final next = await fetchPage(page + 1);
        if (!mounted || epoch != requestEpoch) return;
        setState(() {
          appendUniquePicaRaw(next.items);
          page = next.page;
          totalPages = next.totalPages;
          recomputeVisiblePicaItems();
        });
        if (next.items.isEmpty) break;
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: logSource,
          ),
        );
        break;
      }
    }
  }

  Future<void> loadMorePicaPage(
    Future<PicaComicPage> Function(int nextPage) fetchPage, {
    required String logSource,
    required bool canLoad,
  }) async {
    if (!supportsPicaPaging || !canLoad || loadingMore || !hasMorePages) return;
    final epoch = requestEpoch;
    setState(() {
      loadingMore = true;
      loadMoreError = null;
    });
    try {
      final res = await fetchPage(page + 1);
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        appendUniquePicaRaw(res.items);
        page = res.page;
        totalPages = res.totalPages;
        recomputeVisiblePicaItems();
        loadingMore = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: logSource,
        ),
      );
      if (!mounted || epoch != requestEpoch) return;
      setState(() {
        loadingMore = false;
        loadMoreError = e.toString();
      });
    }
  }
}
