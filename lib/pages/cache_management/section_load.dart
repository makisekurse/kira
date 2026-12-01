part of '../cache_management_page.dart';

extension _CacheSectionLoad on _CacheManagementPageState {
  static const _maxDetailFiles = 80;

  /// 真正的图片缓存都走 flutter_cache_manager,存放在临时目录。
  Future<List<_FileCacheSection>> _loadImageCacheSections() async {
    final l10n = AppLocalizations.of(context)!;
    final tempDir = await getTemporaryDirectory();
    return [
      await _buildFileCacheSection(
        tempDir: tempDir,
        id: 'image:reader',
        cacheKey: _CacheManagementPageState._readerImageCacheKey,
        label: l10n.cacheReaderImageLabel,
        description: l10n.cacheReaderImageDesc,
        icon: Icons.menu_book_outlined,
      ),
      await _buildFileCacheSection(
        tempDir: tempDir,
        id: 'image:novel',
        cacheKey: NovelIllustrationCache.cacheKey,
        label: l10n.cacheNovelIllustrationLabel,
        description: l10n.cacheNovelIllustrationDesc,
        icon: Icons.collections_outlined,
      ),
      await _buildFileCacheSection(
        tempDir: tempDir,
        id: 'image:default',
        cacheKey: DefaultCacheManager.key,
        label: l10n.cacheDefaultImageLabel,
        description: l10n.cacheDefaultImageDesc,
        icon: Icons.image_outlined,
      ),
    ];
  }

  /// 轻小说正文是 application support 目录下的 JSON 文件,不走
  /// flutter_cache_manager,清理方式也不同,因此单独成节、单独清理。
  Future<_FileCacheSection> _loadNovelTextSection() async {
    final l10n = AppLocalizations.of(context)!;
    return _buildFileCacheSection(
      tempDir: await getApplicationSupportDirectory(),
      id: 'text:novel',
      cacheKey: FileNovelCacheStore.directoryName,
      label: l10n.cacheNovelTextLabel,
      description: l10n.cacheNovelTextDesc,
      icon: Icons.auto_stories_outlined,
    );
  }

  Future<SrCacheInventory> _loadSrDiskInventory() async {
    try {
      await SrDiskCache.instance.refreshRootPath();
      return await SrDiskCache.instance.inspectInventory();
    } catch (_) {
      return SrCacheInventory.empty;
    }
  }

  Future<Set<String>> _loadDownloadedChapterScopes() async {
    try {
      final dm = DownloadManager();
      await dm.init();
      return dm.allDownloadedChapterScopeKeys();
    } catch (_) {
      return const <String>{};
    }
  }

  /// 统计旧版临时超分、ncnn 着色器缓存、运行日志与更新安装包临时文件。
  Future<List<_TempDiagnosticItem>> _loadOtherTempItems() async {
    final l10n = AppLocalizations.of(context)!;
    final tempDir = await getTemporaryDirectory();
    final supportDir = await getApplicationSupportDirectory();
    final sep = Platform.pathSeparator;

    final legacyStats = await SrDiskCache.instance.inspectLegacyTempCache();
    final ncnnDir = Directory('${tempDir.path}${sep}kira_ncnn_cache');
    final ncnnStats = await _directoryStats(ncnnDir, collectItems: false);
    final exportsDir = Directory('${tempDir.path}${sep}kira_exports');
    final exportsStats = await _directoryStats(exportsDir, collectItems: false);
    final logsDir = Directory('${supportDir.path}${sep}logs');
    final logsStats = await _directoryStats(logsDir, collectItems: false);

    var apkCount = 0;
    var apkBytes = 0;
    if (await tempDir.exists()) {
      await for (final entity in tempDir.list(followLinks: false)) {
        if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
          apkCount++;
          try {
            apkBytes += await entity.length();
          } catch (_) {}
        }
      }
    }

    return [
      _TempDiagnosticItem(
        id: 'temp:exported_packs',
        kind: _TempDiagnosticKind.exportedPacks,
        label: '已导出资源包 (.kirapack)',
        icon: Icons.inventory_2_outlined,
        fileCount: exportsStats.fileCount,
        sizeBytes: exportsStats.sizeBytes,
        targetPath: exportsDir.path,
      ),
      _TempDiagnosticItem(
        id: 'temp:legacy_sr',
        kind: _TempDiagnosticKind.legacySr,
        label: l10n.cacheLegacySrLabel,
        icon: Icons.history_toggle_off_rounded,
        fileCount: legacyStats.fileCount,
        sizeBytes: legacyStats.bytes,
        targetPath: '${tempDir.path}$sep${ReaderSrDiskCache.dirName}',
      ),
      _TempDiagnosticItem(
        id: 'temp:ncnn_shader',
        kind: _TempDiagnosticKind.ncnnShader,
        label: l10n.cacheNcnnShaderLabel,
        icon: Icons.memory_rounded,
        fileCount: ncnnStats.fileCount,
        sizeBytes: ncnnStats.sizeBytes,
        targetPath: ncnnDir.path,
      ),
      _TempDiagnosticItem(
        id: 'temp:app_logs',
        kind: _TempDiagnosticKind.appLogs,
        label: l10n.cacheAppLogsLabel,
        icon: Icons.bug_report_outlined,
        fileCount: logsStats.fileCount,
        sizeBytes: logsStats.sizeBytes,
        targetPath: logsDir.path,
      ),
      _TempDiagnosticItem(
        id: 'temp:update_apk',
        kind: _TempDiagnosticKind.updateApk,
        label: l10n.cacheUpdateApkLabel,
        icon: Icons.system_update_alt_rounded,
        fileCount: apkCount,
        sizeBytes: apkBytes,
        targetPath: tempDir.path,
      ),
    ];
  }

  /// 只读扫描离线下载目录（漫画 / 轻小说），严禁在此页执行删除操作。
  Future<_OfflineDownloadsSummary> _loadOfflineDownloadsSummary() async {
    try {
      final prefs = await AppStorage.sharedPreferences();
      final docsDir = await getApplicationDocumentsDirectory();
      final sep = Platform.pathSeparator;

      final customComic = prefs.getString('download_save_directory')?.trim();
      final comicDir = Directory(
        (customComic != null && customComic.isNotEmpty)
            ? customComic
            : '${docsDir.path}${sep}comic_downloads',
      );
      final customNovel = prefs
          .getString(NovelDownloadManager.saveDirectoryKey)
          ?.trim();
      final novelDir = Directory(
        (customNovel != null && customNovel.isNotEmpty)
            ? customNovel
            : '${docsDir.path}$sep${NovelDownloadStore.directoryName}',
      );

      final comicStats = await _directoryStats(comicDir, collectItems: false);
      final novelStats = await _directoryStats(novelDir, collectItems: false);
      return _OfflineDownloadsSummary(
        comicBytes: comicStats.sizeBytes,
        comicCount: await _countChildDirectories(comicDir),
        novelBytes: novelStats.sizeBytes,
        novelCount: await _countChildDirectories(novelDir),
      );
    } catch (_) {
      return const _OfflineDownloadsSummary();
    }
  }

  Future<int> _countChildDirectories(Directory directory) async {
    if (!await directory.exists()) return 0;
    var count = 0;
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is Directory) count++;
      }
    } catch (_) {}
    return count;
  }

  Future<_FontCacheSection?> _loadFontSection() async {
    final fontManager = FontManager();
    final downloaded = await fontManager.listDownloadedFonts();
    if (downloaded.isEmpty) return null;

    final fonts = <_FontCacheEntry>[];
    int totalBytes = 0;

    for (final name in downloaded) {
      final path = await fontManager.fontFilePath(name);
      final file = File(path);
      int sizeBytes = 0;
      if (await file.exists()) {
        try {
          sizeBytes = await file.length();
        } catch (e, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              e,
              stackTrace: stack,
              source: 'cache_management.scan_font_size',
            ),
          );
        }
      }
      totalBytes += sizeBytes;
      fonts.add(_FontCacheEntry(id: name, name: name, sizeBytes: sizeBytes));
    }

    if (fonts.isEmpty) return null;
    if (!mounted) return null;

    fonts.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    final l10n = AppLocalizations.of(context)!;
    return _FontCacheSection(
      id: _CacheManagementPageState._fontSectionId,
      label: l10n.cacheFontLabel,
      description: l10n.cacheFontDesc,
      fonts: fonts,
      sizeBytes: totalBytes,
    );
  }

  Future<_SrModelCacheSection?> _loadSrModelSection() async {
    try {
      final installed = await ReaderSrModelManager.instance
          .listInstalledModels();
      if (installed.isEmpty || !mounted) return null;
      final models = <_SrModelCacheEntry>[];
      var totalBytes = 0;
      for (final item in installed) {
        totalBytes += item.sizeBytes;
        models.add(
          _SrModelCacheEntry(
            id: item.spec.id,
            name: item.spec.name,
            sizeBytes: item.sizeBytes,
          ),
        );
      }
      models.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
      final l10n = AppLocalizations.of(context)!;
      return _SrModelCacheSection(
        id: _CacheManagementPageState._srModelSectionId,
        label: l10n.cacheSrModelLabel,
        description: l10n.cacheSrModelDesc,
        models: models,
        sizeBytes: totalBytes,
      );
    } catch (_) {
      return null;
    }
  }

  Future<_FileCacheSection> _buildFileCacheSection({
    required Directory tempDir,
    required String id,
    required String cacheKey,
    required String label,
    required String description,
    required IconData icon,
  }) async {
    final directory = _cacheDirectoryFor(tempDir, cacheKey);
    final stats = await _directoryStats(directory);
    return _FileCacheSection(
      id: id,
      cacheKey: cacheKey,
      label: label,
      description: description,
      directoryPath: directory.path,
      fileCount: stats.fileCount,
      sizeBytes: stats.sizeBytes,
      icon: icon,
      items: stats.items,
    );
  }

  Directory _cacheDirectoryFor(Directory tempDir, String cacheKey) {
    return Directory('${tempDir.path}${Platform.pathSeparator}$cacheKey');
  }

  Future<_DirectoryStats> _directoryStats(
    Directory directory, {
    bool collectItems = true,
  }) async {
    if (!await directory.exists()) return const _DirectoryStats();

    var fileCount = 0;
    var sizeBytes = 0;
    final items = <_FileDetailEntry>[];
    final prefix = '${directory.path}${Platform.pathSeparator}';
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      fileCount += 1;
      var len = 0;
      try {
        len = await entity.length();
        sizeBytes += len;
      } catch (_) {
        // Ignore files that disappear while the cache manager is pruning.
      }
      if (collectItems) {
        final relative = entity.path.startsWith(prefix)
            ? entity.path.substring(prefix.length)
            : entity.uri.pathSegments.last;
        items.add(
          _FileDetailEntry(path: entity.path, name: relative, sizeBytes: len),
        );
      }
    }
    if (collectItems && items.isNotEmpty) {
      items.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    }
    return _DirectoryStats(
      fileCount: fileCount,
      sizeBytes: sizeBytes,
      items: items.length > _maxDetailFiles
          ? items.sublist(0, _maxDetailFiles)
          : items,
    );
  }

  Future<void> _clearImageCacheSection(_FileCacheSection section) async {
    if (section.cacheKey == NovelIllustrationCache.cacheKey) {
      await NovelIllustrationCache.instance.clear();
    } else if (section.cacheKey == DefaultCacheManager.key) {
      await DefaultCacheManager().emptyCache();
    } else {
      await CacheManager(Config(section.cacheKey)).emptyCache();
    }

    final directory = Directory(section.directoryPath);
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Future<void> _clearNovelTextSection(_FileCacheSection section) async {
    final directory = Directory(section.directoryPath);
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }
}
