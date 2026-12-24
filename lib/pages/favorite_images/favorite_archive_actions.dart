import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/favorite_image_archive.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/network_error.dart';
import '../../utils/share_origin.dart';
import '../../utils/toast.dart';
import '../../widgets/app_confirm_dialog.dart';
import 'favorite_album_sheets.dart';

/// 导出图片收藏整库 ZIP 迁移包并通过系统分享/保存面板交付用户。
Future<void> exportFavoriteImagesArchive(
  BuildContext context, {
  required FavoriteImageStore store,
}) async {
  final l10n = AppLocalizations.of(context)!;
  if (store.imageCount == 0) {
    showToast(context, l10n.favoriteImagesEmptyTitle);
    return;
  }

  final progress = ValueNotifier<(int, int)>((0, store.imageCount));
  final navigator = Navigator.of(context, rootNavigator: true);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(l10n.favoriteImagesExportArchiveTitle),
          content: ValueListenableBuilder<(int, int)>(
            valueListenable: progress,
            builder: (_, pair, _) {
              final (cur, total) = pair;
              final ratio = total > 0 ? cur / total : null;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(value: ratio),
                  const SizedBox(height: AppSpacing.sm),
                  Text(l10n.favoriteImagesArchiveProgress(cur, total)),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  try {
    final tempDir = await getTemporaryDirectory();
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final outPath = p.join(tempDir.path, 'kira_favorite_images_$stamp.zip');
    final result = await FavoriteImageArchive.exportToZip(
      store: store,
      outputPath: outPath,
      onProgress: (cur, total) => progress.value = (cur, total),
    );
    if (navigator.canPop()) navigator.pop();
    if (!context.mounted) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(result.archiveFile.path)],
        subject: l10n.favoriteImagesExportArchiveTitle,
        sharePositionOrigin: shareOrigin(context),
      ),
    );
    if (context.mounted) {
      showToast(
        context,
        l10n.favoriteImagesExportArchiveDone(
          result.imageCount,
          formatFavoriteBytes(result.archiveBytes),
        ),
      );
    }
  } catch (error, stack) {
    if (navigator.canPop()) navigator.pop();
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'favorite_images.export_archive',
      ),
    );
    if (context.mounted) {
      showToast(
        context,
        l10n.favoriteImagesArchiveFailed(
          NetworkError.message(error, l10n: l10n),
        ),
        isError: true,
      );
    }
  } finally {
    progress.dispose();
  }
}

/// 选择 ZIP 迁移包并增量恢复图片收藏（保留画册、备注、封面与出处）。
Future<void> importFavoriteImagesArchive(
  BuildContext context, {
  required FavoriteImageStore store,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final picked = await FilePicker.pickFile(
    dialogTitle: l10n.favoriteImagesImportArchiveTitle,
    type: FileType.custom,
    allowedExtensions: const ['zip'],
  );
  final path = picked?.path;
  if (path == null || path.isEmpty || !context.mounted) return;
  if (!await File(path).exists()) {
    if (context.mounted) {
      showToast(context, l10n.favoriteImagesFileMissing, isError: true);
    }
    return;
  }
  if (!context.mounted) return;

  final progress = ValueNotifier<(int, int)>((0, 0));
  final navigator = Navigator.of(context, rootNavigator: true);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(l10n.favoriteImagesImportArchiveTitle),
          content: ValueListenableBuilder<(int, int)>(
            valueListenable: progress,
            builder: (_, pair, _) {
              final (cur, total) = pair;
              final ratio = total > 0 ? cur / total : null;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LinearProgressIndicator(value: ratio),
                  if (total > 0) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(l10n.favoriteImagesArchiveProgress(cur, total)),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  try {
    final result = await FavoriteImageArchive.importFromZip(
      store: store,
      zipPath: path,
      onProgress: (cur, total) => progress.value = (cur, total),
    );
    if (navigator.canPop()) navigator.pop();
    if (!context.mounted) return;
    showToast(
      context,
      l10n.favoriteImagesImportArchiveDone(
        result.imported,
        result.upgraded,
        result.skipped,
      ),
    );
  } catch (error, stack) {
    if (navigator.canPop()) navigator.pop();
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'favorite_images.import_archive',
      ),
    );
    if (context.mounted) {
      showToast(
        context,
        l10n.favoriteImagesArchiveFailed(
          NetworkError.message(error, l10n: l10n),
        ),
        isError: true,
      );
    }
  } finally {
    progress.dispose();
  }
}

/// 运行图片收藏存储体检：自动清理孤儿文件并提示缺失文件的异常条目。
Future<void> runFavoriteImagesStorageAudit(
  BuildContext context, {
  required FavoriteImageStore store,
}) async {
  final l10n = AppLocalizations.of(context)!;
  try {
    final report = await store.auditAndCleanStorage();
    if (!context.mounted) return;
    if (report.totalOrphansRemoved == 0 && report.missingFileRecords == 0) {
      showToast(context, l10n.favoriteImagesAuditHealthy);
      return;
    }
    if (report.missingFileRecords == 0) {
      showToast(
        context,
        l10n.favoriteImagesAuditCleanedOrphans(
          report.totalOrphansRemoved,
          formatFavoriteBytes(report.freedBytes),
        ),
      );
      return;
    }
    final cleanBroken = await showConfirmDialog(
      context,
      title: l10n.favoriteImagesAuditTitle,
      content: l10n.favoriteImagesAuditReportWithBroken(
        report.totalOrphansRemoved,
        formatFavoriteBytes(report.freedBytes),
        report.missingFileRecords,
      ),
      confirmLabel: l10n.favoriteImagesAuditRemoveBroken,
    );
    if (!cleanBroken || !context.mounted) return;
    final cleaned = await store.auditAndCleanStorage(removeBrokenRecords: true);
    if (context.mounted) {
      showToast(
        context,
        l10n.favoriteImagesAuditBrokenRemoved(cleaned.brokenRecordsRemoved),
      );
    }
  } catch (error, stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        error,
        stackTrace: stack,
        source: 'favorite_images.storage_audit',
      ),
    );
    if (context.mounted) {
      showToast(
        context,
        NetworkError.message(error, l10n: l10n),
        isError: true,
      );
    }
  }
}
