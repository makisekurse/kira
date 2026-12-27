part of '../stats_page.dart';

extension _StatsDigestionCard on _StatsPageState {
  Widget _buildDigestionCard(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = _statsDomainAccent(cs, view.domain);
    final digest = _offlineBundle.digestFor(_domain);
    final abandoned = _filteredAbandonedWorks();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.statsDigestionTitle,
              icon: Icons.inventory_2_outlined,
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
                  l10n.statsDigestionOfflineBadge,
                  style: AppTypography.meta(
                    tt,
                  )?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (digest.totalCount == 0)
              Text(
                l10n.statsDigestionEmpty,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              )
            else ...[
              ClipRRect(
                borderRadius: AppRadius.fullR,
                child: SizedBox(
                  height: 10,
                  child: Row(
                    children: [
                      if (digest.completedCount > 0)
                        Expanded(
                          flex: digest.completedCount,
                          child: ColoredBox(color: AppStatusColors.success(cs)),
                        ),
                      if (digest.readingCount > 0)
                        Expanded(
                          flex: digest.readingCount,
                          child: ColoredBox(color: accent),
                        ),
                      if (digest.unreadCount > 0)
                        Expanded(
                          flex: digest.unreadCount,
                          child: ColoredBox(color: cs.surfaceContainerHighest),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.xs,
                children: [
                  _DomainShareDot(
                    color: AppStatusColors.success(cs),
                    label: l10n.statsDigestionCompleted(digest.completedCount),
                  ),
                  _DomainShareDot(
                    color: accent,
                    label: l10n.statsDigestionReading(digest.readingCount),
                  ),
                  _DomainShareDot(
                    color: cs.outline,
                    label: l10n.statsDigestionUnread(digest.unreadCount),
                  ),
                ],
              ),
            ],
            if (abandoned.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Divider(
                height: 1,
                color: cs.outlineVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                l10n.statsAbandonedTitle(abandoned.length),
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final item in abandoned.take(3))
                _buildOfflineDigestRow(l10n, cs, tt, item),
            ],
            const SizedBox(height: AppSpacing.md),
            if (_pickedDustyWork case final picked?)
              _buildPickedDustyBanner(l10n, cs, tt, accent, picked)
            else
              OutlinedButton.icon(
                key: const ValueKey('stats-random-pick-button'),
                onPressed: _pickRandomDustyWork,
                icon: const Icon(Icons.casino_outlined, size: AppIconSize.lg),
                label: Text(l10n.statsRandomPickButton),
              ),
          ],
        ),
      ),
    );
  }

  List<OfflineWorkDigestItem> _filteredAbandonedWorks() {
    return [
      for (final item in _offlineBundle.abandonedHistoryWorks)
        if ((_domain != StatsDomain.comic || !item.isNovel) &&
            (_domain != StatsDomain.novel || item.isNovel) &&
            (!_hidePicaActive || !PicaId.isPica(item.pathWord)))
          item,
    ];
  }

  Widget _buildOfflineDigestRow(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    OfflineWorkDigestItem item,
  ) {
    return InkWell(
      borderRadius: AppRadius.smR,
      onTap: () => _openWorkDetail(
        pathWord: item.pathWord,
        isNovel: item.isNovel,
        source: item.source,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            OfflineCoverThumbnail(
              localFilePath: item.localCoverPath,
              networkUrl: item.cacheCoverUrl,
              width: 34,
              height: 46,
              borderRadius: AppRadius.xsR,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                  ),
                  if (item.inactiveDays case final days?)
                    Text(
                      l10n.statsInactiveDays(days),
                      style: AppTypography.meta(
                        tt,
                      )?.copyWith(color: AppStatusColors.warning(cs)),
                    ),
                ],
              ),
            ),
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

  Widget _buildPickedDustyBanner(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    Color accent,
    OfflineWorkDigestItem picked,
  ) {
    return Container(
      key: const ValueKey('stats-picked-dusty-card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.1),
        borderRadius: AppRadius.mdR,
      ),
      child: Row(
        children: [
          OfflineCoverThumbnail(
            localFilePath: picked.localCoverPath,
            networkUrl: picked.cacheCoverUrl,
            width: 44,
            height: 60,
            borderRadius: AppRadius.smR,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  picked.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    FilledButton.tonal(
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => _openWorkDetail(
                        pathWord: picked.pathWord,
                        isNovel: picked.isNovel,
                        source: picked.source,
                      ),
                      child: Text(l10n.statsRandomPickOpen),
                    ),
                    TextButton(
                      style: const ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _pickRandomDustyWork,
                      child: Text(l10n.statsRandomPickAnother),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _pickRandomDustyWork() {
    final l10n = AppLocalizations.of(context)!;
    final next = _offlineBundle.pickRandomDustyWork(
      domain: _domain,
      hidePica: _hidePicaActive,
      excludeId: _pickedDustyWork?.pathWord,
    );
    if (next == null) {
      showToast(context, l10n.statsRandomPickEmpty);
      return;
    }
    _setState(() => _pickedDustyWork = next);
  }
}
