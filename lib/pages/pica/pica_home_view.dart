import 'dart:async';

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
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/comic_content_filter.dart';
import '../../utils/cover_brightness_filter.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/branch_bottom_slack.dart';
import '../../widgets/comic_filter_widgets.dart';
import '../../widgets/comic_hero_tags.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/section_header.dart';
import '../home_page.dart' show ComicCard;
import 'pica_ui_helpers.dart';

/// 首页切到「哔咔」源时的内容视图：排行榜 + 随机本子 + 分类广场。
class PicaHomeView extends StatefulWidget {
  const PicaHomeView({super.key});

  @override
  State<PicaHomeView> createState() => _PicaHomeViewState();
}

class _PicaHomeViewState extends State<PicaHomeView> {
  final _api = PicaApi();
  final _pica = PicaSettings();
  final _general = GeneralSettings();

  PicaLeaderboardPeriod _period = PicaLeaderboardPeriod.h24;
  List<PicaComicSummary> _leaderboard = const [];
  List<PicaComicSummary> _random = const [];
  List<PicaCategory> _categories = const [];
  bool _loading = true;
  bool _loadingLeaderboard = false;
  bool _loadingRandom = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pica.addListener(_onSettingsChanged);
    _general.addListener(_onSettingsChanged);
    if (_pica.isLoggedIn) {
      unawaited(_api.ensureDailyPunchIn());
      unawaited(_loadAll());
    } else {
      _loading = false;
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
    setState(() {});
  }

  Future<void> _loadAll({bool forceRefresh = false}) async {
    if (!_pica.isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      if (_leaderboard.isEmpty && _categories.isEmpty) _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        _api.getLeaderboard(_period),
        _api.getRandomComics(),
        _api.getCategories(forceRefresh: forceRefresh),
      ]);
      if (!mounted) return;
      setState(() {
        _leaderboard = results[0] as List<PicaComicSummary>;
        _random = results[1] as List<PicaComicSummary>;
        _categories = results[2] as List<PicaCategory>;
        _loading = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_home.load_all',
        ),
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _switchPeriod(PicaLeaderboardPeriod next) async {
    if (next == _period || _loadingLeaderboard) return;
    setState(() {
      _period = next;
      _loadingLeaderboard = true;
    });
    try {
      final list = await _api.getLeaderboard(next);
      if (!mounted || _period != next) return;
      setState(() {
        _leaderboard = list;
        _loadingLeaderboard = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_home.leaderboard',
        ),
      );
      if (mounted) setState(() => _loadingLeaderboard = false);
    }
  }

  Future<void> _refreshRandom() async {
    if (_loadingRandom) return;
    setState(() => _loadingRandom = true);
    try {
      final list = await _api.getRandomComics();
      if (!mounted) return;
      setState(() {
        _random = list;
        _loadingRandom = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_home.random',
        ),
      );
      if (mounted) setState(() => _loadingRandom = false);
    }
  }

  Widget _buildStatusBar(AppLocalizations l10n, ColorScheme cs, TextTheme tt) {
    final profile = _pica.profile;
    final punched = profile?.isPunched == true;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        children: [
          ActionChip(
            avatar: Icon(
              punched
                  ? Icons.check_circle_outline_rounded
                  : Icons.event_available_rounded,
              size: 16,
              color: punched ? cs.primary : cs.onSurfaceVariant,
            ),
            label: Text(
              profile != null && profile.level > 0
                  ? 'Lv.${profile.level} · ${punched ? l10n.picaPunchedToday : l10n.picaPunchIn}'
                  : (punched ? l10n.picaPunchedToday : l10n.picaAccountTitle),
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () => context.pushNamed(AppRoutes.picaAccount),
          ),
          const SizedBox(width: AppSpacing.xs),
          ActionChip(
            avatar: const Icon(Icons.dns_outlined, size: 15),
            label: Text(
              '${picaRouteShortLabel(l10n, _pica.apiRoute)} · ${picaQualityLabel(l10n, _pica.imageQuality)}',
            ),
            visualDensity: VisualDensity.compact,
            onPressed: () => context.pushNamed(AppRoutes.picaAccount),
          ),
          const Spacer(),
          IconButton(
            tooltip: l10n.comicFilterTitle,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.filter_alt_outlined),
            onPressed: () => unawaited(showComicFilterSheet(context)),
          ),
        ],
      ),
    );
  }

  Widget _buildHorizontalStrip(
    List<PicaComicSummary> items, {
    required String scope,
  }) {
    final route = _pica.effectiveImageRoute;
    final filtered = ComicContentFilter.filterPicaComics(
      items,
      settings: _general,
      picaSettings: _pica,
    ).visible;
    if (filtered.isEmpty) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: 214,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: filtered.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final item = filtered[i];
          final comic = item.toKiraComic(route);
          final heroBase = ComicHeroTags.base(
            scope: scope,
            pathWord: comic.pathWord,
            index: i,
          );
          return SizedBox(
            width: 112,
            child: ComicCard(
              comic: comic,
              heroTagBase: heroBase,
              onTap: () =>
                  openPicaComicDetail(context, item, heroTagBase: heroBase),
            ),
          );
        },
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

    if (!_pica.isLoggedIn) {
      return PicaLoginPromptView(
        onAfterLogin: () {
          unawaited(_api.ensureDailyPunchIn());
          unawaited(_loadAll(forceRefresh: true));
        },
      );
    }

    if (_loading) {
      return const Center(child: ExpressiveLoadingIndicator());
    }

    if (_error != null && _leaderboard.isEmpty && _categories.isEmpty) {
      return ErrorRetryView(
        message: _error,
        onRetry: () => unawaited(_loadAll(forceRefresh: true)),
      );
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
            child: SizedBox(height: MediaQuery.paddingOf(context).top + 8),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: hp),
              child: _buildStatusBar(l10n, cs, tt),
            ),
          ),
          // ── 排行榜 ──
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.xs,
                hp,
                AppSpacing.sm,
              ),
              child: SectionHeader(
                icon: Icons.leaderboard_rounded,
                title: l10n.picaLeaderboardTitle,
                trailing: Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    for (final p in PicaLeaderboardPeriod.values)
                      ChoiceChip(
                        label: Text(picaPeriodLabel(l10n, p)),
                        selected: _period == p,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) => unawaited(_switchPeriod(p)),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: hp),
              child: _loadingLeaderboard
                  ? const SizedBox(
                      height: 214,
                      child: Center(child: ExpressiveLoadingIndicator()),
                    )
                  : _buildHorizontalStrip(
                      _leaderboard,
                      scope: 'pica-rank-${_period.apiValue}',
                    ),
            ),
          ),
          // ── 随机本子 ──
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.lg,
                hp,
                AppSpacing.sm,
              ),
              child: SectionHeader(
                icon: Icons.casino_outlined,
                title: l10n.picaRandomTitle,
                trailing: TextButton.icon(
                  onPressed: _loadingRandom ? null : _refreshRandom,
                  icon: _loadingRandom
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(l10n.picaRandomRefresh),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: hp),
              child: _buildHorizontalStrip(_random, scope: 'pica-random'),
            ),
          ),
          // ── 分类广场 ──
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.lg,
                hp,
                AppSpacing.sm,
              ),
              child: SectionHeader(
                icon: Icons.grid_view_rounded,
                title: l10n.picaCategorySquareTitle,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: hp),
            sliver: SliverGrid(
              delegate: SliverChildBuilderDelegate((context, i) {
                final title = visibleCategories[i];
                final thumbUrl = categoryThumbMap[title] ?? '';
                return Card(
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(borderRadius: AppRadius.mdR),
                  child: InkWell(
                    onTap: () => context.pushNamed(
                      AppRoutes.picaComicList,
                      extra: PicaComicListExtra(title: title, category: title),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: thumbUrl.isNotEmpty
                              ? CoverBrightnessFilter(
                                  child: CoverImage(
                                    url: thumbUrl,
                                    placeholder: ColoredBox(
                                      color: cs.surfaceContainerHighest,
                                    ),
                                    errorWidget: Container(
                                      color: cs.surfaceContainerHighest,
                                      child: Icon(
                                        Icons.category_outlined,
                                        size: AppIconSize.lg,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  color: cs.surfaceContainerHighest,
                                  child: Icon(
                                    Icons.category_outlined,
                                    size: AppIconSize.lg,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs,
                            vertical: AppSpacing.xs,
                          ),
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: tt.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }, childCount: visibleCategories.length),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 120,
                childAspectRatio: 0.85,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
            ),
          ),
          const SliverToBoxAdapter(child: BranchBottomSlack(extra: 88)),
        ],
      ),
    );
  }
}
