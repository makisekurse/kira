import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import '../models/favorite_image.dart';
import '../repositories/comic_detail_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/bookmark_store.dart';
import '../utils/download_manager.dart';
import '../utils/favorite_gallery_prefs.dart';
import '../utils/favorite_image_store.dart';
import '../utils/network_error.dart';
import '../utils/reader_image_saver.dart';
import '../utils/screen_layout.dart';
import '../utils/share_origin.dart';
import '../utils/toast.dart';
import '../utils/zh_search_normalizer.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/app_sheet.dart';
import 'favorite_images/favorite_album_sheets.dart';
import 'favorite_images/favorite_archive_actions.dart';
import 'favorite_images/favorite_bookmark_import_sheet.dart';
import 'favorite_images/favorite_image_gallery_viewer.dart';
import 'favorite_images/favorite_masonry_grid.dart';
import 'favorite_images/favorite_work_groups_view.dart';

enum _FavoriteFilterMode { byWork, all, album }

/// 软件内独立「图片收藏」画廊页面。
///
/// 默认进入「按作品查看」封面网格（继承漫画/轻小说原封面并离线缓存），支持切换瀑布流/网格、
/// 作品/图片多维度排序、专项筛选（跨页/超分/有备注）、自定义多画册（含显式管理与移出本画册）、
/// 整库 ZIP 迁移、存储体检、按作品分相册导出以及沉浸全屏欣赏。
class FavoriteImagesPage extends StatefulWidget {
  const FavoriteImagesPage({
    super.key,
    this.store,
    this.bookmarkStore,
    this.initialWorkGroupKey,
    this.initialWorkName,
  });

  /// 允许测试注入隔离的 [FavoriteImageStore] 实例；生产默认使用全局单例。
  final FavoriteImageStore? store;

  /// 允许测试注入隔离的 [BookmarkStore] 实例；生产默认使用全局单例。
  final BookmarkStore? bookmarkStore;

  /// 从作品详情页直达时传入，直接打开该作品的收藏图片列表。
  final String? initialWorkGroupKey;
  final String? initialWorkName;

  @override
  State<FavoriteImagesPage> createState() => _FavoriteImagesPageState();
}

class _FavoriteImagesPageState extends State<FavoriteImagesPage> {
  late final FavoriteImageStore _store = widget.store ?? FavoriteImageStore();
  late final BookmarkStore _bookmarks = widget.bookmarkStore ?? BookmarkStore();
  final _searchController = TextEditingController();

  late bool _loading = !_store.isLoaded;
  bool _isMasonry = true;
  bool _workCompact = true;
  FavoriteImageSortOrder _sortOrder = FavoriteImageSortOrder.newest;
  FavoriteWorkSortOrder _workSortOrder = FavoriteWorkSortOrder.recent;
  _FavoriteFilterMode _filterMode = _FavoriteFilterMode.byWork;
  String? _selectedAlbumId;
  String? _selectedWorkGroupKey;
  String? _selectedWorkGroupName;
  bool _enteredDirectlyIntoWork = false;

  FavoriteImageSourceKind? _sourceFilter;
  bool _onlySpread = false;
  bool _onlyEnhanced = false;
  bool _onlyWithNote = false;
  String _query = '';

  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  bool _batchWorking = false;

  /// 惰性从本地详情缓存/下载/书签回填的历史缺失作品封面映射。
  final Map<String, String> _resolvedCovers = {};
  final Set<String> _attemptedCoverBackfill = {};

  int _storeRevision = 0;
  int _bookmarkRevision = 0;
  Object? _filteredCacheKey;
  List<FavoriteImage> _cachedFiltered = const [];
  Object? _workGroupsCacheKey;
  List<FavoriteWorkGroup> _cachedWorkGroups = const [];
  int _cachedPendingBookmarkRevision = -1;
  int _cachedPendingBookmarkStoreRevision = -1;
  int _cachedPendingBookmarkCount = 0;
  int _cachedCapabilitiesRevision = -1;
  bool _cachedHasBothSourceKinds = false;
  bool _cachedHasAnySpread = false;
  bool _cachedHasAnyEnhanced = false;
  bool _cachedHasAnyNote = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialWorkGroupKey != null &&
        widget.initialWorkGroupKey!.isNotEmpty) {
      _filterMode = _FavoriteFilterMode.byWork;
      _selectedWorkGroupKey = widget.initialWorkGroupKey;
      _selectedWorkGroupName = widget.initialWorkName;
      _enteredDirectlyIntoWork = true;
    }
    _store.addListener(_onStoreChanged);
    _bookmarks.addListener(_onBookmarksChanged);
    _searchController.addListener(_onSearchChanged);
    unawaited(_initLoad());
  }

  Future<void> _initLoad() async {
    final results = await Future.wait([
      _store.ensureLoaded(),
      _bookmarks.ensureLoaded(),
      FavoriteGalleryPrefs.load(),
    ]);
    final prefs = results[2] as FavoriteGalleryPrefs;
    if (!mounted) return;
    setState(() {
      _isMasonry = prefs.isMasonry;
      _sortOrder = prefs.imageSort;
      _workSortOrder = prefs.workSort;
      _workCompact = prefs.workCompact;
      _storeRevision++;
      _bookmarkRevision++;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _bookmarks.removeListener(_onBookmarksChanged);
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    super.dispose();
  }

  void _onBookmarksChanged() {
    if (!mounted) return;
    setState(() => _bookmarkRevision++);
  }

  int get _pendingBookmarkCount {
    if (_cachedPendingBookmarkRevision == _bookmarkRevision &&
        _cachedPendingBookmarkStoreRevision == _storeRevision) {
      return _cachedPendingBookmarkCount;
    }
    var count = 0;
    for (final b in _bookmarks.bookmarks) {
      if (!_store.isComicPageCollected(b.chapterUuid, b.page)) count++;
    }
    _cachedPendingBookmarkRevision = _bookmarkRevision;
    _cachedPendingBookmarkStoreRevision = _storeRevision;
    return _cachedPendingBookmarkCount = count;
  }

  void _onStoreChanged() {
    if (!mounted) return;
    setState(() {
      _storeRevision++;
      if (_selectedAlbumId != null &&
          !_store.albums.any((a) => a.id == _selectedAlbumId)) {
        _selectedAlbumId = null;
        _filterMode = _FavoriteFilterMode.byWork;
      }
      _selectedIds.removeWhere((id) => _store.findById(id) == null);
      if (_selectedIds.isEmpty) _selectionMode = false;
    });
  }

  void _onSearchChanged() {
    if (_searchController.text == _query) return;
    setState(() => _query = _searchController.text);
  }

  void _ensureCapabilitiesComputed() {
    if (_cachedCapabilitiesRevision == _storeRevision) return;
    var hasComic = false;
    var hasNovel = false;
    var hasSpread = false;
    var hasEnhanced = false;
    var hasNote = false;
    for (final img in _store.images) {
      if (img.sourceKind == FavoriteImageSourceKind.comic) {
        hasComic = true;
      } else {
        hasNovel = true;
      }
      if (img.isSpreadStitch) hasSpread = true;
      if (img.isEnhanced) hasEnhanced = true;
      if (img.note.isNotEmpty) hasNote = true;
    }
    _cachedHasBothSourceKinds = hasComic && hasNovel;
    _cachedHasAnySpread = hasSpread;
    _cachedHasAnyEnhanced = hasEnhanced;
    _cachedHasAnyNote = hasNote;
    _cachedCapabilitiesRevision = _storeRevision;
  }

  /// 对 `workCover` 为空的历史作品组，惰性从本地详情缓存 / 本地下载 / 书签回填原封面（零网络请求）。
  void _scheduleMissingCoverBackfill(List<FavoriteWorkGroup> groups) {
    final toResolve = <FavoriteWorkGroup>[];
    for (final g in groups) {
      if (g.workCover.isNotEmpty) continue;
      if (_store.resolveCachedWorkCoverSync(g.key) != null) continue;
      if (_resolvedCovers.containsKey(g.key)) continue;
      if (!_attemptedCoverBackfill.add(g.key)) continue;
      if (g.workPathWord.trim().isEmpty) continue;
      toResolve.add(g);
    }
    if (toResolve.isEmpty) return;
    unawaited(_backfillCoversBatch(toResolve));
  }

  Future<void> _backfillCoversBatch(List<FavoriteWorkGroup> groups) async {
    final discovered = <String, String>{};
    for (final g in groups) {
      if (g.sourceKind != FavoriteImageSourceKind.comic) continue;
      var cover = '';
      try {
        final detail = await ComicDetailRepository(
          g.workPathWord,
        ).loadFromCache();
        cover = detail?.comic.cover.trim() ?? '';
      } catch (_) {}
      if (cover.isEmpty) {
        try {
          final local = DownloadManager().getLocalComicInfo(g.workPathWord);
          final localPath = local?.coverPath?.trim() ?? '';
          if (localPath.isNotEmpty && await File(localPath).exists()) {
            cover = localPath;
          } else {
            cover = local?.comic.cover.trim() ?? '';
          }
        } catch (_) {}
      }
      if (cover.isEmpty) {
        for (final bmGroup in _bookmarks.groups) {
          if (bmGroup.pathWord == g.workPathWord &&
              bmGroup.cover.trim().isNotEmpty) {
            cover = bmGroup.cover.trim();
            break;
          }
        }
      }
      if (cover.isNotEmpty) {
        discovered[g.key] = cover;
        unawaited(_store.backfillWorkCover(g.key, cover));
      }
    }
    if (!mounted || discovered.isEmpty) return;
    setState(() => _resolvedCovers.addAll(discovered));
  }

  List<FavoriteImage> _filteredImages() {
    final key = (
      _storeRevision,
      _sourceFilter,
      _onlySpread,
      _onlyEnhanced,
      _onlyWithNote,
      _filterMode,
      _selectedAlbumId,
      _selectedWorkGroupKey,
      _sortOrder,
      _query,
    );
    if (_filteredCacheKey == key) return _cachedFiltered;
    final normalizedQuery = ZhSearchNormalizer.normalize(_query);
    final result = <FavoriteImage>[];
    for (final img in _store.images) {
      if (_sourceFilter != null && img.sourceKind != _sourceFilter) {
        continue;
      }
      if (_onlySpread && !img.isSpreadStitch) continue;
      if (_onlyEnhanced && !img.isEnhanced) continue;
      if (_onlyWithNote && img.note.isEmpty) continue;
      if (_filterMode == _FavoriteFilterMode.album &&
          _selectedAlbumId != null &&
          !img.albumIds.contains(_selectedAlbumId)) {
        continue;
      }
      if (_filterMode == _FavoriteFilterMode.byWork &&
          _selectedWorkGroupKey != null &&
          img.workGroupKey != _selectedWorkGroupKey) {
        continue;
      }
      if (normalizedQuery.isNotEmpty) {
        final haystack = ZhSearchNormalizer.normalize(
          '${img.displayWorkName} ${img.chapterOrVolumeName} ${img.note}',
        );
        if (!ZhSearchNormalizer.matchesNormalized(haystack, normalizedQuery)) {
          continue;
        }
      }
      result.add(img);
    }

    switch (_sortOrder) {
      case FavoriteImageSortOrder.newest:
        result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case FavoriteImageSortOrder.oldest:
        result.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case FavoriteImageSortOrder.workName:
        result.sort((a, b) {
          final cmp = a.displayWorkName.compareTo(b.displayWorkName);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        });
      case FavoriteImageSortOrder.chapterPage:
        result.sort((a, b) {
          final workCmp = a.displayWorkName.compareTo(b.displayWorkName);
          if (workCmp != 0) return workCmp;
          final chapCmp = _compareNatural(
            a.chapterOrVolumeName,
            b.chapterOrVolumeName,
          );
          if (chapCmp != 0) return chapCmp;
          final pageCmp = a.pageNumber.compareTo(b.pageNumber);
          return pageCmp != 0 ? pageCmp : a.createdAt.compareTo(b.createdAt);
        });
    }
    _filteredCacheKey = key;
    return _cachedFiltered = result;
  }

  /// 自然数字序比较（确保「第 2 话」排在「第 10 话」之前）。
  static int _compareNatural(String a, String b) {
    final reg = RegExp(r'(\d+|\D+)');
    final ma = reg.allMatches(a).map((m) => m.group(0)!).toList();
    final mb = reg.allMatches(b).map((m) => m.group(0)!).toList();
    final len = ma.length < mb.length ? ma.length : mb.length;
    for (var i = 0; i < len; i++) {
      final na = int.tryParse(ma[i]);
      final nb = int.tryParse(mb[i]);
      final cmp = na != null && nb != null
          ? na.compareTo(nb)
          : ma[i].compareTo(mb[i]);
      if (cmp != 0) return cmp;
    }
    return ma.length.compareTo(mb.length);
  }

  List<FavoriteWorkGroup> _workGroupsFor(List<FavoriteImage> filtered) {
    final key = (identityHashCode(filtered), filtered.length, _workSortOrder);
    if (_workGroupsCacheKey == key) return _cachedWorkGroups;
    _workGroupsCacheKey = key;
    return _cachedWorkGroups = groupFavoriteImagesByWork(
      filtered,
      sortOrder: _workSortOrder,
    );
  }

  FavoriteImageAlbum? get _activeAlbum {
    if (_filterMode != _FavoriteFilterMode.album || _selectedAlbumId == null) {
      return null;
    }
    for (final a in _store.albums) {
      if (a.id == _selectedAlbumId) return a;
    }
    return null;
  }

  void _enterSelection(FavoriteImage image) {
    setState(() {
      _selectionMode = true;
      _selectedIds.add(image.id);
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selectedIds.add(id)) {
        _selectedIds.remove(id);
      }
      if (_selectedIds.isEmpty) {
        _selectionMode = false;
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _backToAllWorks() {
    setState(() {
      _selectedWorkGroupKey = null;
      _selectedWorkGroupName = null;
      _enteredDirectlyIntoWork = false;
      _exitSelection();
    });
  }

  void _openWorkDetail({
    required FavoriteImageSourceKind kind,
    required String pathWord,
  }) {
    if (pathWord.trim().isEmpty) return;
    if (kind == FavoriteImageSourceKind.novel) {
      context.pushNamed(
        AppRoutes.novelDetail,
        pathParameters: {'pathWord': pathWord},
      );
    } else {
      context.pushNamed(
        AppRoutes.comicDetail,
        pathParameters: {'pathWord': pathWord},
      );
    }
  }

  Future<void> _openViewer(List<FavoriteImage> list, int index) async {
    if (_selectionMode) {
      _toggleSelected(list[index].id);
      return;
    }
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => FavoriteImageGalleryViewer(
          store: _store,
          initialImageIds: [for (final img in list) img.id],
          initialIndex: index,
        ),
      ),
    );
  }

  Future<void> _showWorkGroupActions(FavoriteWorkGroup group) async {
    final l10n = AppLocalizations.of(context)!;
    final action = await showAppSheet<String>(
      context,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            group.workName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.xs),
          if (group.workPathWord.trim().isNotEmpty)
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: Text(l10n.favoriteImagesOpenWorkDetail),
              onTap: () => Navigator.of(context).pop('detail'),
            ),
          ListTile(
            leading: const Icon(Icons.collections_bookmark_outlined),
            title: Text(l10n.favoriteImagesWorkAddToAlbum),
            onTap: () => Navigator.of(context).pop('album'),
          ),
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: Text(l10n.favoriteImagesWorkExportAll),
            onTap: () => Navigator.of(context).pop('export'),
          ),
          ListTile(
            leading: Icon(
              Icons.delete_outline,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(
              l10n.favoriteImagesWorkDeleteAll,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            onTap: () => Navigator.of(context).pop('delete'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'detail') {
      _openWorkDetail(kind: group.sourceKind, pathWord: group.workPathWord);
      return;
    }
    if (action == 'album') {
      await showManageFavoriteAlbumsSheet(
        context,
        store: _store,
        batchImageIds: [for (final img in group.images) img.id],
      );
      return;
    }
    if (action == 'export') {
      await _exportImagesToGallery(group.images);
      return;
    }
    if (action == 'delete') {
      final ok = await showConfirmDialog(
        context,
        title: l10n.favoriteImagesWorkDeleteAll,
        content: l10n.favoriteImagesWorkDeleteConfirm(
          group.workName,
          group.images.length,
        ),
        confirmLabel: l10n.deleteButton,
      );
      if (ok && mounted) {
        final removed = await _store.removeByIds([
          for (final img in group.images) img.id,
        ]);
        if (mounted) {
          showToast(context, l10n.favoriteImagesDeletedToast(removed));
        }
      }
    }
  }

  Future<void> _showAlbumActions(FavoriteImageAlbum album) async {
    final l10n = AppLocalizations.of(context)!;
    final action = await showAppSheet<String>(
      context,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            album.name,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.sm),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(l10n.favoriteImagesRenameAlbum),
            onTap: () => Navigator.of(context).pop('rename'),
          ),
          ListTile(
            leading: Icon(
              Icons.delete_outline,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(
              l10n.favoriteImagesDeleteAlbum,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            onTap: () => Navigator.of(context).pop('delete'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'rename') {
      await _renameAlbum(album);
      return;
    }
    if (action == 'delete') {
      await _deleteAlbum(album);
    }
  }

  Future<void> _renameAlbum(FavoriteImageAlbum album) async {
    final l10n = AppLocalizations.of(context)!;
    final updated = await showFavoriteAlbumNameDialog(
      context,
      store: _store,
      editing: album,
    );
    if (updated != null && mounted) {
      showToast(context, l10n.favoriteImagesAlbumRenamed);
    }
  }

  Future<void> _deleteAlbum(FavoriteImageAlbum album) async {
    final l10n = AppLocalizations.of(context)!;
    final ok = await showConfirmDialog(
      context,
      title: l10n.favoriteImagesDeleteAlbum,
      content: l10n.favoriteImagesDeleteAlbumConfirm(album.name),
      confirmLabel: l10n.deleteButton,
    );
    if (ok && mounted) {
      await _store.deleteAlbum(album.id);
      if (mounted) showToast(context, l10n.favoriteImagesAlbumDeleted);
    }
  }

  Future<void> _exportImagesToGallery(List<FavoriteImage> images) async {
    if (_batchWorking || images.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _batchWorking = true);
    try {
      if (!await ReaderImageSaver.requestAccess()) {
        if (mounted) {
          showToast(
            context,
            l10n.readerSaveImagePermissionDenied,
            isError: true,
          );
        }
        return;
      }
      var success = 0;
      var failed = 0;
      for (final img in images) {
        final file = _store.resolveFile(img);
        if (file == null || !await file.exists()) {
          failed++;
          continue;
        }
        try {
          await ReaderImageSaver.save(
            await file.readAsBytes(),
            album: ReaderImageSaver.albumForWork(img.displayWorkName),
            fileBaseName: ReaderImageSaver.exportBaseNameForFavorite(img),
          );
          success++;
        } catch (error, stack) {
          failed++;
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'favorite_images.batch_export',
            ),
          );
        }
      }
      if (!mounted) return;
      showToast(
        context,
        failed == 0
            ? l10n.favoriteImagesExportBatchDone(success)
            : l10n.favoriteImagesExportBatchPartial(success, failed),
        isError: success == 0 && failed > 0,
      );
      if (_selectionMode) _exitSelection();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_images.batch_export',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.readerSaveImageFailedDetail(
            NetworkError.message(
              error is GalException ? error.platformException : error,
              l10n: l10n,
            ),
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _batchWorking = false);
    }
  }

  Future<void> _batchExport() async {
    final targets = <FavoriteImage>[
      for (final id in _selectedIds)
        if (_store.findById(id) != null) _store.findById(id)!,
    ];
    await _exportImagesToGallery(targets);
  }

  Future<void> _batchRemoveFromActiveAlbum() async {
    final album = _activeAlbum;
    if (_batchWorking || album == null || _selectedIds.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final count = await _store.removeImagesFromAlbum(
      List<String>.of(_selectedIds),
      album.id,
    );
    if (!mounted) return;
    _exitSelection();
    if (count > 0) {
      showToast(context, l10n.favoriteImagesRemovedFromAlbumToast(count));
    }
  }

  Future<void> _batchShare() async {
    if (_batchWorking || _selectedIds.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final files = <XFile>[];
    for (final id in _selectedIds) {
      final img = _store.findById(id);
      final file = img == null ? null : _store.resolveFile(img);
      if (file != null && await file.exists()) {
        files.add(XFile(file.path));
      }
    }
    if (!mounted) return;
    if (files.isEmpty) {
      showToast(context, l10n.favoriteImagesFileMissing, isError: true);
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(files: files, sharePositionOrigin: shareOrigin(context)),
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_images.batch_share',
        ),
      );
      if (mounted) {
        showToast(
          context,
          NetworkError.message(error, l10n: l10n),
          isError: true,
        );
      }
    }
  }

  Future<void> _batchDelete() async {
    if (_batchWorking || _selectedIds.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    final count = _selectedIds.length;
    final ok = await showConfirmDialog(
      context,
      title: l10n.favoriteImagesDeleteTitle,
      content: l10n.favoriteImagesDeleteBatchConfirm(count),
      confirmLabel: l10n.deleteButton,
    );
    if (!ok || !mounted) return;
    final removed = await _store.removeByIds(List<String>.of(_selectedIds));
    if (!mounted) return;
    _exitSelection();
    showToast(context, l10n.favoriteImagesDeletedToast(removed));
  }

  void _handleMoreMenuAction(String action) {
    switch (action) {
      case 'import_bookmarks':
        unawaited(
          showImportBookmarksToFavoritesSheet(
            context,
            favoriteStore: _store,
            bookmarkStore: _bookmarks,
          ),
        );
      case 'export_archive':
        unawaited(exportFavoriteImagesArchive(context, store: _store));
      case 'import_archive':
        unawaited(importFavoriteImagesArchive(context, store: _store));
      case 'storage_audit':
        unawaited(runFavoriteImagesStorageAudit(context, store: _store));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    _ensureCapabilitiesComputed();
    final filtered = _filteredImages();
    final insideSingleWork =
        _filterMode == _FavoriteFilterMode.byWork &&
        _selectedWorkGroupKey != null;
    final showingWorkGroups =
        _filterMode == _FavoriteFilterMode.byWork &&
        _selectedWorkGroupKey == null;
    final workGroups = showingWorkGroups
        ? _workGroupsFor(filtered)
        : const <FavoriteWorkGroup>[];
    if (showingWorkGroups && workGroups.isNotEmpty) {
      _scheduleMissingCoverBackfill(workGroups);
    }
    final hasImages = _store.images.isNotEmpty;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);
    final activeAlbum = _activeAlbum;

    final shouldInterceptPop =
        _selectionMode || (insideSingleWork && !_enteredDirectlyIntoWork);

    return PopScope(
      canPop: !shouldInterceptPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selectionMode) {
          _exitSelection();
        } else if (insideSingleWork && !_enteredDirectlyIntoWork) {
          _backToAllWorks();
        }
      },
      child: Scaffold(
        appBar: _selectionMode
            ? _buildSelectionAppBar(l10n, filtered)
            : _buildNormalAppBar(
                l10n,
                hasImages: hasImages,
                showingWorkGroups: showingWorkGroups,
                insideSingleWork: insideSingleWork,
                filtered: filtered,
              ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : !hasImages
            ? _buildEmptyState(context, l10n)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      hp,
                      AppSpacing.sm,
                      hp,
                      AppSpacing.xs,
                    ),
                    child: SearchBar(
                      key: const ValueKey('favorite-images-search-bar'),
                      controller: _searchController,
                      hintText: l10n.favoriteImagesSearchHint,
                      leading: const Padding(
                        padding: EdgeInsets.only(left: AppSpacing.sm),
                        child: Icon(Icons.search),
                      ),
                      trailing: _query.isEmpty
                          ? null
                          : [
                              IconButton(
                                icon: const Icon(Icons.clear),
                                tooltip: l10n.searchClearTooltip,
                                onPressed: _searchController.clear,
                              ),
                            ],
                    ),
                  ),
                  _buildFilterBar(context, l10n, hp),
                  if (insideSingleWork)
                    _buildActiveWorkBanner(context, l10n, hp, filtered),
                  if (activeAlbum != null)
                    _buildActiveAlbumBanner(
                      context,
                      l10n,
                      hp,
                      activeAlbum,
                      filtered.length,
                    ),
                  Expanded(
                    child: showingWorkGroups
                        ? (workGroups.isEmpty
                              ? _buildNoMatchState(context, l10n)
                              : FavoriteWorkGroupsView(
                                  groups: workGroups,
                                  store: _store,
                                  compactColumns: _workCompact,
                                  resolvedCovers: _resolvedCovers,
                                  onSelectGroup: (group) {
                                    setState(() {
                                      _selectedWorkGroupKey = group.key;
                                      _selectedWorkGroupName = group.workName;
                                      _enteredDirectlyIntoWork = false;
                                    });
                                  },
                                  onLongPressGroup: _showWorkGroupActions,
                                ))
                        : (filtered.isEmpty
                              ? _buildNoMatchState(context, l10n)
                              : FavoriteImagesGalleryView(
                                  images: filtered,
                                  store: _store,
                                  isMasonry: _isMasonry,
                                  selectionMode: _selectionMode,
                                  selectedIds: _selectedIds,
                                  insideSingleWork: insideSingleWork,
                                  onTapImage: (index) =>
                                      _openViewer(filtered, index),
                                  onLongPressImage: _enterSelection,
                                )),
                  ),
                ],
              ),
        bottomNavigationBar: _selectionMode
            ? _buildSelectionBottomBar(context, l10n, activeAlbum: activeAlbum)
            : null,
      ),
    );
  }

  AppBar _buildNormalAppBar(
    AppLocalizations l10n, {
    required bool hasImages,
    required bool showingWorkGroups,
    required bool insideSingleWork,
    required List<FavoriteImage> filtered,
  }) {
    final firstWorkImg = insideSingleWork && filtered.isNotEmpty
        ? filtered.first
        : null;
    final workBytes = insideSingleWork
        ? filtered.fold<int>(0, (sum, img) => sum + img.fileSize)
        : _store.totalBytes;

    return AppBar(
      leading: insideSingleWork && !_enteredDirectlyIntoWork
          ? IconButton(
              key: const ValueKey('favorite-work-appbar-back'),
              icon: const Icon(Icons.arrow_back),
              tooltip: l10n.favoriteImagesBackToAllWorks,
              onPressed: _backToAllWorks,
            )
          : null,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            insideSingleWork
                ? (_selectedWorkGroupName ?? l10n.favoriteImagesTitle)
                : l10n.favoriteImagesTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (hasImages)
            Text(
              l10n.favoriteImagesSubtitleCount(
                insideSingleWork ? filtered.length : _store.imageCount,
                formatFavoriteBytes(workBytes),
              ),
              style: AppTypography.meta(Theme.of(context).textTheme)?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      actions: [
        if (firstWorkImg != null && firstWorkImg.workPathWord.trim().isNotEmpty)
          IconButton(
            key: const ValueKey('favorite-work-open-detail-btn'),
            icon: const Icon(Icons.menu_book_outlined),
            tooltip: l10n.favoriteImagesOpenWorkDetail,
            onPressed: () => _openWorkDetail(
              kind: firstWorkImg.sourceKind,
              pathWord: firstWorkImg.workPathWord,
            ),
          ),
        if (hasImages && showingWorkGroups) ...[
          IconButton(
            key: const ValueKey('favorite-work-toggle-columns'),
            icon: Icon(
              _workCompact
                  ? Icons.grid_view_outlined
                  : Icons.view_comfy_alt_outlined,
            ),
            tooltip: _workCompact
                ? l10n.favoriteImagesWorkGridLarge
                : l10n.favoriteImagesWorkGridCompact,
            onPressed: () {
              final next = !_workCompact;
              setState(() => _workCompact = next);
              unawaited(FavoriteGalleryPrefs.saveWorkCompact(next));
            },
          ),
          PopupMenuButton<FavoriteWorkSortOrder>(
            key: const ValueKey('favorite-work-sort-menu'),
            icon: const Icon(Icons.sort_rounded),
            tooltip: l10n.sortMethod,
            initialValue: _workSortOrder,
            onSelected: (value) {
              setState(() => _workSortOrder = value);
              unawaited(FavoriteGalleryPrefs.saveWorkSort(value));
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: FavoriteWorkSortOrder.recent,
                checked: _workSortOrder == FavoriteWorkSortOrder.recent,
                child: Text(l10n.favoriteImagesWorkSortRecent),
              ),
              CheckedPopupMenuItem(
                value: FavoriteWorkSortOrder.mostImages,
                checked: _workSortOrder == FavoriteWorkSortOrder.mostImages,
                child: Text(l10n.favoriteImagesWorkSortMost),
              ),
              CheckedPopupMenuItem(
                value: FavoriteWorkSortOrder.workName,
                checked: _workSortOrder == FavoriteWorkSortOrder.workName,
                child: Text(l10n.favoriteImagesSortWork),
              ),
            ],
          ),
        ],
        if (hasImages && !showingWorkGroups) ...[
          IconButton(
            key: const ValueKey('favorite-images-toggle-layout'),
            icon: Icon(
              _isMasonry ? Icons.grid_view_rounded : Icons.dashboard_outlined,
            ),
            tooltip: _isMasonry
                ? l10n.favoriteImagesViewGrid
                : l10n.favoriteImagesViewMasonry,
            onPressed: () {
              final next = !_isMasonry;
              setState(() => _isMasonry = next);
              unawaited(FavoriteGalleryPrefs.saveIsMasonry(next));
            },
          ),
          PopupMenuButton<FavoriteImageSortOrder>(
            key: const ValueKey('favorite-images-sort-menu'),
            icon: const Icon(Icons.sort_rounded),
            tooltip: l10n.sortMethod,
            initialValue: _sortOrder,
            onSelected: (value) {
              setState(() => _sortOrder = value);
              unawaited(FavoriteGalleryPrefs.saveImageSort(value));
            },
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: FavoriteImageSortOrder.newest,
                checked: _sortOrder == FavoriteImageSortOrder.newest,
                child: Text(l10n.favoriteImagesSortNewest),
              ),
              CheckedPopupMenuItem(
                value: FavoriteImageSortOrder.oldest,
                checked: _sortOrder == FavoriteImageSortOrder.oldest,
                child: Text(l10n.favoriteImagesSortOldest),
              ),
              CheckedPopupMenuItem(
                value: FavoriteImageSortOrder.chapterPage,
                checked: _sortOrder == FavoriteImageSortOrder.chapterPage,
                child: Text(l10n.favoriteImagesSortChapterPage),
              ),
              if (!insideSingleWork)
                CheckedPopupMenuItem(
                  value: FavoriteImageSortOrder.workName,
                  checked: _sortOrder == FavoriteImageSortOrder.workName,
                  child: Text(l10n.favoriteImagesSortWork),
                ),
            ],
          ),
          IconButton(
            key: const ValueKey('favorite-images-enter-selection'),
            icon: const Icon(Icons.checklist_rounded),
            tooltip: l10n.favoriteImagesMultiSelect,
            onPressed: () => setState(() => _selectionMode = true),
          ),
        ],
        PopupMenuButton<String>(
          key: const ValueKey('favorite-images-more-menu'),
          icon: Badge(
            isLabelVisible: _pendingBookmarkCount > 0,
            smallSize: 8,
            child: const Icon(Icons.more_vert),
          ),
          onSelected: _handleMoreMenuAction,
          itemBuilder: (_) => [
            if (_bookmarks.bookmarks.isNotEmpty)
              PopupMenuItem(
                value: 'import_bookmarks',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bookmark_add_outlined),
                  title: Text(
                    _pendingBookmarkCount > 0
                        ? l10n.favoriteImagesImportBookmarksAction(
                            _pendingBookmarkCount,
                          )
                        : l10n.favoriteImagesImportBookmarksTitle,
                  ),
                ),
              ),
            if (hasImages)
              PopupMenuItem(
                value: 'export_archive',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.archive_outlined),
                  title: Text(l10n.favoriteImagesExportArchiveTitle),
                ),
              ),
            PopupMenuItem(
              value: 'import_archive',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.unarchive_outlined),
                title: Text(l10n.favoriteImagesImportArchiveTitle),
              ),
            ),
            if (hasImages)
              PopupMenuItem(
                value: 'storage_audit',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cleaning_services_outlined),
                  title: Text(l10n.favoriteImagesAuditTitle),
                ),
              ),
          ],
        ),
      ],
    );
  }

  AppBar _buildSelectionAppBar(
    AppLocalizations l10n,
    List<FavoriteImage> filtered,
  ) {
    final allSelected =
        filtered.isNotEmpty &&
        filtered.every((img) => _selectedIds.contains(img.id));
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: _exitSelection,
      ),
      title: Text(l10n.favoriteImagesSelectedCount(_selectedIds.length)),
      actions: [
        TextButton(
          onPressed: filtered.isEmpty
              ? null
              : () {
                  setState(() {
                    if (allSelected) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds.addAll(filtered.map((e) => e.id));
                    }
                  });
                },
          child: Text(
            allSelected ? l10n.downloadQueueDeselectAll : l10n.selectAll,
          ),
        ),
      ],
    );
  }

  Widget _buildFilterBar(
    BuildContext context,
    AppLocalizations l10n,
    double hp,
  ) {
    final showExtraFilters =
        _cachedHasBothSourceKinds ||
        _cachedHasAnySpread ||
        _cachedHasAnyEnhanced ||
        _cachedHasAnyNote;
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: hp),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
            child: ChoiceChip(
              key: const ValueKey('favorite-filter-by-work'),
              label: Text(l10n.favoriteImagesFilterByWork),
              selected: _filterMode == _FavoriteFilterMode.byWork,
              onSelected: (_) => setState(() {
                _filterMode = _FavoriteFilterMode.byWork;
                _selectedAlbumId = null;
                _selectedWorkGroupKey = null;
                _selectedWorkGroupName = null;
                _enteredDirectlyIntoWork = false;
                _exitSelection();
              }),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
            child: ChoiceChip(
              key: const ValueKey('favorite-filter-all'),
              label: Text('${l10n.searchFilterAll} (${_store.imageCount})'),
              selected: _filterMode == _FavoriteFilterMode.all,
              onSelected: (_) => setState(() {
                _filterMode = _FavoriteFilterMode.all;
                _selectedAlbumId = null;
                _selectedWorkGroupKey = null;
                _selectedWorkGroupName = null;
                _enteredDirectlyIntoWork = false;
              }),
            ),
          ),
          for (final album in _store.albums)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
              child: GestureDetector(
                onLongPress: () => _showAlbumActions(album),
                child: ChoiceChip(
                  key: ValueKey('favorite-album-chip-${album.id}'),
                  label: Text(
                    '${album.name} (${_store.countInAlbum(album.id)})',
                  ),
                  selected:
                      _filterMode == _FavoriteFilterMode.album &&
                      _selectedAlbumId == album.id,
                  onSelected: (_) => setState(() {
                    _filterMode = _FavoriteFilterMode.album;
                    _selectedAlbumId = album.id;
                    _selectedWorkGroupKey = null;
                    _selectedWorkGroupName = null;
                    _enteredDirectlyIntoWork = false;
                  }),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
            child: ActionChip(
              key: const ValueKey('favorite-new-album-chip'),
              avatar: const Icon(Icons.add, size: 16),
              label: Text(l10n.favoriteImagesNewAlbum),
              onPressed: () async {
                final created = await showFavoriteAlbumNameDialog(
                  context,
                  store: _store,
                );
                if (created != null && context.mounted) {
                  showToast(
                    context,
                    l10n.favoriteImagesAlbumCreated(created.name),
                  );
                }
              },
            ),
          ),
          if (showExtraFilters) ...[
            const VerticalDivider(
              width: AppSpacing.md,
              indent: 12,
              endIndent: 12,
            ),
            if (_cachedHasBothSourceKinds) ...[
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
                child: FilterChip(
                  label: Text(l10n.comicTabLabel),
                  selected: _sourceFilter == FavoriteImageSourceKind.comic,
                  onSelected: (v) => setState(
                    () => _sourceFilter = v
                        ? FavoriteImageSourceKind.comic
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
                child: FilterChip(
                  label: Text(l10n.novelTitle),
                  selected: _sourceFilter == FavoriteImageSourceKind.novel,
                  onSelected: (v) => setState(
                    () => _sourceFilter = v
                        ? FavoriteImageSourceKind.novel
                        : null,
                  ),
                ),
              ),
            ],
            if (_cachedHasAnySpread)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
                child: FilterChip(
                  key: const ValueKey('favorite-filter-spread'),
                  label: Text(l10n.favoriteImagesSpreadBadge),
                  selected: _onlySpread,
                  onSelected: (v) => setState(() => _onlySpread = v),
                ),
              ),
            if (_cachedHasAnyEnhanced)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
                child: FilterChip(
                  key: const ValueKey('favorite-filter-hd'),
                  label: Text(l10n.favoriteImagesFilterHd),
                  selected: _onlyEnhanced,
                  onSelected: (v) => setState(() => _onlyEnhanced = v),
                ),
              ),
            if (_cachedHasAnyNote)
              FilterChip(
                key: const ValueKey('favorite-filter-noted'),
                label: Text(l10n.favoriteImagesFilterNoted),
                selected: _onlyWithNote,
                onSelected: (v) => setState(() => _onlyWithNote = v),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveWorkBanner(
    BuildContext context,
    AppLocalizations l10n,
    double hp,
    List<FavoriteImage> filtered,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.xs, hp, AppSpacing.xs),
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: AppRadius.mdR,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            children: [
              InkWell(
                key: const ValueKey('favorite-back-to-all-works'),
                borderRadius: AppRadius.smR,
                onTap: _backToAllWorks,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.arrow_back, size: 16, color: cs.primary),
                      const SizedBox(width: 4),
                      Text(
                        l10n.favoriteImagesBackToAllWorks,
                        style: tt.labelMedium?.copyWith(color: cs.primary),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  _selectedWorkGroupName ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                l10n.favoriteImagesWorkCount(filtered.length),
                style: AppTypography.meta(
                  tt,
                )?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveAlbumBanner(
    BuildContext context,
    AppLocalizations l10n,
    double hp,
    FavoriteImageAlbum album,
    int count,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.xs, hp, AppSpacing.xs),
      child: Material(
        key: const ValueKey('favorite-active-album-banner'),
        color: cs.surfaceContainerLow,
        borderRadius: AppRadius.mdR,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            children: [
              Icon(
                Icons.collections_bookmark_outlined,
                size: 16,
                color: cs.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '${album.name} · ${l10n.favoriteImagesWorkCount(count)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                key: const ValueKey('favorite-album-rename-btn'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.edit_outlined, size: 18),
                tooltip: l10n.favoriteImagesRenameAlbum,
                onPressed: () => _renameAlbum(album),
              ),
              IconButton(
                key: const ValueKey('favorite-album-delete-btn'),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.delete_outline, size: 18, color: cs.error),
                tooltip: l10n.favoriteImagesDeleteAlbum,
                onPressed: () => _deleteAlbum(album),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSelectionBottomBar(
    BuildContext context,
    AppLocalizations l10n, {
    required FavoriteImageAlbum? activeAlbum,
  }) {
    final hasSelected = _selectedIds.isNotEmpty && !_batchWorking;
    return SafeArea(
      top: false,
      child: Material(
        elevation: 4,
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs + 2,
          ),
          child: Row(
            children: [
              Expanded(
                child: _BatchActionButton(
                  icon: Icons.collections_bookmark_outlined,
                  label: l10n.favoriteImagesManageAlbums,
                  onTap: hasSelected
                      ? () async {
                          await showManageFavoriteAlbumsSheet(
                            context,
                            store: _store,
                            batchImageIds: _selectedIds.toList(),
                          );
                          if (mounted) _exitSelection();
                        }
                      : null,
                ),
              ),
              if (activeAlbum != null)
                Expanded(
                  child: _BatchActionButton(
                    key: const ValueKey('favorite-batch-remove-from-album-btn'),
                    icon: Icons.folder_off_outlined,
                    label: l10n.favoriteImagesRemoveFromAlbum,
                    onTap: hasSelected ? _batchRemoveFromActiveAlbum : null,
                  ),
                ),
              Expanded(
                child: _BatchActionButton(
                  icon: Icons.save_alt,
                  label: l10n.favoriteImagesExportGallery,
                  onTap: hasSelected ? _batchExport : null,
                ),
              ),
              Expanded(
                child: _BatchActionButton(
                  icon: Icons.share_outlined,
                  label: l10n.favoriteImagesShare,
                  onTap: hasSelected ? _batchShare : null,
                ),
              ),
              Expanded(
                child: _BatchActionButton(
                  key: const ValueKey('favorite-batch-delete-btn'),
                  icon: Icons.delete_outline,
                  label: l10n.deleteButton,
                  destructive: true,
                  onTap: hasSelected ? _batchDelete : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.photo_library_outlined,
              size: AppIconSize.empty,
              color: cs.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(l10n.favoriteImagesEmptyTitle, style: tt.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            Text(
              l10n.favoriteImagesEmptySubtitle,
              textAlign: TextAlign.center,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (_bookmarks.bookmarks.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              FilledButton.tonalIcon(
                key: const ValueKey('favorite-empty-import-bookmarks'),
                icon: const Icon(Icons.bookmark_add_outlined),
                label: Text(
                  l10n.favoriteImagesImportBookmarksAction(
                    _bookmarks.bookmarks.length,
                  ),
                ),
                onPressed: () => unawaited(
                  showImportBookmarksToFavoritesSheet(
                    context,
                    favoriteStore: _store,
                    bookmarkStore: _bookmarks,
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            TextButton.icon(
              icon: const Icon(Icons.unarchive_outlined, size: 18),
              label: Text(l10n.favoriteImagesImportArchiveTitle),
              onPressed: () => unawaited(
                importFavoriteImagesArchive(context, store: _store),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoMatchState(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final message =
        _query.trim().isEmpty &&
            !_onlySpread &&
            !_onlyEnhanced &&
            !_onlyWithNote &&
            _filterMode == _FavoriteFilterMode.album
        ? l10n.favoriteImagesAlbumEmpty
        : l10n.favoriteImagesSearchEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.collections_outlined,
              size: AppIconSize.empty,
              color: cs.onSurfaceVariant.withValues(alpha: 0.55),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _BatchActionButton extends StatelessWidget {
  const _BatchActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    final color = !enabled
        ? cs.onSurface.withValues(alpha: 0.35)
        : destructive
        ? cs.error
        : cs.onSurface;
    return InkWell(
      borderRadius: AppRadius.mdR,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xs,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: color),
            ),
          ],
        ),
      ),
    );
  }
}
