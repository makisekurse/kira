import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../download_manager.dart';
import '../json_helpers.dart';
import '../sr_disk_cache.dart';
import 'offline_transfer_models.dart';

/// 双设备离线漫画与超分缓存资源包（`.kirapack`）导出 / 检视 / 导入服务。
///
/// 采用 ZIP STORE（压缩等级 0）流式读写，避免对已压缩的 JPG/WebP 图片做无效重压，
/// 即使数 GB 的漫画与超分缓存也能低内存高速打包和解包。
class OfflinePackExportFile {
  final String path;
  final String fileName;
  final int sizeBytes;
  final DateTime modifiedAt;

  const OfflinePackExportFile({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
    required this.modifiedAt,
  });
}

class OfflinePackService {
  static const String fileExtension = '.kirapack';
  static const String exportDirName = 'kira_exports';

  final DownloadManager downloads;
  final SrDiskCache srCache;

  OfflinePackService({DownloadManager? downloads, SrDiskCache? srCache})
    : downloads = downloads ?? DownloadManager(),
      srCache = srCache ?? SrDiskCache.instance;

  /// 默认导出暂存目录（`<tmp>/kira_exports`）。
  static Future<Directory> defaultExportDirectory() async {
    final baseDir = await getTemporaryDirectory();
    return Directory(p.join(baseDir.path, exportDirName));
  }

  /// 生成默认的 `.kirapack` 导出文件路径（位于应用缓存目录下的 `kira_exports/`）。
  static Future<String> defaultExportPath({String? suggestedBaseName}) async {
    final exportDir = await defaultExportDirectory();
    await exportDir.create(recursive: true);
    final fileName = buildExportFileName(suggestedBaseName: suggestedBaseName);
    return p.join(exportDir.path, fileName);
  }

  /// 生成安全、长度受控（适配 Android/FAT/FUSE 255 字节上限）的 `.kirapack` 文件名。
  static String buildExportFileName({
    String? suggestedBaseName,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final stamp =
        '${ts.year}${ts.month.toString().padLeft(2, '0')}${ts.day.toString().padLeft(2, '0')}_'
        '${ts.hour.toString().padLeft(2, '0')}${ts.minute.toString().padLeft(2, '0')}${ts.second.toString().padLeft(2, '0')}';
    final rawName = (suggestedBaseName ?? '').trim();
    if (rawName.isEmpty) {
      return 'kira_pack_$stamp$fileExtension';
    }
    var safe = DownloadManager.safePathSegment(rawName)
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '_')
        .replaceAll(RegExp(r'^\.+'), '');
    safe = safe.trim();
    if (safe.isEmpty) {
      return 'kira_pack_$stamp$fileExtension';
    }
    final runes = safe.runes.toList(growable: false);
    if (runes.length > 40) {
      safe = String.fromCharCodes(runes.take(40)).trim();
    }
    return '${safe}_$stamp$fileExtension';
  }

  /// 列出默认导出目录中已生成的 `.kirapack` 资源包（按修改时间倒序），方便用完一键删除释放空间。
  static Future<List<OfflinePackExportFile>> listExportedPacks() async {
    try {
      final exportDir = await defaultExportDirectory();
      if (!await exportDir.exists()) return const [];
      final files = <OfflinePackExportFile>[];
      await for (final entity in exportDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.toLowerCase().endsWith(fileExtension)) continue;
        try {
          final stat = await entity.stat();
          files.add(
            OfflinePackExportFile(
              path: entity.path,
              fileName: name,
              sizeBytes: stat.size,
              modifiedAt: stat.modified,
            ),
          );
        } catch (_) {}
      }
      files.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      return files;
    } catch (_) {
      return const [];
    }
  }

  /// 删除单个已导出的 `.kirapack` 文件。
  static Future<bool> deleteExportedPack(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// 清空默认导出目录内的全部 `.kirapack` 暂存文件。
  static Future<int> clearExportedPacks() async {
    var deleted = 0;
    try {
      final exportDir = await defaultExportDirectory();
      if (!await exportDir.exists()) return 0;
      await for (final entity in exportDir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
            deleted++;
          } catch (_) {}
        }
      }
    } catch (_) {}
    return deleted;
  }

  /// 扫描当前设备所有可导出的漫画与章节（自动合并离线原图与超分磁盘缓存）。
  Future<List<OfflinePackComicOption>> loadExportableCatalog() async {
    await downloads.init();
    await srCache.ensureInitialized();

    final srInventory = await srCache.inspectInventory();
    final srComicByPathWord = <String, SrCacheComicEntry>{
      for (final c in srInventory.comics) c.comicPathWord: c,
    };

    final localComics = downloads.localComics();
    final localComicByPathWord = <String, LocalComicEntry>{
      for (final c in localComics) c.info.comic.pathWord: c,
    };

    final allPathWords = <String>{
      ...localComicByPathWord.keys,
      ...srComicByPathWord.keys,
    };

    final result = <OfflinePackComicOption>[];
    for (final pathWord in allPathWords) {
      final localEntry = localComicByPathWord[pathWord];
      final srComic = srComicByPathWord[pathWord];
      final comicName = (localEntry?.info.comic.name.trim().isNotEmpty ?? false)
          ? localEntry!.info.comic.name.trim()
          : (srComic?.comicName.trim().isNotEmpty ?? false)
          ? srComic!.comicName.trim()
          : pathWord;
      final coverPath = localEntry?.info.coverPath;

      final dlChapters = downloads.downloadedChapters(pathWord);
      final dlByUuid = <String, DownloadedChapterSummary>{
        for (final ch in dlChapters) ch.chapterUuid: ch,
      };
      final srByUuid = <String, SrCacheChapterEntry>{
        if (srComic != null)
          for (final ch in srComic.chapters) ch.chapterUuid: ch,
      };

      final orderedUuids = <String>[
        for (final ch in dlChapters) ch.chapterUuid,
        if (srComic != null)
          for (final ch in srComic.chapters)
            if (!dlByUuid.containsKey(ch.chapterUuid)) ch.chapterUuid,
      ];

      final chapterOptions = <OfflinePackChapterOption>[];
      for (final uuid in orderedUuids) {
        final dl = dlByUuid[uuid];
        final sr = srByUuid[uuid];
        var origCount = 0;
        var origBytes = 0;
        if (dl != null) {
          final stats = await _measureChapterOriginals(pathWord, uuid);
          origCount = stats.fileCount;
          origBytes = stats.bytes;
        }
        final hasOriginals = dl != null && origCount > 0;
        final hasSr = sr != null && sr.pageCount > 0;
        if (!hasOriginals && !hasSr) continue;

        final chapterName = (dl?.chapterName.trim().isNotEmpty ?? false)
            ? dl!.chapterName.trim()
            : (sr?.chapterName.trim().isNotEmpty ?? false)
            ? sr!.chapterName.trim()
            : uuid;

        chapterOptions.add(
          OfflinePackChapterOption(
            comicPathWord: pathWord,
            comicName: comicName,
            chapterUuid: uuid,
            chapterName: chapterName,
            downloadSummary: dl,
            hasOriginals: hasOriginals,
            originalFileCount: origCount,
            originalBytes: origBytes,
            hasSrCache: hasSr,
            srProfileIds: sr == null
                ? const []
                : [for (final pr in sr.profiles) pr.profileId],
            srPageCount: sr?.pageCount ?? 0,
            srBytes: sr?.bytes ?? 0,
          ),
        );
      }

      if (chapterOptions.isNotEmpty) {
        result.add(
          OfflinePackComicOption(
            comicPathWord: pathWord,
            comicName: comicName,
            coverPath: coverPath,
            chapters: chapterOptions,
          ),
        );
      }
    }

    result.sort((a, b) => b.totalBytes.compareTo(a.totalBytes));
    return result;
  }

  /// 将选中的章节（离线原图与/或超分磁盘缓存）流式打包为 `.kirapack` 文件。
  Future<OfflinePackExportResult> exportPack({
    required List<OfflinePackChapterOption> chapters,
    required String outputPath,
    bool includeOriginals = true,
    bool includeSrCache = true,
    void Function(OfflinePackProgress progress)? onProgress,
  }) async {
    if (chapters.isEmpty) {
      throw ArgumentError('请至少选择一个要导出的章节');
    }
    if (!includeOriginals && !includeSrCache) {
      throw ArgumentError('至少需要勾选「离线原图」或「超分缓存」中的一项');
    }

    await downloads.init();
    await srCache.ensureInitialized();

    // 按漫画分组，保持章节顺序。
    final grouped = <String, List<OfflinePackChapterOption>>{};
    for (final ch in chapters) {
      grouped.putIfAbsent(ch.comicPathWord, () => []).add(ch);
    }

    final totalFilesEst = chapters.fold<int>(
      0,
      (sum, c) =>
          sum +
          (includeOriginals ? c.originalFileCount + 1 : 0) +
          (includeSrCache ? c.srPageCount + c.srProfileIds.length : 0),
    );
    final totalBytesEst = chapters.fold<int>(
      0,
      (sum, c) =>
          sum +
          (includeOriginals ? c.originalBytes : 0) +
          (includeSrCache ? c.srBytes : 0),
    );

    final outFile = File(outputPath);
    await outFile.parent.create(recursive: true);
    final tmpPath = '$outputPath.tmp';
    final tmpFile = File(tmpPath);
    if (await tmpFile.exists()) {
      await tmpFile.delete();
    }

    var completedFiles = 0;
    var completedBytes = 0;
    final manifestComics = <OfflinePackManifestComic>[];

    final encoder = ZipFileEncoder();
    var encoderOpen = false;
    try {
      encoder.create(tmpPath, level: ZipFileEncoder.store);
      encoderOpen = true;

      for (final entry in grouped.entries) {
        final pathWord = entry.key;
        final selectedChapters = entry.value;
        final safeComic = DownloadManager.safePathSegment(pathWord);
        final comicName = selectedChapters.first.comicName;

        String? comicMetaEntry;
        String? coverEntry;
        String? coverFileName;

        if (includeOriginals && selectedChapters.any((ch) => ch.hasOriginals)) {
          final comicDir = downloads.comicDirectoryFor(pathWord);
          final comicMetaFile = File(p.join(comicDir.path, 'comic.json'));
          final localInfo = downloads.getLocalComicInfo(pathWord);
          final coverPath = localInfo?.coverPath;
          if (coverPath != null && coverPath.isNotEmpty) {
            final coverFile = File(coverPath);
            if (await coverFile.exists()) {
              coverFileName = p.basename(coverFile.path);
              coverEntry = 'downloads/$safeComic/$coverFileName';
              await encoder.addFile(
                coverFile,
                coverEntry,
                ZipFileEncoder.store,
              );
            }
          }
          if (await comicMetaFile.exists()) {
            final portableComicJson = await _buildPortableComicJson(
              comicMetaFile,
              coverFileName: coverFileName,
            );
            comicMetaEntry = 'downloads/$safeComic/comic.json';
            _addStringNoCompress(
              encoder,
              comicMetaEntry,
              jsonEncode(portableComicJson),
            );
          }
        }

        final manifestChapters = <OfflinePackManifestChapter>[];
        for (final ch in selectedChapters) {
          final safeChapter = DownloadManager.safePathSegment(ch.chapterUuid);
          String? origPrefix;
          var origCount = 0;
          var origBytes = 0;

          if (includeOriginals && ch.hasOriginals) {
            final chapterDir = downloads.chapterDirectoryFor(
              pathWord,
              ch.chapterUuid,
            );
            if (await chapterDir.exists()) {
              origPrefix = 'downloads/$safeComic/$safeChapter';
              final chapterMetaFile = File(
                p.join(chapterDir.path, 'chapter.json'),
              );
              if (await chapterMetaFile.exists()) {
                final portableChapter = await _buildPortableChapterJson(
                  chapterMetaFile,
                );
                _addStringNoCompress(
                  encoder,
                  '$origPrefix/chapter.json',
                  jsonEncode(portableChapter),
                );
                completedFiles++;
              }

              await for (final entity in chapterDir.list(followLinks: false)) {
                if (entity is! File) continue;
                final name = p.basename(entity.path);
                if (name == 'chapter.json' || name.endsWith('.tmp')) continue;
                final len = await _safeLength(entity);
                await encoder.addFile(
                  entity,
                  '$origPrefix/$name',
                  ZipFileEncoder.store,
                );
                origCount++;
                origBytes += len;
                completedFiles++;
                completedBytes += len;
                onProgress?.call(
                  OfflinePackProgress(
                    stage: 'packing',
                    completedFiles: completedFiles,
                    totalFiles: totalFilesEst,
                    completedBytes: completedBytes,
                    totalBytes: totalBytesEst,
                    currentLabel: '$comicName · ${ch.chapterName}',
                  ),
                );
                await Future<void>.delayed(Duration.zero);
              }
            }
          }

          String? srPrefix;
          final srProfiles = <String>[];
          var srPageCount = 0;
          var srBytes = 0;

          if (includeSrCache && ch.hasSrCache) {
            final srChapterPath = srCache.chapterDirPathSync(
              pathWord,
              ch.chapterUuid,
            );
            if (srChapterPath != null) {
              final srChapterDir = Directory(srChapterPath);
              if (await srChapterDir.exists()) {
                final srSafeComic = SrDiskCache.safeSegment(pathWord);
                final srSafeChapter = SrDiskCache.safeSegment(ch.chapterUuid);
                srPrefix = 'sr_cache/$srSafeComic/$srSafeChapter';

                await for (final profileEntity in srChapterDir.list(
                  followLinks: false,
                )) {
                  if (profileEntity is! Directory) continue;
                  final profileSeg = p.basename(profileEntity.path);
                  final profileId = await _readSrProfileId(
                    profileEntity,
                    fallback: profileSeg,
                  );
                  var profilePages = 0;

                  await for (final fileEntity in profileEntity.list(
                    followLinks: false,
                  )) {
                    if (fileEntity is! File) continue;
                    final fileName = p.basename(fileEntity.path);
                    final isMeta = fileName == '_meta.json';
                    final isPage = SrDiskCache.isCachedPageFileName(fileName);
                    if (!isMeta && !isPage) continue;
                    final len = await _safeLength(fileEntity);
                    await encoder.addFile(
                      fileEntity,
                      '$srPrefix/$profileSeg/$fileName',
                      ZipFileEncoder.store,
                    );
                    if (isPage) {
                      profilePages++;
                      srPageCount++;
                      srBytes += len;
                    }
                    completedFiles++;
                    completedBytes += len;
                    onProgress?.call(
                      OfflinePackProgress(
                        stage: 'packing',
                        completedFiles: completedFiles,
                        totalFiles: totalFilesEst,
                        completedBytes: completedBytes,
                        totalBytes: totalBytesEst,
                        currentLabel: '$comicName · ${ch.chapterName}（超分）',
                      ),
                    );
                    await Future<void>.delayed(Duration.zero);
                  }

                  if (profilePages > 0) {
                    srProfiles.add(profileId);
                  }
                }
                if (srPageCount == 0) {
                  srPrefix = null;
                }
              }
            }
          }

          if (origPrefix != null || srPrefix != null) {
            manifestChapters.add(
              OfflinePackManifestChapter(
                chapterUuid: ch.chapterUuid,
                chapterName: ch.chapterName,
                safeSegment: safeChapter,
                summary: origPrefix != null ? ch.downloadSummary : null,
                originalDirPrefix: origPrefix,
                originalFileCount: origCount,
                originalBytes: origBytes,
                srDirPrefix: srPrefix,
                srProfiles: srProfiles,
                srPageCount: srPageCount,
                srBytes: srBytes,
              ),
            );
          }
        }

        if (manifestChapters.isNotEmpty) {
          manifestComics.add(
            OfflinePackManifestComic(
              pathWord: pathWord,
              comicName: comicName,
              safeSegment: safeComic,
              comicMetaEntry: comicMetaEntry,
              coverEntry: coverEntry,
              coverFileName: coverFileName,
              chapters: manifestChapters,
            ),
          );
        }
      }

      if (manifestComics.isEmpty) {
        throw StateError('所选章节没有可导出的原图或超分缓存文件');
      }

      final manifest = OfflinePackManifest(
        formatVersion: OfflinePackManifest.currentFormatVersion,
        createdAt: DateTime.now(),
        sourcePlatform: Platform.operatingSystem,
        includesOriginals: manifestComics.any(
          (c) => c.chapters.any((ch) => ch.originalDirPrefix != null),
        ),
        includesSrCache: manifestComics.any(
          (c) => c.chapters.any((ch) => ch.srDirPrefix != null),
        ),
        comics: manifestComics,
      );

      _addStringNoCompress(
        encoder,
        OfflinePackManifest.manifestEntryName,
        jsonEncode(manifest.toJson()),
      );

      await encoder.close();
      encoderOpen = false;

      if (await outFile.exists()) {
        await outFile.delete();
      }
      try {
        await tmpFile.rename(outputPath);
      } on FileSystemException {
        await tmpFile.copy(outputPath);
        try {
          if (await tmpFile.exists()) await tmpFile.delete();
        } catch (_) {}
      }
      final finalSize = await _safeLength(outFile);
      return OfflinePackExportResult(
        outputPath: outputPath,
        manifest: manifest,
        fileSizeBytes: finalSize,
      );
    } catch (_) {
      if (encoderOpen) {
        try {
          await encoder.close();
        } catch (_) {}
      }
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      rethrow;
    }
  }

  /// 快速检视 `.kirapack` 内部清单（只读取 ZIP 中央目录与 `pack_manifest.json`，几乎零内存开销）。
  Future<OfflinePackManifest> inspectPack(String packPath) async {
    final file = File(packPath);
    if (!await file.exists()) {
      throw FileSystemException('找不到资源包文件', packPath);
    }
    final input = InputFileStream(packPath);
    Archive? archive;
    try {
      archive = ZipDecoder().decodeStream(input);
      final manifestEntry = archive.find(OfflinePackManifest.manifestEntryName);
      if (manifestEntry == null) {
        throw const FormatException('无效的 .kirapack 资源包：缺少 pack_manifest.json');
      }
      final bytes = manifestEntry.readBytes();
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('资源包清单为空');
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        throw const FormatException('资源包清单格式异常');
      }
      return OfflinePackManifest.fromJson(
        Map<String, dynamic>.from(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        ),
      );
    } finally {
      if (archive != null) {
        await archive.clear();
      }
      await input.close();
    }
  }

  /// 将 `.kirapack` 资源包流式导入当前设备，自动重写路径并合并漫画清单与超分缓存索引。
  Future<OfflinePackImportResult> importPack({
    required String packPath,
    OfflinePackConflictPolicy conflictPolicy =
        OfflinePackConflictPolicy.skipExisting,
    bool importOriginals = true,
    bool importSrCache = true,
    void Function(OfflinePackProgress progress)? onProgress,
  }) async {
    final file = File(packPath);
    if (!await file.exists()) {
      throw FileSystemException('找不到资源包文件', packPath);
    }
    await downloads.init();
    final srRoot = await srCache.ensureInitialized();
    final overwrite = conflictPolicy == OfflinePackConflictPolicy.overwrite;

    final input = InputFileStream(packPath);
    Archive? archive;
    try {
      archive = ZipDecoder().decodeStream(input);
      final manifestEntry = archive.find(OfflinePackManifest.manifestEntryName);
      if (manifestEntry == null) {
        throw const FormatException('无效的 .kirapack 资源包：缺少 pack_manifest.json');
      }
      final manifestBytes = manifestEntry.readBytes();
      if (manifestBytes == null || manifestBytes.isEmpty) {
        throw const FormatException('资源包清单为空');
      }
      final manifestRaw = jsonDecode(utf8.decode(manifestBytes));
      if (manifestRaw is! Map) {
        throw const FormatException('资源包清单格式异常');
      }
      final manifest = OfflinePackManifest.fromJson(
        Map<String, dynamic>.from(
          manifestRaw.map((k, v) => MapEntry(k.toString(), v)),
        ),
      );

      final entryByPath = <String, ArchiveFile>{};
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final normalized = _normalizeArchivePath(entry.name);
        if (normalized == null) continue;
        entryByPath[normalized] = entry;
      }

      final totalBytesEst =
          (importOriginals ? manifest.totalOriginalBytes : 0) +
          (importSrCache ? manifest.totalSrBytes : 0);
      final totalFilesEst = entryByPath.length;
      var completedFiles = 0;
      var completedBytes = 0;

      final touchedComics = <String>{};
      var importedOrigChapters = 0;
      var skippedOrigChapters = 0;
      var importedSrChapters = 0;
      var skippedSrChapters = 0;
      var importedSrPages = 0;
      var importedSrBytes = 0;

      for (final comic in manifest.comics) {
        if (comic.pathWord.isEmpty) continue;

        if (importOriginals) {
          final targetComicDir = downloads.comicDirectoryFor(comic.pathWord);
          String? targetCoverPath;

          final coverEntryName = comic.coverEntry == null
              ? null
              : _normalizeArchivePath(comic.coverEntry!);
          final coverFileName = comic.coverFileName;
          if (coverEntryName != null &&
              coverFileName != null &&
              _isSafeFileName(coverFileName)) {
            final coverEntry = entryByPath[coverEntryName];
            if (coverEntry != null) {
              await targetComicDir.create(recursive: true);
              final destCover = _safeChildPath(targetComicDir, coverFileName);
              final coverFile = File(destCover);
              if (overwrite || !await coverFile.exists()) {
                await _extractArchiveFile(coverEntry, destCover);
              }
              if (await coverFile.exists()) {
                targetCoverPath = destCover;
              }
            }
          }

          LocalComicInfo? comicInfo;
          final comicMetaName = comic.comicMetaEntry == null
              ? null
              : _normalizeArchivePath(comic.comicMetaEntry!);
          if (comicMetaName != null) {
            final metaEntry = entryByPath[comicMetaName];
            if (metaEntry != null) {
              comicInfo = _parseImportedComicInfo(
                metaEntry,
                pathWord: comic.pathWord,
                comicName: comic.comicName,
                targetCoverPath: targetCoverPath,
              );
            }
          }

          final chaptersToRegister = <DownloadedChapterSummary>[];
          for (final ch in comic.chapters) {
            final origPrefixRaw = ch.originalDirPrefix;
            if (origPrefixRaw == null) continue;
            final origPrefix = _normalizeArchivePath(origPrefixRaw);
            if (origPrefix == null) continue;

            if (!overwrite &&
                downloads.isDownloaded(comic.pathWord, ch.chapterUuid)) {
              skippedOrigChapters++;
              continue;
            }

            final targetChapterDir = downloads.chapterDirectoryFor(
              comic.pathWord,
              ch.chapterUuid,
            );
            await targetChapterDir.create(recursive: true);

            final chapterPrefixSlash = '$origPrefix/';
            ArchiveFile? chapterMetaEntry;
            var extractedPages = 0;

            for (final kv in entryByPath.entries) {
              if (!kv.key.startsWith(chapterPrefixSlash)) continue;
              final rel = kv.key.substring(chapterPrefixSlash.length);
              if (rel.contains('/') || !_isSafeFileName(rel)) continue;
              if (rel == 'chapter.json') {
                chapterMetaEntry = kv.value;
                continue;
              }
              final destPath = _safeChildPath(targetChapterDir, rel);
              await _extractArchiveFile(kv.value, destPath);
              extractedPages++;
              completedFiles++;
              completedBytes += kv.value.size;
              onProgress?.call(
                OfflinePackProgress(
                  stage: 'importing',
                  completedFiles: completedFiles,
                  totalFiles: totalFilesEst,
                  completedBytes: completedBytes,
                  totalBytes: totalBytesEst,
                  currentLabel: '${comic.comicName} · ${ch.chapterName}',
                ),
              );
              await Future<void>.delayed(Duration.zero);
            }

            if (chapterMetaEntry != null) {
              final rewritten = _rewriteImportedChapterJson(
                chapterMetaEntry,
                targetChapterDir: targetChapterDir,
              );
              final destMeta = _safeChildPath(targetChapterDir, 'chapter.json');
              await File(destMeta).writeAsString(jsonEncode(rewritten));
            }

            if (extractedPages > 0 || chapterMetaEntry != null) {
              final summary =
                  ch.summary ??
                  DownloadedChapterSummary(
                    chapterUuid: ch.chapterUuid,
                    chapterName: ch.chapterName,
                    pageCount: extractedPages,
                    savedAt: DateTime.now(),
                  );
              chaptersToRegister.add(summary);
              importedOrigChapters++;
              touchedComics.add(comic.pathWord);
            }
          }

          if (chaptersToRegister.isNotEmpty) {
            await downloads.registerImportedComicAndChapters(
              pathWord: comic.pathWord,
              comicInfo:
                  comicInfo ??
                  LocalComicInfo.fallback(
                    comic.pathWord,
                    updatedAt: DateTime.now(),
                  ),
              chapters: chaptersToRegister,
              overwriteExisting: overwrite,
            );
          }
        }

        if (importSrCache && srRoot != null) {
          final comicSrPath = srCache.comicDirPathSync(comic.pathWord);
          if (comicSrPath != null &&
              comic.chapters.any((ch) => ch.srDirPrefix != null)) {
            final comicSrDir = Directory(comicSrPath);
            await comicSrDir.create(recursive: true);
            final comicSrMeta = File(p.join(comicSrDir.path, '_meta.json'));
            if (overwrite || !await comicSrMeta.exists()) {
              await comicSrMeta.writeAsString(
                jsonEncode({
                  'comicPathWord': comic.pathWord,
                  'comicName': comic.comicName,
                }),
              );
            }
          }
          for (final ch in comic.chapters) {
            final srPrefixRaw = ch.srDirPrefix;
            if (srPrefixRaw == null) continue;
            final srPrefix = _normalizeArchivePath(srPrefixRaw);
            if (srPrefix == null) continue;

            final chapterSrPath = srCache.chapterDirPathSync(
              comic.pathWord,
              ch.chapterUuid,
            );
            if (chapterSrPath != null) {
              await Directory(chapterSrPath).create(recursive: true);
            }

            final srPrefixSlash = '$srPrefix/';
            final byProfileSeg = <String, Map<String, ArchiveFile>>{};
            for (final kv in entryByPath.entries) {
              if (!kv.key.startsWith(srPrefixSlash)) continue;
              final rel = kv.key.substring(srPrefixSlash.length);
              final slashIdx = rel.indexOf('/');
              if (slashIdx <= 0) continue;
              final profileSeg = rel.substring(0, slashIdx);
              final fileName = rel.substring(slashIdx + 1);
              if (fileName.contains('/') ||
                  !_isSafeFileName(profileSeg) ||
                  !_isSafeFileName(fileName)) {
                continue;
              }
              byProfileSeg.putIfAbsent(profileSeg, () => {})[fileName] =
                  kv.value;
            }

            if (byProfileSeg.isEmpty) continue;

            var chapterWroteAny = false;
            var chapterSkippedAny = false;
            final srRootDir = Directory(srRoot);

            for (final profileEntry in byProfileSeg.entries) {
              final profileSeg = profileEntry.key;
              final filesMap = profileEntry.value;
              final metaArchiveFile = filesMap['_meta.json'];
              final resolvedProfileId = _extractProfileIdFromArchiveMeta(
                metaArchiveFile,
                fallback: profileSeg,
              );
              final targetProfilePath = srCache.profileDirPathSync(
                comic.pathWord,
                ch.chapterUuid,
                resolvedProfileId,
              );
              if (targetProfilePath == null) continue;
              final targetProfileDir = Directory(targetProfilePath);
              if (!p.isWithin(
                p.normalize(p.absolute(srRootDir.path)),
                p.normalize(p.absolute(targetProfileDir.path)),
              )) {
                continue;
              }
              await targetProfileDir.create(recursive: true);

              for (final fileKv in filesMap.entries) {
                final fileName = fileKv.key;
                final af = fileKv.value;
                if (fileName == '_meta.json') continue;
                final pageIdx = SrDiskCache.parseCachedPageIndex(fileName);
                if (pageIdx == null) continue;

                final existingForPage = _findExistingSrPageFiles(
                  targetProfileDir,
                  pageIdx,
                );
                if (!overwrite && existingForPage.isNotEmpty) {
                  chapterSkippedAny = true;
                  continue;
                }
                if (overwrite) {
                  for (final oldFile in existingForPage) {
                    try {
                      if (await oldFile.exists()) await oldFile.delete();
                    } catch (_) {}
                  }
                }

                final destPath = _safeChildPath(targetProfileDir, fileName);
                await _extractArchiveFile(af, destPath);
                chapterWroteAny = true;
                importedSrPages++;
                importedSrBytes += af.size;
                completedFiles++;
                completedBytes += af.size;
                onProgress?.call(
                  OfflinePackProgress(
                    stage: 'importing',
                    completedFiles: completedFiles,
                    totalFiles: totalFilesEst,
                    completedBytes: completedBytes,
                    totalBytes: totalBytesEst,
                    currentLabel: '${comic.comicName} · ${ch.chapterName}（超分）',
                  ),
                );
                await Future<void>.delayed(Duration.zero);
              }

              if (metaArchiveFile != null) {
                final metaDest = _safeChildPath(targetProfileDir, '_meta.json');
                if (overwrite || !await File(metaDest).exists()) {
                  await _extractArchiveFile(metaArchiveFile, metaDest);
                }
              }
            }

            if (chapterWroteAny || chapterSkippedAny) {
              await srCache.markChapterImported(
                comicPathWord: comic.pathWord,
                comicName: comic.comicName,
                chapterUuid: ch.chapterUuid,
                chapterName: ch.chapterName,
                totalPages: ch.summary?.pageCount,
              );
            }

            if (chapterWroteAny) {
              importedSrChapters++;
              touchedComics.add(comic.pathWord);
            } else if (chapterSkippedAny) {
              skippedSrChapters++;
            }
          }
        }
      }

      if (importSrCache && importedSrPages > 0) {
        srCache.invalidateAllIndices();
      }

      return OfflinePackImportResult(
        importedComics: touchedComics.length,
        importedOriginalChapters: importedOrigChapters,
        skippedOriginalChapters: skippedOrigChapters,
        importedSrChapters: importedSrChapters,
        skippedSrChapters: skippedSrChapters,
        importedSrPages: importedSrPages,
        importedSrBytes: importedSrBytes,
      );
    } finally {
      if (archive != null) {
        await archive.clear();
      }
      await input.close();
    }
  }

  // ── 内部工具方法 ──────────────────────────────────────────────────────────

  Future<({int fileCount, int bytes})> _measureChapterOriginals(
    String pathWord,
    String chapterUuid,
  ) async {
    final dir = downloads.chapterDirectoryFor(pathWord, chapterUuid);
    if (!await dir.exists()) return (fileCount: 0, bytes: 0);
    var count = 0;
    var bytes = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name == 'chapter.json' || name.endsWith('.tmp')) continue;
      count++;
      bytes += await _safeLength(entity);
    }
    return (fileCount: count, bytes: bytes);
  }

  Future<int> _safeLength(File file) async {
    try {
      return await file.length();
    } catch (_) {
      return 0;
    }
  }

  void _addStringNoCompress(
    ZipFileEncoder encoder,
    String archivePath,
    String content,
  ) {
    final bytes = utf8.encode(content);
    final af = ArchiveFile.noCompress(archivePath, bytes.length, bytes);
    encoder.addArchiveFile(af);
  }

  Future<Map<String, dynamic>> _buildPortableComicJson(
    File comicMetaFile, {
    required String? coverFileName,
  }) async {
    final raw = jsonDecode(await comicMetaFile.readAsString());
    if (raw is! Map) return <String, dynamic>{};
    final map = Map<String, dynamic>.from(
      raw.map((k, v) => MapEntry(k.toString(), v)),
    );
    if (coverFileName != null && coverFileName.isNotEmpty) {
      map['cover_path'] = coverFileName;
      final comicRaw = jsonMap(map, 'comic');
      if (comicRaw != null) {
        comicRaw['cover'] = coverFileName;
        map['comic'] = comicRaw;
      }
    } else {
      map['cover_path'] = null;
    }
    return map;
  }

  Future<Map<String, dynamic>> _buildPortableChapterJson(
    File chapterMetaFile,
  ) async {
    final raw = jsonDecode(await chapterMetaFile.readAsString());
    if (raw is! Map) return <String, dynamic>{};
    final map = Map<String, dynamic>.from(
      raw.map((k, v) => MapEntry(k.toString(), v)),
    );
    final contents = jsonList(map, 'contents').map((item) {
      final s = item?.toString() ?? '';
      if (s.isEmpty) return '';
      return p.basename(s.replaceAll('\\', '/'));
    }).toList();
    map['contents'] = contents;
    return map;
  }

  Future<String> _readSrProfileId(
    Directory profileDir, {
    required String fallback,
  }) async {
    final metaFile = File(p.join(profileDir.path, '_meta.json'));
    if (await metaFile.exists()) {
      try {
        final raw = jsonDecode(await metaFile.readAsString());
        if (raw is Map) {
          final id = raw['profileId']?.toString().trim();
          if (id != null && id.isNotEmpty) return id;
        }
      } catch (_) {}
    }
    return fallback;
  }

  String _extractProfileIdFromArchiveMeta(
    ArchiveFile? metaEntry, {
    required String fallback,
  }) {
    if (metaEntry == null) return fallback;
    try {
      final bytes = metaEntry.readBytes();
      if (bytes == null || bytes.isEmpty) return fallback;
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is Map) {
        final id = raw['profileId']?.toString().trim();
        if (id != null && id.isNotEmpty) return id;
      }
    } catch (_) {}
    return fallback;
  }

  LocalComicInfo? _parseImportedComicInfo(
    ArchiveFile metaEntry, {
    required String pathWord,
    required String comicName,
    required String? targetCoverPath,
  }) {
    try {
      final bytes = metaEntry.readBytes();
      if (bytes == null || bytes.isEmpty) return null;
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map) return null;
      final map = Map<String, dynamic>.from(
        raw.map((k, v) => MapEntry(k.toString(), v)),
      );
      map['cover_path'] = targetCoverPath;
      final comicRaw = jsonMap(map, 'comic');
      if (comicRaw != null) {
        comicRaw['cover'] = targetCoverPath ?? '';
        map['comic'] = comicRaw;
      }
      return LocalComicInfo.fromJson(map);
    } catch (_) {
      return LocalComicInfo.fallback(pathWord, updatedAt: DateTime.now());
    }
  }

  Map<String, dynamic> _rewriteImportedChapterJson(
    ArchiveFile metaEntry, {
    required Directory targetChapterDir,
  }) {
    final bytes = metaEntry.readBytes();
    if (bytes == null || bytes.isEmpty) return <String, dynamic>{};
    final raw = jsonDecode(utf8.decode(bytes));
    if (raw is! Map) return <String, dynamic>{};
    final map = Map<String, dynamic>.from(
      raw.map((k, v) => MapEntry(k.toString(), v)),
    );
    final contents = jsonList(map, 'contents').map((item) {
      final s = item?.toString() ?? '';
      if (s.isEmpty) return '';
      final fileName = p.basename(s.replaceAll('\\', '/'));
      if (!_isSafeFileName(fileName)) return '';
      return _safeChildPath(targetChapterDir, fileName);
    }).toList();
    map['contents'] = contents;
    return map;
  }

  List<File> _findExistingSrPageFiles(Directory profileDir, int pageIndex) {
    final matches = <File>[];
    for (final ext in const ['jpg', 'webp', 'jpeg']) {
      final f = File(p.join(profileDir.path, '$pageIndex.$ext'));
      if (f.existsSync()) {
        matches.add(f);
      }
    }
    return matches;
  }

  Future<void> _extractArchiveFile(ArchiveFile entry, String destPath) async {
    final out = OutputFileStream(destPath);
    try {
      entry.writeContent(out);
    } finally {
      await out.close();
    }
  }

  static String? _normalizeArchivePath(String raw) {
    if (raw.isEmpty || raw.contains('\u0000') || raw.contains('\\')) {
      return null;
    }
    var trimmed = raw;
    while (trimmed.startsWith('/')) {
      return null;
    }
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty) return null;
    final parts = trimmed.split('/');
    for (final seg in parts) {
      if (seg.isEmpty || seg == '.' || seg == '..') return null;
    }
    return parts.join('/');
  }

  static bool _isSafeFileName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains('/') &&
      !name.contains('\\') &&
      !name.contains('\u0000');

  static String _safeChildPath(Directory parent, String fileName) {
    if (!_isSafeFileName(fileName)) {
      throw FormatException('非法文件名：$fileName');
    }
    final parentAbs = p.normalize(p.absolute(parent.path));
    final childAbs = p.normalize(p.join(parentAbs, fileName));
    if (!p.isWithin(parentAbs, childAbs)) {
      throw FormatException('非法路径穿越：$fileName');
    }
    return childAbs;
  }
}
