part of '../stats_page.dart';

extension _StatsSettingsSheet on _StatsPageState {
  void _showSettingsSheet() {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    var isNovelTab = _domain == StatsDomain.novel;
    var config = _snapshot?.config ?? const ReadingStatsConfig();

    showAppSheet<void>(
      context,
      maxHeightFactor: 0.86,
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          final goalMode = StatsGoalMode.fromWire(config.goalMode);
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.statsSettings,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: AppSpacing.sm),
                // 总开关
                SettingsSection(
                  child: SwitchListTile(
                    key: const ValueKey('stats-master-switch'),
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.insights_rounded),
                    title: Text(l10n.statsDisableButton),
                    value: _reader.readingStatsEnabled,
                    onChanged: (value) async {
                      if (!value) {
                        await _reader.setReadingStatsEnabled(false);
                        if (!ctx.mounted) return;
                        setSheetState(() {});
                        if (!mounted) return;
                        _setState(() {
                          _snapshot = null;
                          _loading = false;
                          _error = null;
                        });
                        Navigator.pop(ctx);
                      }
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                // 阅读目标配置（持久化至 reading_stats_v1 内置 config，兼容 v2 备份白名单）
                SettingsSection(
                  key: const ValueKey('stats-goal-settings-card'),
                  icon: Icons.track_changes_rounded,
                  title: l10n.statsGoalSectionTitle,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(l10n.statsGoalEnableTitle),
                        value: config.goalEnabled,
                        onChanged: (v) async {
                          final updated = await _updateStatsConfig(
                            ctx,
                            () => ReadingStats.updateConfig(goalEnabled: v),
                          );
                          if (updated != null && ctx.mounted) {
                            setSheetState(() => config = updated);
                          }
                        },
                      ),
                      if (config.goalEnabled) ...[
                        const SizedBox(height: AppSpacing.xs),
                        SegmentedButton<StatsGoalMode>(
                          key: const ValueKey('stats-goal-mode-selector'),
                          showSelectedIcon: false,
                          segments: [
                            ButtonSegment(
                              value: StatsGoalMode.daily,
                              label: Text(l10n.statsGoalModeDaily),
                            ),
                            ButtonSegment(
                              value: StatsGoalMode.weekly,
                              label: Text(l10n.statsGoalModeWeekly),
                            ),
                          ],
                          selected: {goalMode},
                          onSelectionChanged: (sel) async {
                            final updated = await _updateStatsConfig(
                              ctx,
                              () => ReadingStats.updateConfig(
                                goalMode: sel.single.wireValue,
                              ),
                            );
                            if (updated != null && ctx.mounted) {
                              setSheetState(() => config = updated);
                            }
                          },
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        if (goalMode == StatsGoalMode.daily) ...[
                          Text(
                            l10n.statsGoalMinutesValue(config.dailyGoalMinutes),
                            style: tt.bodyMedium,
                          ),
                          Slider(
                            value: config.dailyGoalMinutes
                                .clamp(10, 180)
                                .toDouble(),
                            min: 10,
                            max: 180,
                            divisions: 34,
                            label: '${config.dailyGoalMinutes}',
                            onChanged: (v) => setSheetState(
                              () => config = config.copyWith(
                                dailyGoalMinutes: (v / 5).round() * 5,
                              ),
                            ),
                            onChangeEnd: (v) async {
                              final minutes = (v / 5).round() * 5;
                              final updated = await _updateStatsConfig(
                                ctx,
                                () => ReadingStats.updateConfig(
                                  dailyGoalMinutes: minutes,
                                ),
                              );
                              if (updated != null && ctx.mounted) {
                                setSheetState(() => config = updated);
                              }
                            },
                          ),
                        ] else ...[
                          Text(
                            l10n.statsGoalDaysValue(config.weeklyGoalDays),
                            style: tt.bodyMedium,
                          ),
                          Slider(
                            value: config.weeklyGoalDays.clamp(1, 7).toDouble(),
                            min: 1,
                            max: 7,
                            divisions: 6,
                            label: '${config.weeklyGoalDays}',
                            onChanged: (v) => setSheetState(
                              () => config = config.copyWith(
                                weeklyGoalDays: v.round(),
                              ),
                            ),
                            onChangeEnd: (v) async {
                              final updated = await _updateStatsConfig(
                                ctx,
                                () => ReadingStats.updateConfig(
                                  weeklyGoalDays: v.round(),
                                ),
                              );
                              if (updated != null && ctx.mounted) {
                                setSheetState(() => config = updated);
                              }
                            },
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                // 哔咔隐私口径配置
                SettingsSection(
                  key: const ValueKey('stats-privacy-settings-card'),
                  icon: Icons.shield_outlined,
                  title: l10n.statsPrivacySectionTitle,
                  child: RadioGroup<String>(
                    groupValue: config.picaPrivacyMode,
                    onChanged: (value) async {
                      if (value == null) return;
                      final updated = await _updateStatsConfig(
                        ctx,
                        () => ReadingStats.updateConfig(picaPrivacyMode: value),
                      );
                      if (updated != null && ctx.mounted) {
                        setSheetState(() => config = updated);
                      }
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RadioListTile<String>(
                          value: ReadingStatsConfig.picaPrivacyFull,
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.statsPrivacyFullTitle),
                          subtitle: Text(
                            l10n.statsPrivacyFullDesc,
                            style: tt.bodySmall,
                          ),
                        ),
                        RadioListTile<String>(
                          value: ReadingStatsConfig.picaPrivacyDurationOnly,
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.statsPrivacyDurationOnlyTitle),
                          subtitle: Text(
                            l10n.statsPrivacyDurationOnlyDesc,
                            style: tt.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                // 漫画/小说模块显示与拖拽排序（沿用 ReaderSettings 键）
                SegmentedButton<bool>(
                  key: const ValueKey('stats-settings-tabs'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(
                        l10n.comicTabLabel,
                        key: const ValueKey('stats-settings-comic-tab'),
                      ),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(
                        l10n.novelTitle,
                        key: const ValueKey('stats-settings-novel-tab'),
                      ),
                    ),
                  ],
                  selected: {isNovelTab},
                  onSelectionChanged: (sel) =>
                      setSheetState(() => isNovelTab = sel.single),
                ),
                const SizedBox(height: AppSpacing.sm),
                ..._buildDomainSettingsGroup(
                  ctx,
                  setSheetState,
                  cs,
                  tt,
                  isNovel: isNovelTab,
                ),
                const SizedBox(height: AppSpacing.sm),
                // 清除数据操作卡
                SettingsSection(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        key: ValueKey(
                          'stats-${isNovelTab ? 'novel' : 'comic'}-clear',
                        ),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.delete_sweep_outlined),
                        title: Text(
                          '${l10n.statsClearButton}（${isNovelTab ? l10n.novelTitle : l10n.comicTabLabel}）',
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          unawaited(_clearDomainData(isNovel: isNovelTab));
                        },
                      ),
                      if (!_pica.hideEntry)
                        ListTile(
                          key: const ValueKey('stats-pica-clear'),
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.visibility_off_outlined),
                          title: Text(l10n.statsClearPicaButton),
                          onTap: () {
                            Navigator.pop(ctx);
                            unawaited(_clearPicaOnlyData());
                          },
                        ),
                      ListTile(
                        key: const ValueKey('stats-all-clear'),
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.delete_forever_outlined,
                          color: AppStatusColors.danger(cs),
                        ),
                        title: Text(
                          l10n.statsClearAllButton,
                          style: TextStyle(color: AppStatusColors.danger(cs)),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          unawaited(_clearAllData());
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildDomainSettingsGroup(
    BuildContext ctx,
    StateSetter setSheetState,
    ColorScheme cs,
    TextTheme tt, {
    required bool isNovel,
  }) {
    final l10n = AppLocalizations.of(ctx)!;
    final domainKey = isNovel ? 'novel' : 'comic';
    return [
      SwitchListTile(
        key: ValueKey('stats-$domainKey-visible'),
        contentPadding: EdgeInsets.zero,
        title: Text(isNovel ? l10n.novelTitle : l10n.comicTabLabel),
        subtitle: Text(l10n.statsVisibilityHint, style: tt.bodySmall),
        value: isNovel
            ? _reader.readingStatsShowNovels
            : _reader.readingStatsShowComics,
        onChanged: (value) async {
          final otherVisible = isNovel
              ? _reader.readingStatsShowComics
              : _reader.readingStatsShowNovels;
          if (!value && !otherVisible) {
            showToast(ctx, l10n.statsKeepAtLeastOneType, isError: true);
            return;
          }
          await _saveStatsSetting(
            ctx,
            setSheetState,
            () => isNovel
                ? _reader.setReadingStatsShowNovels(value)
                : _reader.setReadingStatsShowComics(value),
          );
        },
      ),
      SettingsSection(
        key: ValueKey(
          isNovel
              ? 'stats-novel-section-settings-card'
              : 'stats-section-settings-card',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    l10n.statsShowSections,
                    style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  Text(
                    l10n.statsDragToReorder,
                    style: tt.labelSmall?.copyWith(color: cs.outline),
                  ),
                ],
              ),
            ),
            _SectionReorderList(
              ctx: ctx,
              setSheetState: setSheetState,
              order: isNovel
                  ? _reader.novelReadingStatsSectionOrder
                  : _reader.readingStatsSectionOrder,
              visibility: _sectionVisibility(isNovel),
              onToggle:
                  (sheetCtx, update, {required sectionId, required next}) =>
                      _toggleSection(
                        sheetCtx,
                        update,
                        isNovel: isNovel,
                        sectionId: sectionId,
                        next: next,
                      ),
              onReorder: (newOrder) => _saveStatsSetting(
                ctx,
                setSheetState,
                () => isNovel
                    ? _reader.setNovelReadingStatsSectionOrder(newOrder)
                    : _reader.setReadingStatsSectionOrder(newOrder),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Map<String, bool> _sectionVisibility(bool isNovel) => {
    'overview': isNovel
        ? _reader.novelReadingStatsShowOverview
        : _reader.readingStatsShowOverview,
    'tags': isNovel
        ? _reader.novelReadingStatsShowTags
        : _reader.readingStatsShowTags,
    'activity': isNovel
        ? _reader.novelReadingStatsShowActivityChart
        : _reader.readingStatsShowActivityChart,
  };

  Future<void> _toggleSection(
    BuildContext sheetCtx,
    StateSetter setSheetState, {
    required bool isNovel,
    required String sectionId,
    required bool next,
  }) async {
    final show = _sectionVisibility(isNovel);
    final current = show[sectionId]!;
    final othersVisible = show.entries
        .where((e) => e.key != sectionId)
        .fold(0, (s, e) => s + (e.value ? 1 : 0));
    if (current && !next && othersVisible == 0) {
      final l10n = AppLocalizations.of(context)!;
      if (mounted) {
        showToast(sheetCtx, l10n.statsKeepAtLeastOne, isError: true);
        setSheetState(() {});
      }
      return;
    }
    Future<void> apply() => switch (sectionId) {
      'overview' =>
        isNovel
            ? _reader.setNovelReadingStatsShowOverview(next)
            : _reader.setReadingStatsShowOverview(next),
      'tags' =>
        isNovel
            ? _reader.setNovelReadingStatsShowTags(next)
            : _reader.setReadingStatsShowTags(next),
      'activity' =>
        isNovel
            ? _reader.setNovelReadingStatsShowActivityChart(next)
            : _reader.setReadingStatsShowActivityChart(next),
      _ => Future<void>.value(),
    };
    await _saveStatsSetting(sheetCtx, setSheetState, apply);
  }

  Future<void> _saveStatsSetting(
    BuildContext sheetCtx,
    StateSetter setSheetState,
    Future<void> Function() save,
  ) async {
    try {
      await save();
    } catch (error, stack) {
      await AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'stats_page.settings',
      );
      if (sheetCtx.mounted) {
        showToast(sheetCtx, error.toString(), isError: true);
      }
      return;
    }
    _syncDomainConstraints();
    if (sheetCtx.mounted) setSheetState(() {});
    if (mounted) _setState(() {});
  }

  Future<ReadingStatsConfig?> _updateStatsConfig(
    BuildContext sheetCtx,
    Future<ReadingStatsConfig> Function() save,
  ) async {
    try {
      final updated = await save();
      if (mounted) {
        await _load(silent: true);
      }
      return updated;
    } catch (error, stack) {
      await AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'stats_page.update_config',
      );
      if (sheetCtx.mounted) {
        showToast(sheetCtx, error.toString(), isError: true);
      }
      return null;
    }
  }

  Future<void> _clearDomainData({required bool isNovel}) async {
    final l10n = AppLocalizations.of(context)!;
    final type = isNovel ? l10n.novelTitle : l10n.comicTabLabel;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.statsClearTypeConfirmTitle(type),
      content: l10n.statsClearTypeConfirmContent(type),
      confirmLabel: l10n.statsClearButton,
      tonal: true,
    );
    if (!confirmed) return;
    await _runClear(() => ReadingStats.clear(novel: isNovel));
  }

  Future<void> _clearPicaOnlyData() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.statsClearPicaConfirmTitle,
      content: l10n.statsClearPicaConfirmContent,
      confirmLabel: l10n.statsClearButton,
      tonal: true,
    );
    if (!confirmed) return;
    await _runClear(() => ReadingStats.clear(picaOnly: true));
  }

  Future<void> _clearAllData() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.statsClearAllConfirmTitle,
      content: l10n.statsClearAllConfirmContent,
      confirmLabel: l10n.statsClearButton,
      tonal: true,
    );
    if (!confirmed) return;
    await _runClear(() => ReadingStats.clear());
  }

  Future<void> _runClear(Future<void> Function() action) async {
    try {
      await action();
      if (!mounted) return;
      _selectedHeatmapDay = null;
      _selectedTrendIndex = null;
      await _load();
      if (mounted) {
        showToast(context, AppLocalizations.of(context)!.statsClearedToast);
      }
    } catch (error, stack) {
      await AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'stats_page.clear',
      );
      if (mounted) {
        showToast(context, error.toString(), isError: true);
      }
    }
  }
}

class _SectionReorderList extends StatelessWidget {
  final BuildContext ctx;
  final StateSetter setSheetState;
  final Future<void> Function(
    BuildContext sheetCtx,
    StateSetter setSheetState, {
    required String sectionId,
    required bool next,
  })
  onToggle;
  final Future<void> Function(List<String> newOrder) onReorder;
  final List<String> order;
  final Map<String, bool> visibility;

  const _SectionReorderList({
    required this.ctx,
    required this.setSheetState,
    required this.onToggle,
    required this.onReorder,
    required this.order,
    required this.visibility,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final meta = <String, ({IconData icon, String label, bool value})>{
      'overview': (
        icon: Icons.book_outlined,
        label: l10n.statsSectionOverview,
        value: visibility['overview']!,
      ),
      'tags': (
        icon: Icons.style_outlined,
        label: l10n.statsTopTags,
        value: visibility['tags']!,
      ),
      'activity': (
        icon: Icons.calendar_month_outlined,
        label: l10n.statsActivityHeatmap,
        value: visibility['activity']!,
      ),
    };

    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: order.length,
      onReorderItem: (oldIndex, newIndex) {
        final next = List<String>.of(order);
        final item = next.removeAt(oldIndex);
        next.insert(newIndex, item);
        onReorder(next);
      },
      proxyDecorator: (child, _, _) => Material(
        color: Colors.transparent,
        elevation: 2,
        borderRadius: AppRadius.smR,
        child: child,
      ),
      itemBuilder: (context, i) {
        final id = order[i];
        final m = meta[id]!;
        return Padding(
          key: ValueKey(id),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: i,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              Icon(m.icon, size: AppIconSize.lg, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  m.label,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              Switch(
                value: m.value,
                onChanged: (v) =>
                    onToggle(ctx, setSheetState, sectionId: id, next: v),
              ),
            ],
          ),
        );
      },
    );
  }
}
