part of '../stats_page.dart';

extension _StatsOnboardingView on _StatsPageState {
  Widget _buildDisabledBody() {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          hp,
          AppSpacing.lg,
          hp,
          AppSpacing.xxl + MediaQuery.paddingOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 高保真示例效果预览卡
              _buildSamplePreviewCard(l10n, cs, tt),
              const SizedBox(height: AppSpacing.lg),
              Text(
                l10n.statsOnboardingHeadline,
                textAlign: TextAlign.center,
                style: tt.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: AppSpacing.md),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _OnboardingFeatureRow(
                        icon: Icons.insights_rounded,
                        text: l10n.statsOnboardingPoint1,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _OnboardingFeatureRow(
                        icon: Icons.calendar_month_outlined,
                        text: l10n.statsOnboardingPoint2,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      _OnboardingFeatureRow(
                        icon: Icons.shield_outlined,
                        text: l10n.statsOnboardingPoint3,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                l10n.statsPrivacyNote,
                textAlign: TextAlign.center,
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.lg),
              Center(
                child: _initializing
                    ? const ExpressiveLoadingIndicator()
                    : FilledButton.icon(
                        key: const ValueKey('stats-enable-button'),
                        onPressed: _enableStats,
                        icon: const Icon(Icons.power_settings_new_rounded),
                        label: Text(l10n.statsEnableButton),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSamplePreviewCard(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
  ) {
    const samplePoints = <StatsTrendPoint>[
      StatsTrendPoint(
        key: 'd1',
        axisLabel: '一',
        detailLabel: '一',
        primaryValue: 25,
        secondaryValue: 15,
      ),
      StatsTrendPoint(
        key: 'd2',
        axisLabel: '二',
        detailLabel: '二',
        primaryValue: 40,
        secondaryValue: 10,
      ),
      StatsTrendPoint(
        key: 'd3',
        axisLabel: '三',
        detailLabel: '三',
        primaryValue: 18,
        secondaryValue: 22,
      ),
      StatsTrendPoint(
        key: 'd4',
        axisLabel: '四',
        detailLabel: '四',
        primaryValue: 32,
        secondaryValue: 28,
      ),
      StatsTrendPoint(
        key: 'd5',
        axisLabel: '五',
        detailLabel: '五',
        primaryValue: 55,
        secondaryValue: 20,
      ),
      StatsTrendPoint(
        key: 'd6',
        axisLabel: '六',
        detailLabel: '六',
        primaryValue: 75,
        secondaryValue: 45,
      ),
      StatsTrendPoint(
        key: 'd7',
        axisLabel: '日',
        detailLabel: '日',
        primaryValue: 62,
        secondaryValue: 35,
      ),
    ];

    return IgnorePointer(
      child: Card(
        key: const ValueKey('stats-onboarding-preview'),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: AppRadius.fullR,
                          ),
                          child: Text(
                            l10n.statsPreviewBadge,
                            style: AppTypography.meta(tt)?.copyWith(
                              color: cs.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          l10n.statsDurationHoursMinutes(18, 40),
                          style: tt.headlineMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${l10n.statsStreakLabel(9)} · ${l10n.statsEquivalentManga('6.4')}',
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  StatsRingGauge(
                    progress: 0.85,
                    centerText: '26m',
                    subtitleText: '/ 30m',
                    size: 72,
                    strokeWidth: 6.5,
                    activeColor: cs.primary,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              StatsTrendChart(
                points: samplePoints,
                mode: StatsTrendChartMode.stackedBar,
                axisUnit: StatsTrendAxisUnit.minutes,
                valueFormatter: (v) => '${v.round()}m',
                showHeaderSummary: false,
                height: 112,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyDataCard(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    if (view.isPurePicaLegacyHidden) {
      return Card(
        key: const ValueKey('stats-pure-pica-hidden-card'),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            children: [
              Icon(
                Icons.visibility_off_outlined,
                size: AppIconSize.empty,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                l10n.statsPurePicaHiddenTitle,
                style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                l10n.statsPurePicaHiddenSubtitle,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      key: const ValueKey('stats-empty-cta-card'),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: AppIconSize.empty,
              color: cs.primary.withValues(alpha: 0.75),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              l10n.statsEmptyHeadline,
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              l10n.statsEmptySubtitle,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.center,
              children: [
                if (_hasResumeCandidate)
                  FilledButton.icon(
                    onPressed: _resumeLatestReading,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(l10n.statsEmptyResume),
                  ),
                FilledButton.tonalIcon(
                  onPressed: () => context.goNamed(AppRoutes.home),
                  icon: const Icon(Icons.explore_outlined),
                  label: Text(l10n.statsEmptyGoHome),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingBody() {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, AppSpacing.lg),
      child: const ShimmerShell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShimmerBox(
              width: double.infinity,
              height: 40,
              radius: AppRadius.full,
            ),
            SizedBox(height: AppSpacing.md),
            ShimmerBox(
              width: double.infinity,
              height: 184,
              radius: AppRadius.lg,
            ),
            SizedBox(height: AppSpacing.md),
            ShimmerBox(
              width: double.infinity,
              height: 220,
              radius: AppRadius.lg,
            ),
            SizedBox(height: AppSpacing.md),
            ShimmerBox(
              width: double.infinity,
              height: 140,
              radius: AppRadius.lg,
            ),
          ],
        ),
      ),
    );
  }
}

class _OnboardingFeatureRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _OnboardingFeatureRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: AppIconSize.lg, color: cs.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(child: Text(text, style: tt.bodyMedium)),
      ],
    );
  }
}
