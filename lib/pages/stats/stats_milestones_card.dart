part of '../stats_page.dart';

extension _StatsMilestonesCard on _StatsPageState {
  Widget _buildMilestonesCard(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final milestones = view.milestones;
    final unlockedCount = milestones.where((m) => m.unlocked).length;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.statsMilestonesTitle,
              icon: Icons.military_tech_outlined,
              trailing: Text(
                l10n.statsMilestonesUnlockedCount(
                  unlockedCount,
                  milestones.length,
                ),
                style: AppTypography.meta(tt)?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Builder(
              builder: (context) {
                final textScale =
                    (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                      1.0,
                      2.0,
                    );
                final tileHeight = (132 * textScale).clamp(132.0, 204.0);
                final tileWidth = 136 * textScale.clamp(1.0, 1.4);
                return SizedBox(
                  height: tileHeight,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: milestones.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: AppSpacing.sm),
                    itemBuilder: (context, index) => _buildMilestoneTile(
                      l10n,
                      cs,
                      tt,
                      milestones[index],
                      width: tileWidth,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMilestoneTile(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    ReadingMilestone m, {
    double width = 136,
  }) {
    final unlocked = m.unlocked;
    final iconColor = unlocked ? cs.primary : cs.outline;
    final bgColor = unlocked
        ? cs.primaryContainer.withValues(alpha: 0.45)
        : cs.surfaceContainerHighest.withValues(alpha: 0.55);

    return SizedBox(
      width: width,
      child: Material(
        color: bgColor,
        borderRadius: AppRadius.mdR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _showMilestoneDialog(m),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _milestoneIcon(m.iconKey),
                      size: AppIconSize.xl,
                      color: iconColor,
                    ),
                    const Spacer(),
                    if (unlocked)
                      Icon(
                        Icons.verified_rounded,
                        size: AppIconSize.sm,
                        color: AppStatusColors.success(cs),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  m.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelLarge?.copyWith(
                    color: unlocked ? cs.onSurface : cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${m.currentLabel} / ${m.targetLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.meta(tt)?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                ClipRRect(
                  borderRadius: AppRadius.fullR,
                  child: LinearProgressIndicator(
                    value: m.progress.clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: cs.surfaceBright.withValues(alpha: 0.7),
                    valueColor: AlwaysStoppedAnimation(
                      unlocked ? AppStatusColors.success(cs) : cs.outline,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showMilestoneDialog(ReadingMilestone m) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          _milestoneIcon(m.iconKey),
          size: AppIconSize.empty,
          color: m.unlocked ? cs.primary : cs.outline,
        ),
        title: Text(m.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(m.description, textAlign: TextAlign.center),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '${m.currentLabel} / ${m.targetLabel}',
              style: tt.labelLarge?.copyWith(
                color: m.unlocked
                    ? AppStatusColors.success(cs)
                    : cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (m.unlocked &&
                m.heroWorkName != null &&
                m.heroWorkName!.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                l10n.statsMilestoneHeroWork(m.heroWorkName!),
                textAlign: TextAlign.center,
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ],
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

  IconData _milestoneIcon(String key) => switch (key) {
    'spark' => Icons.auto_awesome_rounded,
    'book_stack' => Icons.collections_bookmark_outlined,
    'quill' => Icons.edit_note_rounded,
    'dual' => Icons.compare_arrows_rounded,
    'photo' => Icons.photo_library_outlined,
    'offline' => Icons.download_done_rounded,
    'moon' => Icons.nights_stay_outlined,
    'flame' => Icons.local_fire_department_rounded,
    'crown' => Icons.workspace_premium_rounded,
    _ => Icons.military_tech_outlined,
  };
}
