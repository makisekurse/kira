part of '../stats_page.dart';

extension _StatsTagsSection on _StatsPageState {
  Widget _buildTagsSection(StatsViewData view) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = _statsDomainAccent(cs, view.domain);
    final tags = view.tagsForSort(_tagSort);
    final displayTags = tags.take(8).toList(growable: false);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(title: l10n.statsTopTags, icon: Icons.style_outlined),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: AppSpacing.xs,
                  children: [
                    ChoiceChip(
                      key: const ValueKey('stats-tag-sort-duration'),
                      visualDensity: VisualDensity.compact,
                      label: Text(l10n.statsTagSortDuration),
                      selected: _tagSort == StatsTagSort.duration,
                      onSelected: (_) => _setState(() {
                        _tagSort = StatsTagSort.duration;
                        _selectedRadarIndex = null;
                      }),
                    ),
                    ChoiceChip(
                      key: const ValueKey('stats-tag-sort-count'),
                      visualDensity: VisualDensity.compact,
                      label: Text(l10n.statsTagSortCount),
                      selected: _tagSort == StatsTagSort.count,
                      onSelected: (_) => _setState(() {
                        _tagSort = StatsTagSort.count;
                        _selectedRadarIndex = null;
                      }),
                    ),
                  ],
                ),
                SegmentedButton<bool>(
                  key: const ValueKey('stats-tag-view-toggle'),
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(l10n.statsTagViewList),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(l10n.statsTagViewRadar),
                    ),
                  ],
                  selected: {_tagsRadarMode},
                  onSelectionChanged: (sel) => _setState(() {
                    _tagsRadarMode = sel.single;
                    _selectedRadarIndex = null;
                  }),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (displayTags.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text(
                  l10n.statsNoTags,
                  textAlign: TextAlign.center,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else if (_tagsRadarMode)
              _buildTagRadarBody(l10n, accent, displayTags)
            else
              for (var i = 0; i < displayTags.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.sm),
                _buildTagRow(l10n, cs, tt, accent, displayTags[i]),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildTagRadarBody(
    AppLocalizations l10n,
    Color accent,
    List<TagStat> tags,
  ) {
    final radarItems = tags.take(6).toList(growable: false);
    final entries = [
      for (final t in radarItems)
        StatsRadarEntry(
          label: t.name,
          value: _tagSort == StatsTagSort.duration && t.durationSeconds > 0
              ? t.durationSeconds.toDouble()
              : t.chaptersCount.toDouble(),
          valueText: '${(t.shareRatio * 100).round()}%',
        ),
    ];
    return StatsRadarChart(
      key: ValueKey('stats-tag-radar-${_tagSort.name}'),
      entries: entries,
      fillColor: accent,
      strokeColor: accent,
      selectedIndex: _selectedRadarIndex,
      emptyText: l10n.statsTagRadarMinHint,
      onVertexTap: (idx) {
        if (idx < 0 || idx >= radarItems.length) return;
        _setState(() => _selectedRadarIndex = idx);
        _showTagWorksSheet(radarItems[idx]);
      },
    );
  }

  Widget _buildTagRow(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    Color accent,
    TagStat tag,
  ) {
    final pct = (tag.shareRatio * 100).round();
    final meta = tag.durationSeconds > 0
        ? l10n.statsTagMetaWithDuration(
            tag.worksCount,
            tag.chaptersCount,
            _statsFormatDuration(l10n, tag.durationSeconds),
          )
        : l10n.statsTagMetaNoDuration(tag.worksCount, tag.chaptersCount);

    return InkWell(
      key: ValueKey('stats-tag-row-${tag.name}'),
      borderRadius: AppRadius.smR,
      onTap: () => _showTagWorksSheet(tag),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tag.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    '$meta · $pct%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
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
                value: tag.shareRatio.clamp(0.03, 1.0),
                minHeight: 7,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(accent),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showTagWorksSheet(TagStat tag) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    showAppSheet<void>(
      context,
      maxHeightFactor: 0.74,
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.statsTagSheetTitle(tag.name),
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    context.goNamed(AppRoutes.search);
                  },
                  icon: const Icon(Icons.search_rounded, size: AppIconSize.sm),
                  label: Text(l10n.statsTagSearchAction),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            for (var i = 0; i < tag.matchingWorks.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.xs),
              _buildTopWorkTile(
                l10n,
                cs,
                tt,
                tag.matchingWorks[i],
                rank: i + 1,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
