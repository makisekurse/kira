part of '../stats_page.dart';

extension _StatsHeroCard on _StatsPageState {
  Widget _buildHeroCard(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = _statsDomainAccent(cs, view.domain);
    final goalMode = StatsGoalMode.fromWire(view.config.goalMode);
    final showGoalRing = view.config.goalEnabled;

    final equivalents = <String>[
      if (view.domain != StatsDomain.novel &&
          view.equivalentMangaVolumes >= 0.1)
        l10n.statsEquivalentManga(
          view.equivalentMangaVolumes.toStringAsFixed(1),
        ),
      if (view.domain != StatsDomain.comic && view.equivalentLightNovels >= 0.1)
        l10n.statsEquivalentNovel(
          view.equivalentLightNovels.toStringAsFixed(1),
        ),
      if (view.comicPagesPerHour != null && view.domain != StatsDomain.novel)
        l10n.statsReadingSpeedPages(view.comicPagesPerHour!.round()),
      if (view.novelWordsPerMinute != null && view.domain != StatsDomain.comic)
        l10n.statsReadingSpeedWords(view.novelWordsPerMinute!.round()),
    ];

    final kpis = _buildSecondaryKpis(l10n, view);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            l10n.statsReadingDuration,
                            style: tt.labelLarge?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (view.durationDeltaRatio case final delta?)
                            _buildDeltaPill(l10n, cs, tt, delta),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _statsFormatDuration(l10n, view.totalDurationSeconds),
                          key: const ValueKey('stats-hero-duration'),
                          style: tt.displaySmall?.copyWith(
                            color: cs.onSurface,
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (view.todayDurationSeconds > 0)
                            Text(
                              l10n.statsTodayDuration(
                                _statsFormatDuration(
                                  l10n,
                                  view.todayDurationSeconds,
                                ),
                              ),
                              style: AppTypography.meta(tt)?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          Text(
                            l10n.statsActiveDays(view.activeDaysCount),
                            style: AppTypography.meta(
                              tt,
                            )?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (showGoalRing) ...[
                  const SizedBox(width: AppSpacing.md),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StatsRingGauge(
                        key: const ValueKey('stats-goal-ring'),
                        size: 86,
                        strokeWidth: 7.5,
                        progress: goalMode == StatsGoalMode.weekly
                            ? view.weeklyGoalProgress
                            : view.dailyGoalProgress,
                        activeColor: accent,
                        centerText: goalMode == StatsGoalMode.weekly
                            ? l10n.statsGoalDaysProgress(
                                view.weekActiveDays,
                                view.config.weeklyGoalDays,
                              )
                            : _statsFormatRingMinutes(
                                view.todayDurationSeconds,
                              ),
                        subtitleText: goalMode == StatsGoalMode.weekly
                            ? l10n.statsGoalWeeklyLabel
                            : l10n.statsGoalMinutesTarget(
                                view.config.dailyGoalMinutes,
                              ),
                        semanticsLabel: goalMode == StatsGoalMode.weekly
                            ? l10n.statsGoalWeeklyLabel
                            : l10n.statsGoalDailyLabel,
                      ),
                    ],
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            // 连读 Streak + 富坚休刊护盾胶囊
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                _HeroStatusPill(
                  icon: Icons.local_fire_department_rounded,
                  iconColor: view.currentStreakDays > 0
                      ? AppStatusColors.hotAccent
                      : cs.onSurfaceVariant,
                  backgroundColor: view.currentStreakDays > 0
                      ? AppStatusColors.fill(AppStatusColors.hotAccent)
                      : cs.surfaceContainerHighest.withValues(alpha: 0.7),
                  label: l10n.statsStreakLabel(view.currentStreakDays),
                ),
                if (view.longestStreakDays > 0)
                  _HeroStatusPill(
                    icon: Icons.emoji_events_outlined,
                    iconColor: cs.onSurfaceVariant,
                    backgroundColor: cs.surfaceContainerHighest.withValues(
                      alpha: 0.7,
                    ),
                    label: l10n.statsLongestStreak(view.longestStreakDays),
                  ),
                InkWell(
                  key: const ValueKey('stats-shield-badge'),
                  borderRadius: AppRadius.fullR,
                  onTap: () => _showShieldInfoDialog(view),
                  child: _HeroStatusPill(
                    icon: Icons.shield_outlined,
                    iconColor: view.availableShields > 0
                        ? AppStatusColors.success(cs)
                        : cs.onSurfaceVariant,
                    backgroundColor: view.availableShields > 0
                        ? AppStatusColors.fill(AppStatusColors.success(cs))
                        : cs.surfaceContainerHighest.withValues(alpha: 0.7),
                    label: l10n.statsShieldBadge(view.availableShields),
                  ),
                ),
              ],
            ),
            // 双域时长占比条（仅全部模式且两域均有耗时或任一域有耗时时展示）
            if (view.domain == StatsDomain.all &&
                (view.comicDurationSeconds > 0 ||
                    view.novelDurationSeconds > 0)) ...[
              const SizedBox(height: AppSpacing.md),
              _buildDualDomainBar(l10n, cs, tt, view),
            ],
            // 体感换算与阅读速度标签
            if (equivalents.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final text in equivalents)
                    Text(
                      text,
                      style: AppTypography.meta(
                        tt,
                      )?.copyWith(color: cs.onSurfaceVariant),
                    ),
                ],
              ),
            ],
            // 次级紧凑 KPI 网格（严格 2 或 4 列，告别 5 格孤行）
            if (kpis.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: AppSpacing.md),
              _buildKpiGrid(kpis),
            ],
            if (view.hasLegacyMixedPica) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                  borderRadius: AppRadius.smR,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: AppIconSize.sm,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.statsLegacyMixedPicaHint,
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDeltaPill(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    double ratio,
  ) {
    final percent = (ratio * 100).round();
    final isUp = percent > 0;
    final isDown = percent < 0;
    final color = isUp
        ? AppStatusColors.success(cs)
        : isDown
        ? AppStatusColors.warning(cs)
        : AppStatusColors.neutral(cs);
    final label = isUp
        ? l10n.statsDeltaUp(percent)
        : isDown
        ? l10n.statsDeltaDown(percent.abs())
        : l10n.statsDeltaFlat;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: AppStatusColors.fill(color),
        borderRadius: AppRadius.fullR,
      ),
      child: Text(
        label,
        style: AppTypography.meta(tt)?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _buildDualDomainBar(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    StatsViewData view,
  ) {
    final comicPct = (view.comicDurationRatio * 100).round();
    final novelPct = 100 - comicPct;
    final comicFlex = math.max(1, (view.comicDurationRatio * 1000).round());
    final novelFlex = math.max(1, (view.novelDurationRatio * 1000).round());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: AppRadius.fullR,
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                if (view.comicDurationSeconds > 0)
                  Expanded(
                    flex: comicFlex,
                    child: ColoredBox(color: cs.primary),
                  ),
                if (view.comicDurationSeconds > 0 &&
                    view.novelDurationSeconds > 0)
                  SizedBox(
                    width: 2,
                    child: ColoredBox(color: cs.surfaceBright),
                  ),
                if (view.novelDurationSeconds > 0)
                  Expanded(
                    flex: novelFlex,
                    child: ColoredBox(color: cs.tertiary),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          children: [
            _DomainShareDot(
              color: cs.primary,
              label:
                  '${l10n.comicTabLabel} $comicPct% (${_statsFormatDuration(l10n, view.comicDurationSeconds)})',
            ),
            _DomainShareDot(
              color: cs.tertiary,
              label:
                  '${l10n.novelTitle} $novelPct% (${_statsFormatDuration(l10n, view.novelDurationSeconds)})',
            ),
          ],
        ),
      ],
    );
  }

  List<({IconData icon, String value, String label, Color? accent})>
  _buildSecondaryKpis(AppLocalizations l10n, StatsViewData view) {
    final cs = Theme.of(context).colorScheme;
    return switch (view.domain) {
      StatsDomain.comic => [
        (
          icon: Icons.book_outlined,
          value: _statsFormatInt(view.comicsCount),
          label: l10n.comicTabLabel,
          accent: cs.primary,
        ),
        (
          icon: Icons.list_alt_rounded,
          value: _statsFormatInt(view.comicChaptersCount),
          label: l10n.statsChaptersRead,
          accent: cs.primary,
        ),
        (
          icon: Icons.image_outlined,
          value: _statsFormatInt(view.comicPagesCount),
          label: l10n.statsPagesRead,
          accent: cs.primary,
        ),
      ],
      StatsDomain.novel => [
        (
          icon: Icons.menu_book_outlined,
          value: _statsFormatInt(view.novelsCount),
          label: l10n.statsNovelsRead,
          accent: cs.tertiary,
        ),
        (
          icon: Icons.library_books_outlined,
          value: _statsFormatInt(view.novelVolumesCount),
          label: l10n.statsNovelVolumesRead,
          accent: cs.tertiary,
        ),
        (
          icon: Icons.list_alt_rounded,
          value: _statsFormatInt(view.novelChaptersCount),
          label: l10n.statsChaptersRead,
          accent: cs.tertiary,
        ),
        (
          icon: Icons.text_fields_rounded,
          value: _statsFormatCompactCount(view.novelWordsCount),
          label: l10n.statsNovelWordsRead,
          accent: cs.tertiary,
        ),
      ],
      StatsDomain.all => [
        (
          icon: Icons.book_outlined,
          value: _statsFormatInt(view.comicsCount),
          label: l10n.comicTabLabel,
          accent: cs.primary,
        ),
        (
          icon: Icons.image_outlined,
          value: _statsFormatCompactCount(view.comicPagesCount),
          label: l10n.statsPagesRead,
          accent: cs.primary,
        ),
        (
          icon: Icons.menu_book_outlined,
          value: _statsFormatInt(view.novelsCount),
          label: l10n.statsNovelsRead,
          accent: cs.tertiary,
        ),
        (
          icon: Icons.text_fields_rounded,
          value: _statsFormatCompactCount(view.novelWordsCount),
          label: l10n.statsNovelWordsRead,
          accent: cs.tertiary,
        ),
      ],
    };
  }

  Widget _buildKpiGrid(
    List<({IconData icon, String value, String label, Color? accent})> kpis,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final canSingleRow =
            constraints.maxWidth >= kpis.length * 88 * scale.clamp(1.0, 1.6);
        if (canSingleRow) {
          return IntrinsicHeight(
            child: Row(
              children: [
                for (var i = 0; i < kpis.length; i++) ...[
                  if (i > 0)
                    VerticalDivider(
                      width: 1,
                      indent: 4,
                      endIndent: 4,
                      color: cs.outlineVariant.withValues(alpha: 0.45),
                    ),
                  Expanded(child: _buildKpiTile(kpis[i], cs, tt)),
                ],
              ],
            ),
          );
        }
        final cols = kpis.length == 3 ? 3 : 2;
        final itemW =
            (constraints.maxWidth - AppSpacing.sm * (cols - 1)) / cols;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.md,
          children: [
            for (final item in kpis)
              SizedBox(width: itemW, child: _buildKpiTile(item, cs, tt)),
          ],
        );
      },
    );
  }

  Widget _buildKpiTile(
    ({IconData icon, String value, String label, Color? accent}) item,
    ColorScheme cs,
    TextTheme tt,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              item.icon,
              size: AppIconSize.sm,
              color: item.accent ?? cs.primary,
            ),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            item.value,
            style: tt.titleLarge?.copyWith(
              color: cs.onSurface,
              fontWeight: FontWeight.bold,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  void _showShieldInfoDialog(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.statsShieldInfoTitle),
        content: Text(
          l10n.statsShieldInfoBody(
            view.availableShields,
            view.consumedShieldsInStreak,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.closeButton),
          ),
        ],
      ),
    );
  }
}

class _HeroStatusPill extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color backgroundColor;
  final String label;

  const _HeroStatusPill({
    required this.icon,
    required this.iconColor,
    required this.backgroundColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md - 2,
        vertical: AppSpacing.xs + 1,
      ),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: AppRadius.fullR,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.sm, color: iconColor),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: AppTypography.meta(tt)?.copyWith(
              color: cs.onSurface,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _DomainShareDot extends StatelessWidget {
  final Color color;
  final String label;

  const _DomainShareDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.meta(tt)?.copyWith(
              color: cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
