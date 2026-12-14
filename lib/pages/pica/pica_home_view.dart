import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/general_settings.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../routing/app_router.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/comic_content_filter.dart';
import '../../utils/cover_brightness_filter.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_card_surface.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/filter_chip_row.dart';
import '../../widgets/section_header.dart';
import '../home_page.dart' show ComicCard;
import 'pica_comic_list_page.dart';
import 'pica_ui_helpers.dart';

/// 首页切到「哔咔」源时的内容视图：排行榜 + 随机本子 + 分类广场。
///
/// 顶部视觉、卡片比例与宽屏自适应均对齐主站热辣/拷贝首页；
/// 三个板块各自独立异步加载并走内存缓存，任一板块异常不会拖垮整页。
class PicaHomeView extends StatefulWidget {
  const PicaHomeView({super.key});

  @override
  State<PicaHomeView> createState() => _PicaHomeViewState();
}

class _PicaHomeViewState extends State<PicaHomeView> {
  static const _hp = 16.0;
  static const _cardBaseExtent = 112.0;
  static const _cardWideExtent = 150.0;
  static const _cardAspectRatio = 0.55;
  static const _cardSpacing = 12.0;

  final _api = PicaApi();
  final _pica = PicaSettings();
  final _general = GeneralSettings();

  PicaLeaderboardPeriod _period = PicaLeaderboardPeriod.h24;
  List<PicaComicSummary> _leaderboard = const [];
  List<PicaComicSummary> _random = const [];
  List<PicaCategory> _categories = const [];

  bool _refreshing = false;
  bool _loadingLeaderboard = false;
  bool _loadingRandom = false;
  bool _loadingCategories = false;

  String? _leaderboardError;
  String? _randomError;
  String? _categoriesError;

  int _leaderboardEpoch = 0;
  int _randomEpoch = 0;
  int _categoriesEpoch = 0;
  late bool _wasLoggedIn;
  late String _lastToken;

  bool get _hasAnyData =>
      _leaderboard.isNotEmpty || _random.isNotEmpty || _categories.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _wasLoggedIn = _pica.isLoggedIn;
    _lastToken = _pica.token;
    _pica.addListener(_onSettingsChanged);
    _general.addListener(_onSettingsChanged);
    if (_pica.isLoggedIn) {
      _hydrateFromCache();
      unawaited(_api.ensureDailyPunchIn());
      unawaited(_loadMissingSections());
    }
  }

  @override
  void dispose() {
    _pica.removeListener(_onSettingsChanged);
    _general.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    final loggedIn = _pica.isLoggedIn;
    final token = _pica.token;
    final sessionChanged = loggedIn != _wasLoggedIn || token != _lastToken;
    _wasLoggedIn = loggedIn;
    _lastToken = token;
    if (sessionChanged) {
      if (loggedIn) {
        _hydrateFromCache();
        unawaited(_api.ensureDailyPunchIn());
        unawaited(_loadAll(forceRefresh: !_hasAnyData));
      } else {
        ++_leaderboardEpoch;
        ++_randomEpoch;
        ++_categoriesEpoch;
        setState(() {
          _leaderboard = const [];
          _random = const [];
          _categories = const [];
          _loadingLeaderboard = false;
          _loadingRandom = false;
          _loadingCategories = false;
          _leaderboardError = null;
          _randomError = null;
          _categoriesError = null;
          _refreshing = false;
        });
      }
      return;
    }
    setState(() {});
  }

  void _hydrateFromCache() {
    final cachedRank = _api.cachedLeaderboard(_period);
    if (cachedRank != null) _leaderboard = List.of(cachedRank);
    final cachedRandom = _api.cachedRandomComics;
    if (cachedRandom != null) _random = List.of(cachedRandom);
    final cachedCats = _api.cachedCategories;
    if (cachedCats != null) _categories = List.of(cachedCats);
  }

  Future<void> _loadMissingSections() async {
    if (!_pica.isLoggedIn) return;
    final tasks = <Future<void>>[];
    if (_leaderboard.isEmpty) tasks.add(_loadLeaderboard(_period));
    if (_random.isEmpty) tasks.add(_loadRandom());
    if (_categories.isEmpty) tasks.add(_loadCategories());
    if (tasks.isEmpty) return;
    await Future.wait(tasks);
  }

  Future<void> _loadAll({bool forceRefresh = false}) async {
    if (!_pica.isLoggedIn) return;
    if (forceRefresh && _hasAnyData && mounted) {
      setState(() => _refreshing = true);
    }
    try {
      await Future.wait([
        _loadLeaderboard(_period, forceRefresh: forceRefresh),
        _loadRandom(forceRefresh: forceRefresh),
        _loadCategories(forceRefresh: forceRefresh),
      ]);
    } finally {
      if (mounted && _refreshing) {
        setState(() => _refreshing = false);
      }
    }
  }

  Future<void> _loadLeaderboard(
    PicaLeaderboardPeriod period, {
    bool forceRefresh = false,
  }) async {
    if (!_pica.isLoggedIn) return;
    final epoch = ++_leaderboardEpoch;
    if (mounted) {
      setState(() {
        _loadingLeaderboard = true;
        _leaderboardError = null;
      });
    }
    try {
      final list = await _api.getLeaderboard(
        period,
        forceRefresh: forceRefresh,
      );
      if (!mounted || epoch != _leaderboardEpoch || _period != period) return;
      setState(() {
        _leaderboard = List.of(list);
        _loadingLeaderboard = false;
        _leaderboardError = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_home.leaderboard',
        ),
      );
      if (!mounted || epoch != _leaderboardEpoch || _period != period) return;
      setState(() {
        _loadingLeaderboard = false;
        _leaderboardError = e.toString();
      });
    }
  }

  Future<void> _loadRandom({bool forceRefresh = false}) async {
    if (!_pica.isLoggedIn) return;
    final epoch = ++_randomEpoch;
    if (mounted) {
      setState(() {
        _loadingRandom = true;
        _randomError = null;
      });
    }
    try {
      final list = await _api.getRandomComics(forceRefresh: forceRefresh);
      if (!mounted || epoch != _randomEpoch) return;
      setState(() {
        _random = List.of(list);
        _loadingRandom = false;
        _randomError = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_home.random',
        ),
      );
      if (!mounted || epoch != _randomEpoch) return;
      setState(() {
        _loadingRandom = false;
        _randomError = e.toString();
      });
    }
  }

  Future<void> _loadCategories({bool forceRefresh = false}) async {
    if (!_pica.isLoggedIn) return;
    final epoch = ++_categoriesEpoch;
    if (mounted) {
      setState(() {
        _loadingCategories = true;
        _categoriesError = null;
      });
    }
    try {
      final list = await _api.getCategories(forceRefresh: forceRefresh);
      if (!mounted || epoch != _categoriesEpoch) return;
      setState(() {
        _categories = List.of(list);
        _loadingCategories = false;
        _categoriesError = null;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_home.categories',
        ),
      );
      if (!mounted || epoch != _categoriesEpoch) return;
      setState(() {
        _loadingCategories = false;
        _categoriesError = e.toString();
      });
    }
  }

  void _switchPeriod(PicaLeaderboardPeriod next) {
    if (next == _period) return;
    final cached = _api.cachedLeaderboard(next);
    setState(() {
      _period = next;
      _leaderboardError = null;
      if (cached != null) {
        _leaderboard = List.of(cached);
        _loadingLeaderboard = false;
      } else {
        _leaderboard = const [];
      }
    });
    if (cached == null) {
      unawaited(_loadLeaderboard(next));
    }
  }

  void _openFullLeaderboard() {
    context.pushNamed(
      AppRoutes.picaComicList,
      extra: PicaComicListExtra(
        mode: PicaComicListMode.leaderboard,
        initialPeriod: _period,
      ),
    );
  }

  void _openFullRandom() {
    context.pushNamed(
      AppRoutes.picaComicList,
      extra: const PicaComicListExtra(mode: PicaComicListMode.random),
    );
  }

  static double _cardMaxExtent(double availableWidth) =>
      availableWidth >= 720 ? _cardWideExtent : _cardBaseExtent;

  static double _gridCardWidth(double availableWidth) {
    final extent = _cardMaxExtent(availableWidth);
    final columns = math.max(
      1,
      (availableWidth / (extent + _cardSpacing)).ceil(),
    );
    final usable = math.max(0.0, availableWidth - _cardSpacing * (columns - 1));
    return usable / columns;
  }

  Widget _buildHorizontalStrip(
    List<PicaComicSummary> items, {
    required String scope,
    required bool loading,
    required String? error,
    required VoidCallback onRetry,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final route = _pica.effectiveImageRoute;
    final filtered = ComicContentFilter.filterPicaComics(
      items,
      settings: _general,
      picaSettings: _pica,
    ).visible;

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = math.max(1.0, constraints.maxWidth - _hp * 2);
        final cardWidth = _gridCardWidth(contentWidth);
        final cardHeight = cardWidth / _cardAspectRatio;

        if (loading && filtered.isEmpty) {
          return SizedBox(
            height: cardHeight,
            child: const Center(child: ExpressiveLoadingIndicator()),
          );
        }

        if (filtered.isEmpty) {
          if (error != null) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: _hp),
              child: InlineRetryNotice(
                message: l10n.picaSectionLoadFailed,
                detail: error,
                onRetry: onRetry,
              ),
            );
          }
          return const SizedBox.shrink();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _hp),
                child: InlineRetryNotice(
                  message: l10n.picaSectionLoadFailed,
                  detail: error,
                  onRetry: onRetry,
                ),
              ),
            SizedBox(
              height: cardHeight,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: _hp),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(width: _cardSpacing),
                itemBuilder: (context, i) {
                  final item = filtered[i];
                  final comic = item.toKiraComic(route);
                  final heroBase = ComicHeroTags.base(
                    scope: scope,
                    pathWord: comic.pathWord,
                    index: i,
                  );
                  return SizedBox(
                    width: cardWidth,
                    child: ComicCard(
                      comic: comic,
                      heroTagBase: heroBase,
                      onTap: () => openPicaComicDetail(
                        context,
                        item,
                        heroTagBase: heroBase,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;

    if (!_pica.isLoggedIn) {
      return PicaLoginPromptView(
        onAfterLogin: () {
          unawaited(_api.ensureDailyPunchIn());
          unawaited(_loadAll(forceRefresh: true));
        },
      );
    }

    final initialLoading =
        !_hasAnyData &&
        _loadingLeaderboard &&
        _loadingRandom &&
        _loadingCategories;
    if (initialLoading) {
      return const Center(child: ExpressiveLoadingIndicator());
    }

    final route = _pica.effectiveImageRoute;
    final categoryThumbMap = <String, String>{
      for (final c in _categories)
        if (c.title.isNotEmpty) c.title: c.thumb.resolveUrl(route),
    };
    final visibleCategories = <String>[
      for (final title in kPicaBuiltInCategories)
        if (!_pica.isCategoryHidden(title) && !_pica.isCategoryBlocked(title))
          title,
      for (final c in _categories)
        if (!kPicaBuiltInCategories.contains(c.title) &&
            !_pica.isCategoryHidden(c.title) &&
            !_pica.isCategoryBlocked(c.title))
          c.title,
    ];

    return RefreshIndicator(
      onRefresh: () => _loadAll(forceRefresh: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).top),
          ),
          if (_refreshing)
            const SliverToBoxAdapter(
              child: LinearProgressIndicator(minHeight: 2),
            ),
          // ── 排行榜 ──
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(_hp, AppSpacing.sm, _hp, 0),
              child: SectionHeader(
                key: const ValueKey('pica-home-leaderboard-header'),
                icon: Icons.leaderboard_rounded,
                title: l10n.picaLeaderboardTitle,
                onTap: _openFullLeaderboard,
                onMore: _openFullLeaderboard,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                _hp,
                AppSpacing.xs,
                _hp,
                AppSpacing.sm,
              ),
              child: FilterChipRow(
                wrap: true,
                options: [
                  for (final p in PicaLeaderboardPeriod.values)
                    FilterChipOption(
                      label: picaPeriodLabel(l10n, p),
                      value: p.apiValue,
                      selected: _period == p,
                    ),
                ],
                onTap: (option) {
                  final period = PicaLeaderboardPeriod.values.firstWhere(
                    (p) => p.apiValue == option.value,
                    orElse: () => PicaLeaderboardPeriod.h24,
                  );
                  _switchPeriod(period);
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _buildHorizontalStrip(
              _leaderboard,
              scope: 'pica-rank-${_period.apiValue}',
              loading: _loadingLeaderboard,
              error: _leaderboardError,
              onRetry: () =>
                  unawaited(_loadLeaderboard(_period, forceRefresh: true)),
            ),
          ),
          // ── 随机本子 ──
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                _hp,
                AppSpacing.lg,
                _hp,
                AppSpacing.sm,
              ),
              child: SectionHeader(
                key: const ValueKey('pica-home-random-header'),
                icon: Icons.casino_outlined,
                title: l10n.picaRandomTitle,
                onTap: _openFullRandom,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('pica-home-random-refresh'),
                      onPressed: _loadingRandom
                          ? null
                          : () => unawaited(_loadRandom(forceRefresh: true)),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: _loadingRandom
                          ? const SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(l10n.picaRandomRefresh),
                    ),
                    TextButton(
                      key: const ValueKey('pica-home-random-more'),
                      onPressed: _openFullRandom,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                        ),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(l10n.moreButton),
                          const Icon(Icons.chevron_right, size: AppIconSize.md),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _buildHorizontalStrip(
              _random,
              scope: 'pica-random',
              loading: _loadingRandom,
              error: _randomError,
              onRetry: () => unawaited(_loadRandom(forceRefresh: true)),
            ),
          ),
          // ── 分类广场 ──
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                _hp,
                AppSpacing.lg,
                _hp,
                AppSpacing.sm,
              ),
              child: SectionHeader(
                icon: Icons.grid_view_rounded,
                title: l10n.picaCategorySquareTitle,
              ),
            ),
          ),
          if (_categoriesError != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _hp),
                child: InlineRetryNotice(
                  message: l10n.picaSectionLoadFailed,
                  detail: _categoriesError,
                  onRetry: () => unawaited(_loadCategories(forceRefresh: true)),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: _hp),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate((context, i) {
                final title = visibleCategories[i];
                final thumbUrl = categoryThumbMap[title] ?? '';
                return _PicaCategoryCard(
                  title: title,
                  thumbUrl: thumbUrl,
                  colorScheme: cs,
                  textTheme: tt,
                  onTap: () => context.pushNamed(
                    AppRoutes.picaComicList,
                    extra: PicaComicListExtra(title: title, category: title),
                  ),
                );
              }, childCount: visibleCategories.length),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: _cardMaxExtent(screenWidth),
                childAspectRatio: 0.85,
                mainAxisSpacing: _cardSpacing,
                crossAxisSpacing: _cardSpacing,
              ),
            ),
          ),
          const SliverToBoxAdapter(child: BranchBottomSlack(extra: 88)),
        ],
      ),
    );
  }
}

class _PicaCategoryCard extends StatelessWidget {
  const _PicaCategoryCard({
    required this.title,
    required this.thumbUrl,
    required this.colorScheme,
    required this.textTheme,
    required this.onTap,
  });

  final String title;
  final String thumbUrl;
  final ColorScheme colorScheme;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ComicCardSurface(
              child: thumbUrl.isNotEmpty
                  ? CoverBrightnessFilter(
                      child: CoverImage(
                        url: thumbUrl,
                        width: double.infinity,
                        height: double.infinity,
                        placeholder: ColoredBox(
                          color: colorScheme.surfaceContainerHighest,
                        ),
                        errorWidget: ColoredBox(
                          color: colorScheme.surfaceContainerHighest,
                          child: Icon(
                            Icons.category_outlined,
                            size: AppIconSize.lg,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ColoredBox(
                      color: colorScheme.surfaceContainerHighest,
                      child: Icon(
                        Icons.category_outlined,
                        size: AppIconSize.lg,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}
