part of '../cache_management_page.dart';

class _StorageOverviewCard extends StatelessWidget {
  const _StorageOverviewCard({
    required this.regenerableBytes,
    this.protectedAssetsBytes = 0,
    required this.modelsAndFontsBytes,
    required this.offlineDownloadsBytes,
    required this.localPrefsBytes,
    required this.localEntryCount,
    required this.formatBytes,
    required this.onSafeClean,
  });

  final int regenerableBytes;
  final int protectedAssetsBytes;
  final int modelsAndFontsBytes;
  final int offlineDownloadsBytes;
  final int localPrefsBytes;
  final int localEntryCount;
  final String Function(int bytes) formatBytes;
  final VoidCallback onSafeClean;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final grandTotal =
        regenerableBytes +
        protectedAssetsBytes +
        modelsAndFontsBytes +
        offlineDownloadsBytes +
        localPrefsBytes;
    final hasAnyCleanable = regenerableBytes > 0 || protectedAssetsBytes > 0;

    final segments = <(Color, String, int)>[
      (cs.primary, l10n.cacheRegenerableLabel, regenerableBytes),
      if (protectedAssetsBytes > 0)
        (AppStatusColors.success(cs), '导入/导出与已下载超分', protectedAssetsBytes),
      (cs.tertiary, l10n.cacheModelsAndFontsLabel, modelsAndFontsBytes),
      (cs.secondary, l10n.cacheOfflineDownloadsLabel, offlineDownloadsBytes),
      (cs.outline, l10n.cacheLocalPrefsAndHistoryLabel, localPrefsBytes),
    ];

    return Card(
      color: cs.surfaceBright,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${l10n.cacheOverviewTitle} · ${formatBytes(grandTotal)}',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        l10n.cacheSummary(
                          localEntryCount,
                          formatBytes(grandTotal),
                        ),
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton.tonalIcon(
                  key: const ValueKey('cache-safe-clean-btn'),
                  onPressed: hasAnyCleanable ? onSafeClean : null,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                  label: Text(l10n.cacheSafeCleanButton),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 8,
                child: grandTotal <= 0
                    ? ColoredBox(color: cs.surfaceContainerHighest)
                    : Row(
                        children: [
                          for (final (color, _, bytes) in segments)
                            if (bytes > 0)
                              Expanded(
                                flex: (bytes * 1000 / grandTotal).ceil().clamp(
                                  1,
                                  1000,
                                ),
                                child: ColoredBox(color: color),
                              ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: 4,
              children: [
                for (final (color, label, bytes) in segments)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$label ${formatBytes(bytes)}',
                        style: tt.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _SrTreeRowKind { comic, chapter, profile }

class _SrTreeRow {
  const _SrTreeRow.comic(this.comic)
    : kind = _SrTreeRowKind.comic,
      chapter = null,
      profile = null;

  const _SrTreeRow.chapter(this.comic, this.chapter)
    : kind = _SrTreeRowKind.chapter,
      profile = null;

  const _SrTreeRow.profile(this.comic, this.chapter, this.profile)
    : kind = _SrTreeRowKind.profile;

  final _SrTreeRowKind kind;
  final SrCacheComicEntry comic;
  final SrCacheChapterEntry? chapter;
  final SrCacheProfileEntry? profile;
}

class _SrDiskCacheSectionCard extends StatelessWidget {
  const _SrDiskCacheSectionCard({
    required this.inventory,
    required this.downloadedChapterScopes,
    required this.limitMb,
    required this.persistVulkanCache,
    required this.maxEntriesHeight,
    required this.expanded,
    required this.expandedComicPaths,
    required this.expandedChapterPaths,
    required this.listScrollController,
    required this.formatBytes,
    required this.srBatchSelecting,
    required this.selectedChapterPaths,
    required this.skipConfirmInSession,
    required this.onToggleExpanded,
    required this.onToggleComicExpanded,
    required this.onToggleChapterExpanded,
    required this.onLimitChanged,
    required this.onPersistVulkanCacheChanged,
    required this.onClearAll,
    required this.onDeleteComic,
    required this.onDeleteChapter,
    required this.onDeleteProfile,
    required this.onToggleBatchSelecting,
    required this.onToggleComicSelected,
    required this.onToggleChapterSelected,
    required this.onDeleteSelectedChapters,
    required this.onOpenOfflineTransfer,
    required this.onResetSkipConfirm,
  });

  final SrCacheInventory inventory;
  final Set<String> downloadedChapterScopes;
  final int limitMb;
  final bool persistVulkanCache;
  final double maxEntriesHeight;
  final bool expanded;
  final Set<String> expandedComicPaths;
  final Set<String> expandedChapterPaths;
  final ScrollController listScrollController;
  final String Function(int bytes) formatBytes;
  final bool srBatchSelecting;
  final Set<String> selectedChapterPaths;
  final bool skipConfirmInSession;
  final VoidCallback onToggleExpanded;
  final ValueChanged<String> onToggleComicExpanded;
  final ValueChanged<String> onToggleChapterExpanded;
  final ValueChanged<int> onLimitChanged;
  final ValueChanged<bool> onPersistVulkanCacheChanged;
  final VoidCallback onClearAll;
  final ValueChanged<SrCacheComicEntry> onDeleteComic;
  final ValueChanged<SrCacheChapterEntry> onDeleteChapter;
  final ValueChanged<SrCacheProfileEntry> onDeleteProfile;
  final VoidCallback onToggleBatchSelecting;
  final ValueChanged<SrCacheComicEntry> onToggleComicSelected;
  final ValueChanged<SrCacheChapterEntry> onToggleChapterSelected;
  final VoidCallback onDeleteSelectedChapters;
  final VoidCallback onOpenOfflineTransfer;
  final VoidCallback onResetSkipConfirm;

  String _limitLabel(AppLocalizations l10n, int mb) {
    if (mb <= 0) return l10n.backupRetentionUnlimited;
    if (mb >= 1024 && mb % 1024 == 0) return '${mb ~/ 1024} GB';
    return '$mb MB';
  }

  List<_SrTreeRow> _buildVisibleRows() {
    final rows = <_SrTreeRow>[];
    for (final comic in inventory.comics) {
      rows.add(_SrTreeRow.comic(comic));
      if (!expandedComicPaths.contains(comic.dirPath)) continue;
      for (final chapter in comic.chapters) {
        rows.add(_SrTreeRow.chapter(comic, chapter));
        if (!expandedChapterPaths.contains(chapter.dirPath)) continue;
        for (final profile in chapter.profiles) {
          rows.add(_SrTreeRow.profile(comic, chapter, profile));
        }
      }
    }
    return rows;
  }

  Widget _buildRow(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    _SrTreeRow row,
  ) {
    switch (row.kind) {
      case _SrTreeRowKind.comic:
        final comic = row.comic;
        final comicExpanded = expandedComicPaths.contains(comic.dirPath);
        final totalChapters = comic.chapters.length;
        final selectedInComic = comic.chapters
            .where((c) => selectedChapterPaths.contains(c.dirPath))
            .length;
        final bool? comicCheckValue = selectedInComic == 0
            ? false
            : (selectedInComic == totalChapters ? true : null);
        return ListTile(
          key: ValueKey('sr-comic-${comic.dirPath}'),
          onTap: () => onToggleComicExpanded(comic.dirPath),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          leading: srBatchSelecting
              ? Checkbox(
                  key: ValueKey('cache-sr-select-comic-${comic.comicPathWord}'),
                  tristate: true,
                  value: comicCheckValue,
                  onChanged: (_) => onToggleComicSelected(comic),
                )
              : null,
          title: Text(
            comic.comicName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${comic.chapters.length} 话 · ${comic.pageCount} 页 · ${formatBytes(comic.bytes)}',
            style: tt.bodySmall,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!srBatchSelecting)
                IconButton(
                  key: ValueKey('cache-sr-delete-comic-${comic.comicPathWord}'),
                  tooltip: l10n.deleteButton,
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => onDeleteComic(comic),
                ),
              Icon(
                comicExpanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
            ],
          ),
        );
      case _SrTreeRowKind.chapter:
        final chapter = row.chapter!;
        final chapterExpanded = expandedChapterPaths.contains(chapter.dirPath);
        final scope = SrDiskCache.chapterScopeKey(
          chapter.comicPathWord,
          chapter.chapterUuid,
        );
        final isDownloaded = downloadedChapterScopes.contains(scope);
        final tags = <String>[
          if (chapter.imported) '已导入·受保护',
          if (isDownloaded) '已下载',
        ];
        final subtitleText = [
          '${chapter.pageCount} 页 · ${formatBytes(chapter.bytes)}',
          ...tags,
        ].join(' · ');
        return ListTile(
          key: ValueKey('sr-chapter-${chapter.dirPath}'),
          onTap: () => onToggleChapterExpanded(chapter.dirPath),
          contentPadding: EdgeInsets.only(
            left: srBatchSelecting ? 20 : 28,
            right: 16,
          ),
          leading: srBatchSelecting
              ? Checkbox(
                  key: ValueKey(
                    'cache-sr-select-chapter-${chapter.comicPathWord}-${chapter.chapterUuid}',
                  ),
                  value: selectedChapterPaths.contains(chapter.dirPath),
                  onChanged: (_) => onToggleChapterSelected(chapter),
                )
              : null,
          title: Text(
            chapter.chapterName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            subtitleText,
            style: tt.bodySmall?.copyWith(
              color: chapter.imported ? AppStatusColors.success(cs) : null,
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!srBatchSelecting)
                IconButton(
                  key: ValueKey(
                    'cache-sr-delete-chapter-${chapter.comicPathWord}-${chapter.chapterUuid}',
                  ),
                  tooltip: l10n.deleteButton,
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  onPressed: () => onDeleteChapter(chapter),
                ),
              Icon(
                chapterExpanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
            ],
          ),
        );
      case _SrTreeRowKind.profile:
        final profile = row.profile!;
        return ListTile(
          key: ValueKey('sr-profile-${profile.dirPath}'),
          dense: true,
          contentPadding: const EdgeInsets.only(left: 44, right: 16),
          title: Text(
            profile.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${profile.pageCount} 页 · ${formatBytes(profile.bytes)}',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          trailing: srBatchSelecting
              ? null
              : IconButton(
                  key: ValueKey(
                    'cache-sr-delete-profile-${profile.comicPathWord}-${profile.chapterUuid}-${profile.profileId}',
                  ),
                  tooltip: l10n.deleteButton,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: () => onDeleteProfile(profile),
                ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isEmpty = inventory.comics.isEmpty && inventory.totalBytes == 0;
    final rows = expanded && !isEmpty
        ? _buildVisibleRows()
        : const <_SrTreeRow>[];

    return Card(
      key: const ValueKey('cache-sr-disk-card'),
      color: cs.surfaceBright,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('cache-sr-disk-tile'),
            onTap: onToggleExpanded,
            leading: const Icon(Icons.auto_fix_high_outlined),
            title: Text(l10n.cacheSrDiskSection),
            subtitle: Text(
              isEmpty
                  ? '${l10n.cacheSrDiskEmpty} · ${_limitLabel(l10n, limitMb)} · ${persistVulkanCache ? 'Vulkan 落盘' : 'Vulkan 阅后即删'}'
                  : '${inventory.totalPages} 页 · ${formatBytes(inventory.totalBytes)} · ${_limitLabel(l10n, limitMb)} · ${persistVulkanCache ? 'Vulkan 落盘' : 'Vulkan 阅后即删'}',
              style: tt.bodySmall,
            ),
            trailing: Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            ),
          ),
          if (expanded) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    key: const ValueKey('cache-sr-persist-vulkan-switch'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text('Vulkan 离线增强写入持久缓存'),
                    subtitle: const Text('关闭时仅 AI 精修落盘，Vulkan 增强阅后即删，无需手动清理'),
                    value: persistVulkanCache,
                    onChanged: onPersistVulkanCacheChanged,
                  ),
                  const Divider(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.cacheSrDiskLimitLabel,
                          style: tt.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        key: const ValueKey('cache-sr-disk-clear-all'),
                        onPressed: isEmpty ? null : onClearAll,
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                        ),
                        label: Text(l10n.cacheClearButton),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (final mb in ReaderSettings.srCacheLimitMbOptions)
                        ChoiceChip(
                          key: ValueKey('cache-sr-limit-$mb'),
                          label: Text(_limitLabel(l10n, mb)),
                          selected: limitMb == mb,
                          onSelected: (selected) {
                            if (selected) onLimitChanged(mb);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!isEmpty)
                        OutlinedButton.icon(
                          key: const ValueKey('cache-sr-batch-toggle'),
                          onPressed: onToggleBatchSelecting,
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: Icon(
                            srBatchSelecting
                                ? Icons.close_rounded
                                : Icons.checklist_rounded,
                            size: 16,
                          ),
                          label: Text(srBatchSelecting ? '退出批量删除' : '批量删除章节'),
                        ),
                      if (!isEmpty && srBatchSelecting)
                        FilledButton.icon(
                          key: const ValueKey('cache-sr-batch-delete-btn'),
                          onPressed: selectedChapterPaths.isEmpty
                              ? null
                              : onDeleteSelectedChapters,
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(
                            Icons.delete_sweep_rounded,
                            size: 16,
                          ),
                          label: Text('删除已选 (${selectedChapterPaths.length})'),
                        ),
                      if (!srBatchSelecting)
                        OutlinedButton.icon(
                          key: const ValueKey('cache-sr-offline-transfer-btn'),
                          onPressed: onOpenOfflineTransfer,
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                          label: const Text('资源包导入/导出'),
                        ),
                      if (!isEmpty && !srBatchSelecting && skipConfirmInSession)
                        InputChip(
                          key: const ValueKey('cache-sr-skip-confirm-chip'),
                          label: const Text('本次连续删免确认'),
                          onDeleted: onResetSkipConfirm,
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (!isEmpty) ...[
              const Divider(height: 1),
              Builder(
                builder: (context) {
                  final textScale = MediaQuery.textScalerOf(context)
                      .scale(1)
                      .clamp(1.0, 1.8);
                  final estimatedHeight = rows.length * (72.0 * textScale);
                  return SizedBox(
                    key: const ValueKey('cache-sr-disk-list-box'),
                    height: math.min(maxEntriesHeight, estimatedHeight),
                    child: Scrollbar(
                      controller: listScrollController,
                      child: ListView.builder(
                        key: const PageStorageKey<String>('cache-sr-disk-list'),
                        controller: listScrollController,
                        primary: false,
                        padding: EdgeInsets.zero,
                        itemCount: rows.length,
                        itemBuilder: (context, index) =>
                            _buildRow(l10n, cs, tt, rows[index]),
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _OtherTempCacheCard extends StatefulWidget {
  const _OtherTempCacheCard({
    required this.items,
    required this.formatBytes,
    required this.onClearItem,
  });

  final List<_TempDiagnosticItem> items;
  final String Function(int bytes) formatBytes;
  final ValueChanged<_TempDiagnosticItem> onClearItem;

  @override
  State<_OtherTempCacheCard> createState() => _OtherTempCacheCardState();
}

class _OtherTempCacheCardState extends State<_OtherTempCacheCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = widget.items;
    final totalCount = items.fold<int>(0, (sum, i) => sum + i.fileCount);
    final totalBytes = items.fold<int>(0, (sum, i) => sum + i.sizeBytes);

    // 不使用 ExpansionTile，避免外层 ListView 的 PageStorageKey<String> 滚动偏移(double)
    // 被 Expansible.initState 误读为 bool? 引发灰白屏 ErrorWidget。
    return Card(
      key: const ValueKey('cache-other-temp-card'),
      color: cs.surfaceBright,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            key: const ValueKey('cache-other-temp-tile'),
            onTap: () => setState(() => _expanded = !_expanded),
            leading: const Icon(Icons.folder_delete_outlined),
            title: Text(l10n.cacheOtherTempSection),
            subtitle: Text(
              l10n.cacheFileCountSize(
                totalCount,
                widget.formatBytes(totalBytes),
              ),
              style: tt.bodySmall,
            ),
            trailing: Icon(
              _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1),
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              ListTile(
                dense: true,
                leading: Icon(items[i].icon, size: 20),
                title: Text(items[i].label),
                subtitle: Text(
                  l10n.cacheFileCountSize(
                    items[i].fileCount,
                    widget.formatBytes(items[i].sizeBytes),
                  ),
                  style: tt.bodySmall,
                ),
                trailing: TextButton(
                  onPressed: items[i].isEmpty
                      ? null
                      : () => widget.onClearItem(items[i]),
                  child: Text(l10n.cacheClearButton),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _OfflineDownloadsSummaryCard extends StatelessWidget {
  const _OfflineDownloadsSummaryCard({
    required this.summary,
    required this.formatBytes,
    required this.onOpenDownloadCenter,
    required this.onOpenOfflineTransfer,
  });

  final _OfflineDownloadsSummary summary;
  final String Function(int bytes) formatBytes;
  final VoidCallback onOpenDownloadCenter;
  final VoidCallback onOpenOfflineTransfer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Card(
      key: const ValueKey('cache-offline-downloads-card'),
      color: cs.surfaceBright,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.download_done_rounded),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${l10n.cacheOfflineDownloadsLabel} · ${formatBytes(summary.totalBytes)}',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '漫画 ${summary.comicCount} 部 (${formatBytes(summary.comicBytes)}) · '
                        '轻小说 ${summary.novelCount} 部 (${formatBytes(summary.novelBytes)})',
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('cache-offline-transfer-btn'),
                  onPressed: onOpenOfflineTransfer,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                  label: const Text('资源包导入/导出'),
                ),
                FilledButton.tonal(
                  onPressed: onOpenDownloadCenter,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(l10n.cacheOpenDownloadCenter),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
