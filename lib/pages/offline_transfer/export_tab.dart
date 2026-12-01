part of '../offline_transfer_page.dart';

class _OfflinePackExportTab extends StatefulWidget {
  final OfflinePackService service;

  const _OfflinePackExportTab({required this.service});

  @override
  State<_OfflinePackExportTab> createState() => _OfflinePackExportTabState();
}

class _OfflinePackExportTabState extends State<_OfflinePackExportTab>
    with AutomaticKeepAliveClientMixin {
  bool _loading = true;
  String? _loadError;
  List<OfflinePackComicOption> _catalog = const [];
  final Set<String> _selectedChapterKeys = {};
  bool _includeOriginals = true;
  bool _includeSrCache = true;
  String? _customOutputDir;

  bool _exporting = false;
  OfflinePackProgress? _progress;
  OfflinePackExportResult? _lastResult;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalog());
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final list = await widget.service.loadExportableCatalog();
      if (!mounted) return;
      final validKeys = {
        for (final comic in list)
          for (final ch in comic.chapters) ch.selectionKey,
      };
      setState(() {
        _catalog = list;
        _selectedChapterKeys.removeWhere((k) => !validKeys.contains(k));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = '$e';
        _loading = false;
      });
    }
  }

  List<OfflinePackChapterOption> get _selectedChapters => [
    for (final comic in _catalog)
      for (final ch in comic.chapters)
        if (_selectedChapterKeys.contains(ch.selectionKey)) ch,
  ];

  int get _estimatedBytes => _selectedChapters.fold<int>(
    0,
    (sum, c) =>
        sum +
        (_includeOriginals ? c.originalBytes : 0) +
        (_includeSrCache ? c.srBytes : 0),
  );

  void _toggleAll() {
    final allKeys = {
      for (final comic in _catalog)
        for (final ch in comic.chapters) ch.selectionKey,
    };
    setState(() {
      if (_selectedChapterKeys.length == allKeys.length) {
        _selectedChapterKeys.clear();
      } else {
        _selectedChapterKeys
          ..clear()
          ..addAll(allKeys);
      }
    });
  }

  void _toggleComic(OfflinePackComicOption comic) {
    final keys = comic.chapters.map((c) => c.selectionKey).toList();
    final allSelected =
        keys.isNotEmpty && keys.every(_selectedChapterKeys.contains);
    setState(() {
      if (allSelected) {
        _selectedChapterKeys.removeAll(keys);
      } else {
        _selectedChapterKeys.addAll(keys);
      }
    });
  }

  void _toggleChapter(OfflinePackChapterOption chapter) {
    setState(() {
      if (!_selectedChapterKeys.add(chapter.selectionKey)) {
        _selectedChapterKeys.remove(chapter.selectionKey);
      }
    });
  }

  Future<void> _pickOutputDirectory() async {
    try {
      final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择资源包导出目录');
      if (!mounted || dir == null || dir.trim().isEmpty) return;
      setState(() => _customOutputDir = dir.trim());
    } catch (e) {
      if (mounted) {
        showToast(context, '选择目录失败：$e', isError: true);
      }
    }
  }

  Future<void> _startExport() async {
    final selected = _selectedChapters;
    if (selected.isEmpty) {
      showToast(context, '请先勾选要导出的漫画章节');
      return;
    }
    if (!_includeOriginals && !_includeSrCache) {
      showToast(context, '请至少保留「离线原图」或「超分缓存」中的一项');
      return;
    }

    setState(() {
      _exporting = true;
      _progress = null;
      _lastResult = null;
    });

    try {
      final comicSet = selected.map((c) => c.comicName).toSet();
      final suggested = comicSet.length == 1
          ? comicSet.first
          : 'kira_${comicSet.length}comics';
      final defaultPath = await OfflinePackService.defaultExportPath(
        suggestedBaseName: suggested,
      );
      final outputPath =
          (_customOutputDir != null && _customOutputDir!.isNotEmpty)
          ? p.join(_customOutputDir!, p.basename(defaultPath))
          : defaultPath;

      final result = await widget.service.exportPack(
        chapters: selected,
        outputPath: outputPath,
        includeOriginals: _includeOriginals,
        includeSrCache: _includeSrCache,
        onProgress: (prog) {
          if (mounted) {
            setState(() => _progress = prog);
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _lastResult = result;
      });
      showToast(context, '资源包已生成（${_formatPackBytes(result.fileSizeBytes)}）');
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_transfer.export',
        ),
      );
      if (!mounted) return;
      setState(() => _exporting = false);
      showToast(context, '导出失败：$e', isError: true);
    }
  }

  Future<void> _shareExportedFile(OfflinePackExportResult result) async {
    try {
      final box = context.findRenderObject() as RenderBox?;
      final origin = box != null
          ? box.localToGlobal(Offset.zero) & box.size
          : null;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(result.outputPath)],
          subject: p.basename(result.outputPath),
          text:
              'Kira 离线资源包（${result.manifest.totalComics} 部漫画 · ${result.manifest.totalChapters} 话）',
          sharePositionOrigin: origin,
        ),
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_transfer.share',
        ),
      );
      if (mounted) {
        showToast(context, '调起系统分享失败：$e', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('扫描本地资源失败：$_loadError', textAlign: TextAlign.center),
              const SizedBox(height: AppSpacing.md),
              FilledButton.tonal(
                onPressed: _loadCatalog,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_catalog.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.inventory_2_outlined,
                size: AppIconSize.empty,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(height: AppSpacing.md),
              Text('暂无可导出的离线漫画或超分缓存', style: tt.titleMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '在平板上下载章节并完成超分后，即可在此打包为 .kirapack 发送到手机免算直读。',
                textAlign: TextAlign.center,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    final selectedCount = _selectedChapterKeys.length;
    final totalChapters = _catalog.fold<int>(
      0,
      (sum, c) => sum + c.chapters.length,
    );

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            children: [
              if (_lastResult != null) ...[
                _ExportDoneCard(
                  result: _lastResult!,
                  onShare: () => _shareExportedFile(_lastResult!),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '打包内容选项（无损直存 · 高速打包）',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SwitchListTile(
                        key: const ValueKey('pack-export-originals-switch'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('包含离线原图与章节信息'),
                        subtitle: const Text('导入目标设备后直接出现在「本地漫画」，支持断网阅读'),
                        value: _includeOriginals,
                        onChanged: _exporting
                            ? null
                            : (v) => setState(() => _includeOriginals = v),
                      ),
                      SwitchListTile(
                        key: const ValueKey('pack-export-sr-switch'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('包含超分磁盘缓存（核心）'),
                        subtitle: const Text(
                          '平板算好的高清超分结果直接迁移至手机，手机打开即 0 ms 直出免重算',
                        ),
                        value: _includeSrCache,
                        onChanged: _exporting
                            ? null
                            : (v) => setState(() => _includeSrCache = v),
                      ),
                      const Divider(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _customOutputDir == null
                                  ? '导出位置：默认暂存目录（完成后一键系统分享/互传）'
                                  : '导出位置：$_customOutputDir',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.meta(
                                tt,
                              )?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          TextButton(
                            onPressed: _exporting ? null : _pickOutputDirectory,
                            child: const Text('选目录'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择漫画与章节（已选 $selectedCount / $totalChapters 话）',
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('pack-export-select-all-btn'),
                    onPressed: _exporting ? null : _toggleAll,
                    child: Text(
                      selectedCount == totalChapters ? '取消全选' : '全选全部',
                    ),
                  ),
                ],
              ),
              for (final comic in _catalog)
                _buildComicExportCard(context, comic),
            ],
          ),
        ),
        if (_exporting && _progress != null)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '正在打包：${_progress!.currentLabel} (${(_progress!.ratio * 100).round()}%)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.meta(tt),
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: _progress!.ratio),
              ],
            ),
          ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              border: Border(top: BorderSide(color: cs.outlineVariant)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '已选 $selectedCount 话',
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '预计体积 ${_formatPackBytes(_estimatedBytes)}',
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('pack-export-start-btn'),
                  onPressed: (_exporting || selectedCount == 0)
                      ? null
                      : _startExport,
                  icon: Icon(
                    _exporting
                        ? Icons.hourglass_top_rounded
                        : Icons.archive_outlined,
                  ),
                  label: Text(_exporting ? '打包中...' : '生成 .kirapack'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildComicExportCard(
    BuildContext context,
    OfflinePackComicOption comic,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final selectedInComic = comic.chapters
        .where((c) => _selectedChapterKeys.contains(c.selectionKey))
        .length;
    final bool? comicChecked = selectedInComic == 0
        ? false
        : (selectedInComic == comic.chapters.length ? true : null);

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: ExpansionTile(
        key: PageStorageKey<String>('export-comic-${comic.comicPathWord}'),
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Checkbox(
          tristate: true,
          value: comicChecked,
          onChanged: _exporting ? null : (_) => _toggleComic(comic),
        ),
        title: Text(
          comic.comicName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${comic.chapters.length} 话 · 原图 ${_formatPackBytes(comic.totalOriginalBytes)}'
          '${comic.totalSrBytes > 0 ? ' · 超分 ${_formatPackBytes(comic.totalSrBytes)}' : ''}',
          style: AppTypography.meta(tt)?.copyWith(color: cs.onSurfaceVariant),
        ),
        children: [
          const Divider(height: 1),
          for (final ch in comic.chapters)
            CheckboxListTile(
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _selectedChapterKeys.contains(ch.selectionKey),
              onChanged: _exporting ? null : (_) => _toggleChapter(ch),
              title: Text(
                ch.chapterName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (ch.hasOriginals)
                    '原图 ${ch.originalFileCount} 页 (${_formatPackBytes(ch.originalBytes)})',
                  if (ch.hasSrCache)
                    '超分 ${ch.srPageCount} 页 (${_formatPackBytes(ch.srBytes)})',
                ].join(' · '),
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }
}

class _ExportDoneCard extends StatelessWidget {
  final OfflinePackExportResult result;
  final VoidCallback onShare;

  const _ExportDoneCard({required this.result, required this.onShare});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final okColor = AppStatusColors.success(cs);

    return Container(
      key: const ValueKey('pack-export-done-card'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppStatusColors.fill(okColor),
        borderRadius: AppRadius.lgR,
        border: Border.all(color: okColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline_rounded, color: okColor),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '导出完成 · ${_formatPackBytes(result.fileSizeBytes)}',
                  style: tt.titleSmall?.copyWith(
                    color: okColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${result.manifest.totalComics} 部漫画 · ${result.manifest.totalChapters} 话'
            '（含原图 ${result.manifest.totalOriginalChapters} 话，超分 ${result.manifest.totalSrChapters} 话）\n'
            '路径：${result.outputPath}',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const ValueKey('pack-export-share-btn'),
              onPressed: onShare,
              icon: const Icon(Icons.share_rounded, size: AppIconSize.md),
              label: const Text('一键分享到另一台设备'),
            ),
          ),
        ],
      ),
    );
  }
}
