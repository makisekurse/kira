part of '../stats_page.dart';

extension _StatsActivitySection on _StatsPageState {
  Widget _buildActivitySection(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = _statsDomainAccent(cs, view.domain);
    final allowPrimaryMetric = view.domain != StatsDomain.all;
    final effectiveMetric = allowPrimaryMetric
        ? _activityMetric
        : _ActivityMetric.duration;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.statsActivityHeatmap,
              icon: _activityView == _ActivityViewMode.heatmap
                  ? Icons.calendar_month_outlined
                  : Icons.show_chart_rounded,
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<_ActivityViewMode>(
                  key: const ValueKey('stats-activity-view-toggle'),
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: [
                    ButtonSegment(
                      value: _ActivityViewMode.trend,
                      label: Text(l10n.statsChartModeTrend),
                    ),
                    ButtonSegment(
                      value: _ActivityViewMode.heatmap,
                      label: Text(l10n.statsChartModeHeatmap),
                    ),
                  ],
                  selected: {_activityView},
                  onSelectionChanged: (sel) {
                    _setState(() {
                      _activityView = sel.single;
                      _selectedTrendIndex = null;
                    });
                  },
                ),
                if (allowPrimaryMetric)
                  Wrap(
                    spacing: AppSpacing.xs,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('stats-metric-duration'),
                        visualDensity: VisualDensity.compact,
                        label: Text(l10n.statsMetricDuration),
                        selected: effectiveMetric == _ActivityMetric.duration,
                        onSelected: (_) => _setState(() {
                          _activityMetric = _ActivityMetric.duration;
                          _selectedTrendIndex = null;
                        }),
                      ),
                      ChoiceChip(
                        key: const ValueKey('stats-metric-primary'),
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          view.domain == StatsDomain.novel
                              ? l10n.statsMetricWords
                              : l10n.statsMetricPages,
                        ),
                        selected:
                            effectiveMetric == _ActivityMetric.primaryCount,
                        onSelected: (_) => _setState(() {
                          _activityMetric = _ActivityMetric.primaryCount;
                          _selectedTrendIndex = null;
                        }),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (_activityView == _ActivityViewMode.trend)
              _buildTrendChartBody(l10n, cs, view, accent, effectiveMetric)
            else
              _buildHeatmapBody(l10n, cs, tt, view, accent, effectiveMetric),
            if (view.recordingSince case final since?) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                l10n.statsRecordingSince(_statsFormatDate(since)),
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTrendChartBody(
    AppLocalizations l10n,
    ColorScheme cs,
    StatsViewData view,
    Color accent,
    _ActivityMetric metric,
  ) {
    final points = _buildTrendPoints(l10n, view, metric);
    final isDuration = metric == _ActivityMetric.duration;
    final isDual = view.domain == StatsDomain.all && isDuration;
    final mode = isDual
        ? StatsTrendChartMode.stackedBar
        : StatsTrendChartMode.areaLine;

    String formatVal(double v) {
      if (isDuration) {
        return _statsFormatDuration(l10n, (v * 60).round());
      }
      final count = v.round();
      return view.domain == StatsDomain.novel
          ? l10n.statsNovelWordsOnDate(count)
          : l10n.statsPagesOnDate(count);
    }

    return StatsTrendChart(
      key: ValueKey(
        'stats-trend-${view.domain.name}-${view.range.name}-${metric.name}',
      ),
      points: points,
      mode: mode,
      axisUnit: isDuration
          ? StatsTrendAxisUnit.minutes
          : StatsTrendAxisUnit.numeric,
      valueFormatter: formatVal,
      primaryColor: isDual ? cs.primary : accent,
      secondaryColor: cs.tertiary,
      primaryLegend: isDual ? l10n.comicTabLabel : null,
      secondaryLegend: isDual ? l10n.novelTitle : null,
      selectedIndex: _selectedTrendIndex,
      onSelectedIndexChanged: (idx) =>
          _setState(() => _selectedTrendIndex = idx),
      idleSummaryText: l10n.statsTrendScrubHint,
      emptyText: l10n.statsTrendEmpty,
    );
  }

  List<StatsTrendPoint> _buildTrendPoints(
    AppLocalizations l10n,
    StatsViewData view,
    _ActivityMetric metric,
  ) {
    final series = view.dailySeries;
    if (series.isEmpty) return const [];

    // 超过 45 天时自动按周聚合，保证曲线/柱体视觉清晰易读。
    if (series.length > 45) {
      final buckets = <List<DailyPoint>>[];
      for (var i = 0; i < series.length; i += 7) {
        buckets.add(series.sublist(i, math.min(i + 7, series.length)));
      }
      return [
        for (final chunk in buckets) _bucketToPoint(l10n, view, metric, chunk),
      ];
    }

    return [for (final d in series) _dailyToPoint(l10n, view, metric, d)];
  }

  StatsTrendPoint _dailyToPoint(
    AppLocalizations l10n,
    StatsViewData view,
    _ActivityMetric metric,
    DailyPoint d,
  ) {
    final shortLabel = '${d.date.month}/${d.date.day}';
    final detailDate = '${d.dayKey} ${_weekdayShort(l10n, d.date.weekday)}';
    if (metric == _ActivityMetric.duration) {
      if (view.domain == StatsDomain.all) {
        return StatsTrendPoint(
          key: d.dayKey,
          axisLabel: shortLabel,
          detailLabel: detailDate,
          primaryValue: d.comicDurationSeconds / 60.0,
          secondaryValue: d.novelDurationSeconds / 60.0,
        );
      }
      final sec = view.domain == StatsDomain.novel
          ? d.novelDurationSeconds
          : d.comicDurationSeconds;
      return StatsTrendPoint(
        key: d.dayKey,
        axisLabel: shortLabel,
        detailLabel: detailDate,
        primaryValue: sec / 60.0,
      );
    }
    final count = view.domain == StatsDomain.novel
        ? d.novelWords
        : d.comicPages;
    return StatsTrendPoint(
      key: d.dayKey,
      axisLabel: shortLabel,
      detailLabel: detailDate,
      primaryValue: count.toDouble(),
    );
  }

  StatsTrendPoint _bucketToPoint(
    AppLocalizations l10n,
    StatsViewData view,
    _ActivityMetric metric,
    List<DailyPoint> chunk,
  ) {
    final first = chunk.first;
    final last = chunk.last;
    final axisLabel = '${first.date.month}/${first.date.day}';
    final detailLabel = first.dayKey == last.dayKey
        ? first.dayKey
        : '${first.dayKey} ~ ${last.dayKey}';
    var comicSec = 0;
    var novelSec = 0;
    var comicPages = 0;
    var novelWords = 0;
    for (final d in chunk) {
      comicSec += d.comicDurationSeconds;
      novelSec += d.novelDurationSeconds;
      comicPages += d.comicPages;
      novelWords += d.novelWords;
    }
    if (metric == _ActivityMetric.duration) {
      if (view.domain == StatsDomain.all) {
        return StatsTrendPoint(
          key: first.dayKey,
          axisLabel: axisLabel,
          detailLabel: detailLabel,
          primaryValue: comicSec / 60.0,
          secondaryValue: novelSec / 60.0,
        );
      }
      return StatsTrendPoint(
        key: first.dayKey,
        axisLabel: axisLabel,
        detailLabel: detailLabel,
        primaryValue:
            (view.domain == StatsDomain.novel ? novelSec : comicSec) / 60.0,
      );
    }
    return StatsTrendPoint(
      key: first.dayKey,
      axisLabel: axisLabel,
      detailLabel: detailLabel,
      primaryValue: (view.domain == StatsDomain.novel ? novelWords : comicPages)
          .toDouble(),
    );
  }

  Widget _buildHeatmapBody(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    StatsViewData view,
    Color accent,
    _ActivityMetric metric,
  ) {
    final isDuration = metric == _ActivityMetric.duration;
    final dailyMap = isDuration
        ? view.heatmapDurationDaily
        : view.heatmapPrimaryDaily;
    final thresholds = isDuration
        ? const [600, 1800, 3600] // 10m / 30m / 60m
        : (view.domain == StatsDomain.novel
              ? const [1000, 5000, 10000]
              : const [50, 150, 300]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                for (final item in <(int, String)>[
                  (13, l10n.statsHeatmapWeeks13),
                  (26, l10n.statsHeatmapWeeks26),
                  (53, l10n.statsHeatmapWeeks53),
                ])
                  ChoiceChip(
                    key: ValueKey('stats-heatmap-weeks-${item.$1}'),
                    visualDensity: VisualDensity.compact,
                    label: Text(item.$2),
                    selected: _heatmapWeeks == item.$1,
                    onSelected: (_) => _setState(() => _heatmapWeeks = item.$1),
                  ),
              ],
            ),
            HeatmapLegend(baseColor: accent),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        HeatmapGrid(
          key: ValueKey(
            'stats-heatmap-${view.domain.name}-${metric.name}-$_heatmapWeeks',
          ),
          dailyCounts: dailyMap,
          thresholds: thresholds,
          weeks: _heatmapWeeks,
          activeColor: accent,
          expandToFit: _heatmapWeeks <= 13,
          selectedDateKey: _selectedHeatmapDay,
          countLabel: isDuration
              ? (sec) => _statsFormatDuration(l10n, sec)
              : (view.domain == StatsDomain.novel
                    ? l10n.statsNovelWordsOnDate
                    : l10n.statsPagesOnDate),
          onDateSelected: (dayKey) {
            _setState(() {
              _selectedHeatmapDay = _selectedHeatmapDay == dayKey
                  ? null
                  : dayKey;
            });
          },
        ),
        const SizedBox(height: AppSpacing.sm),
        AnimatedSize(
          duration: adaptiveDuration(
            context,
            const Duration(milliseconds: 220),
          ),
          curve: adaptiveCurve(context, Curves.easeOutCubic),
          child: _selectedHeatmapDay == null
              ? Text(
                  l10n.statsTapHeatmapHint,
                  style: AppTypography.meta(
                    tt,
                  )?.copyWith(color: cs.onSurfaceVariant),
                )
              : _buildDayBillPanel(l10n, cs, tt, view, _selectedHeatmapDay!),
        ),
      ],
    );
  }

  Widget _buildDayBillPanel(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    StatsViewData view,
    String dayKey,
  ) {
    final works = view.worksForDay(dayKey);
    final dayDur = view.heatmapDurationDaily[dayKey] ?? 0;
    final dayPrimary = view.heatmapPrimaryDaily[dayKey] ?? 0;

    return Container(
      key: ValueKey('stats-day-bill-$dayKey'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.48),
        borderRadius: AppRadius.mdR,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.statsDayBillTitle(dayKey),
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (dayDur > 0)
                Text(
                  _statsFormatDuration(l10n, dayDur),
                  style: AppTypography.meta(tt)?.copyWith(
                    color: _statsDomainAccent(cs, view.domain),
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              const SizedBox(width: AppSpacing.xs),
              InkWell(
                borderRadius: AppRadius.fullR,
                onTap: () => _setState(() => _selectedHeatmapDay = null),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  child: Icon(
                    Icons.close_rounded,
                    size: AppIconSize.sm,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (works.isEmpty && dayDur <= 0 && dayPrimary <= 0)
            Text(
              l10n.statsDayBillEmpty,
              style: AppTypography.meta(
                tt,
              )?.copyWith(color: cs.onSurfaceVariant),
            )
          else if (works.isEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (dayPrimary > 0 && view.domain != StatsDomain.all)
                  Text(
                    view.domain == StatsDomain.novel
                        ? l10n.statsNovelWordsOnDate(dayPrimary)
                        : l10n.statsPagesOnDate(dayPrimary),
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                  ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  l10n.statsDayBillLegacyHint,
                  style: AppTypography.meta(
                    tt,
                  )?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            )
          else
            for (var i = 0; i < works.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.xs),
              _buildDayWorkRow(l10n, cs, tt, works[i]),
            ],
        ],
      ),
    );
  }

  Widget _buildDayWorkRow(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    DailyWorkSummary work,
  ) {
    final title = work.isOtherBucket
        ? l10n.statsDayBillOtherBucket
        : (work.name.isNotEmpty ? work.name : work.pathWord);
    final unitSummary = work.isNovel
        ? l10n.statsNovelWordsOnDate(work.primaryCount)
        : l10n.statsPagesOnDate(work.primaryCount);
    final metaParts = <String>[
      if (work.durationSeconds > 0)
        _statsFormatDuration(l10n, work.durationSeconds),
      if (work.primaryCount > 0) unitSummary,
    ];
    final cover = _offlineBundle.coverLookup[work.pathWord];

    return InkWell(
      borderRadius: AppRadius.smR,
      onTap: work.isOtherBucket
          ? null
          : () => _openWorkDetail(
              pathWord: work.pathWord,
              isNovel: work.isNovel,
              source: work.source,
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            if (!work.isOtherBucket) ...[
              OfflineCoverThumbnail(
                localFilePath: cover?.localPath,
                networkUrl: cover?.cacheUrl,
                width: 32,
                height: 44,
                borderRadius: AppRadius.xsR,
              ),
              const SizedBox(width: AppSpacing.sm),
            ] else ...[
              Icon(
                Icons.more_horiz_rounded,
                size: AppIconSize.lg,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                  ),
                  if (metaParts.isNotEmpty)
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.meta(
                        tt,
                      )?.copyWith(color: cs.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (!work.isOtherBucket)
              Icon(
                Icons.chevron_right_rounded,
                size: AppIconSize.md,
                color: cs.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }

  String _weekdayShort(AppLocalizations l10n, int weekday) => switch (weekday) {
    1 => l10n.statsHeatmapWeekdayMon,
    2 => l10n.statsBarChartWeekdayTue,
    3 => l10n.statsHeatmapWeekdayWed,
    4 => l10n.statsBarChartWeekdayThu,
    5 => l10n.statsHeatmapWeekdayFri,
    6 => l10n.statsBarChartWeekdaySat,
    _ => l10n.statsBarChartWeekdaySun,
  };
}
