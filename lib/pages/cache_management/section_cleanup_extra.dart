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

  /// 一键安全清理可再生缓存（图片缓存 + 轻小说正文缓存 + 结构化超分磁盘缓存 +
  /// 其他临时/诊断缓存）。绝不触碰偏好设置、凭据、历史/书签、字体、AI 模型与离线下载。
  Future<void> _safeCleanRegenerableCaches(int regenerableBytes) async {
    final l10n = AppLocalizations.of(context)!;
    if (regenerableBytes <= 0) {
      showToast(context, l10n.cacheSafeCleanNothingToast);
      return;
    }
    final ok = await _confirmDialog(
      title: l10n.cacheSafeCleanConfirmTitle,
      content: l10n.cacheSafeCleanConfirmContent(
        _formatBytes(regenerableBytes),
      ),
      actionLabel: l10n.cacheClearButton,
    );
    if (!ok) return;

    try {
      for (final section in _imageCacheSections) {
        if (!section.isEmpty) {
          await _clearImageCacheSection(section);
        }
      }
      final novelText = _novelTextSection;
      if (novelText != null && !novelText.isEmpty) {
        await _clearNovelTextSection(novelText);
      }
      if (_srDiskInventory.totalBytes > 0 ||
          _srDiskInventory.comics.isNotEmpty) {
        await SrQueueManager.instance.runWithCacheLock(
          () => SrDiskCache.instance.clearAll(),
        );
      }
      for (final item in _otherTempItems) {
        if (!item.isEmpty) {
          await _clearTempDiagnosticRaw(item);
        }
      }
      await _loadEntries(showLoading: false);
      if (mounted) {
        showToast(
          context,
          l10n.cacheSafeCleanDoneToast(_formatBytes(regenerableBytes)),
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
