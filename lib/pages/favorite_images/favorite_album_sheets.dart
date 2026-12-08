import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/time_format.dart';
import '../../utils/toast.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/text_controller_scope.dart';

/// 格式化文件体积（B / KB / MB / GB）。
String formatFavoriteBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

/// 生成单张图片的页码 / 跨页展示文案。
String formatFavoritePageLabel(FavoriteImage image, AppLocalizations l10n) {
  if (image.sourceKind == FavoriteImageSourceKind.novel) {
    return l10n.favoriteImagesIllustrationLabel(image.pageNumber);
  }
  if (image.isSpreadStitch) {
    final a = image.pageNumber;
    final b = image.spreadEndPageNumber!;
    return l10n.favoriteImagesSpreadPageLabel(a <= b ? a : b, a <= b ? b : a);
  }
  return l10n.favoriteImagesPageLabel(image.pageNumber);
}

/// 弹出新建或重命名画册对话框，成功时返回创建/更新后的画册。
Future<FavoriteImageAlbum?> showFavoriteAlbumNameDialog(
  BuildContext context, {
  required FavoriteImageStore store,
  FavoriteImageAlbum? editing,
}) async {
  final l10n = AppLocalizations.of(context)!;
  String? errorText;

  return showDialog<FavoriteImageAlbum>(
    context: context,
    builder: (dialogContext) => TextControllerScope(
      initialText: editing?.name ?? '',
      builder: (scopeContext, controller) => StatefulBuilder(
        builder: (innerContext, setDialogState) {
          Future<void> submit() async {
            final name = controller.text.trim();
            if (name.isEmpty) {
              setDialogState(
                () => errorText = l10n.favoriteImagesAlbumNameEmpty,
              );
              return;
            }
            try {
              if (editing == null) {
                final created = await store.createAlbum(name);
                if (innerContext.mounted) {
                  Navigator.of(innerContext).pop(created);
                }
              } else {
                await store.renameAlbum(editing.id, name);
                final updated = store.albums.firstWhere(
                  (a) => a.id == editing.id,
                  orElse: () => editing.copyWith(name: name),
                );
                if (innerContext.mounted) {
                  Navigator.of(innerContext).pop(updated);
                }
              }
            } on StateError {
              setDialogState(
                () => errorText = l10n.favoriteImagesAlbumDuplicate,
              );
            }
          }

          return AlertDialog(
            title: Text(
              editing == null
                  ? l10n.favoriteImagesNewAlbum
                  : l10n.favoriteImagesRenameAlbum,
            ),
            content: TextField(
              key: const ValueKey('favorite-album-name-field'),
              controller: controller,
              autofocus: true,
              maxLength: 32,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                hintText: l10n.favoriteImagesAlbumNameHint,
                errorText: errorText,
              ),
              onChanged: (_) {
                if (errorText != null) {
                  setDialogState(() => errorText = null);
                }
              },
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(innerContext).pop(),
                child: Text(l10n.cancelButton),
              ),
              FilledButton(
                key: const ValueKey('favorite-album-name-confirm'),
                onPressed: submit,
                child: Text(l10n.confirmButton),
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// 弹出「加入/管理画册」底部面板。
///
/// - 传入单张 [singleImage] 时为精确同步该图所属画册（勾选即归属、取消勾选即移出）；
/// - 传入多张 [batchImageIds] 时为批量追加所选画册。
Future<void> showManageFavoriteAlbumsSheet(
  BuildContext context, {
  required FavoriteImageStore store,
  FavoriteImage? singleImage,
  List<String> batchImageIds = const [],
}) async {
  assert(singleImage != null || batchImageIds.isNotEmpty);
  final l10n = AppLocalizations.of(context)!;
  final selected = <String>{if (singleImage != null) ...singleImage.albumIds};

  final confirmed = await showAppSheet<bool>(
    context,
    maxHeightFactor: 0.75,
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.sm,
      AppSpacing.lg,
      AppSpacing.lg,
    ),
    child: StatefulBuilder(
      builder: (sheetContext, setSheetState) {
        final albums = store.albums;
        final tt = Theme.of(sheetContext).textTheme;
        final cs = Theme.of(sheetContext).colorScheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.favoriteImagesManageAlbums,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(l10n.favoriteImagesNewAlbum),
                  onPressed: () async {
                    final created = await showFavoriteAlbumNameDialog(
                      sheetContext,
                      store: store,
                    );
                    if (created != null && sheetContext.mounted) {
                      setSheetState(() => selected.add(created.id));
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (albums.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                child: Text(
                  l10n.favoriteImagesNoAlbumsHint,
                  textAlign: TextAlign.center,
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: albums.length,
                  itemBuilder: (_, index) {
                    final album = albums[index];
                    final checked = selected.contains(album.id);
                    final count = store.countInAlbum(album.id);
                    return CheckboxListTile(
                      value: checked,
                      contentPadding: EdgeInsets.zero,
                      title: Text(album.name),
                      subtitle: Text(
                        l10n.favoriteImagesWorkCount(count),
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      onChanged: (v) {
                        setSheetState(() {
                          if (v == true) {
                            selected.add(album.id);
                          } else {
                            selected.remove(album.id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            FilledButton(
              onPressed: singleImage == null && selected.isEmpty
                  ? null
                  : () => Navigator.of(sheetContext).pop(true),
              child: Text(l10n.favoriteImagesSaveButton),
            ),
          ],
        );
      },
    ),
  );

  if (confirmed != true || !context.mounted) return;
  if (singleImage != null) {
    await store.setImageAlbums(singleImage.id, selected);
    if (context.mounted) {
      showToast(context, l10n.favoriteImagesAlbumsUpdated);
    }
  } else {
    await store.addImagesToAlbums(batchImageIds, selected);
    if (context.mounted) {
      showToast(
        context,
        l10n.favoriteImagesAlbumsAddedCount(batchImageIds.length),
      );
    }
  }
}

/// 弹出编辑单图备注底部面板。
Future<void> showEditFavoriteNoteSheet(
  BuildContext context, {
  required FavoriteImageStore store,
  required FavoriteImage image,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final savedText = await showAppSheet<String>(
    context,
    padding: EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.sm,
      AppSpacing.lg,
      AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: TextControllerScope(
      initialText: image.note,
      builder: (sheetContext, controller) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.favoriteImagesEditNote,
            style: Theme.of(
              sheetContext,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            key: const ValueKey('favorite-note-field'),
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            maxLength: 300,
            decoration: InputDecoration(
              hintText: l10n.favoriteImagesNoteHint,
              border: OutlineInputBorder(borderRadius: AppRadius.mdR),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              if (image.note.isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(''),
                  child: Text(l10n.favoriteImagesClearButton),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(sheetContext).pop(),
                child: Text(l10n.cancelButton),
              ),
              const SizedBox(width: AppSpacing.sm),
              FilledButton(
                onPressed: () =>
                    Navigator.of(sheetContext).pop(controller.text),
                child: Text(l10n.favoriteImagesSaveButton),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (savedText == null || !context.mounted) return;
  await store.updateNote(image.id, savedText);
  if (context.mounted) {
    showToast(
      context,
      savedText.trim().isEmpty
          ? l10n.favoriteImagesNoteCleared
          : l10n.favoriteImagesNoteSaved,
    );
  }
}

/// 弹出单张收藏图片的详细元数据面板。
Future<void> showFavoriteImageInfoSheet(
  BuildContext context, {
  required FavoriteImage image,
  required FavoriteImageStore store,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final albumNames = [
    for (final aid in image.albumIds)
      for (final album in store.albums)
        if (album.id == aid) album.name,
  ];
  final qualityLabel = !image.isEnhanced
      ? l10n.favoriteImagesInfoQualityOriginal
      : (image.enhancedLabel != null && image.enhancedLabel!.isNotEmpty
            ? l10n.favoriteImagesInfoQualityEnhanced(image.enhancedLabel!)
            : l10n.favoriteImagesInfoQualityEnhancedPlain);
  final resolutionText = image.width > 0 && image.height > 0
      ? '${image.width} × ${image.height}'
      : '—';

  await showAppSheet<void>(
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
          l10n.favoriteImagesInfoTitle,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: AppSpacing.md),
        _InfoRow(
          label: l10n.favoriteImagesInfoWork,
          value: image.displayWorkName,
        ),
        if (image.chapterOrVolumeName.isNotEmpty)
          _InfoRow(
            label: l10n.favoriteImagesInfoChapter,
            value: image.chapterOrVolumeName,
          ),
        _InfoRow(
          label: l10n.favoriteImagesInfoPage,
          value: formatFavoritePageLabel(image, l10n),
        ),
        _InfoRow(
          label: l10n.favoriteImagesInfoResolution,
          value: resolutionText,
        ),
        _InfoRow(
          label: l10n.favoriteImagesInfoFileSize,
          value: formatFavoriteBytes(image.fileSize),
        ),
        _InfoRow(label: l10n.favoriteImagesInfoQuality, value: qualityLabel),
        _InfoRow(
          label: l10n.favoriteImagesInfoAlbums,
          value: albumNames.isEmpty
              ? l10n.favoriteImagesInfoNoAlbums
              : albumNames.join(' · '),
        ),
        _InfoRow(
          label: l10n.favoriteImagesInfoSavedAt,
          value: TimeFormat.relative(image.createdAt, l10n),
        ),
      ],
    ),
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs + 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(value, style: tt.bodyMedium)),
        ],
      ),
    );
  }
}
