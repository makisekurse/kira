part of '../stats_page.dart';

extension _StatsTopWorksCard on _StatsPageState {
  Widget _buildTopWorksCard(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final works = view.topWorks;
    final previewWorks = works.take(5).toList(growable: false);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.statsTopWorksTitle,
              icon: Icons.workspace_premium_outlined,
              trailing: works.length > 5
                  ? TextButton(
                      onPressed: () => _showAllTopWorksSheet(view),
                      child: Text(l10n.statsTopWorksViewAll(works.length)),
                    )
                  : null,
            ),
            if (!view.isTopWorksPeriodExact && works.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                l10n.statsTopWorksPeriodApprox,
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (previewWorks.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  l10n.statsTopWorksEmpty,
                  textAlign: TextAlign.center,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else
              for (var i = 0; i < previewWorks.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.sm),
                _buildTopWorkTile(l10n, cs, tt, previewWorks[i], rank: i + 1),
              ],
            // 来源分布条
            if (view.sourceShares.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                l10n.statsSourceDistribution,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              _buildSourceShareBar(l10n, cs, tt, view.sourceShares),
            ],
            // 最爱作者 Top 5
            if (view.topAuthors.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                l10n.statsTopAuthorsTitle,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final author in view.topAuthors)
                    ActionChip(
                      avatar: Icon(
                        Icons.person_outline_rounded,
                        size: AppIconSize.sm,
                        color: cs.primary,
                      ),
                      label: Text(
                        '${author.name} · ${l10n.statsAuthorWorksCount(author.worksCount)}',
                      ),
                      onPressed: () => _showAuthorWorksSheet(author),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopWorkTile(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    TopWorkStat work, {
    required int rank,
  }) {
    final cover = _offlineBundle.coverLookup[work.pathWord];
    final accent = work.isNovel ? cs.tertiary : cs.primary;
    final sourceLabel = _statsWorkSourceLabel(
      l10n,
      source: work.source,
      isNovel: work.isNovel,
    );
    final detail = work.isNovel
        ? l10n.statsWorkSummaryNovel(
            work.chaptersCount,
            _statsFormatCompactCount(work.primaryCount),
          )
        : l10n.statsWorkSummaryComic(work.chaptersCount, work.primaryCount);
    final rankColor = switch (rank) {
      1 => AppStatusColors.hotAccent,
      2 => accent,
      3 => cs.secondary,
      _ => cs.onSurfaceVariant,
    };

    return InkWell(
      key: ValueKey('stats-top-work-${work.pathWord}'),
      borderRadius: AppRadius.mdR,
      onTap: () => _openWorkDetail(
        pathWord: work.pathWord,
        isNovel: work.isNovel,
        source: work.source,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              child: Text(
                '$rank',
                textAlign: TextAlign.center,
                style: tt.titleSmall?.copyWith(
                  color: rankColor,
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            OfflineCoverThumbnail(
              localFilePath: cover?.localPath,
              networkUrl: cover?.cacheUrl,
              width: 44,
              height: 60,
              borderRadius: AppRadius.smR,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          work.name.isNotEmpty ? work.name : work.pathWord,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          borderRadius: AppRadius.xsR,
                        ),
                        child: Text(
                          sourceLabel,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(fontSize: 10, color: accent),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          work.durationSeconds > 0
                              ? '${_statsFormatDuration(l10n, work.durationSeconds)} · $detail'
                              : detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(tt)?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  ClipRRect(
                    borderRadius: AppRadius.fullR,
                    child: LinearProgressIndicator(
                      value: work.shareRatio.clamp(0.02, 1.0),
                      minHeight: 4,
                      backgroundColor: cs.surfaceContainerHighest,
                      valueColor: AlwaysStoppedAnimation(accent),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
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

  Widget _buildSourceShareBar(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    List<SourceShareStat> shares,
  ) {
    Color colorFor(String key) => switch (key) {
      'online_comic' => cs.primary,
      'local_comic' => cs.secondary,
      'pica' => AppStatusColors.hotAccent,
      'online_novel' => cs.tertiary,
      'local_novel' => AppStatusColors.success(cs),
      _ => cs.outline,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: AppRadius.fullR,
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                for (var i = 0; i < shares.length; i++) ...[
                  if (i > 0)
                    SizedBox(
                      width: 2,
                      child: ColoredBox(color: cs.surfaceBright),
                    ),
                  Expanded(
                    flex: math.max(1, (shares[i].shareRatio * 1000).round()),
                    child: ColoredBox(color: colorFor(shares[i].sourceKey)),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.xs,
          children: [
            for (final s in shares)
              _DomainShareDot(
                color: colorFor(s.sourceKey),
                label:
                    '${_statsSourceLabel(l10n, s.sourceKey)} ${(s.shareRatio * 100).round()}% (${s.worksCount})',
              ),
          ],
        ),
      ],
    );
  }

  void _showAllTopWorksSheet(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    showAppSheet<void>(
      context,
      heightFactor: 0.78,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${l10n.statsTopWorksTitle} (${view.topWorks.length})',
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: ListView.separated(
              itemCount: view.topWorks.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.xs),
              itemBuilder: (ctx, i) {
                final work = view.topWorks[i];
                return _buildTopWorkTile(l10n, cs, tt, work, rank: i + 1);
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showAuthorWorksSheet(AuthorStat author) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    showAppSheet<void>(
      context,
      maxHeightFactor: 0.72,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${author.name} · ${l10n.statsAuthorWorksCount(author.worksCount)}',
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (var i = 0; i < author.works.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.xs),
              _buildTopWorkTile(l10n, cs, tt, author.works[i], rank: i + 1),
            ],
          ],
        ),
      ),
    );
  }
}
