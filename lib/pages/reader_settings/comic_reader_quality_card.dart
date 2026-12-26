part of '../reader_settings_page.dart';

enum _SettingsOfflineScale { off, x1, x2 }

class _ComicReaderQualityCard extends StatefulWidget {
  const _ComicReaderQualityCard();

  @override
  State<_ComicReaderQualityCard> createState() =>
      _ComicReaderQualityCardState();
}

class _ComicReaderQualityCardState extends State<_ComicReaderQualityCard> {
  final _reader = UserManager().reader;
  InstalledSrModel? _activeModel;
  String? _lastModelId;

  @override
  void initState() {
    super.initState();
    _reader.addListener(_onChanged);
    _lastModelId = _reader.aiSrModelId;
    unawaited(_refreshActiveModel());
  }

  @override
  void dispose() {
    _reader.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    final modelId = _reader.aiSrModelId;
    final modelChanged = modelId != _lastModelId;
    _lastModelId = modelId;
    setState(() {});
    if (modelChanged) {
      unawaited(_refreshActiveModel());
    }
  }

  Future<void> _refreshActiveModel() async {
    final selectedId = _reader.aiSrModelId;
    if (selectedId.isEmpty) {
      if (mounted && _activeModel != null) {
        setState(() => _activeModel = null);
      }
      return;
    }
    try {
      final match = await ReaderSrModelManager.instance.resolveInstalled(
        selectedId,
      );
      if (!mounted || selectedId != _reader.aiSrModelId) return;
      if (_activeModel?.spec.id != match?.spec.id ||
          _activeModel?.paramPath != match?.paramPath) {
        setState(() => _activeModel = match);
      }
    } catch (_) {
      // 测试环境未注入 path_provider 时忽略即可。
    }
  }

  Future<void> _openModelSheet() async {
    await showAppSheet<void>(
      context,
      child: ReaderSrModelSheet(
        activeModelId: _reader.aiSrModelId,
        onModelSelected: (modelId) async {
          await _reader.setAiSrModelId(modelId);
          await _reader.setAiSrEnabled(true);
          await _refreshActiveModel();
        },
        onModelDeleted: (deletedId) async {
          await SrQueueManager.instance.onModelDeleted(deletedId);
          if (_reader.aiSrModelId == deletedId) {
            await _reader.setAiSrEnabled(false);
            await _reader.setAiSrModelId('');
          }
          await _refreshActiveModel();
        },
      ),
    );
    if (mounted) {
      await _refreshActiveModel();
    }
  }

  Future<void> _selectOfflineScale(_SettingsOfflineScale choice) async {
    switch (choice) {
      case _SettingsOfflineScale.off:
        await _reader.setRestoreMode(ReaderRestoreMode.off);
        await _reader.setFastUpscaleMode(ReaderFastUpscaleMode.off);
      case _SettingsOfflineScale.x1:
        await _reader.setFastUpscaleMode(ReaderFastUpscaleMode.off);
        final target = _reader.restoreMode == ReaderRestoreMode.off
            ? _reader.restoreLastMode
            : _reader.restoreMode;
        await _reader.setRestoreMode(target);
      case _SettingsOfflineScale.x2:
        await _reader.setRestoreMode(ReaderRestoreMode.off);
        final target = _reader.fastUpscaleMode == ReaderFastUpscaleMode.off
            ? _reader.fastUpscaleLastMode
            : _reader.fastUpscaleMode;
        await _reader.setFastUpscaleMode(target);
    }
  }

  Future<void> _setSrCacheLimitMb(int mb) async {
    await _reader.setSrCacheLimitMb(mb);
    unawaited(
      SrQueueManager.instance.runWithCacheLock(
        () => SrDiskCache.instance.pruneIfNeeded(
          limitMb: mb,
          protectedChapterKeys: SrQueueManager.instance.protectedChapterKeys,
        ),
      ),
    );
  }

  String _fastUpscaleLabel(AppLocalizations l10n, ReaderFastUpscaleMode mode) =>
      switch (mode) {
        ReaderFastUpscaleMode.artcnnDn => l10n.readerFastUpscaleArtcnnDn,
        ReaderFastUpscaleMode.artcnn => l10n.readerFastUpscaleArtcnn,
        ReaderFastUpscaleMode.anime4kM => l10n.readerFastUpscaleAnime4kM,
        ReaderFastUpscaleMode.anime4kL => l10n.readerFastUpscaleAnime4kL,
        ReaderFastUpscaleMode.off => l10n.closeButton,
      };

  String _limitChipLabel(AppLocalizations l10n, int mb) {
    if (mb <= 0) return l10n.backupRetentionUnlimited;
    if (mb >= 1024 && mb % 1024 == 0) return '${mb ~/ 1024} GB';
    return '$mb MB';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final aiActive = _reader.aiSrEnabled && _activeModel != null;
    final offlineScale = _reader.fastUpscaleMode != ReaderFastUpscaleMode.off
        ? _SettingsOfflineScale.x2
        : (_reader.restoreMode != ReaderRestoreMode.off
              ? _SettingsOfflineScale.x1
              : _SettingsOfflineScale.off);
    final offlineInteractive = !aiActive;
    final sharpenInteractive =
        !aiActive &&
        _reader.restoreMode == ReaderRestoreMode.off &&
        _reader.fastUpscaleMode == ReaderFastUpscaleMode.off;

    return ReaderSettingsFold(
      key: const ValueKey('reader-settings-quality-fold'),
      title: l10n.readerQualitySection,
      icon: Icons.auto_fix_high_outlined,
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
                      l10n.readerAiSrTitle,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      _activeModel?.spec.name ?? l10n.readerAiSrNoModelSelected,
                      style: tt.bodySmall?.copyWith(
                        color: _activeModel != null
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                key: const ValueKey('reader-settings-manage-sr-models'),
                onPressed: _openModelSheet,
                child: Text(l10n.readerAiSrManageModels),
              ),
              Switch(
                key: const ValueKey('reader-settings-ai-sr-switch'),
                value: _reader.aiSrEnabled,
                onChanged: (enabled) {
                  if (enabled && _activeModel == null) {
                    unawaited(_openModelSheet());
                    return;
                  }
                  unawaited(_reader.setAiSrEnabled(enabled));
                },
              ),
            ],
          ),
          const Divider(height: AppSpacing.lg),
          Text(
            l10n.readerOfflineEnhanceTitle,
            style: tt.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: offlineInteractive
                  ? cs.onSurface
                  : cs.onSurface.withValues(alpha: 0.38),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          SegmentedButton<_SettingsOfflineScale>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: _SettingsOfflineScale.off,
                enabled: offlineInteractive,
                label: Text(l10n.closeButton),
              ),
              ButtonSegment(
                value: _SettingsOfflineScale.x1,
                enabled: offlineInteractive,
                label: Text(l10n.readerOfflineScale1x),
              ),
              ButtonSegment(
                value: _SettingsOfflineScale.x2,
                enabled: offlineInteractive,
                label: Text(l10n.readerOfflineScale2x),
              ),
            ],
            selected: {offlineScale},
            onSelectionChanged: (v) => unawaited(_selectOfflineScale(v.first)),
          ),
          if (offlineScale == _SettingsOfflineScale.x1) ...[
            const SizedBox(height: AppSpacing.sm),
            SegmentedButton<ReaderRestoreMode>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: ReaderRestoreMode.restore,
                  enabled: offlineInteractive,
                  label: Text(l10n.readerRestoreModeRestore),
                ),
                ButtonSegment(
                  value: ReaderRestoreMode.soft,
                  enabled: offlineInteractive,
                  label: Text(l10n.readerRestoreModeSoft),
                ),
              ],
              selected: {
                _reader.restoreMode == ReaderRestoreMode.soft
                    ? ReaderRestoreMode.soft
                    : ReaderRestoreMode.restore,
              },
              onSelectionChanged: (v) =>
                  unawaited(_reader.setRestoreMode(v.first)),
            ),
            Slider(
              value: _reader.activeRestoreLevel.index.toDouble(),
              max: 4,
              divisions: 4,
              label: _reader.activeRestoreLevel.label,
              onChanged: offlineInteractive
                  ? (v) => unawaited(
                      _reader.setActiveRestoreLevel(
                        ReaderRestoreLevel.values[v.round().clamp(0, 4)],
                      ),
                    )
                  : null,
            ),
          ] else if (offlineScale == _SettingsOfflineScale.x2) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final mode in const [
                  ReaderFastUpscaleMode.artcnnDn,
                  ReaderFastUpscaleMode.artcnn,
                  ReaderFastUpscaleMode.anime4kM,
                  ReaderFastUpscaleMode.anime4kL,
                ])
                  ChoiceChip(
                    label: Text(_fastUpscaleLabel(l10n, mode)),
                    selected: _reader.fastUpscaleMode == mode,
                    onSelected: offlineInteractive
                        ? (s) {
                            if (s) unawaited(_reader.setFastUpscaleMode(mode));
                          }
                        : null,
                  ),
              ],
            ),
          ],
          const Divider(height: AppSpacing.lg),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.readerSharpenTitle),
            value: _reader.sharpness > 0,
            onChanged: sharpenInteractive
                ? (enabled) => unawaited(
                    _reader.setSharpness(
                      enabled ? _reader.sharpnessRestore : 0.0,
                    ),
                  )
                : null,
          ),
          if (_reader.sharpness > 0)
            Slider(
              value: _reader.sharpness,
              divisions: 20,
              label: '${(_reader.sharpness * 100).round()}%',
              onChanged: sharpenInteractive
                  ? (v) => unawaited(_reader.setSharpness(v))
                  : null,
            ),
          const Divider(height: AppSpacing.lg),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.readerSrOnlyLowResTitle),
            subtitle: Text(l10n.readerSrOnlyLowResDesc),
            value: _reader.srOnlyLowRes,
            onChanged: (v) => unawaited(_reader.setSrOnlyLowRes(v)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text('自动无缝预热后继页数', style: tt.bodyMedium),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final count in const [0, 1, 2, 3, 5])
                ChoiceChip(
                  label: Text(count == 0 ? '关闭' : '$count 页'),
                  selected: _reader.srPrefetchCount == count,
                  onSelected: (s) {
                    if (s) unawaited(_reader.setSrPrefetchCount(count));
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('进入阅读顺延后台超分后续话数', style: tt.bodyMedium),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final count in ReaderSettings.srAutoQueueChapterOptions)
                ChoiceChip(
                  label: Text(count == 0 ? '关闭' : '$count 话'),
                  selected: _reader.srAutoQueueChapters == count,
                  onSelected: (s) {
                    if (s) unawaited(_reader.setSrAutoQueueChapters(count));
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(l10n.cacheSrDiskLimitLabel, style: tt.bodyMedium),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final mb in ReaderSettings.srCacheLimitMbOptions)
                ChoiceChip(
                  label: Text(_limitChipLabel(l10n, mb)),
                  selected: _reader.srCacheLimitMb == mb,
                  onSelected: (s) {
                    if (s) unawaited(_setSrCacheLimitMb(mb));
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Vulkan 离线增强写入持久缓存'),
            subtitle: const Text('关闭时仅 AI 精修落盘，Vulkan 增强阅后即删'),
            value: _reader.srPersistVulkanCache,
            onChanged: (v) => unawaited(_reader.setSrPersistVulkanCache(v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('仅充电时运行后台超分队列'),
            value: _reader.srBgChargingOnly,
            onChanged: (v) => unawaited(_reader.setSrBgChargingOnly(v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('低电量（< 20%）自动暂停后台超分'),
            value: _reader.srBgPauseLowBattery,
            onChanged: (v) => unawaited(_reader.setSrBgPauseLowBattery(v)),
          ),
        ],
      ),
    );
  }
}
