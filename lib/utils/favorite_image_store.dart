import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/favorite_image.dart';
import 'app_logger.dart';
import 'json_helpers.dart';
import 'reader_image_saver.dart';
import 'serial_async_queue.dart';

/// 图片收藏仓库写入结果。
class FavoriteImageUpsertResult {
  final FavoriteImage image;

  /// 是否将已有的同页原图平滑升级为了超分高清版。
  final bool upgradedToEnhanced;

  /// 是否按新的左右视觉顺序覆盖更新了已有跨页拼图。
  final bool replacedSpreadOrder;

  /// 是否命中已存在的完全相同记录而直接复用。
  final bool alreadyExisted;

  const FavoriteImageUpsertResult({
    required this.image,
    this.upgradedToEnhanced = false,
    this.replacedSpreadOrder = false,
    this.alreadyExisted = false,
  });
}

/// 存储体检与孤儿文件清理报告。
class FavoriteStorageAuditResult {
  final int orphanFilesRemoved;
  final int orphanCoversRemoved;
  final int freedBytes;
  final int missingFileRecords;
  final int brokenRecordsRemoved;

  const FavoriteStorageAuditResult({
    required this.orphanFilesRemoved,
    required this.orphanCoversRemoved,
    required this.freedBytes,
    required this.missingFileRecords,
    required this.brokenRecordsRemoved,
  });

  int get totalOrphansRemoved => orphanFilesRemoved + orphanCoversRemoved;
}

/// 离线永久图片收藏仓库。
///
/// 图片文件无损保存在应用文档目录 `<app_docs>/favorite_images/files/`，
/// 作品封面离线缩略图缓存在 `<app_docs>/favorite_images/covers/`，
/// 清单保存在 `<app_docs>/favorite_images/manifest_v1.json`，不混入系统相册，
/// 也不受临时缓存或超分缓存清理影响。
class FavoriteImageStore extends ChangeNotifier {
  static final FavoriteImageStore _instance = FavoriteImageStore._();
  factory FavoriteImageStore() => _instance;

  FavoriteImageStore._({
    Future<Directory> Function()? directory,
    bool enableNetworkCoverCache = true,
  }) : _directory = directory ?? _defaultDirectory,
       _enableNetworkCoverCache = enableNetworkCoverCache;

  FavoriteImageStore.forTesting({
    required Directory rootDirectory,
    bool enableNetworkCoverCache = false,
  }) : this._(
         directory: () async => rootDirectory,
         enableNetworkCoverCache: enableNetworkCoverCache,
       );

  static const String directoryName = 'favorite_images';
  static const String filesDirName = 'files';
  static const String coversDirName = 'covers';
  static const String manifestName = 'manifest_v1.json';
  static const int manifestVersion = 1;

  final Future<Directory> Function() _directory;
  final bool _enableNetworkCoverCache;
  Directory? _root;
  Future<void>? _loading;
  bool _loaded = false;
  final SerialAsyncQueue _writeQueue = SerialAsyncQueue();
  String? _manifestError;
  int _idSeq = 0;

  final List<FavoriteImage> _images = [];
  final List<FavoriteImageAlbum> _albums = [];
  final Map<String, FavoriteImage> _byId = {};
  final Map<String, FavoriteImage> _bySourceKey = {};
  final Map<String, FavoriteImage> _byLogicalKey = {};
  final Map<(String, int), FavoriteImage> _comicPageIndex = {};
  final Map<(String, int, int), FavoriteImage> _comicSpreadIndex = {};
  final Map<String, int> _albumCounts = {};
  final Map<String, int> _workCounts = {};
  final Set<String> _cachedCoverNames = {};
  final Map<String, Future<File?>> _inFlightCoverFetches = {};
  int _totalBytes = 0;

  bool get isLoaded => _loaded;
  String? get manifestError => _manifestError;
  Directory? get rootDirectory => _root;
  List<FavoriteImage> get images => List.unmodifiable(_images);
  List<FavoriteImageAlbum> get albums => List.unmodifiable(_albums);
  int get imageCount => _images.length;
  int get totalBytes => _totalBytes;

  static String workCoverFileName(String workGroupKey) {
    final digest = sha256
        .convert(utf8.encode(workGroupKey))
        .toString()
        .substring(0, 20);
    return 'cov_$digest.img';
  }

  void _rebuildIndices() {
    _byId.clear();
    _bySourceKey.clear();
    _byLogicalKey.clear();
    _comicPageIndex.clear();
    _comicSpreadIndex.clear();
    _albumCounts.clear();
    _workCounts.clear();
    var bytes = 0;
    for (final img in _images) {
      bytes += img.fileSize;
      _byId[img.id] = img;
      _bySourceKey.putIfAbsent(img.sourceKey, () => img);

      final logicalKey = img.logicalIdentityKey;
      final existingLogical = _byLogicalKey[logicalKey];
      if (existingLogical == null ||
          (!existingLogical.isEnhanced && img.isEnhanced)) {
        _byLogicalKey[logicalKey] = img;
      }

      _workCounts[img.workGroupKey] = (_workCounts[img.workGroupKey] ?? 0) + 1;

      if (img.sourceKind == FavoriteImageSourceKind.comic) {
        if (!img.isSpreadStitch) {
          final key = (img.chapterOrVolumeId, img.pageNumber);
          final existing = _comicPageIndex[key];
          if (existing == null || (!existing.isEnhanced && img.isEnhanced)) {
            _comicPageIndex[key] = img;
          }
        } else {
          final a = img.pageNumber;
          final b = img.spreadEndPageNumber!;
          final lo = a <= b ? a : b;
          final hi = a <= b ? b : a;
          final existingSpread =
              _comicSpreadIndex[(img.chapterOrVolumeId, lo, hi)];
          if (existingSpread == null ||
              (!existingSpread.isEnhanced && img.isEnhanced)) {
            _comicSpreadIndex[(img.chapterOrVolumeId, lo, hi)] = img;
          }
        }
      }
      for (final aid in img.albumIds) {
        _albumCounts[aid] = (_albumCounts[aid] ?? 0) + 1;
      }
    }
    _totalBytes = bytes;
  }

  static Future<Directory> _defaultDirectory() async => Directory(
    p.join((await getApplicationDocumentsDirectory()).path, directoryName),
  );

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _loadFromDisk().whenComplete(() => _loading = null);
  }

  Future<void> reload() async {
    await _writeQueue.drain();
    _loaded = false;
    _manifestError = null;
    _images.clear();
    _albums.clear();
    _cachedCoverNames.clear();
    _rebuildIndices();
    await ensureLoaded();
    notifyListeners();
  }

  Future<void> _scanCachedCovers(Directory root) async {
    _cachedCoverNames.clear();
    final coversDir = Directory(p.join(root.path, coversDirName));
    if (!await coversDir.exists()) return;
    try {
      await for (final entity in coversDir.list(followLinks: false)) {
        if (entity is File) {
          _cachedCoverNames.add(p.basename(entity.path));
        }
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_image_store.scan_covers',
        ),
      );
    }
  }

  Future<void> _loadFromDisk() async {
    final Directory root;
    try {
      root = await _directory();
    } on MissingPluginException {
      // 精简 widget 测试环境可能未注册 path_provider，静默视为空库不阻断宿主页面。
      return;
    }
    await root.create(recursive: true);
    _root = root;
    await _scanCachedCovers(root);
    final manifestFile = File(p.join(root.path, manifestName));
    if (!await manifestFile.exists()) {
      _loaded = true;
      return;
    }
    try {
      final content = await manifestFile.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is! Map) {
        throw const FormatException('图片收藏清单结构无效');
      }
      final map = Map<String, dynamic>.from(decoded);
      if (jsonInt(map, 'version') != manifestVersion) {
        throw const FormatException('图片收藏清单版本不受支持');
      }
      final parsedAlbums = <FavoriteImageAlbum>[];
      final albumIds = <String>{};
      for (final raw in jsonList(map, 'albums')) {
        if (raw is! Map) continue;
        final album = FavoriteImageAlbum.fromJson(
          Map<String, dynamic>.from(raw),
        );
        if (album.id.isNotEmpty &&
            album.name.trim().isNotEmpty &&
            albumIds.add(album.id)) {
          parsedAlbums.add(album);
        }
      }
      final parsedImages = <FavoriteImage>[];
      final seenIds = <String>{};
      for (final raw in jsonList(map, 'images')) {
        if (raw is! Map) continue;
        final img = FavoriteImage.fromJson(Map<String, dynamic>.from(raw));
        if (img.id.isEmpty || img.fileName.isEmpty || !seenIds.add(img.id)) {
          continue;
        }
        // 只保留当前合法画册 ID，防脏引用。
        final validAlbums = img.albumIds
            .where(albumIds.contains)
            .toList(growable: false);
        parsedImages.add(
          validAlbums.length == img.albumIds.length
              ? img
              : img.copyWith(albumIds: validAlbums),
        );
      }
      parsedImages.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      _albums
        ..clear()
        ..addAll(parsedAlbums);
      _images
        ..clear()
        ..addAll(parsedImages);
      _rebuildIndices();
      _manifestError = null;
      _loaded = true;
    } catch (error, stack) {
      _manifestError = '图片收藏清单读取失败，已保留原文件以免覆盖';
      _loaded = true;
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_image_store.load',
        ),
      );
    }
  }

  /// 解析本地图片文件路径（始终基于当前根目录拼接相对文件名）。
  File? resolveFile(FavoriteImage image) {
    final root = _root;
    if (root == null || image.fileName.isEmpty) return null;
    if (image.fileName.contains('/') ||
        image.fileName.contains('\\') ||
        image.fileName.contains('..')) {
      return null;
    }
    return File(p.join(root.path, filesDirName, image.fileName));
  }

  /// 同步解析已缓存到本地的作品封面文件（零同步磁盘 stat，避免首帧卡顿）。
  File? resolveCachedWorkCoverSync(String workGroupKey) {
    final root = _root;
    if (root == null || workGroupKey.isEmpty) return null;
    final name = workCoverFileName(workGroupKey);
    if (!_cachedCoverNames.contains(name)) return null;
    return File(p.join(root.path, coversDirName, name));
  }

  /// 将指定作品的原始封面缓存到 `favorite_images/covers/`，确保断网/换源仍完整展示。
  Future<File?> ensureWorkCoverCached({
    required String workGroupKey,
    required String coverSource,
  }) async {
    final trimmed = coverSource.trim();
    if (workGroupKey.isEmpty || trimmed.isEmpty) return null;
    await ensureLoaded();
    final root = _root;
    if (root == null) return null;

    final existing = resolveCachedWorkCoverSync(workGroupKey);
    if (existing != null && await existing.exists()) {
      return existing;
    }

    return _inFlightCoverFetches[workGroupKey] ??=
        _cacheWorkCoverInternal(
          root: root,
          workGroupKey: workGroupKey,
          coverSource: trimmed,
        ).whenComplete(() {
          _inFlightCoverFetches.remove(workGroupKey);
        });
  }

  Future<File?> _cacheWorkCoverInternal({
    required Directory root,
    required String workGroupKey,
    required String coverSource,
  }) async {
    try {
      Uint8List? bytes;
      final isHttp =
          coverSource.startsWith('http://') ||
          coverSource.startsWith('https://');
      if (!isHttp) {
        final localFile = File(coverSource);
        if (await localFile.exists()) {
          bytes = await localFile.readAsBytes();
        }
      } else if (_enableNetworkCoverCache) {
        final cached = await DefaultCacheManager().getFileFromCache(
          coverSource,
        );
        if (cached != null && await cached.file.exists()) {
          bytes = await cached.file.readAsBytes();
        } else {
          final fetched = await DefaultCacheManager().getSingleFile(
            coverSource,
          );
          if (await fetched.exists()) {
            bytes = await fetched.readAsBytes();
          }
        }
      }
      if (bytes == null || bytes.isEmpty) return null;

      final coversDir = Directory(p.join(root.path, coversDirName));
      await coversDir.create(recursive: true);
      final name = workCoverFileName(workGroupKey);
      final target = File(p.join(coversDir.path, name));
      await target.writeAsBytes(bytes, flush: true);
      _cachedCoverNames.add(name);
      notifyListeners();
      return target;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_image_store.cache_work_cover',
        ),
      );
      return null;
    }
  }

  /// 为指定作品中 `workCover` 为空的历史记录静默补写原封面，并触发离线缓存。
  Future<void> backfillWorkCover(
    String workGroupKey,
    String coverSource,
  ) async {
    final trimmed = coverSource.trim();
    if (workGroupKey.isEmpty || trimmed.isEmpty) return;
    await _enqueue(() async {
      await ensureLoaded();
      if (_manifestError != null) return;
      var changed = false;
      for (var i = 0; i < _images.length; i++) {
        final img = _images[i];
        if (img.workGroupKey == workGroupKey && img.workCover.isEmpty) {
          _images[i] = img.copyWith(workCover: trimmed);
          changed = true;
        }
      }
      if (changed) {
        await _persistManifest();
        notifyListeners();
      }
    });
    unawaited(
      ensureWorkCoverCached(workGroupKey: workGroupKey, coverSource: trimmed),
    );
  }

  bool isCollected(String sourceKey) => _bySourceKey.containsKey(sourceKey);

  bool isLogicalKeyCollected(String logicalKey) =>
      _byLogicalKey.containsKey(logicalKey);

  FavoriteImage? findBySourceKey(String sourceKey) => _bySourceKey[sourceKey];

  FavoriteImage? findByLogicalKey(String logicalKey) =>
      _byLogicalKey[logicalKey];

  FavoriteImage? findById(String id) => _byId[id];

  /// 统计某部作品在图片收藏中的收藏张数（O(1)）。
  int countForWork(FavoriteImageSourceKind kind, String workPathWord) {
    if (workPathWord.isEmpty) return 0;
    return _workCounts['${kind.name}:$workPathWord'] ?? 0;
  }

  /// 判断漫画指定单页是否已收藏（不区分原图或超分）。
  bool isComicPageCollected(String chapterUuid, int pageNumber) =>
      _comicPageIndex.containsKey((chapterUuid, pageNumber));

  /// 查找漫画指定单页已收藏的记录（优先返回高清超分版）。
  FavoriteImage? findComicPage(String chapterUuid, int pageNumber) =>
      _comicPageIndex[(chapterUuid, pageNumber)];

  /// 查找漫画跨页拼图收藏记录（不区分原图或超分）。
  FavoriteImage? findComicSpread(String chapterUuid, int pageA, int pageB) {
    final lo = pageA <= pageB ? pageA : pageB;
    final hi = pageA <= pageB ? pageB : pageA;
    return _comicSpreadIndex[(chapterUuid, lo, hi)];
  }

  int countInAlbum(String albumId) => _albumCounts[albumId] ?? 0;

  /// 添加或平滑升级/更新图片收藏：
  /// - 同页已存原图且新传入超分版：原地升级为高清文件并保留原备注与画册归属；
  /// - 同两页跨页拼图传入不同左右顺序：原地替换为新顺序拼图并保留备注与画册；
  /// - 已存在同质量/更高清且文件完整时直接复用，同时按需合并画册/备注与补全封面。
  Future<FavoriteImageUpsertResult> upsertImage({
    required Uint8List bytes,
    required FavoriteImageContext context,
    List<String> albumIds = const [],
    String note = '',
  }) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();

      final sourceKey = context.sourceKey;
      final logicalKey = context.logicalIdentityKey;
      final existing =
          findByLogicalKey(logicalKey) ?? findBySourceKey(sourceKey);

      final validExtraAlbums = albumIds
          .where((aid) => _albums.any((a) => a.id == aid))
          .toSet();
      final trimmedNote = note.trim();

      if (existing != null) {
        final existingFile = resolveFile(existing);
        final fileExists = existingFile != null && await existingFile.exists();
        final shouldUpgradeHd = !existing.isEnhanced && context.isEnhanced;
        final shouldReplaceSpreadOrder =
            context.isSpreadStitch &&
            context.spreadVisualOrder.isNotEmpty &&
            existing.spreadVisualOrder != context.spreadVisualOrder;

        if (fileExists && !shouldUpgradeHd && !shouldReplaceSpreadOrder) {
          // 即使命中已有记录，也顺带合并新传入的画册/备注或缺失封面。
          final mergedAlbums = {...existing.albumIds, ...validExtraAlbums};
          final nextCover = existing.workCover.isNotEmpty
              ? existing.workCover
              : context.workCover;
          final nextNote = trimmedNote.isNotEmpty ? trimmedNote : existing.note;
          final changed =
              mergedAlbums.length != existing.albumIds.length ||
              nextCover != existing.workCover ||
              nextNote != existing.note;
          if (changed) {
            final idx = _images.indexWhere((e) => e.id == existing.id);
            if (idx >= 0) {
              final updated = existing.copyWith(
                albumIds: mergedAlbums.toList(growable: false),
                workCover: nextCover,
                note: nextNote,
                updatedAt: DateTime.now(),
              );
              _images[idx] = updated;
              await _persistManifest();
              notifyListeners();
              if (updated.workCover.isNotEmpty) {
                unawaited(
                  ensureWorkCoverCached(
                    workGroupKey: updated.workGroupKey,
                    coverSource: updated.workCover,
                  ),
                );
              }
              return FavoriteImageUpsertResult(
                image: updated,
                alreadyExisted: true,
              );
            }
          }
          return FavoriteImageUpsertResult(
            image: existing,
            alreadyExisted: true,
          );
        }

        // 原地升级（原图→超分 / 跨页新顺序 / 遗失文件补写），保留 id、备注、画册与原始收藏时间。
        final dims = await _probeImageDimensions(bytes);
        final ext = ReaderImageSaver.imageExtension(bytes);
        final now = DateTime.now();
        final digest = sha256.convert(bytes).toString().substring(0, 10);
        final newFileName =
            '${now.microsecondsSinceEpoch}_${++_idSeq}_$digest$ext';
        final filesDir = Directory(p.join(_root!.path, filesDirName));
        await filesDir.create(recursive: true);
        final newFile = File(p.join(filesDir.path, newFileName));
        await newFile.writeAsBytes(bytes, flush: true);

        final mergedAlbums = {...existing.albumIds, ...validExtraAlbums};
        final updated = existing.copyWith(
          sourceKey: shouldUpgradeHd || shouldReplaceSpreadOrder
              ? sourceKey
              : existing.sourceKey,
          fileName: newFileName,
          fileSize: bytes.length,
          width: dims.width,
          height: dims.height,
          isEnhanced: shouldUpgradeHd
              ? true
              : (shouldReplaceSpreadOrder
                    ? context.isEnhanced
                    : existing.isEnhanced),
          enhancedLabel: shouldUpgradeHd
              ? context.enhancedLabel
              : (shouldReplaceSpreadOrder
                    ? context.enhancedLabel
                    : existing.enhancedLabel),
          clearEnhancedLabel: shouldReplaceSpreadOrder && !context.isEnhanced,
          workCover: existing.workCover.isNotEmpty
              ? existing.workCover
              : context.workCover,
          spreadVisualOrder: context.spreadVisualOrder.isNotEmpty
              ? context.spreadVisualOrder
              : existing.spreadVisualOrder,
          albumIds: mergedAlbums.toList(growable: false),
          note: trimmedNote.isNotEmpty ? trimmedNote : existing.note,
          updatedAt: now,
        );

        final idx = _images.indexWhere((e) => e.id == existing.id);
        final oldRecord = idx >= 0 ? _images[idx] : null;
        if (idx >= 0) {
          _images[idx] = updated;
        } else {
          _images.insert(0, updated);
        }
        try {
          await _persistManifest();
        } catch (error) {
          if (idx >= 0 && oldRecord != null) {
            _images[idx] = oldRecord;
          } else {
            _images.removeWhere((e) => e.id == updated.id);
          }
          await _safeDeleteFile(newFile);
          rethrow;
        }
        if (existingFile != null && existingFile.path != newFile.path) {
          await _safeDeleteFile(existingFile);
        }
        notifyListeners();
        if (updated.workCover.isNotEmpty) {
          unawaited(
            ensureWorkCoverCached(
              workGroupKey: updated.workGroupKey,
              coverSource: updated.workCover,
            ),
          );
        }
        return FavoriteImageUpsertResult(
          image: updated,
          upgradedToEnhanced: shouldUpgradeHd,
          replacedSpreadOrder: shouldReplaceSpreadOrder,
        );
      }

      final dims = await _probeImageDimensions(bytes);
      final ext = ReaderImageSaver.imageExtension(bytes);
      final now = DateTime.now();
      final digest = sha256.convert(bytes).toString().substring(0, 10);
      final id = '${now.microsecondsSinceEpoch}_${++_idSeq}_$digest';
      final fileName = '$id$ext';
      final filesDir = Directory(p.join(_root!.path, filesDirName));
      await filesDir.create(recursive: true);
      final targetFile = File(p.join(filesDir.path, fileName));
      await targetFile.writeAsBytes(bytes, flush: true);

      final record = FavoriteImage(
        id: id,
        sourceKind: context.sourceKind,
        sourceKey: sourceKey,
        fileName: fileName,
        fileSize: bytes.length,
        width: dims.width,
        height: dims.height,
        isEnhanced: context.isEnhanced,
        enhancedLabel: context.enhancedLabel,
        workPathWord: context.workPathWord,
        workName: context.workName,
        workCover: context.workCover,
        group: context.group,
        chapterOrVolumeId: context.chapterOrVolumeId,
        chapterOrVolumeName: context.chapterOrVolumeName,
        pageNumber: context.pageNumber,
        spreadEndPageNumber: context.spreadEndPageNumber,
        spreadVisualOrder: context.spreadVisualOrder,
        albumIds: validExtraAlbums.toList(growable: false),
        note: trimmedNote,
        createdAt: now,
        updatedAt: now,
      );

      _images.insert(0, record);
      try {
        await _persistManifest();
      } catch (error) {
        _images.removeWhere((e) => e.id == record.id);
        await _safeDeleteFile(targetFile);
        rethrow;
      }
      notifyListeners();
      if (record.workCover.isNotEmpty) {
        unawaited(
          ensureWorkCoverCached(
            workGroupKey: record.workGroupKey,
            coverSource: record.workCover,
          ),
        );
      }
      return FavoriteImageUpsertResult(image: record);
    });
  }

  Future<FavoriteImage> addImage({
    required Uint8List bytes,
    required FavoriteImageContext context,
    List<String> albumIds = const [],
    String note = '',
  }) => upsertImage(
    bytes: bytes,
    context: context,
    albumIds: albumIds,
    note: note,
  ).then((res) => res.image);

  /// 原地替换已有收藏图片的二进制内容（如画廊内一键 AI 超分升级为 HD 版），
  /// 完整保留 id、画册归属、备注与原收藏时间。
  Future<FavoriteImage?> replaceImageBytes(
    String imageId, {
    required Uint8List bytes,
    required bool isEnhanced,
    String? enhancedLabel,
    String? spreadVisualOrder,
  }) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final idx = _images.indexWhere((img) => img.id == imageId);
      if (idx < 0) return null;
      final old = _images[idx];
      final oldFile = resolveFile(old);

      final dims = await _probeImageDimensions(bytes);
      final ext = ReaderImageSaver.imageExtension(bytes);
      final now = DateTime.now();
      final digest = sha256.convert(bytes).toString().substring(0, 10);
      final newFileName =
          '${now.microsecondsSinceEpoch}_${++_idSeq}_$digest$ext';
      final filesDir = Directory(p.join(_root!.path, filesDirName));
      await filesDir.create(recursive: true);
      final newFile = File(p.join(filesDir.path, newFileName));
      await newFile.writeAsBytes(bytes, flush: true);

      final nextSourceKey =
          '${old.logicalIdentityKey}:${isEnhanced ? 'sr' : 'orig'}';
      final updated = old.copyWith(
        sourceKey: nextSourceKey,
        fileName: newFileName,
        fileSize: bytes.length,
        width: dims.width,
        height: dims.height,
        isEnhanced: isEnhanced,
        enhancedLabel: isEnhanced ? enhancedLabel : null,
        clearEnhancedLabel: !isEnhanced,
        spreadVisualOrder: spreadVisualOrder ?? old.spreadVisualOrder,
        updatedAt: now,
      );

      _images[idx] = updated;
      try {
        await _persistManifest();
      } catch (error) {
        _images[idx] = old;
        await _safeDeleteFile(newFile);
        rethrow;
      }
      if (oldFile != null && oldFile.path != newFile.path) {
        await _safeDeleteFile(oldFile);
      }
      notifyListeners();
      return updated;
    });
  }

  /// 撤销删除：按快照原样恢复单张收藏图片（保留原 id、备注、画册与时间顺序）。
  Future<FavoriteImage> restoreImage({
    required FavoriteImage snapshot,
    required Uint8List bytes,
  }) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final existing = findById(snapshot.id);
      if (existing != null) return existing;

      final filesDir = Directory(p.join(_root!.path, filesDirName));
      await filesDir.create(recursive: true);
      final ext = ReaderImageSaver.imageExtension(bytes);
      final safeName =
          snapshot.fileName.isNotEmpty &&
              !snapshot.fileName.contains('/') &&
              !snapshot.fileName.contains('\\') &&
              !snapshot.fileName.contains('..')
          ? snapshot.fileName
          : '${snapshot.id}$ext';
      final targetFile = File(p.join(filesDir.path, safeName));
      await targetFile.writeAsBytes(bytes, flush: true);

      final validAlbums = snapshot.albumIds
          .where((aid) => _albums.any((a) => a.id == aid))
          .toList(growable: false);
      final restored = snapshot.copyWith(
        fileName: safeName,
        fileSize: bytes.length,
        albumIds: validAlbums,
      );
      _images.add(restored);
      _images.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      try {
        await _persistManifest();
      } catch (error) {
        _images.removeWhere((e) => e.id == restored.id);
        await _safeDeleteFile(targetFile);
        rethrow;
      }
      notifyListeners();
      if (restored.workCover.isNotEmpty) {
        unawaited(
          ensureWorkCoverCached(
            workGroupKey: restored.workGroupKey,
            coverSource: restored.workCover,
          ),
        );
      }
      return restored;
    });
  }

  /// 从 ZIP 迁移包导入单条记录（由 [FavoriteImageArchive] 调用），保留原创建时间与备注。
  Future<({bool imported, bool upgraded, bool skipped})> importFromArchive({
    required FavoriteImage template,
    required Uint8List bytes,
    required List<String> mappedAlbumIds,
  }) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();

      final validAlbums = mappedAlbumIds
          .where((aid) => _albums.any((a) => a.id == aid))
          .toSet();
      final logicalKey = template.logicalIdentityKey;
      final existing =
          findByLogicalKey(logicalKey) ?? findBySourceKey(template.sourceKey);

      if (existing != null) {
        final existingFile = resolveFile(existing);
        final fileExists = existingFile != null && await existingFile.exists();
        final shouldUpgrade = !existing.isEnhanced && template.isEnhanced;
        if (fileExists && !shouldUpgrade) {
          final mergedAlbums = {...existing.albumIds, ...validAlbums};
          final nextNote = existing.note.isNotEmpty
              ? existing.note
              : template.note;
          final nextCover = existing.workCover.isNotEmpty
              ? existing.workCover
              : template.workCover;
          if (mergedAlbums.length != existing.albumIds.length ||
              nextNote != existing.note ||
              nextCover != existing.workCover) {
            final idx = _images.indexWhere((e) => e.id == existing.id);
            if (idx >= 0) {
              _images[idx] = existing.copyWith(
                albumIds: mergedAlbums.toList(growable: false),
                note: nextNote,
                workCover: nextCover,
                updatedAt: DateTime.now(),
              );
              await _persistManifest();
              notifyListeners();
            }
          }
          return (imported: false, upgraded: false, skipped: true);
        }

        final dims = await _probeImageDimensions(bytes);
        final ext = ReaderImageSaver.imageExtension(bytes);
        final now = DateTime.now();
        final digest = sha256.convert(bytes).toString().substring(0, 10);
        final newFileName =
            '${now.microsecondsSinceEpoch}_${++_idSeq}_$digest$ext';
        final filesDir = Directory(p.join(_root!.path, filesDirName));
        await filesDir.create(recursive: true);
        final newFile = File(p.join(filesDir.path, newFileName));
        await newFile.writeAsBytes(bytes, flush: true);

        final mergedAlbums = {...existing.albumIds, ...validAlbums};
        final updated = existing.copyWith(
          sourceKey: template.sourceKey,
          fileName: newFileName,
          fileSize: bytes.length,
          width: dims.width > 0 ? dims.width : template.width,
          height: dims.height > 0 ? dims.height : template.height,
          isEnhanced: template.isEnhanced,
          enhancedLabel: template.enhancedLabel,
          workCover: existing.workCover.isNotEmpty
              ? existing.workCover
              : template.workCover,
          spreadVisualOrder: template.spreadVisualOrder.isNotEmpty
              ? template.spreadVisualOrder
              : existing.spreadVisualOrder,
          albumIds: mergedAlbums.toList(growable: false),
          note: existing.note.isNotEmpty ? existing.note : template.note,
          updatedAt: now,
        );
        final idx = _images.indexWhere((e) => e.id == existing.id);
        final oldRecord = idx >= 0 ? _images[idx] : null;
        if (idx >= 0) {
          _images[idx] = updated;
        } else {
          _images.add(updated);
        }
        try {
          await _persistManifest();
        } catch (error) {
          if (idx >= 0 && oldRecord != null) {
            _images[idx] = oldRecord;
          }
          await _safeDeleteFile(newFile);
          rethrow;
        }
        if (existingFile != null && existingFile.path != newFile.path) {
          await _safeDeleteFile(existingFile);
        }
        notifyListeners();
        return (imported: false, upgraded: true, skipped: false);
      }

      final dims = await _probeImageDimensions(bytes);
      final ext = ReaderImageSaver.imageExtension(bytes);
      final now = DateTime.now();
      final digest = sha256.convert(bytes).toString().substring(0, 10);
      final id = '${now.microsecondsSinceEpoch}_${++_idSeq}_$digest';
      final fileName = '$id$ext';
      final filesDir = Directory(p.join(_root!.path, filesDirName));
      await filesDir.create(recursive: true);
      final targetFile = File(p.join(filesDir.path, fileName));
      await targetFile.writeAsBytes(bytes, flush: true);

      final record = FavoriteImage(
        id: id,
        sourceKind: template.sourceKind,
        sourceKey: template.sourceKey,
        fileName: fileName,
        fileSize: bytes.length,
        width: dims.width > 0 ? dims.width : template.width,
        height: dims.height > 0 ? dims.height : template.height,
        isEnhanced: template.isEnhanced,
        enhancedLabel: template.enhancedLabel,
        workPathWord: template.workPathWord,
        workName: template.workName,
        workCover: template.workCover,
        group: template.group,
        chapterOrVolumeId: template.chapterOrVolumeId,
        chapterOrVolumeName: template.chapterOrVolumeName,
        pageNumber: template.pageNumber,
        spreadEndPageNumber: template.spreadEndPageNumber,
        spreadVisualOrder: template.spreadVisualOrder,
        albumIds: validAlbums.toList(growable: false),
        note: template.note,
        createdAt: template.createdAt,
        updatedAt: template.updatedAt,
      );
      _images.add(record);
      _images.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      try {
        await _persistManifest();
      } catch (error) {
        _images.removeWhere((e) => e.id == record.id);
        await _safeDeleteFile(targetFile);
        rethrow;
      }
      notifyListeners();
      return (imported: true, upgraded: false, skipped: false);
    });
  }

  /// 写入已准备好的作品离线封面字节（用于 ZIP 迁移恢复）。
  Future<void> saveWorkCoverBytes(String workGroupKey, Uint8List bytes) async {
    if (workGroupKey.isEmpty || bytes.isEmpty) return;
    await ensureLoaded();
    final root = _root;
    if (root == null) return;
    final coversDir = Directory(p.join(root.path, coversDirName));
    await coversDir.create(recursive: true);
    final name = workCoverFileName(workGroupKey);
    await File(p.join(coversDir.path, name)).writeAsBytes(bytes, flush: true);
    _cachedCoverNames.add(name);
    notifyListeners();
  }

  Future<bool> removeById(String id) => removeByIds([id]).then((n) => n > 0);

  Future<bool> removeBySourceKey(String sourceKey) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final matched = _images
          .where((img) => img.sourceKey == sourceKey)
          .toList(growable: false);
      if (matched.isEmpty) return false;
      final affectedWorks = {for (final img in matched) img.workGroupKey};
      final files = [for (final img in matched) resolveFile(img)];
      _images.removeWhere((img) => img.sourceKey == sourceKey);
      await _persistManifest();
      for (final file in files) {
        if (file != null) await _safeDeleteFile(file);
      }
      await _cleanupEmptyWorkCovers(affectedWorks);
      notifyListeners();
      return true;
    });
  }

  Future<int> removeByIds(Iterable<String> ids) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final idSet = ids.toSet();
      if (idSet.isEmpty) return 0;
      final removed = _images
          .where((img) => idSet.contains(img.id))
          .toList(growable: false);
      if (removed.isEmpty) return 0;
      final affectedWorks = {for (final img in removed) img.workGroupKey};
      final files = [for (final img in removed) resolveFile(img)];
      _images.removeWhere((img) => idSet.contains(img.id));
      await _persistManifest();
      for (final file in files) {
        if (file != null) await _safeDeleteFile(file);
      }
      await _cleanupEmptyWorkCovers(affectedWorks);
      notifyListeners();
      return removed.length;
    });
  }

  Future<void> _cleanupEmptyWorkCovers(Set<String> candidateWorkKeys) async {
    final root = _root;
    if (root == null) return;
    for (final workKey in candidateWorkKeys) {
      if ((_workCounts[workKey] ?? 0) > 0) continue;
      final name = workCoverFileName(workKey);
      final file = File(p.join(root.path, coversDirName, name));
      _cachedCoverNames.remove(name);
      await _safeDeleteFile(file);
    }
  }

  /// 扫描图片目录与封面目录：清理未被清单引用的孤儿文件，并核查缺失文件的异常条目。
  Future<FavoriteStorageAuditResult> auditAndCleanStorage({
    bool removeBrokenRecords = false,
  }) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final root = _root;
      if (root == null) {
        return const FavoriteStorageAuditResult(
          orphanFilesRemoved: 0,
          orphanCoversRemoved: 0,
          freedBytes: 0,
          missingFileRecords: 0,
          brokenRecordsRemoved: 0,
        );
      }

      final referencedFiles = {for (final img in _images) img.fileName};
      final referencedCovers = {
        for (final workKey in _workCounts.keys) workCoverFileName(workKey),
      };

      var orphanFiles = 0;
      var orphanCovers = 0;
      var freedBytes = 0;

      final filesDir = Directory(p.join(root.path, filesDirName));
      if (await filesDir.exists()) {
        await for (final entity in filesDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!referencedFiles.contains(name)) {
            try {
              freedBytes += await entity.length();
              await entity.delete();
              orphanFiles++;
            } catch (error, stack) {
              unawaited(
                AppLogger.instance.recordWarning(
                  error,
                  stackTrace: stack,
                  source: 'favorite_image_store.audit_orphan_file',
                ),
              );
            }
          }
        }
      }

      final coversDir = Directory(p.join(root.path, coversDirName));
      if (await coversDir.exists()) {
        await for (final entity in coversDir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!referencedCovers.contains(name)) {
            try {
              freedBytes += await entity.length();
              await entity.delete();
              _cachedCoverNames.remove(name);
              orphanCovers++;
            } catch (error, stack) {
              unawaited(
                AppLogger.instance.recordWarning(
                  error,
                  stackTrace: stack,
                  source: 'favorite_image_store.audit_orphan_cover',
                ),
              );
            }
          }
        }
      }

      final brokenIds = <String>[];
      for (final img in _images) {
        final f = resolveFile(img);
        if (f == null || !await f.exists()) {
          brokenIds.add(img.id);
        }
      }

      var brokenRemoved = 0;
      if (removeBrokenRecords && brokenIds.isNotEmpty) {
        final brokenSet = brokenIds.toSet();
        _images.removeWhere((img) => brokenSet.contains(img.id));
        brokenRemoved = brokenIds.length;
        await _persistManifest();
        notifyListeners();
      }

      return FavoriteStorageAuditResult(
        orphanFilesRemoved: orphanFiles,
        orphanCoversRemoved: orphanCovers,
        freedBytes: freedBytes,
        missingFileRecords: brokenIds.length,
        brokenRecordsRemoved: brokenRemoved,
      );
    });
  }

  Future<FavoriteImageAlbum> createAlbum(String rawName) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final name = rawName.trim();
      if (name.isEmpty) throw ArgumentError('画册名称不能为空');
      if (_albums.any((a) => a.name.toLowerCase() == name.toLowerCase())) {
        throw StateError('已存在同名画册');
      }
      final now = DateTime.now();
      final album = FavoriteImageAlbum(
        id: 'alb_${now.microsecondsSinceEpoch}_${++_idSeq}',
        name: name,
        createdAt: now,
        updatedAt: now,
      );
      _albums.add(album);
      await _persistManifest();
      notifyListeners();
      return album;
    });
  }

  Future<void> renameAlbum(String albumId, String rawName) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final name = rawName.trim();
      if (name.isEmpty) throw ArgumentError('画册名称不能为空');
      final index = _albums.indexWhere((a) => a.id == albumId);
      if (index < 0) return;
      if (_albums.any(
        (a) => a.id != albumId && a.name.toLowerCase() == name.toLowerCase(),
      )) {
        throw StateError('已存在同名画册');
      }
      _albums[index] = _albums[index].copyWith(
        name: name,
        updatedAt: DateTime.now(),
      );
      await _persistManifest();
      notifyListeners();
    });
  }

  /// 删除画册：仅解除图片与该画册的绑定，绝不删除图片本体。
  Future<void> deleteAlbum(String albumId) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final before = _albums.length;
      _albums.removeWhere((a) => a.id == albumId);
      if (_albums.length == before) return;
      final now = DateTime.now();
      for (var i = 0; i < _images.length; i++) {
        final img = _images[i];
        if (img.albumIds.contains(albumId)) {
          _images[i] = img.copyWith(
            albumIds: img.albumIds.where((id) => id != albumId).toList(),
            updatedAt: now,
          );
        }
      }
      await _persistManifest();
      notifyListeners();
    });
  }

  Future<void> setImageAlbums(String imageId, Iterable<String> albumIds) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final index = _images.indexWhere((img) => img.id == imageId);
      if (index < 0) return;
      final valid = albumIds
          .where((aid) => _albums.any((a) => a.id == aid))
          .toSet()
          .toList(growable: false);
      _images[index] = _images[index].copyWith(
        albumIds: valid,
        updatedAt: DateTime.now(),
      );
      await _persistManifest();
      notifyListeners();
    });
  }

  Future<void> addImagesToAlbums(
    Iterable<String> imageIds,
    Iterable<String> albumIds,
  ) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final targetImages = imageIds.toSet();
      final validAlbums = albumIds
          .where((aid) => _albums.any((a) => a.id == aid))
          .toSet();
      if (targetImages.isEmpty || validAlbums.isEmpty) return;
      final now = DateTime.now();
      var changed = false;
      for (var i = 0; i < _images.length; i++) {
        final img = _images[i];
        if (!targetImages.contains(img.id)) continue;
        final merged = {...img.albumIds, ...validAlbums};
        if (merged.length == img.albumIds.length) continue;
        _images[i] = img.copyWith(
          albumIds: merged.toList(growable: false),
          updatedAt: now,
        );
        changed = true;
      }
      if (!changed) return;
      await _persistManifest();
      notifyListeners();
    });
  }

  /// 仅将指定图片移出目标画册，绝不删除图片本体文件。
  Future<int> removeImagesFromAlbum(Iterable<String> imageIds, String albumId) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final targetImages = imageIds.toSet();
      if (targetImages.isEmpty || albumId.isEmpty) return 0;
      final now = DateTime.now();
      var count = 0;
      for (var i = 0; i < _images.length; i++) {
        final img = _images[i];
        if (!targetImages.contains(img.id) || !img.albumIds.contains(albumId)) {
          continue;
        }
        _images[i] = img.copyWith(
          albumIds: img.albumIds.where((id) => id != albumId).toList(),
          updatedAt: now,
        );
        count++;
      }
      if (count == 0) return 0;
      await _persistManifest();
      notifyListeners();
      return count;
    });
  }

  Future<void> updateNote(String imageId, String note) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final index = _images.indexWhere((img) => img.id == imageId);
      if (index < 0) return;
      final trimmed = note.trim();
      if (_images[index].note == trimmed) return;
      _images[index] = _images[index].copyWith(
        note: trimmed,
        updatedAt: DateTime.now(),
      );
      await _persistManifest();
      notifyListeners();
    });
  }

  void _ensureWritable() {
    if (_manifestError != null) {
      throw StateError(_manifestError!);
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) =>
      _writeQueue.enqueue(action);

  Future<void> _persistManifest() async {
    _rebuildIndices();
    var root = _root;
    if (root == null) {
      root = await _directory();
      await root.create(recursive: true);
      _root = root;
    }
    final payload = jsonEncode({
      'version': manifestVersion,
      'albums': [for (final a in _albums) a.toJson()],
      'images': [for (final i in _images) i.toJson()],
    });
    await atomicWriteString(
      File(p.join(root.path, manifestName)),
      payload,
      createParent: false,
    );
    _rebuildIndices();
  }

  Future<({int width, int height})> _probeImageDimensions(
    Uint8List bytes,
  ) async {
    final fast = _probeHeaderDimensions(bytes);
    if (fast != null) return fast;
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          return (width: descriptor.width, height: descriptor.height);
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_image_store.probe_dimensions',
        ),
      );
      return (width: 0, height: 0);
    }
  }

  /// 纯 Dart 零拷贝解析 PNG / GIF / WebP / JPEG 头部尺寸，无需拷贝整图至原生解码缓冲区。
  static ({int width, int height})? _probeHeaderDimensions(Uint8List bytes) {
    final len = bytes.length;
    if (len < 10) return null;

    // PNG: 8-byte signature + IHDR chunk (width @16, height @20)
    if (len >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      final bd = ByteData.sublistView(bytes, 16, 24);
      final w = bd.getUint32(0);
      final h = bd.getUint32(4);
      if (w > 0 && h > 0) return (width: w, height: h);
    }

    // GIF: "GIF" + width @6 LE + height @8 LE
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
      final w = bytes[6] | (bytes[7] << 8);
      final h = bytes[8] | (bytes[9] << 8);
      if (w > 0 && h > 0) return (width: w, height: h);
    }

    // WebP: "RIFF"...."WEBP" + chunk ("VP8 ", "VP8L", "VP8X")
    if (len >= 25 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      if (len >= 30 &&
          bytes[12] == 0x56 &&
          bytes[13] == 0x50 &&
          bytes[14] == 0x38 &&
          bytes[15] == 0x20) {
        final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
        final h = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
        if (w > 0 && h > 0) return (width: w, height: h);
      } else if (bytes[12] == 0x56 &&
          bytes[13] == 0x50 &&
          bytes[14] == 0x38 &&
          bytes[15] == 0x4C) {
        final bits =
            bytes[21] |
            (bytes[22] << 8) |
            (bytes[23] << 16) |
            (bytes[24] << 24);
        final w = (bits & 0x3FFF) + 1;
        final h = ((bits >> 14) & 0x3FFF) + 1;
        if (w > 0 && h > 0) return (width: w, height: h);
      } else if (len >= 30 &&
          bytes[12] == 0x56 &&
          bytes[13] == 0x50 &&
          bytes[14] == 0x38 &&
          bytes[15] == 0x58) {
        final w = (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16)) + 1;
        final h = (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16)) + 1;
        if (w > 0 && h > 0) return (width: w, height: h);
      }
    }

    // JPEG: SOI (FF D8) -> scan markers until SOF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var offset = 2;
      while (offset + 4 < len) {
        if (bytes[offset] != 0xFF) break;
        while (offset < len && bytes[offset] == 0xFF) {
          offset++;
        }
        if (offset >= len) break;
        final marker = bytes[offset++];
        if (marker == 0xD8 ||
            marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)) {
          continue;
        }
        if (marker == 0xD9 || marker == 0xDA) break;
        if (offset + 2 > len) break;
        final segLen = (bytes[offset] << 8) | bytes[offset + 1];
        if (segLen < 2 || offset + segLen > len) break;
        final isSof =
            (marker >= 0xC0 && marker <= 0xC3) ||
            (marker >= 0xC5 && marker <= 0xC7) ||
            (marker >= 0xC9 && marker <= 0xCB) ||
            (marker >= 0xCD && marker <= 0xCF);
        if (isSof && offset + 7 < len) {
          final h = (bytes[offset + 3] << 8) | bytes[offset + 4];
          final w = (bytes[offset + 5] << 8) | bytes[offset + 6];
          if (w > 0 && h > 0) return (width: w, height: h);
          break;
        }
        offset += segLen;
      }
    }
    return null;
  }

  Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_image_store.delete_file',
        ),
      );
    }
  }
}
