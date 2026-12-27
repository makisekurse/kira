part of '../stats_page.dart';

extension _StatsRhythmCard on _StatsPageState {
  Widget _buildRhythmCard(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = _statsDomainAccent(cs, view.domain);
    final isDual = view.domain == StatsDomain.all;
    final persona = view.persona;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.statsRhythmTitle,
              icon: Icons.schedule_rounded,
              trailing: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: AppRadius.fullR,
                ),
                child: Text(
                  l10n.statsRhythmAllTimeBadge,
                  style: AppTypography.meta(
                    tt,
                  )?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // 本地规则阅读人格诊断卡
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.09),
                borderRadius: AppRadius.mdR,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        persona.title,
                        style: tt.titleMedium?.copyWith(
                          color: accent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceBright.withValues(alpha: 0.8),
                          borderRadius: AppRadius.fullR,
                        ),
                        child: Text(
                          persona.scheduleBadge,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurface),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    persona.commentary,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            StatsClockChart(
              key: ValueKey('stats-clock-${view.domain.name}'),
              hourlySeconds: isDual
                  ? view.comicHourlySeconds
                  : view.hourlySeconds,
              secondaryHourlySeconds: isDual ? view.novelHourlySeconds : null,
              primaryColor: isDual ? cs.primary : accent,
              secondaryColor: cs.tertiary,
              idleHintText: l10n.statsClockIdleHint,
              emptyText: l10n.statsClockEmpty,
              detailBuilder: (hour, pSec, sSec) {
                final start = hour.toString().padLeft(2, '0');
                final end = ((hour + 1) % 24).toString().padLeft(2, '0');
                final total = _statsFormatDuration(l10n, pSec + sSec);
                if (isDual && pSec > 0 && sSec > 0) {
                  return '$start:00–$end:00 · $total (${l10n.comicTabLabel} ${_statsFormatDuration(l10n, pSec)} / ${l10n.novelTitle} ${_statsFormatDuration(l10n, sSec)})';
                }
                return '$start:00–$end:00 · $total';
              },
            ),
            const SizedBox(height: AppSpacing.md),
            Divider(
              height: 1,
              color: cs.outlineVariant.withValues(alpha: 0.45),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              l10n.statsWeekdayTitle,
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.sm),
            StatsWeekdayBars(
              weekdaySeconds: view.weekdaySeconds,
              activeColor: accent,
              peakColor: accent,
            ),
          ],
        ),
      ),
    );
  }
}
