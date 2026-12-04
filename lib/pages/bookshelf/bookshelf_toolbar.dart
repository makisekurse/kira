part of '../bookshelf_page.dart';

enum _BookshelfMenuAction { markAllSeen, resync }

extension _BookshelfToolbar on _BookshelfPageState {
  void _setOrdering(BuildContext context, String ordering) {
    Navigator.pop(context);
    if (_ordering == ordering) return;
    _setState(() => _ordering = ordering);
    _user.setBookshelfOrdering(ordering);
    unawaited(_load(silent: true, force: true));
  }

  double _toolbarContentHeight(BuildContext context) {
    // 顶部搜索操作行 (40) + 间距 (8) + 筛选胶囊行 (36) + 上下边距 (12)
    // 同步中时底部追加进度提示条 (22)。
    const baseHeight = 6.0 + 40.0 + 8.0 + 36.0 + 6.0;
    return _syncingAll ? baseHeight + 22.0 : baseHeight;
  }

  IconData _viewModeIcon(_BookshelfViewMode mode) => switch (mode) {
    _BookshelfViewMode.grid3 => Icons.grid_view_rounded,
    _BookshelfViewMode.grid4 => Icons.apps_rounded,
    _BookshelfViewMode.list => Icons.view_agenda_outlined,
  };

  Widget _buildToolbar(BuildContext context, double hp) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final updatedCount = _updatedCount;
    final unreadCount = _unreadCount;
    final downloadedCount = _downloadedCount;
    final totalDisplay = _total > 0 ? _total : _items.length;

    return Padding(
      padding: EdgeInsets.fromLTRB(hp, 6, hp, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('bookshelf-search-field'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    style: tt.bodyMedium,
                    decoration: InputDecoration(
                      hintText: l10n.bookshelfSearchHint,
                      hintStyle: tt.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: AppIconSize.md,
                        color: cs.onSurfaceVariant,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              key: const ValueKey('bookshelf-search-clear'),
                              tooltip: l10n.searchClearTooltip,
                              iconSize: AppIconSize.md,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              icon: const Icon(Icons.close_rounded),
                              onPressed: _clearSearch,
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: cs.surfaceContainerHighest.withValues(
                        alpha: 0.65,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: AppSpacing.sm,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: AppRadius.fullR,
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                IconButton(
                  key: const ValueKey('bookshelf-view-mode-btn'),
                  tooltip: l10n.bookshelfSwitchViewTooltip,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: Icon(_viewModeIcon(_viewMode), size: AppIconSize.lg),
                  onPressed: _cycleViewMode,
                ),
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    IconButton(
                      key: const ValueKey('bookshelf-sort-btn'),
                      tooltip: l10n.sortMethod,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      icon: const Icon(
                        Icons.sort_rounded,
                        size: AppIconSize.lg,
                      ),
                      onPressed: () => _showOrderingSheet(context),
                    ),
                    if (_pinUpdates)
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                PopupMenuButton<_BookshelfMenuAction>(
                  key: const ValueKey('bookshelf-more-menu'),
                  tooltip: l10n.bookshelfMoreActionsTooltip,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  onSelected: (action) {
                    switch (action) {
                      case _BookshelfMenuAction.markAllSeen:
                        unawaited(_confirmMarkAllUpdatesSeen(context));
                      case _BookshelfMenuAction.resync:
                        unawaited(_load(force: true));
                    }
                  },
                  itemBuilder: (context) => [
                    if (_cacheTimeLabel.isNotEmpty)
                      PopupMenuItem<_BookshelfMenuAction>(
                        enabled: false,
                        height: 32,
                        child: Text(
                          _cacheTimeLabel,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    PopupMenuItem<_BookshelfMenuAction>(
                      value: _BookshelfMenuAction.markAllSeen,
                      enabled: updatedCount > 0,
                      child: Row(
                        children: [
                          const Icon(Icons.done_all, size: AppIconSize.md),
                          const SizedBox(width: AppSpacing.sm),
                          Text(
                            updatedCount > 0
                                ? '${l10n.markAllUpdatesSeen} ($updatedCount)'
                                : l10n.markAllUpdatesSeen,
                          ),
                        ],
                      ),
                    ),
                    PopupMenuItem<_BookshelfMenuAction>(
                      value: _BookshelfMenuAction.resync,
                      child: Row(
                        children: [
                          const Icon(Icons.sync_rounded, size: AppIconSize.md),
                          const SizedBox(width: AppSpacing.sm),
                          Text(l10n.bookshelfResyncAll),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                ChoiceChip(
                  key: const ValueKey('bookshelf-filter-all'),
                  label: Text(
                    totalDisplay > 0
                        ? '${l10n.bookshelfFilterAll} ($totalDisplay)'
                        : l10n.bookshelfFilterAll,
                  ),
                  selected: _filter == _BookshelfFilter.all,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) => _setFilter(_BookshelfFilter.all),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilterChip(
                  key: const ValueKey('bookshelf-filter-updated'),
                  label: Text(
                    updatedCount > 0
                        ? '${l10n.hasUpdate} ($updatedCount)'
                        : l10n.hasUpdate,
                  ),
                  selected: _filter == _BookshelfFilter.updated,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (selected) => _setFilter(
                    selected ? _BookshelfFilter.updated : _BookshelfFilter.all,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                ChoiceChip(
                  key: const ValueKey('bookshelf-filter-unread'),
                  label: Text(
                    unreadCount > 0
                        ? '${l10n.bookshelfFilterUnread} ($unreadCount)'
                        : l10n.bookshelfFilterUnread,
                  ),
                  selected: _filter == _BookshelfFilter.unread,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (selected) => _setFilter(
                    selected ? _BookshelfFilter.unread : _BookshelfFilter.all,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                ChoiceChip(
                  key: const ValueKey('bookshelf-filter-downloaded'),
                  label: Text(
                    downloadedCount > 0
                        ? '${l10n.bookshelfFilterDownloaded} ($downloadedCount)'
                        : l10n.bookshelfFilterDownloaded,
                  ),
                  selected: _filter == _BookshelfFilter.downloaded,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (selected) => _setFilter(
                    selected
                        ? _BookshelfFilter.downloaded
                        : _BookshelfFilter.all,
                  ),
                ),
                if (updatedCount > 0) ...[
                  const SizedBox(width: AppSpacing.sm),
                  ActionChip(
                    key: const ValueKey('bookshelf-mark-all-seen'),
                    avatar: const Icon(Icons.done_all, size: AppIconSize.sm),
                    label: Text(l10n.markAllUpdatesSeen),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: () =>
                        unawaited(_confirmMarkAllUpdatesSeen(context)),
                  ),
                ],
              ],
            ),
          ),
          if (_syncingAll)
            SizedBox(
              height: 22,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.bookshelfSyncingProgress(
                            _items.length,
                            _total > _items.length ? _total : _items.length,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurfaceVariant, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  LinearProgressIndicator(
                    minHeight: 2,
                    value: _total > 0
                        ? (_items.length / _total).clamp(0.0, 1.0)
                        : null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmMarkAllUpdatesSeen(BuildContext context) async {
    final count = _updatedCount;
    if (count == 0) return;
    final l10n = AppLocalizations.of(context)!;
    final isIncomplete = _syncingAll || (_total > 0 && _items.length < _total);
    final message = isIncomplete
        ? l10n.bookshelfMarkAllSeenConfirmSyncing(_items.length, _total, count)
        : l10n.bookshelfMarkAllSeenConfirm(count);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.bookshelfMarkAllSeenTitle),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.confirmButton),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _markAllUpdatesSeen();
    }
  }

  void _showOrderingSheet(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    showAppSheet<void>(
      context,
      child: StatefulBuilder(
        builder: (sheetContext, setSheetState) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Text(l10n.sortMethod, style: tt.titleMedium),
              ),
              OrderingTile(
                icon: Icons.update,
                title: l10n.sortByUpdateTime,
                subtitle: l10n.sortByUpdateTimeDesc(l10n.comicLabel),
                selected: _ordering == ApiOrdering.datetimeUpdated,
                onTap: () =>
                    _setOrdering(sheetContext, ApiOrdering.datetimeUpdated),
              ),
              OrderingTile(
                icon: Icons.favorite_border,
                title: l10n.sortByFavoriteTime,
                subtitle: l10n.sortByFavoriteTimeDesc,
                selected: _ordering == ApiOrdering.datetimeModifier,
                onTap: () =>
                    _setOrdering(sheetContext, ApiOrdering.datetimeModifier),
              ),
              OrderingTile(
                icon: Icons.history,
                title: l10n.sortByBrowseTime,
                subtitle: l10n.sortByBrowseTimeDesc,
                selected: _ordering == ApiOrdering.datetimeBrowse,
                onTap: () =>
                    _setOrdering(sheetContext, ApiOrdering.datetimeBrowse),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('bookshelf-pin-updates-switch'),
                secondary: const Icon(Icons.push_pin_outlined),
                title: Text(l10n.bookshelfPinUpdatesTitle),
                subtitle: Text(l10n.bookshelfPinUpdatesDesc),
                value: _pinUpdates,
                onChanged: (value) {
                  _setPinUpdates(value);
                  setSheetState(() {});
                },
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: SegmentedButton<_BookshelfViewMode>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: _BookshelfViewMode.grid3,
                      icon: const Icon(Icons.grid_view_rounded, size: 18),
                      label: Text(l10n.bookshelfViewGrid3),
                    ),
                    ButtonSegment(
                      value: _BookshelfViewMode.grid4,
                      icon: const Icon(Icons.apps_rounded, size: 18),
                      label: Text(l10n.bookshelfViewGrid4),
                    ),
                    ButtonSegment(
                      value: _BookshelfViewMode.list,
                      icon: const Icon(Icons.view_agenda_outlined, size: 18),
                      label: Text(l10n.bookshelfViewList),
                    ),
                  ],
                  selected: {_viewMode},
                  onSelectionChanged: (selection) {
                    if (selection.isEmpty) return;
                    _setViewMode(selection.first);
                    setSheetState(() {});
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        ),
      ),
    );
  }
}
