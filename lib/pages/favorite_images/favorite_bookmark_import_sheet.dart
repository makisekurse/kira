import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../../models/sr_profile.dart';
import '../../routing/app_router.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/bookmark_store.dart';
import '../../utils/favorite_image_bookmark_importer.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/toast.dart';
import '../../widgets/app_sheet.dart';
import 'favorite_album_sheets.dart';

/// 弹出「从漫画书签导入到图片收藏」配置与进度面板。
///
/// 可在「图片收藏」页或「书签」页两处直接调用；若在书签页调用，传入
/// [showOpenGalleryAction] 为 true，导入完成后可一键跳入画廊欣赏。
Future<void> showImportBookmarksToFavoritesSheet(
  BuildContext context, {
  FavoriteImageStore? favoriteStore,
  BookmarkStore? bookmarkStore,
  FavoriteImageBookmarkImporter? importer,
  bool showOpenGalleryAction = false,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final favStore = favoriteStore ?? FavoriteImageStore();
  final bmStore = bookmarkStore ?? BookmarkStore();
  await Future.wait([favStore.ensureLoaded(), bmStore.ensureLoaded()]);
  if (!context.mounted) return;

  final totalBookmarks = bmStore.bookmarks.length;
  if (totalBookmarks == 0) {
    showToast(context, l10n.favoriteImagesImportBookmarksEmpty);
    return;
  }

  final pending = [
    for (final b in bmStore.bookmarks)
      if (!favStore.isComicPageCollected(b.chapterUuid, b.page)) b,
  ];
  final activeProfile =
      await FavoriteImageBookmarkImporter.resolveActiveSrProfile();
  if (!context.mounted) return;

  await showAppSheet<void>(
    context,
    maxHeightFactor: 0.85,
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.sm,
      AppSpacing.lg,
      AppSpacing.lg,
    ),
    child: _BookmarkImportSheetBody(
      favoriteStore: favStore,
      bookmarkStore: bmStore,
      importer:
          importer ??
          FavoriteImageBookmarkImporter(
            favoriteStore: favStore,
            bookmarkStore: bmStore,
          ),
      totalBookmarks: totalBookmarks,
      pending: pending,
      activeProfile: activeProfile,
      showOpenGalleryAction: showOpenGalleryAction,
    ),
  );
}

class _BookmarkImportSheetBody extends StatefulWidget {
  const _BookmarkImportSheetBody({
    required this.favoriteStore,
    required this.bookmarkStore,
    required this.importer,
    required this.totalBookmarks,
    required this.pending,
    required this.activeProfile,
    required this.showOpenGalleryAction,
  });

  final FavoriteImageStore favoriteStore;
  final BookmarkStore bookmarkStore;
  final FavoriteImageBookmarkImporter importer;
  final int totalBookmarks;
  final List<ComicBookmark> pending;
  final SrProfile? activeProfile;
  final bool showOpenGalleryAction;

  @override
  State<_BookmarkImportSheetBody> createState() =>
      _BookmarkImportSheetBodyState();
}

class _BookmarkImportSheetBodyState extends State<_BookmarkImportSheetBody> {
  bool _runSuperResolution = false;
  bool _removeOriginals = false;
  String? _selectedAlbumId;

  bool _running = false;
  bool _cancelled = false;
  BookmarkImportProgress? _progress;
  BookmarkImportResult? _result;

  Future<void> _startImport() async {
    if (_running || widget.pending.isEmpty) return;
    setState(() {
      _running = true;
      _cancelled = false;
      _result = null;
      _progress = BookmarkImportProgress(
        processed: 0,
        total: widget.pending.length,
        imported: 0,
        enhanced: 0,
        skipped: 0,
        failed: 0,
        currentBookmark: widget.pending.first,
      );
    });
    final res = await widget.importer.importBookmarks(
      widget.pending,
      runSuperResolution: _runSuperResolution,
      removeImportedBookmarks: _removeOriginals,
      albumIds: _selectedAlbumId == null ? const [] : [_selectedAlbumId!],
      isCancelled: () => _cancelled || !mounted,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    if (_result != null) {
      return _buildDoneState(context, l10n, tt, cs, _result!);
    }
    if (_running) {
      return _buildRunningState(context, l10n, tt, cs);
    }
    return _buildConfigState(context, l10n, tt, cs);
  }

  Widget _buildConfigState(
    BuildContext context,
    AppLocalizations l10n,
    TextTheme tt,
    ColorScheme cs,
  ) {
    final pendingCount = widget.pending.length;
    final albums = widget.favoriteStore.albums;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.favoriteImagesImportBookmarksTitle,
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            pendingCount == 0
                ? l10n.favoriteImagesImportBookmarksAllDone(
                    widget.totalBookmarks,
                  )
                : l10n.favoriteImagesImportBookmarksSummary(
                    widget.totalBookmarks,
                    pendingCount,
                  ),
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (pendingCount > 0) ...[
            const SizedBox(height: AppSpacing.md),
            if (widget.activeProfile != null)
              SwitchListTile(
                key: const ValueKey('bookmark-import-run-sr'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.favoriteImagesImportRunSrTitle),
                subtitle: Text(
                  l10n.favoriteImagesImportRunSrSubtitle(
                    widget.activeProfile!.shortLabel,
                  ),
                ),
                value: _runSuperResolution,
                onChanged: (v) => setState(() => _runSuperResolution = v),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome, size: 16, color: cs.primary),
                    const SizedBox(width: AppSpacing.xs + 2),
                    Expanded(
                      child: Text(
                        l10n.favoriteImagesImportSrCachedHint,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            SwitchListTile(
              key: const ValueKey('bookmark-import-remove-originals'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.favoriteImagesImportRemoveOriginalsTitle),
              subtitle: Text(l10n.favoriteImagesImportRemoveOriginalsSubtitle),
              value: _removeOriginals,
              onChanged: (v) => setState(() => _removeOriginals = v),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.favoriteImagesImportTargetAlbumLabel,
                    style: tt.labelLarge,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 16),
                  label: Text(l10n.favoriteImagesNewAlbum),
                  onPressed: () async {
                    final created = await showFavoriteAlbumNameDialog(
                      context,
                      store: widget.favoriteStore,
                    );
                    if (created != null && mounted) {
                      setState(() => _selectedAlbumId = created.id);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xs + 2,
              runSpacing: AppSpacing.xs,
              children: [
                ChoiceChip(
                  label: Text(l10n.favoriteImagesImportNoAlbum),
                  selected: _selectedAlbumId == null,
                  onSelected: (_) => setState(() => _selectedAlbumId = null),
                ),
                for (final album in albums)
                  ChoiceChip(
                    label: Text(album.name),
                    selected: _selectedAlbumId == album.id,
                    onSelected: (_) =>
                        setState(() => _selectedAlbumId = album.id),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  pendingCount == 0 ? l10n.closeButton : l10n.cancelButton,
                ),
              ),
              if (pendingCount > 0) ...[
                const SizedBox(width: AppSpacing.sm),
                FilledButton(
                  key: const ValueKey('bookmark-import-start-btn'),
                  onPressed: _startImport,
                  child: Text(l10n.favoriteImagesImportStart(pendingCount)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRunningState(
    BuildContext context,
    AppLocalizations l10n,
    TextTheme tt,
    ColorScheme cs,
  ) {
    final p = _progress;
    final processed = p?.processed ?? 0;
    final total = p?.total ?? widget.pending.length;
    final value = total > 0 ? processed / total : null;
    final current = p?.currentBookmark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.favoriteImagesImportProgress(
            (processed + 1).clamp(1, total),
            total,
          ),
          style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: AppSpacing.md),
        ClipRRect(
          borderRadius: AppRadius.fullR,
          child: LinearProgressIndicator(value: value, minHeight: 6),
        ),
        if (current != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            '${current.comicName.isNotEmpty ? current.comicName : current.pathWord}'
            ' · ${current.chapterName} · ${l10n.favoriteImagesPageLabel(current.page)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.meta(tt)?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton(
            onPressed: _cancelled
                ? null
                : () => setState(() => _cancelled = true),
            child: Text(l10n.favoriteImagesImportCancel),
          ),
        ),
      ],
    );
  }

  Widget _buildDoneState(
    BuildContext context,
    AppLocalizations l10n,
    TextTheme tt,
    ColorScheme cs,
    BookmarkImportResult result,
  ) {
    final message = result.cancelled
        ? l10n.favoriteImagesImportResultCancelled(
            result.imported,
            result.enhanced,
            result.failed,
          )
        : l10n.favoriteImagesImportResultDone(
            result.imported,
            result.enhanced,
            result.failed,
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.favoriteImagesImportBookmarksTitle,
          style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          message,
          style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (widget.showOpenGalleryAction && result.imported > 0) ...[
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.closeButton),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilledButton(
                onPressed: () {
                  final router = GoRouter.of(context);
                  Navigator.of(context).pop();
                  router.pushNamed(AppRoutes.favoriteImages);
                },
                child: Text(l10n.favoriteImagesImportOpenGallery),
              ),
            ] else
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.confirmButton),
              ),
          ],
        ),
      ],
    );
  }
}
