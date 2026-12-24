import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../models/favorite_image.dart';
import 'favorite_image_store.dart';
import 'json_helpers.dart';

/// 图片收藏整库 ZIP 导出结果。
class FavoriteArchiveExportResult {
  final File archiveFile;
  final int imageCount;
  final int albumCount;
  final int coverCount;
  final int archiveBytes;

  const FavoriteArchiveExportResult({
    required this.archiveFile,
    required this.imageCount,
    required this.albumCount,
    required this.coverCount,
    required this.archiveBytes,
  });
}

/// 图片收藏整库 ZIP 恢复结果。
class FavoriteArchiveImportResult {
  final int imported;
  final int upgraded;
  final int skipped;
  final int failed;
  final int albumsCreated;

  const FavoriteArchiveImportResult({
    required this.imported,
    required this.upgraded,
    required this.skipped,
    required this.failed,
    required this.albumsCreated,
  });
}

/// 图片收藏独立 ZIP 打包导出与恢复服务。
///
/// 采用流式写入（`ZipFileEncoder`），完整保存 `manifest_v1.json`、原图/超分图
/// (`files/`) 与离线作品封面 (`covers/`)，换机或重装后可完整还原画册、备注与出处。
abstract final class FavoriteImageArchive {
  static bool _isSafeZipEntry(String name) {
    if (name.isEmpty || name.startsWith('/') || name.startsWith('\\')) {
      return false;
    }
    final parts = name.split(RegExp(r'[/\\]'));
    return !parts.contains('..');
  }

  /// 将当前图片收藏库流式打包为 ZIP 文件（图片已为 PNG/JPG/WebP，使用 STORE 零二次压缩兼顾速度与内存）。
  static Future<FavoriteArchiveExportResult> exportToZip({
    required FavoriteImageStore store,
    required String outputPath,
    void Function(int current, int total)? onProgress,
  }) async {
    await store.ensureLoaded();
    final images = store.images;
    final albums = store.albums;

    final outFile = File(outputPath);
    await outFile.parent.create(recursive: true);
    if (await outFile.exists()) {
      await outFile.delete();
    }

    final encoder = ZipFileEncoder();
    encoder.create(outFile.path, level: ZipFileEncoder.store);
    var exportedImages = 0;
    var exportedCovers = 0;

    try {
      final manifestJson = jsonEncode({
        'version': FavoriteImageStore.manifestVersion,
        'exportedAt': DateTime.now().toIso8601String(),
        'albums': [for (final a in albums) a.toJson()],
        'images': [for (final i in images) i.toJson()],
      });
      final manifestBytes = utf8.encode(manifestJson);
      encoder.addArchiveFile(
        ArchiveFile(
          FavoriteImageStore.manifestName,
          manifestBytes.length,
          manifestBytes,
        ),
      );

      final workKeys = <String>{};
      final total = images.length;
      for (var i = 0; i < total; i++) {
        final img = images[i];
        workKeys.add(img.workGroupKey);
        final file = store.resolveFile(img);
        if (file != null && await file.exists()) {
          await encoder.addFile(
            file,
            '${FavoriteImageStore.filesDirName}/${img.fileName}',
            ZipFileEncoder.store,
          );
          exportedImages++;
        }
        onProgress?.call(i + 1, total);
      }

      for (final workKey in workKeys) {
        final coverFile = store.resolveCachedWorkCoverSync(workKey);
        if (coverFile != null && await coverFile.exists()) {
          final name = FavoriteImageStore.workCoverFileName(workKey);
          await encoder.addFile(
            coverFile,
            '${FavoriteImageStore.coversDirName}/$name',
            ZipFileEncoder.store,
          );
          exportedCovers++;
        }
      }
    } finally {
      await encoder.close();
    }

    final size = await outFile.length();
    return FavoriteArchiveExportResult(
      archiveFile: outFile,
      imageCount: exportedImages,
      albumCount: albums.length,
      coverCount: exportedCovers,
      archiveBytes: size,
    );
  }

  /// 从 ZIP 备份包增量恢复图片收藏（按画册名称合并、同页去重并支持原图→超分自动升级）。
  static Future<FavoriteArchiveImportResult> importFromZip({
    required FavoriteImageStore store,
    required String zipPath,
    void Function(int current, int total)? onProgress,
  }) async {
    await store.ensureLoaded();
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) {
      throw const FileSystemException('迁移包文件不存在');
    }

    final inputStream = InputFileStream(zipFile.path);
    try {
      final archive = ZipDecoder().decodeStream(inputStream);
      ArchiveFile? manifestEntry;
      final fileEntries = <String, ArchiveFile>{};
      final coverEntries = <String, ArchiveFile>{};

      for (final entry in archive) {
        if (!entry.isFile || !_isSafeZipEntry(entry.name)) continue;
        final normalized = entry.name.replaceAll('\\', '/');
        if (normalized == FavoriteImageStore.manifestName) {
          manifestEntry = entry;
        } else if (normalized.startsWith(
          '${FavoriteImageStore.filesDirName}/',
        )) {
          fileEntries[p.basename(normalized)] = entry;
        } else if (normalized.startsWith(
          '${FavoriteImageStore.coversDirName}/',
        )) {
          coverEntries[p.basename(normalized)] = entry;
        }
      }

      if (manifestEntry == null) {
        throw const FormatException('压缩包中未找到图片收藏清单（manifest_v1.json）');
      }

      final manifestText = utf8.decode(manifestEntry.readBytes() ?? const []);
      final decoded = jsonDecode(manifestText);
      if (decoded is! Map) {
        throw const FormatException('图片收藏迁移包清单格式无效');
      }
      final map = Map<String, dynamic>.from(decoded);
      if (jsonInt(map, 'version') != FavoriteImageStore.manifestVersion) {
        throw const FormatException('图片收藏迁移包版本不受支持');
      }

      // 1. 按画册名（忽略大小写）映射或新建画册。
      final albumIdMap = <String, String>{};
      var albumsCreated = 0;
      for (final raw in jsonList(map, 'albums')) {
        if (raw is! Map) continue;
        final album = FavoriteImageAlbum.fromJson(
          Map<String, dynamic>.from(raw),
        );
        final name = album.name.trim();
        if (album.id.isEmpty || name.isEmpty) continue;
        final existing = store.albums.where(
          (a) => a.name.toLowerCase() == name.toLowerCase(),
        );
        if (existing.isNotEmpty) {
          albumIdMap[album.id] = existing.first.id;
        } else {
          final created = await store.createAlbum(name);
          albumIdMap[album.id] = created.id;
          albumsCreated++;
        }
      }

      // 2. 逐条导入图片并恢复关联画册与备注。
      final rawImages = jsonList(map, 'images');
      final total = rawImages.length;
      var imported = 0;
      var upgraded = 0;
      var skipped = 0;
      var failed = 0;
      final restoredCoverWorks = <String>{};

      for (var i = 0; i < total; i++) {
        final raw = rawImages[i];
        if (raw is! Map) {
          failed++;
          onProgress?.call(i + 1, total);
          continue;
        }
        try {
          final img = FavoriteImage.fromJson(Map<String, dynamic>.from(raw));
          final entry = fileEntries[img.fileName];
          final bytes = entry?.readBytes();
          if (bytes == null || bytes.isEmpty) {
            failed++;
            onProgress?.call(i + 1, total);
            continue;
          }
          final mappedAlbums = [
            for (final oldId in img.albumIds)
              if (albumIdMap.containsKey(oldId)) albumIdMap[oldId]!,
          ];
          final outcome = await store.importFromArchive(
            template: img,
            bytes: bytes,
            mappedAlbumIds: mappedAlbums,
          );
          if (outcome.imported) imported++;
          if (outcome.upgraded) upgraded++;
          if (outcome.skipped) skipped++;

          if (restoredCoverWorks.add(img.workGroupKey)) {
            final coverName = FavoriteImageStore.workCoverFileName(
              img.workGroupKey,
            );
            final coverBytes = coverEntries[coverName]?.readBytes();
            if (coverBytes != null && coverBytes.isNotEmpty) {
              await store.saveWorkCoverBytes(img.workGroupKey, coverBytes);
            }
          }
        } catch (_) {
          failed++;
        }
        onProgress?.call(i + 1, total);
      }

      return FavoriteArchiveImportResult(
        imported: imported,
        upgraded: upgraded,
        skipped: skipped,
        failed: failed,
        albumsCreated: albumsCreated,
      );
    } finally {
      await inputStream.close();
    }
  }
}
