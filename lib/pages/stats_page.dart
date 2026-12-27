import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api/hitokoto_api.dart';
import '../l10n/app_localizations.dart';
import '../models/novel_reading_progress.dart';
import '../models/pica_settings.dart';
import '../models/reader_settings.dart';
import '../models/user_manager.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/app_platform.dart';
import '../utils/app_storage.dart';
import '../utils/novel_reading_store.dart';
import '../utils/pica_id.dart';
import '../utils/reader_image_saver.dart';
import '../utils/reading_history.dart';
import '../utils/reading_stats.dart';
import '../utils/reading_stats_analytics.dart';
import '../utils/reading_stats_offline.dart';
import '../utils/screen_layout.dart';
import '../utils/share_origin.dart';
import '../utils/toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/app_sheet.dart';
import '../widgets/confetti_celebration.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/heatmap_grid.dart';
import '../widgets/offline_cover_thumbnail.dart';
import '../widgets/section_header.dart';
import '../widgets/settings_section.dart';
import '../widgets/shimmer_skeleton.dart';
import '../widgets/stats_clock_chart.dart';
import '../widgets/stats_radar_chart.dart';
import '../widgets/stats_ring_gauge.dart';
import '../widgets/stats_trend_chart.dart';

part 'stats/stats_activity_section.dart';
part 'stats/stats_digestion_card.dart';
part 'stats/stats_hero_card.dart';
part 'stats/stats_milestones_card.dart';
part 'stats/stats_onboarding_view.dart';
part 'stats/stats_rhythm_card.dart';
part 'stats/stats_settings_sheet.dart';
part 'stats/stats_share_sheet.dart';
part 'stats/stats_tags_section.dart';
part 'stats/stats_top_works_card.dart';

enum _ActivityViewMode { trend, heatmap }

enum _ActivityMetric { duration, primaryCount }

/// 阅读统计页（全三期重构版）。
///
/// 两态：
/// - 未开启：高保真示例预览 + 核心能力说明 + 本地隐私承诺 + 开启按钮；
///   开启时自动从本地漫画/轻小说阅读历史冷启动补数。
/// - 已开启：100% 离线本地分析（零自动网络请求），提供域/时间双维筛选、
///   Hero 仪表盘、趋势/热力图与当日账单下钻、常读作品与作者、题材双形态分析、
///   24h 作息画像、本地囤货清坑仪、静默里程碑徽章墙与隐私脱敏长图分享。
class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key});

  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  static const _seenMilestonesCacheKey = 'cache_stats_seen_milestones_v1';

  final _reader = ReaderSettings();
  final _user = UserManager();
  final _pica = PicaSettings();

  bool _loading = false;
  bool _initializing = false;
  String? _error;
  ReadingStatsSnapshot? _snapshot;
  OfflineStatsBundle _offlineBundle = OfflineStatsBundle.empty;

  StatsDomain _domain = StatsDomain.all;
  StatsRange _range = StatsRange.days30;
  bool _rangeUserPicked = false;
  bool _safeMode = false;

  _ActivityViewMode _activityView = _ActivityViewMode.trend;
  _ActivityMetric _activityMetric = _ActivityMetric.duration;
  int _heatmapWeeks = 26;
  String? _selectedHeatmapDay;
  int? _selectedTrendIndex;

  StatsTagSort _tagSort = StatsTagSort.duration;
  bool _tagsRadarMode = false;
  int? _selectedRadarIndex;

  OfflineWorkDigestItem? _pickedDustyWork;
  bool _hasResumeCandidate = false;

  Timer? _confettiTimer;
  bool _milestoneCelebrationChecked = false;

  void _setState(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    _reader.addListener(_onExternalSettingsChanged);
    _user.addListener(_onExternalSettingsChanged);
    _pica.addListener(_onExternalSettingsChanged);
    ReadingStats.changes.addListener(_onStatsChanged);
    _syncDomainConstraints();
    if (_reader.readingStatsEnabled) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _confettiTimer?.cancel();
    _confettiTimer = null;
    ReadingStats.changes.removeListener(_onStatsChanged);
    _pica.removeListener(_onExternalSettingsChanged);
    _user.removeListener(_onExternalSettingsChanged);
    _reader.removeListener(_onExternalSettingsChanged);
    super.dispose();
  }

  bool get _comicsVisible => _reader.readingStatsShowComics;
  bool get _novelsVisible => _user.showNovel && _reader.readingStatsShowNovels;

  bool get _hidePicaActive => _pica.hideEntry || _safeMode;

  void _syncDomainConstraints() {
    if (!_novelsVisible && _comicsVisible) {
      _domain = StatsDomain.comic;
    } else if (!_comicsVisible && _novelsVisible) {
      _domain = StatsDomain.novel;
    } else if (!_comicsVisible && !_novelsVisible) {
      _domain = StatsDomain.comic;
    }
    if (_domain == StatsDomain.all &&
        _activityMetric == _ActivityMetric.primaryCount) {
      _activityMetric = _ActivityMetric.duration;
    }
  }

  void _onExternalSettingsChanged() {
    if (!mounted) return;
    final prevHidePica = _hidePicaActive;
    _syncDomainConstraints();
    setState(() {});
    if (_reader.readingStatsEnabled &&
        (_snapshot == null || prevHidePica != _hidePicaActive)) {
      unawaited(_load(silent: _snapshot != null));
    }
  }

  void _onStatsChanged() {
    if (!mounted || !_reader.readingStatsEnabled) return;
    unawaited(_load(silent: true));
  }

  int _loadToken = 0;

  Future<void> _load({bool silent = false}) async {
    final token = ++_loadToken;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      await Future.wait([
        ReadingStats.initializeComicsFromHistory(),
        ReadingStats.initializeNovelsFromHistory(),
      ]);
      final snap = await ReadingStats.load();
      if (!mounted || token != _loadToken) return;
      final initialView = _computeViewData(snap, _offlineBundle);
      var resolvedRange = _range;
      if (!_rangeUserPicked &&
          resolvedRange == StatsRange.days30 &&
          !initialView.hasAnyVisibleData &&
          !snap.isEmpty) {
        final privacy = StatsPrivacyContext.fromSettings(
          safeMode: _safeMode,
          picaPrivacyMode: PicaPrivacyMode.fromWire(
            snap.config.picaPrivacyMode,
          ),
        );
        final allView = StatsViewData.compute(
          snapshot: snap,
          domain: _domain,
          range: StatsRange.all,
          privacy: privacy,
        );
        if (allView.hasAnyVisibleData) {
          resolvedRange = StatsRange.all;
        }
      }
      setState(() {
        _snapshot = snap;
        _range = resolvedRange;
        _loading = false;
        _error = null;
      });

      final hidePica = _hidePicaActive;
      final offlineFuture = loadOfflineStatsBundle(hidePica: hidePica);
      final resumeComicFuture = ReadingHistory.latestRecord().catchError(
        (_) => null,
      );
      final resumeNovelFuture = _novelsVisible
          ? NovelReadingStore()
                .readRecent(limit: 1)
                .catchError((_) => const <NovelReadingProgress>[])
          : Future.value(const <NovelReadingProgress>[]);

      final offline = await offlineFuture;
      final latestComic = await resumeComicFuture;
      final latestNovels = await resumeNovelFuture;
      if (!mounted || token != _loadToken) return;

      setState(() {
        _offlineBundle = offline;
        _hasResumeCandidate = latestComic != null || latestNovels.isNotEmpty;
        if (_pickedDustyWork != null &&
            hidePica &&
            PicaId.isPica(_pickedDustyWork!.pathWord)) {
          _pickedDustyWork = null;
        }
      });

      final view = _computeViewData(snap, offline);
      unawaited(_checkMilestoneCelebration(view));
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'stats_page.load',
        ),
      );
      if (!mounted || token != _loadToken) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _enableStats() async {
    setState(() => _initializing = true);
    try {
      await _reader.setReadingStatsEnabled(true);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      setState(() => _initializing = false);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'stats_page.enable',
        ),
      );
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _initializing = false;
      });
    }
  }

  StatsViewData _computeViewData(
    ReadingStatsSnapshot snap,
    OfflineStatsBundle offline,
  ) {
    final privacy = StatsPrivacyContext.fromSettings(
      safeMode: _safeMode,
      picaPrivacyMode: PicaPrivacyMode.fromWire(snap.config.picaPrivacyMode),
    );
    final offlineCompleted =
        offline.comicDigest.completedCount + offline.novelDigest.completedCount;
    return StatsViewData.compute(
      snapshot: snap,
      domain: _domain,
      range: _range,
      privacy: privacy,
      safeFavoriteImageCount: offline.safeFavoriteCount,
      offlineCompletedWorksCount: offlineCompleted,
    );
  }

  Future<void> _checkMilestoneCelebration(StatsViewData view) async {
    if (_milestoneCelebrationChecked || !mounted) return;
    _milestoneCelebrationChecked = true;
    final unlockedIds = <String>[
      for (final m in view.milestones)
        if (m.unlocked) m.id,
    ];
    if (unlockedIds.isEmpty) return;

    try {
      final raw = await AppStorage.cache.get(_seenMilestonesCacheKey);
      final seen = <String>{
        if (raw is List)
          for (final item in raw)
            if (item is String && item.isNotEmpty) item,
      };
      final hasNew = unlockedIds.any((id) => !seen.contains(id));
      await AppStorage.cache.put(
        _seenMilestonesCacheKey,
        {...seen, ...unlockedIds}.toList(),
      );
      // 首次初始化已有一批历史解锁时仅记录基线；非首次且有新解锁且未开启减动效时轻触发樱花庆祝。
      if (seen.isNotEmpty &&
          hasNew &&
          mounted &&
          !prefersReducedMotion(context)) {
        _confettiTimer?.cancel();
        _confettiTimer = showConfettiCelebration(
          context,
          duration: const Duration(milliseconds: 2200),
        );
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'stats_page.milestones_cache',
        ),
      );
    }
  }

  void _toggleSafeMode() {
    final l10n = AppLocalizations.of(context)!;
    final next = !_safeMode;
    setState(() {
      _safeMode = next;
      _selectedHeatmapDay = null;
      _selectedTrendIndex = null;
      if (next &&
          _pickedDustyWork != null &&
          PicaId.isPica(_pickedDustyWork!.pathWord)) {
        _pickedDustyWork = null;
      }
    });
    showToast(
      context,
      next ? l10n.statsSafeModeOnToast : l10n.statsSafeModeOffToast,
    );
    unawaited(_load(silent: true));
  }

  Future<void> _openWorkDetail({
    required String pathWord,
    required bool isNovel,
    required String source,
  }) async {
    final trimmed = pathWord.trim();
    if (trimmed.isEmpty || trimmed == '_other' || trimmed == 'pica:_other') {
      return;
    }
    if (isNovel) {
      if (source == 'local') {
        await context.pushNamed(
          AppRoutes.localNovelDetail,
          pathParameters: {'pathWord': trimmed},
        );
      } else {
        await context.pushNamed(
          AppRoutes.novelDetail,
          pathParameters: {'pathWord': trimmed},
        );
      }
    } else {
      if (source == 'local' && !PicaId.isPica(trimmed)) {
        await context.pushNamed(
          AppRoutes.localComicDetail,
          pathParameters: {'pathWord': trimmed},
        );
      } else {
        await context.pushNamed(
          AppRoutes.comicDetail,
          pathParameters: {'pathWord': trimmed},
        );
      }
    }
    if (!mounted) return;
    unawaited(_load(silent: true));
  }

  Future<void> _resumeLatestReading() async {
    try {
      final latestComic = await ReadingHistory.latestRecord();
      if (!mounted) return;
      if (latestComic != null) {
        final rec = latestComic.record;
        await context.pushNamed(
          AppRoutes.reader,
          pathParameters: {
            'pathWord': latestComic.pathWord,
            'chapterUuid': rec.chapterUuid,
          },
          extra: ReaderExtra(
            comicName: rec.comicName.isEmpty ? null : rec.comicName,
            group: rec.group,
            chapterName: rec.chapterName,
            chapterListPage: rec.chapterListPage,
            initialPage: rec.page,
            noCatalogBelow: true,
          ),
        );
        if (mounted) unawaited(_load(silent: true));
        return;
      }
      if (_novelsVisible) {
        final recent = await NovelReadingStore().readRecent(limit: 1);
        if (!mounted) return;
        if (recent.isNotEmpty) {
          final p = recent.first;
          await context.pushNamed(
            AppRoutes.novelReader,
            pathParameters: {'pathWord': p.pathWord, 'volumeId': p.volumeId},
            extra: NovelReaderExtra(
              name: p.name,
              cover: p.cover,
              entryIndex: p.entryIndex,
              resume: true,
              noDetailBelow: true,
            ),
          );
          if (mounted) unawaited(_load(silent: true));
          return;
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'stats_page.resume_latest',
        ),
      );
    }
    if (mounted) context.goNamed(AppRoutes.home);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final enabled = _reader.readingStatsEnabled;
    final snap = _snapshot;
    final view = enabled && snap != null
        ? _computeViewData(snap, _offlineBundle)
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.statsTitle),
        actions: enabled
            ? [
                if (view != null)
                  IconButton(
                    key: const ValueKey('stats-share-action'),
                    tooltip: l10n.statsShareTooltip,
                    icon: const Icon(Icons.ios_share_rounded),
                    onPressed: () => _showShareSheet(view),
                  ),
                IconButton(
                  key: const ValueKey('stats-safe-mode-action'),
                  tooltip: l10n.statsSafeModeTooltip,
                  icon: Icon(
                    _safeMode
                        ? Icons.visibility_off_rounded
                        : Icons.visibility_outlined,
                    color: _safeMode ? cs.primary : null,
                  ),
                  onPressed: _toggleSafeMode,
                ),
                IconButton(
                  key: const ValueKey('stats-settings-action'),
                  tooltip: l10n.statsSettings,
                  icon: const Icon(Icons.tune_rounded),
                  onPressed: _showSettingsSheet,
                ),
              ]
            : null,
      ),
      body: enabled ? _buildEnabledBody(view) : _buildDisabledBody(),
    );
  }

  Widget _buildEnabledBody(StatsViewData? view) {
    if (_loading && _snapshot == null) return _buildLoadingBody();
    if (_error != null && _snapshot == null) {
      return ErrorRetryView(message: _error, onRetry: _load);
    }
    if (view == null) return _buildLoadingBody();

    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final isWide =
        ScreenLayout.contentWidth(screenWidth) >= ScreenLayout.wideBreakpoint;

    final cards = _buildDashboardModules(view);
    final heroCard = cards.hero;
    final gridModules = cards.grid;

    return RefreshIndicator(
      onRefresh: () => _load(),
      child: CustomScrollView(
        key: const PageStorageKey('reading-stats'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_loading)
            const SliverToBoxAdapter(
              child: LinearProgressIndicator(minHeight: 2),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              hp,
              AppSpacing.sm,
              hp,
              AppSpacing.xxl + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: SliverList.list(
              children: [
                _buildFilterBar(l10n, cs),
                if (_safeMode) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _buildSafeModeBanner(l10n, cs, tt),
                ],
                const SizedBox(height: AppSpacing.md),
                if (!view.hasAnyVisibleData) ...[
                  _buildEmptyDataCard(view),
                  if (_offlineBundle.digestFor(_domain).totalCount > 0 ||
                      _offlineBundle.abandonedHistoryWorks.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    _buildDigestionCard(view),
                  ],
                ] else ...[
                  if (heroCard != null) ...[
                    heroCard,
                    const SizedBox(height: AppSpacing.md),
                  ],
                  if (isWide && gridModules.length >= 2)
                    _buildWideTwoColumns(gridModules)
                  else
                    for (var i = 0; i < gridModules.length; i++) ...[
                      if (i > 0) const SizedBox(height: AppSpacing.md),
                      gridModules[i].widget,
                    ],
                ],
                const SizedBox(height: AppSpacing.lg),
                Text(
                  l10n.statsAccuracyHint,
                  key: const ValueKey('stats-accuracy-hint'),
                  textAlign: TextAlign.center,
                  style: AppTypography.meta(
                    tt,
                  )?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterBar(AppLocalizations l10n, ColorScheme cs) {
    final showDomainSwitch = _comicsVisible && _novelsVisible;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showDomainSwitch) ...[
          SegmentedButton<StatsDomain>(
            key: const ValueKey('stats-domain-selector'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: StatsDomain.all,
                label: Text(l10n.statsDomainAll),
              ),
              ButtonSegment(
                value: StatsDomain.comic,
                label: Text(l10n.comicTabLabel),
              ),
              ButtonSegment(
                value: StatsDomain.novel,
                label: Text(l10n.novelTitle),
              ),
            ],
            selected: {_domain},
            onSelectionChanged: (sel) {
              final next = sel.single;
              setState(() {
                _domain = next;
                _selectedTrendIndex = null;
                _selectedHeatmapDay = null;
                _selectedRadarIndex = null;
                _pickedDustyWork = null;
                if (next == StatsDomain.all) {
                  _activityMetric = _ActivityMetric.duration;
                }
              });
            },
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            key: const ValueKey('stats-range-selector'),
            children: [
              for (final entry in <(StatsRange, String)>[
                (StatsRange.days7, l10n.statsRangeDays7),
                (StatsRange.days30, l10n.statsRangeDays30),
                (StatsRange.year, l10n.statsRangeYear),
                (StatsRange.all, l10n.statsRangeAll),
              ]) ...[
                ChoiceChip(
                  key: ValueKey('stats-range-${entry.$1.name}'),
                  label: Text(entry.$2),
                  selected: _range == entry.$1,
                  onSelected: (_) {
                    if (_range == entry.$1) return;
                    setState(() {
                      _range = entry.$1;
                      _rangeUserPicked = true;
                      _selectedTrendIndex = null;
                    });
                  },
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSafeModeBanner(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
  ) {
    return Container(
      key: const ValueKey('stats-safe-mode-banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.65),
        borderRadius: AppRadius.mdR,
      ),
      child: Row(
        children: [
          Icon(
            Icons.shield_outlined,
            size: AppIconSize.md,
            color: cs.onPrimaryContainer,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              l10n.statsSafeModeBanner,
              style: AppTypography.meta(
                tt,
              )?.copyWith(color: cs.onPrimaryContainer),
            ),
          ),
        ],
      ),
    );
  }

  ({Widget? hero, List<({Widget widget, int weight})> grid})
  _buildDashboardModules(StatsViewData view) {
    final isNovelOnly = _domain == StatsDomain.novel;
    final showOverview = isNovelOnly
        ? _reader.novelReadingStatsShowOverview
        : _reader.readingStatsShowOverview;
    final showActivity = isNovelOnly
        ? _reader.novelReadingStatsShowActivityChart
        : _reader.readingStatsShowActivityChart;
    final showTags = isNovelOnly
        ? _reader.novelReadingStatsShowTags
        : _reader.readingStatsShowTags;
    final order = isNovelOnly
        ? _reader.novelReadingStatsSectionOrder
        : _reader.readingStatsSectionOrder;

    final hero = showOverview
        ? KeyedSubtree(
            key: const ValueKey('stats-hero-card'),
            child: _buildHeroCard(view),
          )
        : null;

    final orderedGrid = <({Widget widget, int weight})>[];
    var insertedTopWorks = false;

    for (final sectionId in order) {
      if (sectionId == 'activity' && showActivity) {
        orderedGrid.add((
          widget: KeyedSubtree(
            key: const ValueKey('stats-activity-card'),
            child: _buildActivitySection(view),
          ),
          weight: 5,
        ));
      } else if (sectionId == 'tags' && showTags) {
        if (!insertedTopWorks) {
          insertedTopWorks = true;
          orderedGrid.add((
            widget: KeyedSubtree(
              key: const ValueKey('stats-top-works-card'),
              child: _buildTopWorksCard(view),
            ),
            weight: 6,
          ));
        }
        orderedGrid.add((
          widget: KeyedSubtree(
            key: const ValueKey('stats-tags-card'),
            child: _buildTagsSection(view),
          ),
          weight: 4,
        ));
      }
    }

    if (!insertedTopWorks) {
      orderedGrid.add((
        widget: KeyedSubtree(
          key: const ValueKey('stats-top-works-card'),
          child: _buildTopWorksCard(view),
        ),
        weight: 6,
      ));
    }

    orderedGrid.add((
      widget: KeyedSubtree(
        key: const ValueKey('stats-rhythm-card'),
        child: _buildRhythmCard(view),
      ),
      weight: 5,
    ));
    orderedGrid.add((
      widget: KeyedSubtree(
        key: const ValueKey('stats-digestion-card'),
        child: _buildDigestionCard(view),
      ),
      weight: 4,
    ));
    orderedGrid.add((
      widget: KeyedSubtree(
        key: const ValueKey('stats-milestones-card'),
        child: _buildMilestonesCard(view),
      ),
      weight: 3,
    ));

    return (hero: hero, grid: orderedGrid);
  }

  Widget _buildWideTwoColumns(List<({Widget widget, int weight})> modules) {
    final (leftIndices, rightIndices) = ScreenLayout.splitTwoColumns(
      modules.length,
      (i) => modules[i].weight,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < leftIndices.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.md),
                modules[leftIndices[i]].widget,
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < rightIndices.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.md),
                modules[rightIndices[i]].widget,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ── 共享格式化与主题助手 ──────────────────────────────────────────────

Color _statsDomainAccent(ColorScheme cs, StatsDomain domain) =>
    domain == StatsDomain.novel ? cs.tertiary : cs.primary;

String _statsFormatInt(int n) {
  final neg = n < 0;
  final s = n.abs().toString();
  final buffer = StringBuffer();
  if (neg) buffer.write('-');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buffer.write(',');
    buffer.write(s[i]);
  }
  return buffer.toString();
}

String _statsFormatCompactCount(int n) {
  if (n >= 10000) {
    final wan = n / 10000.0;
    return wan >= 100 ? '${wan.round()}万' : '${wan.toStringAsFixed(1)}万';
  }
  return _statsFormatInt(n);
}

String _statsFormatDuration(AppLocalizations l10n, int seconds) {
  if (seconds <= 0) return l10n.statsDurationMinutes(0);
  if (seconds < 60) return l10n.statsDurationLessThanMinute;
  final totalMinutes = seconds ~/ 60;
  if (totalMinutes < 60) return l10n.statsDurationMinutes(totalMinutes);
  final hours = totalMinutes ~/ 60;
  final remMinutes = totalMinutes % 60;
  if (remMinutes == 0) return l10n.statsDurationHours(hours);
  return l10n.statsDurationHoursMinutes(hours, remMinutes);
}

String _statsFormatRingMinutes(int seconds) {
  if (seconds <= 0) return '0m';
  if (seconds < 60) return '<1m';
  final mins = seconds ~/ 60;
  if (mins < 60) return '${mins}m';
  final hours = mins / 60.0;
  return (hours - hours.round()).abs() < 0.05
      ? '${hours.round()}h'
      : '${hours.toStringAsFixed(1)}h';
}

String _statsFormatDate(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

String _statsSourceLabel(AppLocalizations l10n, String sourceKey) =>
    switch (sourceKey) {
      'online_comic' || 'online' => l10n.statsSourceOnlineComic,
      'pica' => l10n.statsSourcePica,
      'local_comic' || 'local' => l10n.statsSourceLocalComic,
      'online_novel' => l10n.statsSourceOnlineNovel,
      'local_novel' => l10n.statsSourceLocalNovel,
      _ => sourceKey,
    };

String _statsWorkSourceLabel(
  AppLocalizations l10n, {
  required String source,
  required bool isNovel,
}) {
  if (isNovel) {
    return source == 'local'
        ? l10n.statsSourceLocalNovel
        : l10n.statsSourceOnlineNovel;
  }
  return switch (source) {
    'pica' => l10n.statsSourcePica,
    'local' => l10n.statsSourceLocalComic,
    _ => l10n.statsSourceOnlineComic,
  };
}
