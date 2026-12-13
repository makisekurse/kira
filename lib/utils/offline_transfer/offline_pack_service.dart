import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app_logger.dart';
import '../download_manager.dart';
import '../json_helpers.dart';
import '../sr_disk_cache.dart';
import 'offline_transfer_models.dart';

/// 双设备离线漫画与超分缓存资源包（`.kirapack`）导出 / 检视 / 导入服务。
///
/// 采用 ZIP STORE（压缩等级 0）流式读写，避免对已压缩的 JPG/WebP 图片做无效重压，
/// 即使数 GB 的漫画与超分缓存也能低内存高速打包和解包；重度 ZIP 打包/检视/解包
/// 全部下沉至后台 Isolate 执行，避免阻塞 UI 主线程。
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
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_pack.list_exported',
        ),
      );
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
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_pack.delete_exported',
        ),
      );
    }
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
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'offline_pack.clear_exported',
        ),
      );
    }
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

    // 收集全部已下载章节目录，一次性放入后台 Isolate 统计体积，避免主线程上万次异步系统调用。
    final chapterDirsToMeasure = <(String, String), String>{};
    for (final pathWord in allPathWords) {
      for (final ch in downloads.downloadedChapters(pathWord)) {
        chapterDirsToMeasure[(pathWord, ch.chapterUuid)] = downloads
            .chapterDirectoryFor(pathWord, ch.chapterUuid)
            .path;
      }
    }
    final measuredOriginals = chapterDirsToMeasure.isEmpty
        ? const <(String, String), ({int fileCount, int bytes})>{}
        : await Isolate.run(() => _measureChaptersSync(chapterDirsToMeasure));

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
        final stats = dl != null ? measuredOriginals[(pathWord, uuid)] : null;
        final origCount = stats?.fileCount ?? 0;
        final origBytes = stats?.bytes ?? 0;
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

  /// 将选中的章节（离线原图与/或超分磁盘缓存）于后台 Isolate 流式打包为 `.kirapack` 文件。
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

    final comicPlans = <Map<String, Object?>>[];
    for (final entry in grouped.entries) {
      final pathWord = entry.key;
      final selectedChapters = entry.value;
      final safeComic = DownloadManager.safePathSegment(pathWord);
      final comicName = selectedChapters.first.comicName;
      final comicDir = downloads.comicDirectoryFor(pathWord);
      final localInfo = downloads.getLocalComicInfo(pathWord);
      comicPlans.add(<String, Object?>{
        'pathWord': pathWord,
        'comicName': comicName,
        'safeComic': safeComic,
        'comicDirPath': comicDir.path,
        'coverPath': localInfo?.coverPath,
        'srSafeComic': SrDiskCache.safeSegment(pathWord),
        'chapters': <Map<String, Object?>>[
          for (final ch in selectedChapters)
            <String, Object?>{
              'chapterUuid': ch.chapterUuid,
              'chapterName': ch.chapterName,
              'safeChapter': DownloadManager.safePathSegment(ch.chapterUuid),
              'srSafeChapter': SrDiskCache.safeSegment(ch.chapterUuid),
              'summaryJson': ch.downloadSummary?.toJson(),
              'hasOriginals': ch.hasOriginals,
              'chapterDirPath': downloads
                  .chapterDirectoryFor(pathWord, ch.chapterUuid)
                  .path,
              'hasSrCache': ch.hasSrCache,
              'srChapterPath': srCache.chapterDirPathSync(
                pathWord,
                ch.chapterUuid,
              ),
            },
        ],
      });
    }

    final response = await _runIsolateTask(
      _exportPackWorkerEntry,
      <String, Object?>{
        'outputPath': outputPath,
        'includeOriginals': includeOriginals,
        'includeSrCache': includeSrCache,
        'totalFilesEst': totalFilesEst,
        'totalBytesEst': totalBytesEst,
        'sourcePlatform': Platform.operatingSystem,
        'comics': comicPlans,
      },
      debugName: 'kira-pack-export',
      onProgress: onProgress,
    );

    final manifestJson = Map<String, dynamic>.from(
      response['manifestJson'] as Map,
    );
    final finalSize = response['fileSizeBytes'] as int;
    return OfflinePackExportResult(
      outputPath: outputPath,
      manifest: OfflinePackManifest.fromJson(manifestJson),
      fileSizeBytes: finalSize,
    );
  }

  /// 快速检视 `.kirapack` 内部清单（在后台 Isolate 只读取 ZIP 中央目录与 `pack_manifest.json`）。
  Future<OfflinePackManifest> inspectPack(String packPath) async {
    final file = File(packPath);
    if (!await file.exists()) {
      throw FileSystemException('找不到资源包文件', packPath);
    }
    final manifestJson = await Isolate.run(() => _inspectPackSync(packPath));
    return OfflinePackManifest.fromJson(manifestJson);
  }

  /// 将 `.kirapack` 资源包于后台 Isolate 流式解包并导入当前设备，主线程只负责注册元数据与驱逐旧纹理。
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
    final downloadsRootPath = downloads.comicDirectoryFor('_').parent.path;
    final existingDownloadedScopes = downloads
        .allDownloadedChapterScopeKeys()
        .toList(growable: false);

    final response = await _runIsolateTask(
      _importPackWorkerEntry,
      <String, Object?>{
        'packPath': packPath,
        'overwrite': overwrite,
        'importOriginals': importOriginals,
        'importSrCache': importSrCache,
        'downloadsRootPath': downloadsRootPath,
        'srRoot': srRoot,
        'existingDownloadedScopes': existingDownloadedScopes,
      },
      debugName: 'kira-pack-import',
      onProgress: onProgress,
    );

    // 1. 在主线程原子登记离线下载漫画元数据与章节清单（每部漫画写一次）。
    final origRegistrations = (response['origRegistrations'] as List<dynamic>)
        .cast<Map<String, Object?>>();
    for (final reg in origRegistrations) {
      final pathWord = reg['pathWord'] as String;
      final comicInfoRaw = reg['comicInfoJson'] as Map<String, dynamic>?;
      final comicInfo = comicInfoRaw != null
          ? LocalComicInfo.fromJson(comicInfoRaw)
          : LocalComicInfo.fallback(pathWord, updatedAt: DateTime.now());
      final chaptersRaw = (reg['chapters'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final summaries = [
        for (final chJson in chaptersRaw)
          DownloadedChapterSummary.fromJson(chJson),
      ];
      if (summaries.isNotEmpty) {
        await downloads.registerImportedComicAndChapters(
          pathWord: pathWord,
          comicInfo: comicInfo,
          chapters: summaries,
          overwriteExisting: overwrite,
        );
      }
    }

    // 2. 驱逐被覆盖的旧超分图纹理，避免 ImageCache 继续命中陈旧图片。
    final overwrittenSrPaths = (response['overwrittenSrPaths'] as List<dynamic>)
        .cast<String>();
    for (final path in overwrittenSrPaths) {
      SrDiskCache.evictFileFromImageCache(File(path));
    }

    // 3. 标记导入的超分章节元数据并失效内存索引。
    final srMarks = (response['srMarks'] as List<dynamic>)
        .cast<Map<String, Object?>>();
    for (final mark in srMarks) {
      await srCache.markChapterImported(
        comicPathWord: mark['comicPathWord'] as String,
        comicName: mark['comicName'] as String?,
        chapterUuid: mark['chapterUuid'] as String,
        chapterName: mark['chapterName'] as String?,
        totalPages: mark['totalPages'] as int?,
      );
    }

    final importedSrPages = response['importedSrPages'] as int;
    if (importSrCache && importedSrPages > 0) {
      srCache.invalidateAllIndices();
    }

    return OfflinePackImportResult(
      importedComics: response['importedComics'] as int,
      importedOriginalChapters: response['importedOriginalChapters'] as int,
      skippedOriginalChapters: response['skippedOriginalChapters'] as int,
      importedSrChapters: response['importedSrChapters'] as int,
      skippedSrChapters: response['skippedSrChapters'] as int,
      importedSrPages: importedSrPages,
      importedSrBytes: response['importedSrBytes'] as int,
    );
  }

  Future<Map<String, Object?>> _runIsolateTask(
    void Function(Map<String, Object?>) entryPoint,
    Map<String, Object?> payload, {
    required String debugName,
    void Function(OfflinePackProgress progress)? onProgress,
  }) async {
    final port = ReceivePort();
    final completer = Completer<Map<String, Object?>>();
    final sub = port.listen((dynamic message) {
      if (message is! Map) return;
      final type = message['type'] as String?;
      if (type == 'progress') {
        onProgress?.call(
          OfflinePackProgress(
            stage: message['stage'] as String,
            completedFiles: message['completedFiles'] as int,
            totalFiles: message['totalFiles'] as int,
            completedBytes: message['completedBytes'] as int,
            totalBytes: message['totalBytes'] as int,
            currentLabel: message['currentLabel'] as String? ?? '',
          ),
        );
        return;
      }
      if (type == 'done') {
        if (!completer.isCompleted) {
          completer.complete(message.cast<String, Object?>());
        }
        return;
      }
      if (type == 'error') {
        if (!completer.isCompleted) {
          final kind = message['kind'] as String? ?? 'error';
          final msg = message['message'] as String? ?? '资源包处理失败';
          final path = message['path'] as String? ?? '';
          final Object err = switch (kind) {
            'FormatException' => FormatException(msg),
            'FileSystemException' => FileSystemException(msg, path),
            'StateError' => StateError(msg),
            'ArgumentError' => ArgumentError(msg),
            _ => StateError(msg),
          };
          completer.completeError(err);
        }
      }
    });

    try {
      await Isolate.spawn(entryPoint, <String, Object?>{
        ...payload,
        'replyPort': port.sendPort,
      }, debugName: debugName);
      return await completer.future;
    } finally {
      await sub.cancel();
      port.close();
    }
  }

  // ── 内部工具方法 ──────────────────────────────────────────────────────────

  static Map<(String, String), ({int fileCount, int bytes})>
  _measureChaptersSync(Map<(String, String), String> dirs) {
    final result = <(String, String), ({int fileCount, int bytes})>{};
    for (final entry in dirs.entries) {
      final dir = Directory(entry.value);
      if (!dir.existsSync()) {
        result[entry.key] = (fileCount: 0, bytes: 0);
        continue;
      }
      var count = 0;
      var bytes = 0;
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (name == 'chapter.json' || name.endsWith('.tmp')) continue;
          count++;
          try {
            bytes += entity.lengthSync();
          } catch (_) {}
        }
      } catch (_) {}
      result[entry.key] = (fileCount: count, bytes: bytes);
    }
    return result;
  }
}

// ── 后台 Isolate 纯函数与 Worker ────────────────────────────────────────────

Map<String, dynamic> _inspectPackSync(String packPath) {
  final file = File(packPath);
  if (!file.existsSync()) {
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
    return Map<String, dynamic>.from(
      decoded.map((k, v) => MapEntry(k.toString(), v)),
    );
  } finally {
    archive?.clearSync();
    input.closeSync();
  }
}

void _sendWorkerError(SendPort replyPort, Object error) {
  final kind = switch (error) {
    FormatException() => 'FormatException',
    FileSystemException() => 'FileSystemException',
    StateError() => 'StateError',
    ArgumentError() => 'ArgumentError',
    _ => 'error',
  };
  final message = switch (error) {
    FormatException(:final message) => message,
    FileSystemException(:final message) => message,
    StateError(:final message) => message,
    ArgumentError(:final message) => '${message ?? error}',
    _ => '$error',
  };
  final path = error is FileSystemException ? (error.path ?? '') : '';
  replyPort.send(<String, Object?>{
    'type': 'error',
    'kind': kind,
    'message': message,
    'path': path,
  });
}

Future<void> _exportPackWorkerEntry(Map<String, Object?> args) async {
  final replyPort = args['replyPort'] as SendPort;
  final outputPath = args['outputPath'] as String;
  final includeOriginals = args['includeOriginals'] as bool;
  final includeSrCache = args['includeSrCache'] as bool;
  final totalFilesEst = args['totalFilesEst'] as int;
  final totalBytesEst = args['totalBytesEst'] as int;
  final sourcePlatform = args['sourcePlatform'] as String;
  final comicPlans = (args['comics'] as List<dynamic>)
      .cast<Map<String, Object?>>();

  final outFile = File(outputPath);
  final tmpPath = '$outputPath.tmp';
  final tmpFile = File(tmpPath);
  final encoder = ZipFileEncoder();
  var encoderOpen = false;
  var lastProgressMs = 0;

  void emitProgress({
    required int completedFiles,
    required int completedBytes,
    required String label,
    bool force = false,
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force && nowMs - lastProgressMs < 80) return;
    lastProgressMs = nowMs;
    replyPort.send(<String, Object?>{
      'type': 'progress',
      'stage': 'packing',
      'completedFiles': completedFiles,
      'totalFiles': totalFilesEst,
      'completedBytes': completedBytes,
      'totalBytes': totalBytesEst,
      'currentLabel': label,
    });
  }

  try {
    outFile.parent.createSync(recursive: true);
    if (tmpFile.existsSync()) tmpFile.deleteSync();

    var completedFiles = 0;
    var completedBytes = 0;
    final manifestComics = <OfflinePackManifestComic>[];

    encoder.create(tmpPath, level: ZipFileEncoder.store);
    encoderOpen = true;

    for (final comicPlan in comicPlans) {
      final pathWord = comicPlan['pathWord'] as String;
      final comicName = comicPlan['comicName'] as String;
      final safeComic = comicPlan['safeComic'] as String;
      final comicDirPath = comicPlan['comicDirPath'] as String;
      final coverPath = comicPlan['coverPath'] as String?;
      final srSafeComic = comicPlan['srSafeComic'] as String;
      final chapterPlans = (comicPlan['chapters'] as List<dynamic>)
          .cast<Map<String, Object?>>();

      String? comicMetaEntry;
      String? coverEntry;
      String? coverFileName;

      if (includeOriginals &&
          chapterPlans.any((ch) => ch['hasOriginals'] == true)) {
        final comicMetaFile = File(p.join(comicDirPath, 'comic.json'));
        if (coverPath != null && coverPath.isNotEmpty) {
          final coverFile = File(coverPath);
          if (coverFile.existsSync()) {
            coverFileName = p.basename(coverFile.path);
            coverEntry = 'downloads/$safeComic/$coverFileName';
            await encoder.addFile(coverFile, coverEntry, ZipFileEncoder.store);
          }
        }
        if (comicMetaFile.existsSync()) {
          final portableComicJson = _buildPortableComicJsonSync(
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
      for (final chPlan in chapterPlans) {
        final chapterUuid = chPlan['chapterUuid'] as String;
        final chapterName = chPlan['chapterName'] as String;
        final safeChapter = chPlan['safeChapter'] as String;
        final srSafeChapter = chPlan['srSafeChapter'] as String;
        final summaryJson = chPlan['summaryJson'] as Map<String, dynamic>?;
        final hasOriginals = chPlan['hasOriginals'] == true;
        final chapterDirPath = chPlan['chapterDirPath'] as String;
        final hasSrCache = chPlan['hasSrCache'] == true;
        final srChapterPath = chPlan['srChapterPath'] as String?;

        String? origPrefix;
        var origCount = 0;
        var origBytes = 0;

        if (includeOriginals && hasOriginals) {
          final chapterDir = Directory(chapterDirPath);
          if (chapterDir.existsSync()) {
            origPrefix = 'downloads/$safeComic/$safeChapter';
            final chapterMetaFile = File(
              p.join(chapterDir.path, 'chapter.json'),
            );
            if (chapterMetaFile.existsSync()) {
              final portableChapter = _buildPortableChapterJsonSync(
                chapterMetaFile,
              );
              _addStringNoCompress(
                encoder,
                '$origPrefix/chapter.json',
                jsonEncode(portableChapter),
              );
              completedFiles++;
            }

            for (final entity in chapterDir.listSync(followLinks: false)) {
              if (entity is! File) continue;
              final name = p.basename(entity.path);
              if (name == 'chapter.json' || name.endsWith('.tmp')) continue;
              final len = _safeLengthSync(entity);
              await encoder.addFile(
                entity,
                '$origPrefix/$name',
                ZipFileEncoder.store,
              );
              origCount++;
              origBytes += len;
              completedFiles++;
              completedBytes += len;
              emitProgress(
                completedFiles: completedFiles,
                completedBytes: completedBytes,
                label: '$comicName · $chapterName',
              );
            }
          }
        }

        String? srPrefix;
        final srProfiles = <String>[];
        var srPageCount = 0;
        var srBytes = 0;

        if (includeSrCache && hasSrCache && srChapterPath != null) {
          final srChapterDir = Directory(srChapterPath);
          if (srChapterDir.existsSync()) {
            srPrefix = 'sr_cache/$srSafeComic/$srSafeChapter';
            for (final profileEntity in srChapterDir.listSync(
              followLinks: false,
            )) {
              if (profileEntity is! Directory) continue;
              final profileSeg = p.basename(profileEntity.path);
              final profileId = _readSrProfileIdSync(
                profileEntity,
                fallback: profileSeg,
              );
              var profilePages = 0;

              for (final fileEntity in profileEntity.listSync(
                followLinks: false,
              )) {
                if (fileEntity is! File) continue;
                final fileName = p.basename(fileEntity.path);
                final isMeta = fileName == '_meta.json';
                final isPage = SrDiskCache.isCachedPageFileName(fileName);
                if (!isMeta && !isPage) continue;
                final len = _safeLengthSync(fileEntity);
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
                emitProgress(
                  completedFiles: completedFiles,
                  completedBytes: completedBytes,
                  label: '$comicName · $chapterName（超分）',
                );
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

        if (origPrefix != null || srPrefix != null) {
          manifestChapters.add(
            OfflinePackManifestChapter(
              chapterUuid: chapterUuid,
              chapterName: chapterName,
              safeSegment: safeChapter,
              summary: origPrefix != null && summaryJson != null
                  ? DownloadedChapterSummary.fromJson(summaryJson)
                  : null,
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
      sourcePlatform: sourcePlatform,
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

    if (outFile.existsSync()) outFile.deleteSync();
    try {
      tmpFile.renameSync(outputPath);
    } on FileSystemException {
      tmpFile.copySync(outputPath);
      try {
        if (tmpFile.existsSync()) tmpFile.deleteSync();
      } catch (_) {}
    }

    emitProgress(
      completedFiles: completedFiles,
      completedBytes: completedBytes,
      label: '',
      force: true,
    );
    replyPort.send(<String, Object?>{
      'type': 'done',
      'manifestJson': manifest.toJson(),
      'fileSizeBytes': _safeLengthSync(outFile),
    });
  } catch (error) {
    if (encoderOpen) {
      try {
        await encoder.close();
      } catch (_) {}
    }
    try {
      if (tmpFile.existsSync()) tmpFile.deleteSync();
    } catch (_) {}
    _sendWorkerError(replyPort, error);
  }
}

void _importPackWorkerEntry(Map<String, Object?> args) {
  final replyPort = args['replyPort'] as SendPort;
  final packPath = args['packPath'] as String;
  final overwrite = args['overwrite'] as bool;
  final importOriginals = args['importOriginals'] as bool;
  final importSrCache = args['importSrCache'] as bool;
  final downloadsRootPath = args['downloadsRootPath'] as String;
  final srRoot = args['srRoot'] as String?;
  final existingDownloadedScopes = (args['existingDownloadedScopes'] as List)
      .cast<String>()
      .toSet();

  final input = InputFileStream(packPath);
  Archive? archive;
  var lastProgressMs = 0;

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

    // 单遍 O(N) 预分组：彻底消灭按章节重复扫描整包 entryByPath 的 O(C * N) 开销。
    final entryByPath = <String, ArchiveFile>{};
    final origEntriesByPrefix =
        <String, List<({String rel, ArchiveFile af})>>{};
    final srEntriesByPrefix = <String, Map<String, Map<String, ArchiveFile>>>{};

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = _normalizeArchivePath(entry.name);
      if (normalized == null) continue;
      entryByPath[normalized] = entry;

      final parts = normalized.split('/');
      if (parts.length == 4 && parts[0] == 'downloads') {
        final fileName = parts[3];
        if (_isSafeFileName(fileName)) {
          final prefix = '${parts[0]}/${parts[1]}/${parts[2]}';
          origEntriesByPrefix.putIfAbsent(prefix, () => []).add((
            rel: fileName,
            af: entry,
          ));
        }
      } else if (parts.length == 5 && parts[0] == 'sr_cache') {
        final profileSeg = parts[3];
        final fileName = parts[4];
        if (_isSafeFileName(profileSeg) && _isSafeFileName(fileName)) {
          final prefix = '${parts[0]}/${parts[1]}/${parts[2]}';
          srEntriesByPrefix
                  .putIfAbsent(prefix, () => {})
                  .putIfAbsent(profileSeg, () => {})[fileName] =
              entry;
        }
      }
    }

    final totalBytesEst =
        (importOriginals ? manifest.totalOriginalBytes : 0) +
        (importSrCache ? manifest.totalSrBytes : 0);
    final totalFilesEst = entryByPath.length;
    var completedFiles = 0;
    var completedBytes = 0;

    void emitProgress(String label, {bool force = false}) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (!force && nowMs - lastProgressMs < 80) return;
      lastProgressMs = nowMs;
      replyPort.send(<String, Object?>{
        'type': 'progress',
        'stage': 'importing',
        'completedFiles': completedFiles,
        'totalFiles': totalFilesEst,
        'completedBytes': completedBytes,
        'totalBytes': totalBytesEst,
        'currentLabel': label,
      });
    }

    final touchedComics = <String>{};
    var importedOrigChapters = 0;
    var skippedOrigChapters = 0;
    var importedSrChapters = 0;
    var skippedSrChapters = 0;
    var importedSrPages = 0;
    var importedSrBytes = 0;

    final origRegistrations = <Map<String, Object?>>[];
    final overwrittenSrPaths = <String>[];
    final srMarks = <Map<String, Object?>>[];

    for (final comic in manifest.comics) {
      if (comic.pathWord.isEmpty) continue;

      if (importOriginals) {
        final targetComicDir = Directory(
          p.join(
            downloadsRootPath,
            DownloadManager.safePathSegment(comic.pathWord),
          ),
        );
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
            targetComicDir.createSync(recursive: true);
            final destCover = _safeChildPath(targetComicDir, coverFileName);
            final coverFile = File(destCover);
            if (overwrite || !coverFile.existsSync()) {
              _extractArchiveFileSync(coverEntry, destCover);
            }
            if (coverFile.existsSync()) {
              targetCoverPath = destCover;
            }
          }
        }

        Map<String, dynamic>? comicInfoJson;
        final comicMetaName = comic.comicMetaEntry == null
            ? null
            : _normalizeArchivePath(comic.comicMetaEntry!);
        if (comicMetaName != null) {
          final metaEntry = entryByPath[comicMetaName];
          if (metaEntry != null) {
            comicInfoJson = _parseImportedComicInfoJsonSync(
              metaEntry,
              targetCoverPath: targetCoverPath,
            );
          }
        }

        final chaptersToRegister = <Map<String, dynamic>>[];
        for (final ch in comic.chapters) {
          final origPrefixRaw = ch.originalDirPrefix;
          if (origPrefixRaw == null) continue;
          final origPrefix = _normalizeArchivePath(origPrefixRaw);
          if (origPrefix == null) continue;

          final scopeKey = '${comic.pathWord}|${ch.chapterUuid}';
          if (!overwrite && existingDownloadedScopes.contains(scopeKey)) {
            skippedOrigChapters++;
            continue;
          }

          final targetChapterDir = Directory(
            p.join(
              targetComicDir.path,
              DownloadManager.safePathSegment(ch.chapterUuid),
            ),
          );
          targetChapterDir.createSync(recursive: true);

          final chapterFiles = origEntriesByPrefix[origPrefix] ?? const [];
          ArchiveFile? chapterMetaEntry;
          var extractedPages = 0;

          for (final item in chapterFiles) {
            if (item.rel == 'chapter.json') {
              chapterMetaEntry = item.af;
              continue;
            }
            final destPath = _safeChildPath(targetChapterDir, item.rel);
            _extractArchiveFileSync(item.af, destPath);
            extractedPages++;
            completedFiles++;
            completedBytes += item.af.size;
            emitProgress('${comic.comicName} · ${ch.chapterName}');
          }

          if (chapterMetaEntry != null) {
            final rewritten = _rewriteImportedChapterJsonSync(
              chapterMetaEntry,
              targetChapterDir: targetChapterDir,
            );
            final destMeta = _safeChildPath(targetChapterDir, 'chapter.json');
            File(destMeta).writeAsStringSync(jsonEncode(rewritten));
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
            chaptersToRegister.add(summary.toJson());
            importedOrigChapters++;
            touchedComics.add(comic.pathWord);
          }
        }

        if (chaptersToRegister.isNotEmpty) {
          origRegistrations.add(<String, Object?>{
            'pathWord': comic.pathWord,
            'comicInfoJson': comicInfoJson,
            'chapters': chaptersToRegister,
          });
        }
      }

      if (importSrCache && srRoot != null) {
        final comicSrDir = Directory(
          p.join(srRoot, SrDiskCache.safeSegment(comic.pathWord)),
        );
        if (comic.chapters.any((ch) => ch.srDirPrefix != null)) {
          comicSrDir.createSync(recursive: true);
          final comicSrMeta = File(p.join(comicSrDir.path, '_meta.json'));
          if (overwrite || !comicSrMeta.existsSync()) {
            comicSrMeta.writeAsStringSync(
              jsonEncode({
                'comicPathWord': comic.pathWord,
                'comicName': comic.comicName,
              }),
            );
          }
        }

        final srRootAbs = p.normalize(p.absolute(srRoot));
        for (final ch in comic.chapters) {
          final srPrefixRaw = ch.srDirPrefix;
          if (srPrefixRaw == null) continue;
          final srPrefix = _normalizeArchivePath(srPrefixRaw);
          if (srPrefix == null) continue;

          final chapterSrDir = Directory(
            p.join(comicSrDir.path, SrDiskCache.safeSegment(ch.chapterUuid)),
          );
          chapterSrDir.createSync(recursive: true);

          final byProfileSeg = srEntriesByPrefix[srPrefix];
          if (byProfileSeg == null || byProfileSeg.isEmpty) continue;

          var chapterWroteAny = false;
          var chapterSkippedAny = false;

          for (final profileEntry in byProfileSeg.entries) {
            final profileSeg = profileEntry.key;
            final filesMap = profileEntry.value;
            final metaArchiveFile = filesMap['_meta.json'];
            final resolvedProfileId = _extractProfileIdFromArchiveMetaSync(
              metaArchiveFile,
              fallback: profileSeg,
            );
            final targetProfileDir = Directory(
              p.join(
                chapterSrDir.path,
                SrDiskCache.safeSegment(resolvedProfileId),
              ),
            );
            if (!p.isWithin(
              srRootAbs,
              p.normalize(p.absolute(targetProfileDir.path)),
            )) {
              continue;
            }
            targetProfileDir.createSync(recursive: true);
            final existingByPage = <int, List<File>>{};
            try {
              for (final entity in targetProfileDir.listSync(
                followLinks: false,
              )) {
                if (entity is! File) continue;
                final idx = SrDiskCache.parseCachedPageIndex(
                  p.basename(entity.path),
                );
                if (idx != null) {
                  (existingByPage[idx] ??= <File>[]).add(entity);
                }
              }
            } catch (_) {}

            for (final fileKv in filesMap.entries) {
              final fileName = fileKv.key;
              final af = fileKv.value;
              if (fileName == '_meta.json') continue;
              final pageIdx = SrDiskCache.parseCachedPageIndex(fileName);
              if (pageIdx == null) continue;

              final existingForPage = existingByPage[pageIdx] ?? const <File>[];
              if (!overwrite && existingForPage.isNotEmpty) {
                chapterSkippedAny = true;
                continue;
              }
              if (overwrite && existingForPage.isNotEmpty) {
                for (final oldFile in existingForPage) {
                  overwrittenSrPaths.add(oldFile.path);
                  try {
                    if (oldFile.existsSync()) oldFile.deleteSync();
                  } catch (_) {}
                }
              }

              final destPath = _safeChildPath(targetProfileDir, fileName);
              _extractArchiveFileSync(af, destPath);
              if (overwrite) {
                overwrittenSrPaths.add(destPath);
              }
              chapterWroteAny = true;
              importedSrPages++;
              importedSrBytes += af.size;
              completedFiles++;
              completedBytes += af.size;
              emitProgress('${comic.comicName} · ${ch.chapterName}（超分）');
            }

            if (metaArchiveFile != null) {
              final metaDest = _safeChildPath(targetProfileDir, '_meta.json');
              if (overwrite || !File(metaDest).existsSync()) {
                _extractArchiveFileSync(metaArchiveFile, metaDest);
              }
            }
          }

          if (chapterWroteAny || chapterSkippedAny) {
            srMarks.add(<String, Object?>{
              'comicPathWord': comic.pathWord,
              'comicName': comic.comicName,
              'chapterUuid': ch.chapterUuid,
              'chapterName': ch.chapterName,
              'totalPages': ch.summary?.pageCount,
            });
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

    emitProgress('', force: true);
    replyPort.send(<String, Object?>{
      'type': 'done',
      'importedComics': touchedComics.length,
      'importedOriginalChapters': importedOrigChapters,
      'skippedOriginalChapters': skippedOrigChapters,
      'importedSrChapters': importedSrChapters,
      'skippedSrChapters': skippedSrChapters,
      'importedSrPages': importedSrPages,
      'importedSrBytes': importedSrBytes,
      'origRegistrations': origRegistrations,
      'overwrittenSrPaths': overwrittenSrPaths,
      'srMarks': srMarks,
    });
  } catch (error) {
    _sendWorkerError(replyPort, error);
  } finally {
    archive?.clearSync();
    input.closeSync();
  }
}

int _safeLengthSync(File file) {
  try {
    return file.lengthSync();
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

Map<String, dynamic> _buildPortableComicJsonSync(
  File comicMetaFile, {
  required String? coverFileName,
}) {
  final raw = jsonDecode(comicMetaFile.readAsStringSync());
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

Map<String, dynamic> _buildPortableChapterJsonSync(File chapterMetaFile) {
  final raw = jsonDecode(chapterMetaFile.readAsStringSync());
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

String _readSrProfileIdSync(Directory profileDir, {required String fallback}) {
  final metaFile = File(p.join(profileDir.path, '_meta.json'));
  if (metaFile.existsSync()) {
    try {
      final raw = jsonDecode(metaFile.readAsStringSync());
      if (raw is Map) {
        final id = raw['profileId']?.toString().trim();
        if (id != null && id.isNotEmpty) return id;
      }
    } catch (_) {}
  }
  return fallback;
}

String _extractProfileIdFromArchiveMetaSync(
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

Map<String, dynamic>? _parseImportedComicInfoJsonSync(
  ArchiveFile metaEntry, {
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
    return map;
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> _rewriteImportedChapterJsonSync(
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

void _extractArchiveFileSync(ArchiveFile entry, String destPath) {
  final out = OutputFileStream(destPath);
  try {
    entry.writeContent(out);
  } finally {
    out.closeSync();
  }
}

String? _normalizeArchivePath(String raw) {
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

bool _isSafeFileName(String name) =>
    name.isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains('\\') &&
    !name.contains('\u0000');

String _safeChildPath(Directory parent, String fileName) {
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
