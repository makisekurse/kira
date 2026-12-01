part of '../cache_management_page.dart';

extension _CacheSectionCleanupExtra on _CacheManagementPageState {
  Future<bool> _confirmDialog({
    required String title,
    required String content,
    required String actionLabel,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// 一键清理弹窗：按分项勾选与精确体积展示清理范围，默认仅勾选真正可再生项，
  /// 自动跳过跨设备导入/已下载章节超分成果与已导出的 `.kirapack` 暂存资源包。
  Future<void> _safeCleanRegenerableCaches() async {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final imageBytes = _imageCacheSections.fold<int>(
      0,
      (sum, section) => sum + section.sizeBytes,
    );
    final novelText = _novelTextSection;
    final novelTextBytes = novelText?.sizeBytes ?? 0;
    final srSplit = _splitSrDiskInventory();
    final regenerableTempItems = _otherTempItems
        .where(
          (item) =>
              item.kind != _TempDiagnosticKind.exportedPacks && !item.isEmpty,
        )
        .toList();
    final regenerableTempBytes = regenerableTempItems.fold<int>(
      0,
      (sum, item) => sum + item.sizeBytes,
    );
    final exportedPackItems = _otherTempItems
        .where(
          (item) =>
              item.kind == _TempDiagnosticKind.exportedPacks && !item.isEmpty,
        )
        .toList();
    final exportedPacksBytes = exportedPackItems.fold<int>(
      0,
      (sum, item) => sum + item.sizeBytes,
    );

    final hasAnyCleanable =
        imageBytes > 0 ||
        novelTextBytes > 0 ||
        srSplit.regenerableBytes > 0 ||
        regenerableTempBytes > 0 ||
        srSplit.protectedBytes > 0 ||
        exportedPacksBytes > 0;
    if (!hasAnyCleanable) {
      showToast(context, l10n.cacheSafeCleanNothingToast);
      return;
    }

    var cleanImages = imageBytes > 0;
    var cleanNovelText = novelTextBytes > 0;
    var cleanRegenerableSr = srSplit.regenerableBytes > 0;
    var cleanRegenerableTemp = regenerableTempBytes > 0;
    // 用户跨设备导入/已下载超分成果与已导出 .kirapack 文件默认不勾选，避免误删。
    var cleanProtectedSr = false;
    var cleanExportedPacks = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final selectedBytes =
              (cleanImages ? imageBytes : 0) +
              (cleanNovelText ? novelTextBytes : 0) +
              (cleanRegenerableSr ? srSplit.regenerableBytes : 0) +
              (cleanRegenerableTemp ? regenerableTempBytes : 0) +
              (cleanProtectedSr ? srSplit.protectedBytes : 0) +
              (cleanExportedPacks ? exportedPacksBytes : 0);
          final hasProtectedSection =
              srSplit.protectedBytes > 0 || exportedPacksBytes > 0;

          return AlertDialog(
            key: const ValueKey('cache-safe-clean-dialog'),
            title: Text(l10n.cacheSafeCleanConfirmTitle),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '勾选需要清理的项目（已选 ${_formatBytes(selectedBytes)}），绝不触碰偏好设置、凭据、历史/书签、字体/AI 模型与离线原图。',
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  if (imageBytes > 0)
                    CheckboxListTile(
                      key: const ValueKey('safe-clean-option-image'),
                      value: cleanImages,
                      onChanged: (v) =>
                          setDialogState(() => cleanImages = v == true),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text('图片缓存 · ${_formatBytes(imageBytes)}'),
                      subtitle: const Text('漫画页图、封面与插画缓存，重新浏览时自动加载'),
                    ),
                  if (novelTextBytes > 0)
                    CheckboxListTile(
                      key: const ValueKey('safe-clean-option-novel-text'),
                      value: cleanNovelText,
                      onChanged: (v) =>
                          setDialogState(() => cleanNovelText = v == true),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text('轻小说正文缓存 · ${_formatBytes(novelTextBytes)}'),
                      subtitle: const Text('在线阅读缓存，不影响已离线下载的轻小说'),
                    ),
                  if (srSplit.regenerableBytes > 0)
                    CheckboxListTile(
                      key: const ValueKey('safe-clean-option-regenerable-sr'),
                      value: cleanRegenerableSr,
                      onChanged: (v) =>
                          setDialogState(() => cleanRegenerableSr = v == true),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '在线浏览超分缓存 · ${_formatBytes(srSplit.regenerableBytes)}',
                      ),
                      subtitle: Text(
                        '${srSplit.regenerableChapters} 话在线浏览生成的超分图，自动跳过导入与已下载章节',
                      ),
                    ),
                  if (regenerableTempBytes > 0)
                    CheckboxListTile(
                      key: const ValueKey('safe-clean-option-other-temp'),
                      value: cleanRegenerableTemp,
                      onChanged: (v) => setDialogState(
                        () => cleanRegenerableTemp = v == true,
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        '临时与诊断缓存 · ${_formatBytes(regenerableTempBytes)}',
                      ),
                      subtitle: const Text('旧版超分残留、着色器缓存、运行日志与更新安装包'),
                    ),
                  if (hasProtectedSection) ...[
                    const Divider(height: 16),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      decoration: BoxDecoration(
                        color: AppStatusColors.warning(cs)
                            .withValues(alpha: 0.12),
                        borderRadius: AppRadius.smR,
                      ),
                      child: Text(
                        '以下为用户成果文件，默认不勾选；勾选删除后无法直接恢复。',
                        style: tt.labelSmall?.copyWith(
                          color: AppStatusColors.warning(cs),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    if (srSplit.protectedBytes > 0)
                      CheckboxListTile(
                        key: const ValueKey('safe-clean-option-protected-sr'),
                        value: cleanProtectedSr,
                        onChanged: (v) =>
                            setDialogState(() => cleanProtectedSr = v == true),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          '导入 / 已下载超分成果 · ${_formatBytes(srSplit.protectedBytes)}',
                        ),
                        subtitle: Text(
                          '${srSplit.protectedChapters} 话（含跨设备导入 ${srSplit.importedChapters} 话），删除后需重新耗时计算',
                        ),
                      ),
                    if (exportedPacksBytes > 0)
                      CheckboxListTile(
                        key: const ValueKey('safe-clean-option-exported-packs'),
                        value: cleanExportedPacks,
                        onChanged: (v) => setDialogState(
                          () => cleanExportedPacks = v == true,
                        ),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          '已导出的暂存资源包 (.kirapack) · ${_formatBytes(exportedPacksBytes)}',
                        ),
                        subtitle: const Text('请确认已发送至目标设备后再勾选删除'),
                      ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.cancelButton),
              ),
              FilledButton(
                onPressed: selectedBytes > 0
                    ? () => Navigator.pop(ctx, true)
                    : null,
                child: Text(l10n.cacheClearButton),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true) return;

    final freedBytes =
        (cleanImages ? imageBytes : 0) +
        (cleanNovelText ? novelTextBytes : 0) +
        (cleanRegenerableSr ? srSplit.regenerableBytes : 0) +
        (cleanRegenerableTemp ? regenerableTempBytes : 0) +
        (cleanProtectedSr ? srSplit.protectedBytes : 0) +
        (cleanExportedPacks ? exportedPacksBytes : 0);

    try {
      if (cleanImages) {
        for (final section in _imageCacheSections) {
          if (!section.isEmpty) {
            await _clearImageCacheSection(section);
          }
        }
      }
      if (cleanNovelText && novelText != null && !novelText.isEmpty) {
        await _clearNovelTextSection(novelText);
      }
      if (cleanRegenerableSr && cleanProtectedSr) {
        await SrQueueManager.instance.runWithCacheLock(
          () => SrDiskCache.instance.clearAll(),
        );
      } else if (cleanRegenerableSr) {
        final protectedScopes = _protectedSrChapterScopes;
        await SrQueueManager.instance.runWithCacheLock(
          () => SrDiskCache.instance.clearRegenerable(
            protectedChapterKeys: protectedScopes,
          ),
        );
      } else if (cleanProtectedSr) {
        final protectedScopes = _protectedSrChapterScopes;
        await SrQueueManager.instance.runWithCacheLock(
          () => SrDiskCache.instance.clearProtected(
            protectedChapterKeys: protectedScopes,
          ),
        );
      }
      if (cleanRegenerableTemp) {
        for (final item in regenerableTempItems) {
          await _clearTempDiagnosticRaw(item);
        }
      }
      if (cleanExportedPacks) {
        for (final item in exportedPackItems) {
          await _clearTempDiagnosticRaw(item);
        }
      }
      await _loadEntries(showLoading: false);
      if (mounted) {
        showToast(
          context,
          l10n.cacheSafeCleanDoneToast(_formatBytes(freedBytes)),
        );
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheCleanFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _deleteSingleCacheFile(
    _FileCacheSection section,
    _FileDetailEntry entry,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmDialog(
      title: l10n.deleteButton,
      content:
          '${section.label} / ${entry.name} (${_formatBytes(entry.sizeBytes)})',
      actionLabel: l10n.deleteButton,
    );
    if (!ok) return;
    try {
      final file = File(entry.path);
      if (await file.exists()) {
        await file.delete();
      }
      if (section.id.startsWith('image:')) {
        PaintingBinding.instance.imageCache.clear();
      }
      await _loadEntries(showLoading: false);
      if (mounted) {
        showToast(context, l10n.cacheEntryDeletedToast(entry.name));
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _deleteSingleFont(_FontCacheEntry font) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmDialog(
      title: l10n.deleteButton,
      content: '${font.name} (${_formatBytes(font.sizeBytes)})',
      actionLabel: l10n.deleteButton,
    );
    if (!ok) return;
    try {
      await FontManager().deleteFont(font.id);
      if (UserManager().theme.appFontFamily == font.id) {
        await UserManager().theme.setAppFontFamily(FontManager.defaultFontId);
      }
      await reloadRuntimeSettings();
      await _loadEntries(showLoading: false);
      if (mounted) {
        showToast(context, l10n.cacheSingleFontDeletedToast(font.name));
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _deleteSingleSrModel(_SrModelCacheEntry model) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmDialog(
      title: l10n.deleteButton,
      content: '${model.name} (${_formatBytes(model.sizeBytes)})',
      actionLabel: l10n.deleteButton,
    );
    if (!ok) return;
    try {
      await ReaderSrModelManager.instance.deleteModel(model.id);
      await SrQueueManager.instance.onModelDeleted(model.id);
      if (UserManager().reader.aiSrModelId == model.id) {
        await UserManager().reader.setAiSrEnabled(false);
        await UserManager().reader.setAiSrModelId('');
      }
      await reloadRuntimeSettings();
      await _loadEntries(showLoading: false);
      if (mounted) {
        showToast(context, l10n.cacheSingleSrModelDeletedToast(model.name));
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _updateSrDiskLimitMb(int mb) async {
    await UserManager().reader.setSrCacheLimitMb(mb);
    await SrQueueManager.instance.runWithCacheLock(
      () => SrDiskCache.instance.pruneIfNeeded(
        limitMb: mb,
        protectedChapterKeys: SrQueueManager.instance.protectedChapterKeys,
      ),
    );
    await _refreshSrDiskInventory();
  }

  Future<void> _updateSrPersistVulkanCache(bool value) async {
    await UserManager().reader.setSrPersistVulkanCache(value);
    if (mounted) _setState(() {});
  }

  void _toggleSrBatchSelecting() {
    _setState(() {
      _srBatchSelecting = !_srBatchSelecting;
      if (!_srBatchSelecting) {
        _selectedSrChapterPaths.clear();
      }
    });
  }

  void _toggleSrChapterSelected(SrCacheChapterEntry chapter) {
    _setState(() {
      if (!_selectedSrChapterPaths.add(chapter.dirPath)) {
        _selectedSrChapterPaths.remove(chapter.dirPath);
      }
    });
  }

  void _toggleSrComicSelected(SrCacheComicEntry comic) {
    final chapterPaths = comic.chapters.map((c) => c.dirPath).toList();
    final allSelected =
        chapterPaths.isNotEmpty &&
        chapterPaths.every(_selectedSrChapterPaths.contains);
    _setState(() {
      if (allSelected) {
        _selectedSrChapterPaths.removeAll(chapterPaths);
      } else {
        _selectedSrChapterPaths.addAll(chapterPaths);
      }
    });
  }

  Future<bool> _confirmSrItemDelete({
    required String title,
    required String content,
  }) async {
    if (_skipSrDeleteConfirmInSession) return true;
    final l10n = AppLocalizations.of(context)!;
    var skipInSession = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(content),
              const SizedBox(height: AppSpacing.sm),
              CheckboxListTile(
                key: const ValueKey('cache-sr-skip-confirm-checkbox'),
                value: skipInSession,
                onChanged: (v) =>
                    setDialogState(() => skipInSession = v == true),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('本次会话连续删除不再确认'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancelButton),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.deleteButton),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && skipInSession && mounted) {
      _setState(() => _skipSrDeleteConfirmInSession = true);
    }
    return confirmed == true;
  }

  Future<void> _deleteSelectedSrChapters() async {
    final selected = <SrCacheChapterEntry>[
      for (final comic in _srDiskInventory.comics)
        for (final chapter in comic.chapters)
          if (_selectedSrChapterPaths.contains(chapter.dirPath)) chapter,
    ];
    if (selected.isEmpty) return;

    final l10n = AppLocalizations.of(context)!;
    final totalBytes = selected.fold<int>(0, (sum, c) => sum + c.bytes);
    final ok = await _confirmDialog(
      title: '批量删除超分缓存',
      content:
          '将删除已选 ${selected.length} 话的超分缓存（${_formatBytes(totalBytes)}），不影响原图离线下载。',
      actionLabel: l10n.deleteButton,
    );
    if (!ok) return;

    try {
      await SrQueueManager.instance.runWithCacheLock(() async {
        for (final chapter in selected) {
          await SrDiskCache.instance.deleteChapterCache(
            comicPathWord: chapter.comicPathWord,
            chapterUuid: chapter.chapterUuid,
            dirPath: chapter.dirPath,
          );
        }
      });
      _setState(() {
        _selectedSrChapterPaths.clear();
        _srBatchSelecting = false;
      });
      await _refreshSrDiskInventory();
      if (mounted) {
        showToast(context, '已删除 ${selected.length} 话超分缓存');
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _clearAllSrDiskCache() async {
    final l10n = AppLocalizations.of(context)!;
    final srSplit = _splitSrDiskInventory();

    if (srSplit.protectedChapters == 0) {
      final ok = await _confirmDialog(
        title: l10n.cacheSrDiskClearAll,
        content:
            '${_srDiskInventory.totalPages} 页 · ${_formatBytes(_srDiskInventory.totalBytes)}',
        actionLabel: l10n.cacheClearButton,
      );
      if (!ok) return;
      try {
        await SrQueueManager.instance.runWithCacheLock(
          () => SrDiskCache.instance.clearAll(),
        );
        await _refreshSrDiskInventory();
        if (mounted) showToast(context, l10n.cacheSrDiskClearedToast);
      } catch (e) {
        if (mounted) {
          showToast(context, l10n.cacheCleanFailedToast('$e'), isError: true);
        }
      }
      return;
    }

    var includeProtected = false;
    final hasRegenerable = srSplit.regenerableChapters > 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final canConfirm = hasRegenerable || includeProtected;
          return AlertDialog(
            key: const ValueKey('cache-sr-clear-dialog'),
            title: Text(l10n.cacheSrDiskClearAll),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  hasRegenerable
                      ? '默认仅清理在线浏览产生的超分缓存（${srSplit.regenerableChapters} 话 · ${_formatBytes(srSplit.regenerableBytes)}），自动保留 ${srSplit.protectedChapters} 话导入/已下载超分成果。'
                      : '当前全部 ${srSplit.protectedChapters} 话超分数据（${_formatBytes(srSplit.protectedBytes)}）均为跨设备导入或已下载章节成果，删除后需重新耗时计算。',
                ),
                const SizedBox(height: AppSpacing.sm),
                CheckboxListTile(
                  key: const ValueKey('cache-sr-clear-include-protected'),
                  value: includeProtected,
                  onChanged: (v) =>
                      setDialogState(() => includeProtected = v == true),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    hasRegenerable
                        ? '同时删除导入与已下载章节超分成果（${srSplit.protectedChapters} 话 · ${_formatBytes(srSplit.protectedBytes)}）'
                        : '确认删除全部导入与已下载章节超分成果',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.cancelButton),
              ),
              FilledButton(
                onPressed: canConfirm ? () => Navigator.pop(ctx, true) : null,
                child: Text(l10n.cacheClearButton),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true) return;
    try {
      final protectedScopes = _protectedSrChapterScopes;
      await SrQueueManager.instance.runWithCacheLock(
        () => includeProtected
            ? SrDiskCache.instance.clearAll()
            : SrDiskCache.instance.clearRegenerable(
                protectedChapterKeys: protectedScopes,
              ),
      );
      await _refreshSrDiskInventory();
      if (mounted) {
        showToast(
          context,
          includeProtected
              ? l10n.cacheSrDiskClearedToast
              : '已清理在线浏览超分缓存，保留了 ${srSplit.protectedChapters} 话导入/已下载成果',
        );
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheCleanFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _deleteSrComic(SrCacheComicEntry comic) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmDialog(
      title: l10n.deleteButton,
      content: '${comic.comicName} (${_formatBytes(comic.bytes)})',
      actionLabel: l10n.deleteButton,
    );
    if (!ok) return;
    try {
      await SrQueueManager.instance.runWithCacheLock(
        () => SrDiskCache.instance.deleteComicCache(
          comicPathWord: comic.comicPathWord,
          dirPath: comic.dirPath,
        ),
      );
      await _refreshSrDiskInventory();
      if (mounted) showToast(context, l10n.cacheSrDiskClearedToast);
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _deleteSrChapter(SrCacheChapterEntry chapter) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmSrItemDelete(
      title: l10n.deleteButton,
      content: '${chapter.chapterName} (${_formatBytes(chapter.bytes)})',
    );
    if (!ok) return;
    try {
      await SrQueueManager.instance.runWithCacheLock(
        () => SrDiskCache.instance.deleteChapterCache(
          comicPathWord: chapter.comicPathWord,
          chapterUuid: chapter.chapterUuid,
          dirPath: chapter.dirPath,
        ),
      );
      await _refreshSrDiskInventory();
      if (mounted) showToast(context, l10n.cacheSrDiskClearedToast);
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _deleteSrProfile(SrCacheProfileEntry profile) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmSrItemDelete(
      title: l10n.deleteButton,
      content: '${profile.displayName} (${_formatBytes(profile.bytes)})',
    );
    if (!ok) return;
    try {
      await SrQueueManager.instance.runWithCacheLock(
        () => SrDiskCache.instance.deleteProfileCache(
          comicPathWord: profile.comicPathWord,
          chapterUuid: profile.chapterUuid,
          profileId: profile.profileId,
          dirPath: profile.dirPath,
        ),
      );
      await _refreshSrDiskInventory();
      if (mounted) showToast(context, l10n.cacheSrDiskClearedToast);
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _clearOtherTempItem(_TempDiagnosticItem item) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await _confirmDialog(
      title: item.label,
      content: l10n.cacheFileCountSize(
        item.fileCount,
        _formatBytes(item.sizeBytes),
      ),
      actionLabel: l10n.cacheClearButton,
    );
    if (!ok) return;
    try {
      await _clearTempDiagnosticRaw(item);
      await _loadEntries(showLoading: false);
      if (mounted) {
        showToast(context, l10n.cacheImageCacheClearedToast(item.label));
      }
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheCleanFailedToast('$e'), isError: true);
      }
    }
  }

  Future<void> _clearTempDiagnosticRaw(_TempDiagnosticItem item) async {
    switch (item.kind) {
      case _TempDiagnosticKind.legacySr:
        await SrDiskCache.instance.clearLegacyTempCache();
      case _TempDiagnosticKind.ncnnShader:
        final dir = Directory(item.targetPath);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      case _TempDiagnosticKind.appLogs:
        try {
          await AppLogger.instance.clear();
        } catch (_) {}
        final dir = Directory(item.targetPath);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      case _TempDiagnosticKind.exportedPacks:
        final dir = Directory(item.targetPath);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      case _TempDiagnosticKind.updateApk:
        final dir = Directory(item.targetPath);
        if (await dir.exists()) {
          await for (final entity in dir.list(followLinks: false)) {
            if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
    }
  }
}
