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
  List<OfflinePackExportFile> _exportedPacks = const [];

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCatalog());
    unawaited(_loadExportedPacks());
  }

  Future<void> _loadExportedPacks() async {
    final packs = await OfflinePackService.listExportedPacks();
    if (!mounted) return;
    setState(() => _exportedPacks = packs);
  }

  Future<void> _deleteSingleExportedPack(String path) async {
    final deleted = await OfflinePackService.deleteExportedPack(path);
    if (!mounted) return;
    if (_lastResult?.outputPath == path) {
      setState(() => _lastResult = null);
    }
    await _loadExportedPacks();
    if (!mounted) return;
    showToast(context, deleted ? '已删除资源包并释放空间' : '该资源包已不存在');
  }

  Future<void> _clearAllExportedPacks() async {
    if (_exportedPacks.isEmpty) return;
    final totalBytes = _exportedPacks.fold<int>(
      0,
      (sum, f) => sum + f.sizeBytes,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空暂存资源包'),
        content: Text(
          '将删除 ${_exportedPacks.length} 个已导出的 .kirapack 文件（共 ${_formatPackBytes(totalBytes)}），不影响已下载的本地漫画与超分缓存。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('全部删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final count = await OfflinePackService.clearExportedPacks();
    if (!mounted) return;
    setState(() => _lastResult = null);
    await _loadExportedPacks();
    if (!mounted) return;
    showToast(context, '已清理 $count 个暂存资源包');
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
      final dir = await pickDownloadDirectory(dialogTitle: '选择资源包导出目录');
      if (!mounted || dir == null || dir.trim().isEmpty) return;
      setState(() => _customOutputDir = dir.trim());
    } on DownloadDirectoryException catch (e) {
      if (!mounted) return;
      switch (e.reason) {
        case DownloadDirectoryError.permissionDenied:
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('需要文件访问权限'),
              content: const Text(
                '直接导出到手机公共目录需要授予「所有文件访问权限」。\n\n'
                '如果不想开启该权限，保持「默认暂存目录」即可正常导出；'
                '导出完成后点击「保存到手机目录」或「一键分享」就能免权限存入任意文件夹。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('知道了'),
                ),
              ],
            ),
          );
        case DownloadDirectoryError.notWritable:
          showToast(
            context,
            '所选目录不可写入（系统受限目录或只读卷），请更换其他目录或使用默认目录后「保存到手机目录」',
            isError: true,
          );
      }
    } on UnsupportedError {
      if (mounted) {
        showToast(context, '当前平台仅支持默认目录导出后分享');
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_transfer.pick_output_dir',
        ),
      );
      if (mounted) {
        showToast(context, '选择目录失败：$e', isError: true);
      }
    }
  }

  Future<void> _saveFileToDevice(String path) async {
    if (!SafFileExporter.isSupported) return;
    try {
      showToast(context, '请在系统选择器中选择保存位置...');
      final savedUri = await SafFileExporter.saveFileToSaf(
        sourcePath: path,
        suggestedName: p.basename(path),
      );
      if (!mounted) return;
      if (savedUri != null) {
        showToast(context, '已保存到手机目录');
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_transfer.saf_save',
        ),
      );
      if (mounted) {
        showToast(context, '保存到手机目录失败：$e', isError: true);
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

    var targetCustomDir = _customOutputDir;
    if (targetCustomDir != null && targetCustomDir.isNotEmpty) {
      final writable = await DownloadManager.isDirectoryWritable(
        Directory(targetCustomDir),
      );
      if (!mounted) return;
      if (!writable) {
        final fallback = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('自定义导出目录不可写'),
            content: Text(
              '当前目录无直接写入权限（可能未授予所有文件访问权限，或所选媒体目录受系统限制）：\n'
              '$targetCustomDir\n\n'
              '是否改为导出到默认暂存目录？（生成后可直接「保存到手机目录」或「一键分享」）',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('改用默认目录导出'),
              ),
            ],
          ),
        );
        if (fallback != true || !mounted) return;
        setState(() => _customOutputDir = null);
        targetCustomDir = null;
      }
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
      final outputPath = (targetCustomDir != null && targetCustomDir.isNotEmpty)
          ? p.join(targetCustomDir, p.basename(defaultPath))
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
      unawaited(_loadExportedPacks());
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

  Future<void> _shareFilePath(String path, {String? text}) async {
    try {
      final box = context.findRenderObject() as RenderBox?;
      final origin = box != null
          ? box.localToGlobal(Offset.zero) & box.size
          : null;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path)],
          subject: p.basename(path),
          text: text ?? 'Kira 离线资源包',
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

  Future<void> _shareExportedFile(
    OfflinePackExportResult result,
  ) => _shareFilePath(
    result.outputPath,
    text:
        'Kira 离线资源包（${result.manifest.totalComics} 部漫画 · ${result.manifest.totalChapters} 话）',
  );

  Widget _buildExportedPacksCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final totalBytes = _exportedPacks.fold<int>(
      0,
      (sum, f) => sum + f.sizeBytes,
    );
    return Card(
      key: const ValueKey('pack-exported-files-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.xs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.folder_zip_outlined, size: 18, color: cs.primary),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    '已导出的暂存资源包（${_exportedPacks.length} 个 · ${_formatPackBytes(totalBytes)}）',
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  key: const ValueKey('pack-exported-clear-all-btn'),
                  onPressed: _clearAllExportedPacks,
                  child: const Text('全部清理'),
                ),
              ],
            ),
            Text(
              '发送或另存完成后可随时在此删除（或在「缓存管理 → 其他临时缓存」中单独清理），不会影响本地漫画与超分缓存。',
              style: AppTypography.meta(
                tt,
              )?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final pack in _exportedPacks)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  pack.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  _formatPackBytes(pack.sizeBytes),
                  style: AppTypography.meta(
                    tt,
                  )?.copyWith(color: cs.onSurfaceVariant),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (SafFileExporter.isSupported)
                      IconButton(
                        tooltip: '保存到手机目录',
                        icon: const Icon(Icons.save_alt_rounded, size: 18),
                        onPressed: () => _saveFileToDevice(pack.path),
                      ),
                    IconButton(
                      tooltip: '分享',
                      icon: const Icon(Icons.share_outlined, size: 18),
                      onPressed: () => _shareFilePath(pack.path),
                    ),
                    IconButton(
                      key: ValueKey('pack-exported-delete-${pack.fileName}'),
                      tooltip: '删除释放空间',
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      onPressed: () => _deleteSingleExportedPack(pack.path),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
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
      if (_exportedPacks.isNotEmpty) {
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            _buildExportedPacksCard(context),
            const SizedBox(height: AppSpacing.xl),
            Icon(
              Icons.inventory_2_outlined,
              size: AppIconSize.empty,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '暂无可导出的离线漫画或超分缓存',
              textAlign: TextAlign.center,
              style: tt.titleMedium,
            ),
          ],
        );
      }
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
                  onSaveToDevice: SafFileExporter.isSupported
                      ? () => _saveFileToDevice(_lastResult!.outputPath)
                      : null,
                  onDelete: () =>
                      _deleteSingleExportedPack(_lastResult!.outputPath),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              if (_exportedPacks.isNotEmpty) ...[
                _buildExportedPacksCard(context),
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
                                  ? '导出位置：默认暂存目录（免权限，生成后可一键分享或另存到手机任意目录）'
                                  : '导出位置：$_customOutputDir',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.meta(
                                tt,
                              )?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          if (_customOutputDir != null)
                            TextButton(
                              key: const ValueKey('pack-export-reset-dir-btn'),
                              onPressed: _exporting
                                  ? null
                                  : () =>
                                        setState(() => _customOutputDir = null),
                              child: const Text('恢复默认'),
                            ),
                          TextButton(
                            key: const ValueKey('pack-export-pick-dir-btn'),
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
  final VoidCallback? onSaveToDevice;
  final VoidCallback onDelete;

  const _ExportDoneCard({
    required this.result,
    required this.onShare,
    this.onSaveToDevice,
    required this.onDelete,
  });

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
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('pack-export-delete-btn'),
                onPressed: onDelete,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: AppIconSize.md,
                ),
                label: const Text('用完删除此包'),
              ),
              if (onSaveToDevice != null)
                FilledButton.tonalIcon(
                  key: const ValueKey('pack-export-save-saf-btn'),
                  onPressed: onSaveToDevice,
                  icon: const Icon(
                    Icons.save_alt_rounded,
                    size: AppIconSize.md,
                  ),
                  label: const Text('保存到手机目录'),
                ),
              FilledButton.icon(
                key: const ValueKey('pack-export-share-btn'),
                onPressed: onShare,
                icon: const Icon(Icons.share_rounded, size: AppIconSize.md),
                label: const Text('一键分享到另一台设备'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
