part of '../offline_transfer_page.dart';

class _OfflinePackImportTab extends StatefulWidget {
  final OfflinePackService service;

  const _OfflinePackImportTab({required this.service});

  @override
  State<_OfflinePackImportTab> createState() => _OfflinePackImportTabState();
}

class _OfflinePackImportTabState extends State<_OfflinePackImportTab>
    with AutomaticKeepAliveClientMixin {
  String? _selectedPath;
  OfflinePackManifest? _manifest;
  int _currentSrBytes = 0;
  bool _inspecting = false;
  bool _importing = false;
  bool _importOriginals = true;
  bool _importSrCache = true;
  OfflinePackConflictPolicy _conflictPolicy =
      OfflinePackConflictPolicy.skipExisting;
  OfflinePackProgress? _progress;
  OfflinePackImportResult? _lastResult;

  @override
  bool get wantKeepAlive => true;

  Future<void> _pickAndInspectFile() async {
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: '选择 .kirapack 离线资源包',
      );
      final path = picked?.path;
      if (!mounted || path == null || path.isEmpty) return;

      setState(() {
        _inspecting = true;
        _lastResult = null;
        _manifest = null;
        _selectedPath = path;
      });

      final manifest = await widget.service.inspectPack(path);
      final srInventory = await widget.service.srCache.inspectInventory();
      if (!mounted) return;
      setState(() {
        _manifest = manifest;
        _currentSrBytes = srInventory.totalBytes;
        _importOriginals = manifest.includesOriginals;
        _importSrCache = manifest.includesSrCache;
        _inspecting = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_transfer.inspect',
        ),
      );
      if (!mounted) return;
      setState(() {
        _inspecting = false;
        _manifest = null;
      });
      showToast(context, '解析资源包失败：$e', isError: true);
    }
  }

  Future<void> _bumpSrLimitMb(int targetMb) async {
    await UserManager().reader.setSrCacheLimitMb(targetMb);
    if (!mounted) return;
    setState(() {});
    showToast(
      context,
      targetMb <= 0 ? '已将超分缓存上限调整为「不限」' : '已将超分缓存上限调整为 ${targetMb ~/ 1024} GB',
    );
  }

  Future<void> _startImport() async {
    final path = _selectedPath;
    final manifest = _manifest;
    if (path == null || manifest == null) return;
    if (!_importOriginals && !_importSrCache) {
      showToast(context, '请至少勾选一项要导入的内容');
      return;
    }

    setState(() {
      _importing = true;
      _progress = null;
      _lastResult = null;
    });

    try {
      final result = await SrQueueManager.instance.runWithCacheLock(
        () => widget.service.importPack(
          packPath: path,
          conflictPolicy: _conflictPolicy,
          importOriginals: _importOriginals,
          importSrCache: _importSrCache,
          onProgress: (prog) {
            if (mounted) {
              setState(() => _progress = prog);
            }
          },
        ),
      );
      if (!mounted) return;
      final refreshedSr = await widget.service.srCache.inspectInventory();
      if (!mounted) return;
      setState(() {
        _importing = false;
        _lastResult = result;
        _currentSrBytes = refreshedSr.totalBytes;
      });
      showToast(
        context,
        '导入完成：${result.importedOriginalChapters} 话原图，${result.importedSrPages} 页超分缓存',
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_transfer.import',
        ),
      );
      if (!mounted) return;
      setState(() => _importing = false);
      showToast(context, '导入失败：$e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final reader = UserManager().reader;
    final limitMb = reader.srCacheLimitMb;
    final manifest = _manifest;
    final projectedSrBytes = _currentSrBytes + (manifest?.totalSrBytes ?? 0);
    final exceedsSrLimit =
        manifest != null &&
        _importSrCache &&
        manifest.totalSrBytes > 0 &&
        limitMb > 0 &&
        projectedSrBytes > limitMb * 1024 * 1024;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.devices_rounded,
                      size: AppIconSize.xl,
                      color: cs.primary,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '从平板 / 另一台设备导入 .kirapack',
                            style: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '支持无缝导入离线原图与已计算好的超分缓存；手机端无需重复算力消耗，点开章节即 0 ms 直出超分画面。',
                            style: tt.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                FilledButton.tonalIcon(
                  key: const ValueKey('pack-import-pick-btn'),
                  onPressed: (_inspecting || _importing)
                      ? null
                      : _pickAndInspectFile,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(
                    _selectedPath == null ? '选择 .kirapack 资源包' : '重新选择资源包',
                  ),
                ),
                if (_selectedPath != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '已选文件：${p.basename(_selectedPath!)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.meta(
                      tt,
                    )?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_inspecting) ...[
          const SizedBox(height: AppSpacing.lg),
          const Center(child: CircularProgressIndicator()),
        ],
        if (_lastResult != null) ...[
          const SizedBox(height: AppSpacing.md),
          _ImportDoneCard(result: _lastResult!),
        ],
        if (manifest != null) ...[
          const SizedBox(height: AppSpacing.md),
          if (exceedsSrLimit) ...[
            _SrLimitWarningCard(
              projectedBytes: projectedSrBytes,
              currentLimitMb: limitMb,
              onBumpLimit: _bumpSrLimitMb,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Card(
            key: const ValueKey('pack-import-preview-card'),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '资源包预览',
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '${manifest.totalComics} 部漫画 · ${manifest.totalChapters} 话 · '
                    '总计 ${_formatPackBytes(manifest.totalBytes)}\n'
                    '离线原图：${manifest.totalOriginalChapters} 话 (${_formatPackBytes(manifest.totalOriginalBytes)})\n'
                    '超分缓存：${manifest.totalSrChapters} 话 (${_formatPackBytes(manifest.totalSrBytes)})',
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  if (manifest.allSrProfiles.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      children: [
                        for (final profileId in manifest.allSrProfiles)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(
                              SrProfile.labelForProfileId(profileId),
                              style: tt.labelSmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                  const Divider(height: 20),
                  if (manifest.includesOriginals)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('导入离线原图'),
                      value: _importOriginals,
                      onChanged: _importing
                          ? null
                          : (v) => setState(() => _importOriginals = v),
                    ),
                  if (manifest.includesSrCache)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('导入超分缓存'),
                      subtitle: Text(
                        reader.srReuseAnyProfile
                            ? '已开启「跨档位 0 ms 直出」，即使本机未下载对应 AI 模型也可直接渲染'
                            : '提示：建议在阅读器画质面板开启「优先直出已有超分缓存」',
                      ),
                      value: _importSrCache,
                      onChanged: _importing
                          ? null
                          : (v) => setState(() => _importSrCache = v),
                    ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '已有章节冲突策略',
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  SegmentedButton<OfflinePackConflictPolicy>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: OfflinePackConflictPolicy.skipExisting,
                        label: Text('跳过已有（推荐）'),
                      ),
                      ButtonSegment(
                        value: OfflinePackConflictPolicy.overwrite,
                        label: Text('覆盖更新'),
                      ),
                    ],
                    selected: {_conflictPolicy},
                    onSelectionChanged: _importing
                        ? null
                        : (v) => setState(() => _conflictPolicy = v.first),
                  ),
                  if (manifest.comics.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      '包含漫画列表',
                      style: tt.labelLarge?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    for (final comic in manifest.comics)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                comic.comicName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.bodyMedium,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Text(
                              '${comic.chapters.length} 话',
                              style: AppTypography.meta(
                                tt,
                              )?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (_importing && _progress != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      '正在导入：${_progress!.currentLabel} (${(_progress!.ratio * 100).round()}%)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.meta(tt),
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(value: _progress!.ratio),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.icon(
                    key: const ValueKey('pack-import-start-btn'),
                    onPressed: _importing ? null : _startImport,
                    icon: Icon(
                      _importing
                          ? Icons.hourglass_top_rounded
                          : Icons.download_done_rounded,
                    ),
                    label: Text(_importing ? '正在导入...' : '开始导入到本机'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _SrLimitWarningCard extends StatelessWidget {
  final int projectedBytes;
  final int currentLimitMb;
  final ValueChanged<int> onBumpLimit;

  const _SrLimitWarningCard({
    required this.projectedBytes,
    required this.currentLimitMb,
    required this.onBumpLimit,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final warn = AppStatusColors.warning(cs);

    return Container(
      key: const ValueKey('pack-import-limit-warning'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppStatusColors.fill(warn),
        borderRadius: AppRadius.lgR,
        border: Border.all(color: warn.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.storage_rounded, size: AppIconSize.md, color: warn),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '超分缓存上限预警',
                  style: tt.titleSmall?.copyWith(
                    color: warn,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '导入后超分缓存预计达 ${_formatPackBytes(projectedBytes)}，将超出当前上限 '
            '${currentLimitMb >= 1024 ? '${currentLimitMb ~/ 1024} GB' : '$currentLimitMb MB'}。'
            '建议一键调高上限，避免后续自动清理影响未下载章节缓存：',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final mb in const [2048, 4096, 0])
                if (mb == 0 || mb > currentLimitMb)
                  FilledButton.tonal(
                    key: ValueKey('pack-import-bump-limit-$mb'),
                    onPressed: () => onBumpLimit(mb),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(mb == 0 ? '设为不限' : '升至 ${mb ~/ 1024} GB'),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImportDoneCard extends StatelessWidget {
  final OfflinePackImportResult result;

  const _ImportDoneCard({required this.result});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final ok = AppStatusColors.success(cs);

    return Container(
      key: const ValueKey('pack-import-done-card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppStatusColors.fill(ok),
        borderRadius: AppRadius.lgR,
        border: Border.all(color: ok.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline_rounded, color: ok),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '导入成功 · 涉及 ${result.importedComics} 部漫画',
                  style: tt.titleSmall?.copyWith(
                    color: ok,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '离线原图：导入 ${result.importedOriginalChapters} 话'
            '${result.skippedOriginalChapters > 0 ? '（跳过已有 ${result.skippedOriginalChapters} 话）' : ''}\n'
            '超分缓存：导入 ${result.importedSrChapters} 话 · ${result.importedSrPages} 页'
            '（${_formatPackBytes(result.importedSrBytes)}）'
            '${result.skippedSrChapters > 0 ? '，跳过已有 ${result.skippedSrChapters} 话' : ''}',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
