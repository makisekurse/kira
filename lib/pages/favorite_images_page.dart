import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import '../models/favorite_image.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/bookmark_store.dart';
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
import 'favorite_images/favorite_bookmark_import_sheet.dart';
import 'favorite_images/favorite_image_gallery_viewer.dart';
import 'favorite_images/favorite_masonry_grid.dart';
import 'favorite_images/favorite_work_groups_view.dart';

enum _FavoriteSortOrder { newest, oldest, workName }

enum _FavoriteFilterMode { all, byWork, album }

/// 软件内独立「图片收藏」画廊页面。
///
/// 支持瀑布流/网格双模式、自动按作品归类、自定义多画册管理、单图备注与简繁搜索、
/// 多选批量操作（画册归档、导出相册、分享、删除）以及黑底沉浸全屏连看欣赏。
class FavoriteImagesPage extends StatefulWidget {
  const FavoriteImagesPage({super.key, this.store, this.bookmarkStore});

  /// 允许测试注入隔离的 [FavoriteImageStore] 实例；生产默认使用全局单例。
  final FavoriteImageStore? store;

  /// 允许测试注入隔离的 [BookmarkStore] 实例；生产默认使用全局单例。
  final BookmarkStore? bookmarkStore;

  @override
  State<FavoriteImagesPage> createState() => _FavoriteImagesPageState();
}

class _FavoriteImagesPageState extends State<FavoriteImagesPage> {
  late final FavoriteImageStore _store = widget.store ?? FavoriteImageStore();
  late final BookmarkStore _bookmarks = widget.bookmarkStore ?? BookmarkStore();
  final _searchController = TextEditingController();

  late bool _loading = !_store.isLoaded;
  bool _isMasonry = true;
  _FavoriteSortOrder _sortOrder = _FavoriteSortOrder.newest;
  _FavoriteFilterMode _filterMode = _FavoriteFilterMode.all;
  String? _selectedAlbumId;
  String? _selectedWorkGroupKey;
  String? _selectedWorkGroupName;
  FavoriteImageSourceKind? _sourceFilter;
  String _query = '';

  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  bool _batchWorking = false;

  int _storeRevision = 0;
  int _bookmarkRevision = 0;
  Object? _filteredCacheKey;
  List<FavoriteImage> _cachedFiltered = const [];
  Object? _workGroupsCacheKey;
  List<FavoriteWorkGroup> _cachedWorkGroups = const [];
  int _cachedPendingBookmarkRevision = -1;
  int _cachedPendingBookmarkStoreRevision = -1;
  int _cachedPendingBookmarkCount = 0;
  int _cachedBothKindsRevision = -1;
  bool _cachedHasBothSourceKinds = false;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    _bookmarks.addListener(_onBookmarksChanged);
    _searchController.addListener(_onSearchChanged);
    unawaited(_initLoad());
  }

  Future<void> _initLoad() async {
    await Future.wait([_store.ensureLoaded(), _bookmarks.ensureLoaded()]);
    if (mounted && _loading) {
      setState(() {
        _storeRevision++;
        _bookmarkRevision++;
        _loading = false;
      });
    }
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
        _filterMode = _FavoriteFilterMode.all;
      }
      _selectedIds.removeWhere((id) => _store.findById(id) == null);
      if (_selectedIds.isEmpty) _selectionMode = false;
    });
  }

  void _onSearchChanged() {
    if (_searchController.text == _query) return;
    setState(() => _query = _searchController.text);
  }

  bool get _hasBothSourceKinds {
    if (_cachedBothKindsRevision == _storeRevision) {
      return _cachedHasBothSourceKinds;
    }
    var hasComic = false;
    var hasNovel = false;
    for (final img in _store.images) {
      if (img.sourceKind == FavoriteImageSourceKind.comic) {
        hasComic = true;
      } else {
        hasNovel = true;
      }
      if (hasComic && hasNovel) break;
    }
    _cachedBothKindsRevision = _storeRevision;
    return _cachedHasBothSourceKinds = hasComic && hasNovel;
  }

  List<FavoriteImage> _filteredImages() {
    final key = (
      _storeRevision,
      _sourceFilter,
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
      case _FavoriteSortOrder.newest:
        result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case _FavoriteSortOrder.oldest:
        result.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case _FavoriteSortOrder.workName:
        result.sort((a, b) {
          final cmp = a.displayWorkName.compareTo(b.displayWorkName);
          return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
        });
    }
    _filteredCacheKey = key;
    return _cachedFiltered = result;
  }

  List<FavoriteWorkGroup> _workGroupsFor(List<FavoriteImage> filtered) {
    final key = (identityHashCode(filtered), filtered.length);
    if (_workGroupsCacheKey == key) return _cachedWorkGroups;
    _workGroupsCacheKey = key;
    return _cachedWorkGroups = groupFavoriteImagesByWork(filtered);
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
      final updated = await showFavoriteAlbumNameDialog(
        context,
        store: _store,
        editing: album,
      );
      if (updated != null && mounted) {
        showToast(context, l10n.favoriteImagesAlbumRenamed);
      }
      return;
    }
    if (action == 'delete') {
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
  }

  Future<void> _batchExport() async {
    if (_batchWorking || _selectedIds.isEmpty) return;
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
      for (final id in List<String>.of(_selectedIds)) {
        final img = _store.findById(id);
        final file = img == null ? null : _store.resolveFile(img);
        if (file == null || !await file.exists()) {
          failed++;
          continue;
        }
        try {
          await ReaderImageSaver.save(await file.readAsBytes());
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
      _exitSelection();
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final filtered = _filteredImages();
    final showingWorkGroups =
        _filterMode == _FavoriteFilterMode.byWork &&
        _selectedWorkGroupKey == null;
    final workGroups = showingWorkGroups
        ? _workGroupsFor(filtered)
        : const <FavoriteWorkGroup>[];
    final hasImages = _store.images.isNotEmpty;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) _exitSelection();
      },
      child: Scaffold(
        appBar: _selectionMode
            ? _buildSelectionAppBar(l10n, filtered)
            : _buildNormalAppBar(l10n, hasImages, showingWorkGroups),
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
                  if (_filterMode == _FavoriteFilterMode.byWork &&
                      _selectedWorkGroupKey != null)
                    _buildActiveWorkBanner(context, l10n, hp, filtered.length),
                  Expanded(
                    child: showingWorkGroups
                        ? (workGroups.isEmpty
                              ? _buildNoMatchState(context, l10n)
                              : FavoriteWorkGroupsView(
                                  groups: workGroups,
                                  store: _store,
                                  onSelectGroup: (group) {
                                    setState(() {
                                      _selectedWorkGroupKey = group.key;
                                      _selectedWorkGroupName = group.workName;
                                    });
                                  },
                                ))
                        : (filtered.isEmpty
                              ? _buildNoMatchState(context, l10n)
                              : FavoriteImagesGalleryView(
                                  images: filtered,
                                  store: _store,
                                  isMasonry: _isMasonry,
                                  selectionMode: _selectionMode,
                                  selectedIds: _selectedIds,
                                  onTapImage: (index) =>
                                      _openViewer(filtered, index),
                                  onLongPressImage: _enterSelection,
                                )),
                  ),
                ],
              ),
        bottomNavigationBar: _selectionMode
            ? _buildSelectionBottomBar(context, l10n)
            : null,
      ),
    );
  }

  AppBar _buildNormalAppBar(
    AppLocalizations l10n,
    bool hasImages,
    bool showingWorkGroups,
  ) {
    return AppBar(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.favoriteImagesTitle),
          if (hasImages)
            Text(
              l10n.favoriteImagesSubtitleCount(
                _store.imageCount,
                formatFavoriteBytes(_store.totalBytes),
              ),
              style: AppTypography.meta(Theme.of(context).textTheme)?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      actions: [
        if (hasImages && !showingWorkGroups)
          IconButton(
            key: const ValueKey('favorite-images-toggle-layout'),
            icon: Icon(
              _isMasonry ? Icons.grid_view_rounded : Icons.dashboard_outlined,
            ),
            tooltip: _isMasonry
                ? l10n.favoriteImagesViewGrid
                : l10n.favoriteImagesViewMasonry,
            onPressed: () => setState(() => _isMasonry = !_isMasonry),
          ),
        if (hasImages && !showingWorkGroups)
          PopupMenuButton<_FavoriteSortOrder>(
            key: const ValueKey('favorite-images-sort-menu'),
            icon: const Icon(Icons.sort_rounded),
            tooltip: l10n.sortMethod,
            initialValue: _sortOrder,
            onSelected: (value) => setState(() => _sortOrder = value),
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                value: _FavoriteSortOrder.newest,
                checked: _sortOrder == _FavoriteSortOrder.newest,
                child: Text(l10n.favoriteImagesSortNewest),
              ),
              CheckedPopupMenuItem(
                value: _FavoriteSortOrder.oldest,
                checked: _sortOrder == _FavoriteSortOrder.oldest,
                child: Text(l10n.favoriteImagesSortOldest),
              ),
              CheckedPopupMenuItem(
                value: _FavoriteSortOrder.workName,
                checked: _sortOrder == _FavoriteSortOrder.workName,
                child: Text(l10n.favoriteImagesSortWork),
              ),
            ],
          ),
        if (hasImages && !showingWorkGroups)
          IconButton(
            key: const ValueKey('favorite-images-enter-selection'),
            icon: const Icon(Icons.checklist_rounded),
            tooltip: l10n.favoriteImagesMultiSelect,
            onPressed: () => setState(() => _selectionMode = true),
          ),
        if (_bookmarks.bookmarks.isNotEmpty)
          IconButton(
            key: const ValueKey('favorite-images-import-bookmarks'),
            icon: Badge(
              isLabelVisible: _pendingBookmarkCount > 0,
              label: Text('$_pendingBookmarkCount'),
              child: const Icon(Icons.bookmark_add_outlined),
            ),
            tooltip: l10n.favoriteImagesImportBookmarksTooltip,
            onPressed: () => unawaited(
              showImportBookmarksToFavoritesSheet(
                context,
                favoriteStore: _store,
                bookmarkStore: _bookmarks,
              ),
            ),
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
    final showSourceToggle = _hasBothSourceKinds;
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: hp),
        children: [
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
              }),
            ),
          ),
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
                _exitSelection();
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
          if (showSourceToggle) ...[
            const VerticalDivider(
              width: AppSpacing.md,
              indent: 12,
              endIndent: 12,
            ),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
              child: FilterChip(
                label: Text(l10n.comicTabLabel),
                selected: _sourceFilter == FavoriteImageSourceKind.comic,
                onSelected: (v) => setState(
                  () =>
                      _sourceFilter = v ? FavoriteImageSourceKind.comic : null,
                ),
              ),
            ),
            FilterChip(
              label: Text(l10n.novelTitle),
              selected: _sourceFilter == FavoriteImageSourceKind.novel,
              onSelected: (v) => setState(
                () => _sourceFilter = v ? FavoriteImageSourceKind.novel : null,
              ),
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
    int count,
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
                borderRadius: AppRadius.smR,
                onTap: () => setState(() {
                  _selectedWorkGroupKey = null;
                  _selectedWorkGroupName = null;
                  _exitSelection();
                }),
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
                l10n.favoriteImagesWorkCount(count),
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

  Widget _buildSelectionBottomBar(BuildContext context, AppLocalizations l10n) {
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
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _BatchActionButton(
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
              _BatchActionButton(
                icon: Icons.save_alt,
                label: l10n.favoriteImagesExportGallery,
                onTap: hasSelected ? _batchExport : null,
              ),
              _BatchActionButton(
                icon: Icons.share_outlined,
                label: l10n.favoriteImagesShare,
                onTap: hasSelected ? _batchShare : null,
              ),
              _BatchActionButton(
                key: const ValueKey('favorite-batch-delete-btn'),
                icon: Icons.delete_outline,
                label: l10n.deleteButton,
                destructive: true,
                onTap: hasSelected ? _batchDelete : null,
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
          ],
        ),
      ),
    );
  }

  Widget _buildNoMatchState(BuildContext context, AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final message =
        _query.trim().isEmpty && _filterMode == _FavoriteFilterMode.album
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
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}
