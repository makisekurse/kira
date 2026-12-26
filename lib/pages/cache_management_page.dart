import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:path_provider/path_provider.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/reader_settings.dart';
import '../models/secure_credential_store.dart';
import '../models/user_manager.dart';
import '../repositories/novel_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../utils/app_logger.dart';
import '../utils/app_storage.dart';
import '../utils/dir_stats.dart';
import '../utils/download_manager.dart';
import '../utils/font_manager.dart';
import '../utils/novel_download_manager.dart';
import '../utils/novel_download_store.dart';
import '../utils/novel_illustration_cache.dart';
import '../utils/reading_history.dart';
import '../utils/settings_reload.dart';
import '../utils/sr_disk_cache.dart';
import '../utils/sr_queue_manager.dart';
import '../utils/toast.dart';
import '../widgets/app_confirm_dialog.dart';
import 'reader/reader_sr_disk_cache.dart';
import 'reader/reader_sr_model_manager.dart';

part 'cache_management/cache_models.dart';
part 'cache_management/entry_format.dart';
part 'cache_management/entry_tile.dart';
part 'cache_management/section_cards.dart';
part 'cache_management/section_cleanup.dart';
part 'cache_management/section_cleanup_extra.dart';
part 'cache_management/section_load.dart';
part 'cache_management/section_overview_and_sr.dart';

class CacheManagementPage extends StatefulWidget {
  const CacheManagementPage({super.key});

  @override
  State<CacheManagementPage> createState() => _CacheManagementPageState();
}

class _CacheManagementPageState extends State<CacheManagementPage> {
  static const _readerImageCacheKey = 'readerImageCache';
  static const _fontSectionId = 'downloaded_fonts';
  static const _srModelSectionId = 'downloaded_sr_models';

  static const _aiConfigKeys = <String>{
    'zhipu_api_key',
    'zhipu_base_url',
    'zhipu_api_format',
    'zhipu_model',
    'zhipu_summary_enabled',
    'zhipu_spoiler_analysis',
    'zhipu_prompt_presets',
    'zhipu_active_preset',
    'zhipu_auto_summary',
    'zhipu_auto_summary_min',
    'zhipu_auto_summary_timing',
    'zhipu_summary_collapsed',
    'zhipu_spoiler_warn',
    'zhipu_custom_models',
    'ai_providers',
    'ai_active_provider',
    'ai_chat_sessions',
  };

  static const _accountKeys = <String>{
    'user_token',
    'user_username',
    'user_nickname',
    'user_avatar',
    'user_account_id',
    'user_id',
    'saved_username',
    'saved_password',
    'saved_credentials',
    'auto_login',
    'login_source',
  };

  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  List<_CacheSection> _sections = const [];
  List<_FileCacheSection> _imageCacheSections = const [];
  _FileCacheSection? _novelTextSection;
  SrCacheInventory _srDiskInventory = SrCacheInventory.empty;
  Set<String> _downloadedChapterScopes = const {};
  List<_TempDiagnosticItem> _otherTempItems = const [];
  _OfflineDownloadsSummary _offlineDownloads = const _OfflineDownloadsSummary();
  _FontCacheSection? _fontSection;
  _SrModelCacheSection? _srModelSection;
  final Set<String> _revealedSensitiveKeys = {};
  bool _selectionMode = false;
  final Set<String> _selectedSectionIds = {};
  bool _srSectionExpanded = false;
  final Set<String> _expandedSrComicPaths = {};
  final Set<String> _expandedSrChapterPaths = {};
  bool _srBatchSelecting = false;
  final Set<String> _selectedSrChapterPaths = {};
  bool _skipSrDeleteConfirmInSession = false;
  final ScrollController _scrollController = ScrollController();
  final ScrollController _srListScrollController = ScrollController();
  final TextEditingController _kvSearchController = TextEditingController();
  String _kvQuery = '';
  _KvSortMode _kvSortMode = _KvSortMode.name;
  Object? _filteredSectionsCacheKey;
  List<_CacheSection> _cachedFilteredSections = const [];

  /// extension part 文件里的成员不是 State 子类成员，不能直接调用受保护的
  /// [setState]，统一经由这个转发方法。
  void _setState(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    _loadEntries();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _srListScrollController.dispose();
    _kvSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadEntries({bool showLoading = true}) async {
    setState(() {
      if (showLoading) {
        _loading = true;
      } else {
        _refreshing = true;
      }
      _error = null;
    });

    try {
      // 先落盘再统计，避免刚产生的记录缺席或在删除后被延迟写回。
      await ReadingHistory.flush();
      final (prefs, fileCacheEntries) = await (
        AppStorage.sharedPreferences(),
        AppStorage.cache.listFileEntries(includeRaw: false),
      ).wait;
      final fileCacheKeys = <String>{for (final e in fileCacheEntries) e.key};
      final entries =
          <_CacheEntry>[
            for (final key in prefs.getKeys())
              if (!_isAiConfigKey(key) &&
                  !_isProtectedCredentialKey(key) &&
                  !fileCacheKeys.contains(key))
                () {
                  final value = prefs.get(key);
                  return _CacheEntry(
                    key: key,
                    value: value,
                    category: _categoryOf(key),
                    sensitive: _isSensitiveKey(key),
                    sizeBytes: _estimateEntrySize(key, value),
                  );
                }(),
            for (final fileEntry in fileCacheEntries)
              _CacheEntry(
                key: fileEntry.key,
                value: fileEntry.raw,
                category: _CacheCategory.persistentCache,
                sensitive: false,
                sizeBytes: fileEntry.sizeBytes,
                filePath: fileEntry.filePath,
                previewSnippet: fileEntry.previewSnippet,
              ),
          ]..sort((a, b) {
            final category = a.category.order.compareTo(b.category.order);
            if (category != 0) return category;
            return a.key.compareTo(b.key);
          });

      final sections = <_CacheSection>[];
      final cacheGroups = <String, List<_CacheEntry>>{};
      for (final entry in entries.where(
        (entry) => entry.category == _CacheCategory.persistentCache,
      )) {
        final group = _persistentCacheGroupOf(entry.key);
        cacheGroups.putIfAbsent(group, () => <_CacheEntry>[]).add(entry);
      }
      for (final category in _CacheCategory.values) {
        if (category == _CacheCategory.persistentCache) continue;
        final items = entries
            .where((entry) => entry.category == category)
            .toList(growable: false);
        if (items.isNotEmpty) {
          sections.add(_CacheSection(category: category, entries: items));
        }
      }

      final cacheGroupNames = cacheGroups.keys.toList()..sort();
      for (final group in cacheGroupNames) {
        sections.add(
          _CacheSection(
            category: _CacheCategory.persistentCache,
            entries: cacheGroups[group]!,
            cacheGroup: group,
          ),
        );
      }

      final (
        imageCacheSections,
        novelTextSection,
        srDiskInventory,
        downloadedChapterScopes,
        otherTempItems,
        offlineDownloads,
        fontSection,
        srModelSection,
      ) = await (
        _loadImageCacheSections(),
        _loadNovelTextSection(),
        _loadSrDiskInventory(),
        _loadDownloadedChapterScopes(),
        _loadOtherTempItems(),
        _loadOfflineDownloadsSummary(),
        _loadFontSection(),
        _loadSrModelSection(),
      ).wait;

      if (!mounted) return;
      setState(() {
        _sections = sections;
        _imageCacheSections = imageCacheSections;
        _novelTextSection = novelTextSection;
        _srDiskInventory = srDiskInventory;
        _downloadedChapterScopes = downloadedChapterScopes;
        _otherTempItems = otherTempItems;
        _offlineDownloads = offlineDownloads;
        _fontSection = fontSection;
        _srModelSection = srModelSection;
        final sectionIds = <String>{
          ...sections.map((section) => section.id),
          ...imageCacheSections
              .where((section) => !section.isEmpty)
              .map((section) => section.id),
          if (!novelTextSection.isEmpty) novelTextSection.id,
          if (fontSection != null && !fontSection.isEmpty) fontSection.id,
          if (srModelSection != null && !srModelSection.isEmpty)
            srModelSection.id,
        };
        _selectedSectionIds.removeWhere((id) => !sectionIds.contains(id));
        if (sectionIds.isEmpty) {
          _selectionMode = false;
        }
        _pruneSelectedSrChapters(srDiskInventory);
        _loading = false;
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (showLoading) {
          _error = e.toString();
        }
        _loading = false;
        _refreshing = false;
      });
    }
  }

  void _pruneSelectedSrChapters(SrCacheInventory inventory) {
    final validComicPaths = <String>{
      for (final comic in inventory.comics) comic.dirPath,
    };
    final validChapterPaths = <String>{
      for (final comic in inventory.comics)
        for (final chapter in comic.chapters) chapter.dirPath,
    };
    _expandedSrComicPaths.removeWhere(
      (path) => !validComicPaths.contains(path),
    );
    _expandedSrChapterPaths.removeWhere(
      (path) => !validChapterPaths.contains(path),
    );
    _selectedSrChapterPaths.removeWhere(
      (path) => !validChapterPaths.contains(path),
    );
    if (validChapterPaths.isEmpty) {
      _srBatchSelecting = false;
    }
  }

  void _toggleSrSectionExpanded() {
    setState(() => _srSectionExpanded = !_srSectionExpanded);
  }

  void _toggleSrComicExpanded(String comicDirPath) {
    setState(() {
      if (!_expandedSrComicPaths.add(comicDirPath)) {
        _expandedSrComicPaths.remove(comicDirPath);
      }
    });
  }

  void _toggleSrChapterExpanded(String chapterDirPath) {
    setState(() {
      if (!_expandedSrChapterPaths.add(chapterDirPath)) {
        _expandedSrChapterPaths.remove(chapterDirPath);
      }
    });
  }

  /// 仅原地重扫超分磁盘缓存清点结果，保持列表滚动位置与所有展开状态纹丝不动。
  Future<void> _refreshSrDiskInventory() async {
    final srDiskInventory = await _loadSrDiskInventory();
    if (!mounted) return;
    setState(() {
      _srDiskInventory = srDiskInventory;
      _pruneSelectedSrChapters(srDiskInventory);
    });
  }

  Future<void> _deleteEntry(_CacheEntry entry) async {
    final l10n = AppLocalizations.of(context)!;
    if (!await showConfirmDialog(
      context,
      title: l10n.cacheDeleteEntryTitle,
      content: l10n.cacheDeleteEntryContent(entry.key),
      confirmLabel: l10n.deleteButton,
    )) {
      return;
    }

    try {
      await _deletePreferenceKeys([entry.key]);
      if (entry.category == _CacheCategory.account) {
        ApiClient().user.clearAuthState();
      }
      // 删除的可能是用户偏好(如 download_*),内存单例需一并刷新。
      await reloadRuntimeSettings();
      _revealedSensitiveKeys.remove(entry.key);
      await _loadEntries(showLoading: false);
      if (mounted) showToast(context, l10n.cacheEntryDeletedToast(entry.key));
    } catch (e) {
      if (mounted) {
        showToast(context, l10n.cacheDeleteFailedToast('$e'), isError: true);
      }
    }
  }

  List<_CacheSection> _filteredAndSortedSections() {
    final cacheKey = (_sections, _kvQuery, _kvSortMode);
    if (_filteredSectionsCacheKey == cacheKey) {
      return _cachedFilteredSections;
    }
    final query = _kvQuery.trim().toLowerCase();
    final result = <_CacheSection>[];
    for (final section in _sections) {
      var items = section.entries;
      if (query.isNotEmpty) {
        items = items
            .where((entry) => entry.key.toLowerCase().contains(query))
            .toList(growable: false);
      }
      if (items.isEmpty) continue;
      if (_kvSortMode == _KvSortMode.size) {
        items = List<_CacheEntry>.of(items)
          ..sort((a, b) {
            final cmp = b.sizeBytes.compareTo(a.sizeBytes);
            return cmp != 0 ? cmp : a.key.compareTo(b.key);
          });
      }
      result.add(
        _CacheSection(
          category: section.category,
          entries: items,
          cacheGroup: section.cacheGroup,
        ),
      );
    }
    if (_kvSortMode == _KvSortMode.size) {
      result.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    }
    _filteredSectionsCacheKey = cacheKey;
    return _cachedFilteredSections = result;
  }

  Set<String> get _protectedSrChapterScopes => <String>{
    ..._downloadedChapterScopes,
    ...SrQueueManager.instance.protectedChapterKeys,
  };

  ({
    int regenerableBytes,
    int regenerableChapters,
    int protectedBytes,
    int protectedChapters,
    int importedChapters,
  })
  _splitSrDiskInventory() {
    final protectedScopes = _protectedSrChapterScopes;
    var regenerableBytes = 0;
    var regenerableChapters = 0;
    var protectedBytes = 0;
    var protectedChapters = 0;
    var importedChapters = 0;
    for (final comic in _srDiskInventory.comics) {
      for (final ch in comic.chapters) {
        final scope = SrDiskCache.chapterScopeKey(
          ch.comicPathWord,
          ch.chapterUuid,
        );
        final isProtected = ch.imported || protectedScopes.contains(scope);
        if (isProtected) {
          protectedBytes += ch.bytes;
          protectedChapters++;
          if (ch.imported) importedChapters++;
        } else {
          regenerableBytes += ch.bytes;
          regenerableChapters++;
        }
      }
    }
    return (
      regenerableBytes: regenerableBytes,
      regenerableChapters: regenerableChapters,
      protectedBytes: protectedBytes,
      protectedChapters: protectedChapters,
      importedChapters: importedChapters,
    );
  }

  void _openDownloadCenter() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.pushNamed(AppRoutes.downloadCenter);
    }
  }

  void _openOfflineTransfer() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.pushNamed(AppRoutes.offlineTransfer);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final localTotal = _sections.fold<int>(
      0,
      (sum, section) => sum + section.entries.length,
    );
    final localBytes = _sections.fold<int>(
      0,
      (sum, section) => sum + section.sizeBytes,
    );
    final imageCacheBytes = _imageCacheSections.fold<int>(
      0,
      (sum, section) => sum + section.sizeBytes,
    );
    final novelTextSection = _novelTextSection;
    final novelTextBytes = novelTextSection?.sizeBytes ?? 0;
    final srSplit = _splitSrDiskInventory();
    final regenerableTempBytes = _otherTempItems
        .where((item) => item.kind != _TempDiagnosticKind.exportedPacks)
        .fold<int>(0, (sum, item) => sum + item.sizeBytes);
    final exportedPacksBytes = _otherTempItems
        .where((item) => item.kind == _TempDiagnosticKind.exportedPacks)
        .fold<int>(0, (sum, item) => sum + item.sizeBytes);
    final regenerableBytes =
        imageCacheBytes +
        novelTextBytes +
        srSplit.regenerableBytes +
        regenerableTempBytes;
    final protectedAssetsBytes = srSplit.protectedBytes + exportedPacksBytes;
    final fontBytes = _fontSection?.sizeBytes ?? 0;
    final srModelBytes = _srModelSection?.sizeBytes ?? 0;
    final modelsAndFontsBytes = fontBytes + srModelBytes;
    final offlineDownloadsBytes = _offlineDownloads.totalBytes;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxSectionCardHeight = screenHeight * 0.5;
    final maxSectionEntriesHeight = (maxSectionCardHeight - 73)
        .clamp(96.0, maxSectionCardHeight)
        .toDouble();
    final maxSrEntriesHeight = (screenHeight * 0.55)
        .clamp(240.0, 560.0)
        .toDouble();
    final fontSection = _fontSection;
    final srModelSection = _srModelSection;
    final visibleSections = _filteredAndSortedSections();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _selectionMode
              ? l10n.cacheSelectedCards(_selectedSectionIds.length)
              : l10n.cacheManagementTitle,
        ),
        actions: [
          if (_selectionMode)
            IconButton(
              tooltip: l10n.cacheDeleteSelectedCardsTooltip,
              onPressed: _selectedSectionIds.isEmpty
                  ? null
                  : _deleteSelectedSections,
              icon: const Icon(Icons.delete_sweep_rounded),
            ),
          IconButton(
            tooltip: _selectionMode
                ? l10n.cacheExitMultiSelectTooltip
                : l10n.cacheMultiSelectTooltip,
            onPressed: _loading ? null : _toggleSelectionMode,
            icon: Icon(
              _selectionMode
                  ? Icons.check_box_rounded
                  : Icons.check_box_outline_blank_rounded,
            ),
          ),
          IconButton(
            tooltip: l10n.refreshButton,
            onPressed: _loading || _refreshing
                ? null
                : () => _loadEntries(showLoading: false),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: ExpressiveLoadingIndicator())
          : _error != null
          ? _ErrorView(error: _error!, onRetry: _loadEntries)
          : ListView(
              key: const PageStorageKey<String>('cache-management-list'),
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                _StorageOverviewCard(
                  regenerableBytes: regenerableBytes,
                  protectedAssetsBytes: protectedAssetsBytes,
                  modelsAndFontsBytes: modelsAndFontsBytes,
                  offlineDownloadsBytes: offlineDownloadsBytes,
                  localPrefsBytes: localBytes,
                  localEntryCount: localTotal,
                  formatBytes: _formatBytes,
                  onSafeClean: _safeCleanRegenerableCaches,
                ),
                const SizedBox(height: AppSpacing.md),
                if (_imageCacheSections.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      l10n.cacheImageCacheSection,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ..._imageCacheSections.map(
                    (section) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _FileCacheSectionCard(
                        section: section,
                        selectionMode: _selectionMode,
                        selected: _selectedSectionIds.contains(section.id),
                        sizeLabel: _formatBytes(section.sizeBytes),
                        onToggleSelected: () =>
                            _toggleImageSectionSelected(section),
                        onClear: () => _deleteImageCacheSection(section),
                        onDeleteFile: (item) =>
                            _deleteSingleCacheFile(section, item),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                if (novelTextSection != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      l10n.cacheNovelTextSection,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _FileCacheSectionCard(
                      section: novelTextSection,
                      selectionMode: _selectionMode,
                      selected: _selectedSectionIds.contains(
                        novelTextSection.id,
                      ),
                      sizeLabel: _formatBytes(novelTextSection.sizeBytes),
                      onToggleSelected: () =>
                          _toggleNovelTextSectionSelected(novelTextSection),
                      onClear: () => _deleteNovelTextSection(novelTextSection),
                      onDeleteFile: (item) =>
                          _deleteSingleCacheFile(novelTextSection, item),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _SrDiskCacheSectionCard(
                    inventory: _srDiskInventory,
                    downloadedChapterScopes: _downloadedChapterScopes,
                    limitMb: UserManager().reader.srCacheLimitMb,
                    persistVulkanCache:
                        UserManager().reader.srPersistVulkanCache,
                    maxEntriesHeight: maxSrEntriesHeight,
                    expanded: _srSectionExpanded,
                    expandedComicPaths: _expandedSrComicPaths,
                    expandedChapterPaths: _expandedSrChapterPaths,
                    listScrollController: _srListScrollController,
                    formatBytes: _formatBytes,
                    srBatchSelecting: _srBatchSelecting,
                    selectedChapterPaths: _selectedSrChapterPaths,
                    skipConfirmInSession: _skipSrDeleteConfirmInSession,
                    onToggleExpanded: _toggleSrSectionExpanded,
                    onToggleComicExpanded: _toggleSrComicExpanded,
                    onToggleChapterExpanded: _toggleSrChapterExpanded,
                    onLimitChanged: _updateSrDiskLimitMb,
                    onPersistVulkanCacheChanged: _updateSrPersistVulkanCache,
                    onClearAll: _clearAllSrDiskCache,
                    onDeleteComic: _deleteSrComic,
                    onDeleteChapter: _deleteSrChapter,
                    onDeleteProfile: _deleteSrProfile,
                    onToggleBatchSelecting: _toggleSrBatchSelecting,
                    onToggleComicSelected: _toggleSrComicSelected,
                    onToggleChapterSelected: _toggleSrChapterSelected,
                    onDeleteSelectedChapters: _deleteSelectedSrChapters,
                    onOpenOfflineTransfer: _openOfflineTransfer,
                    onResetSkipConfirm: () =>
                        setState(() => _skipSrDeleteConfirmInSession = false),
                  ),
                ),
                if (_otherTempItems.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _OtherTempCacheCard(
                      items: _otherTempItems,
                      formatBytes: _formatBytes,
                      onClearItem: _clearOtherTempItem,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _OfflineDownloadsSummaryCard(
                    summary: _offlineDownloads,
                    formatBytes: _formatBytes,
                    onOpenDownloadCenter: _openDownloadCenter,
                    onOpenOfflineTransfer: _openOfflineTransfer,
                  ),
                ),
                if (fontSection != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      l10n.cacheFontSection,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _AssetCacheSectionCard<_FontCacheEntry>(
                      tileKey: 'cache-font-tile',
                      label: fontSection.label,
                      leadingIcon: Icons.font_download_outlined,
                      itemIcon: Icons.text_fields,
                      items: fontSection.fonts,
                      isEmpty: fontSection.isEmpty,
                      selectionMode: _selectionMode,
                      selected: _selectedSectionIds.contains(fontSection.id),
                      sizeLabel: _formatBytes(fontSection.sizeBytes),
                      itemId: (f) => f.id,
                      itemName: (f) => f.name,
                      itemSizeBytes: (f) => f.sizeBytes,
                      deleteKeyPrefix: 'cache-delete-font-',
                      onToggleSelected: () =>
                          _toggleFontSectionSelected(fontSection),
                      onClear: () => _deleteFontSection(fontSection),
                      onDeleteItem: _deleteSingleFont,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                if (srModelSection != null) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      l10n.cacheSrModelSection,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _AssetCacheSectionCard<_SrModelCacheEntry>(
                      tileKey: 'cache-sr-model-tile',
                      label: srModelSection.label,
                      leadingIcon: Icons.auto_awesome_outlined,
                      itemIcon: Icons.memory_outlined,
                      items: srModelSection.models,
                      isEmpty: srModelSection.isEmpty,
                      selectionMode: _selectionMode,
                      selected: _selectedSectionIds.contains(srModelSection.id),
                      sizeLabel: _formatBytes(srModelSection.sizeBytes),
                      itemId: (m) => m.id,
                      itemName: (m) => m.name,
                      itemSizeBytes: (m) => m.sizeBytes,
                      deleteKeyPrefix: 'cache-delete-sr-model-',
                      onToggleSelected: () =>
                          _toggleSrModelSectionSelected(srModelSection),
                      onClear: () => _deleteSrModelSection(srModelSection),
                      onDeleteItem: _deleteSingleSrModel,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    l10n.cacheDataCacheSection,
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppStatusColors.warning(cs)
                          .withValues(alpha: 0.12),
                      borderRadius: AppRadius.mdR,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.warning_amber_outlined,
                          size: AppIconSize.lg,
                          color: AppStatusColors.warning(cs),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            l10n.cacheDataCacheWarning,
                            style: tt.bodySmall?.copyWith(
                              color: AppStatusColors.warning(cs),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_sections.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('cache-kv-search-field'),
                            controller: _kvSearchController,
                            onChanged: (value) =>
                                setState(() => _kvQuery = value),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: l10n.cacheKvSearchHint,
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: _kvQuery.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: () {
                                        _kvSearchController.clear();
                                        setState(() => _kvQuery = '');
                                      },
                                    ),
                              border: const OutlineInputBorder(
                                borderRadius: AppRadius.mdR,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        SegmentedButton<_KvSortMode>(
                          key: const ValueKey('cache-kv-sort-toggle'),
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: [
                            ButtonSegment(
                              value: _KvSortMode.name,
                              label: Text(l10n.cacheKvSortByName),
                            ),
                            ButtonSegment(
                              value: _KvSortMode.size,
                              label: Text(l10n.cacheKvSortBySize),
                            ),
                          ],
                          selected: {_kvSortMode},
                          onSelectionChanged: (selection) =>
                              setState(() => _kvSortMode = selection.first),
                        ),
                      ],
                    ),
                  ),
                ],
                if (visibleSections.isEmpty)
                  Card(
                    color: cs.surfaceBright,
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(child: Text(l10n.cacheNoLocalKeyValueData)),
                    ),
                  )
                else
                  ...visibleSections.map(
                    (section) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Card(
                        color: cs.surfaceBright,
                        child: _selectionMode
                            ? ListTile(
                                onTap: () => _toggleSectionSelected(section),
                                leading: Checkbox(
                                  value: _selectedSectionIds.contains(
                                    section.id,
                                  ),
                                  onChanged: (_) =>
                                      _toggleSectionSelected(section),
                                ),
                                title: Text(section.label(l10n)),
                                subtitle: Text(
                                  l10n.cacheEntryCountSize(
                                    section.entries.length,
                                    _formatBytes(section.sizeBytes),
                                  ),
                                  style: tt.bodySmall,
                                ),
                                trailing: Icon(section.category.icon),
                              )
                            : ExpansionTile(
                                key: PageStorageKey<String>(
                                  'cache-kv-${section.id}',
                                ),
                                shape: const Border(),
                                collapsedShape: const Border(),
                                leading: Icon(section.category.icon),
                                title: Text(section.label(l10n)),
                                subtitle: Text(
                                  l10n.cacheEntryCountSize(
                                    section.entries.length,
                                    _formatBytes(section.sizeBytes),
                                  ),
                                  style: tt.bodySmall,
                                ),
                                children: [
                                  const Divider(height: 1),
                                  Builder(
                                    builder: (context) {
                                      final textScale = MediaQuery.textScalerOf(
                                        context,
                                      ).scale(1).clamp(1.0, 1.8);
                                      final estHeight =
                                          section.entries.length *
                                          (76.0 * textScale);
                                      return SizedBox(
                                        height: math.min(
                                          maxSectionEntriesHeight,
                                          estHeight,
                                        ),
                                        child: ListView.builder(
                                          key: PageStorageKey<String>(
                                            'cache-kv-list-${section.id}',
                                          ),
                                          primary: false,
                                          padding: EdgeInsets.zero,
                                          itemCount: section.entries.length,
                                          itemBuilder: (context, index) {
                                            final entry =
                                                section.entries[index];
                                            return _CacheEntryTile(
                                              entry: entry,
                                              preview: _preview(entry),
                                              sizeLabel: _formatBytes(
                                                entry.sizeBytes,
                                              ),
                                              resolveValue: () =>
                                                  _resolveEntryValue(entry),
                                              revealed: _revealedSensitiveKeys
                                                  .contains(entry.key),
                                              onToggleSensitive: entry.sensitive
                                                  ? () => _toggleSensitive(
                                                      entry.key,
                                                    )
                                                  : null,
                                              onDelete: () =>
                                                  _deleteEntry(entry),
                                            );
                                          },
                                        ),
                                      );
                                    },
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      12,
                                    ),
                                    child: Row(
                                      children: [
                                        const Spacer(),
                                        FilledButton.tonalIcon(
                                          onPressed: () =>
                                              _deleteCacheSection(section),
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                          ),
                                          label: Text(l10n.cacheClearButton),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
