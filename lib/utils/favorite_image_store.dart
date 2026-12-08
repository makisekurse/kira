import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/favorite_image.dart';
import 'app_logger.dart';
import 'json_helpers.dart';
import 'reader_image_saver.dart';

/// 离线永久图片收藏仓库。
///
/// 图片文件无损保存在应用文档目录 `<app_docs>/favorite_images/files/`，
/// 清单保存在 `<app_docs>/favorite_images/manifest_v1.json`，不混入系统相册，
/// 也不受临时缓存或超分缓存清理影响。
class FavoriteImageStore extends ChangeNotifier {
  static final FavoriteImageStore _instance = FavoriteImageStore._();
  factory FavoriteImageStore() => _instance;

  FavoriteImageStore._({Future<Directory> Function()? directory})
    : _directory = directory ?? _defaultDirectory;

  FavoriteImageStore.forTesting({required Directory rootDirectory})
    : this._(directory: () async => rootDirectory);

  static const String directoryName = 'favorite_images';
  static const String filesDirName = 'files';
  static const String manifestName = 'manifest_v1.json';
  static const int manifestVersion = 1;

  final Future<Directory> Function() _directory;
  Directory? _root;
  Future<void>? _loading;
  bool _loaded = false;
  Future<void>? _writeTail;
  String? _manifestError;
  int _idSeq = 0;

  final List<FavoriteImage> _images = [];
  final List<FavoriteImageAlbum> _albums = [];

  bool get isLoaded => _loaded;
  String? get manifestError => _manifestError;
  List<FavoriteImage> get images => List.unmodifiable(_images);
  List<FavoriteImageAlbum> get albums => List.unmodifiable(_albums);
  int get imageCount => _images.length;

  int get totalBytes {
    var sum = 0;
    for (final img in _images) {
      sum += img.fileSize;
    }
    return sum;
  }

  static Future<Directory> _defaultDirectory() async => Directory(
    p.join((await getApplicationDocumentsDirectory()).path, directoryName),
  );

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _loadFromDisk().whenComplete(() => _loading = null);
  }

  Future<void> reload() async {
    final pending = _writeTail;
    if (pending != null) await pending;
    _loaded = false;
    _manifestError = null;
    _images.clear();
    _albums.clear();
    await ensureLoaded();
    notifyListeners();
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

  bool isCollected(String sourceKey) =>
      _images.any((img) => img.sourceKey == sourceKey);

  FavoriteImage? findBySourceKey(String sourceKey) {
    for (final img in _images) {
      if (img.sourceKey == sourceKey) return img;
    }
    return null;
  }

  FavoriteImage? findById(String id) {
    for (final img in _images) {
      if (img.id == id) return img;
    }
    return null;
  }

  /// 判断漫画指定单页是否已收藏（不区分原图或超分）。
  bool isComicPageCollected(String chapterUuid, int pageNumber) {
    for (final img in _images) {
      if (img.sourceKind == FavoriteImageSourceKind.comic &&
          !img.isSpreadStitch &&
          img.chapterOrVolumeId == chapterUuid &&
          img.pageNumber == pageNumber) {
        return true;
      }
    }
    return false;
  }

  /// 查找漫画指定单页已收藏的记录（优先返回高清超分版）。
  FavoriteImage? findComicPage(String chapterUuid, int pageNumber) {
    FavoriteImage? fallback;
    for (final img in _images) {
      if (img.sourceKind == FavoriteImageSourceKind.comic &&
          !img.isSpreadStitch &&
          img.chapterOrVolumeId == chapterUuid &&
          img.pageNumber == pageNumber) {
        if (img.isEnhanced) return img;
        fallback ??= img;
      }
    }
    return fallback;
  }

  /// 查找漫画跨页拼图收藏记录（不区分原图或超分）。
  FavoriteImage? findComicSpread(String chapterUuid, int pageA, int pageB) {
    final first = pageA <= pageB ? pageA : pageB;
    final second = pageA <= pageB ? pageB : pageA;
    for (final img in _images) {
      if (img.sourceKind != FavoriteImageSourceKind.comic ||
          !img.isSpreadStitch ||
          img.chapterOrVolumeId != chapterUuid) {
        continue;
      }
      final a = img.pageNumber;
      final b = img.spreadEndPageNumber!;
      final lo = a <= b ? a : b;
      final hi = a <= b ? b : a;
      if (lo == first && hi == second) return img;
    }
    return null;
  }

  int countInAlbum(String albumId) {
    var count = 0;
    for (final img in _images) {
      if (img.albumIds.contains(albumId)) count++;
    }
    return count;
  }

  Future<FavoriteImage> addImage({
    required Uint8List bytes,
    required FavoriteImageContext context,
    List<String> albumIds = const [],
    String note = '',
  }) {
    return _enqueue(() async {
      await ensureLoaded();
      _ensureWritable();
      final sourceKey = context.sourceKey;
      final existing = findBySourceKey(sourceKey);
      if (existing != null) {
        final existingFile = resolveFile(existing);
        if (existingFile != null && await existingFile.exists()) {
          return existing;
        }
        // 记录存在但文件遗失时，原地补写文件。
        _images.removeWhere((e) => e.id == existing.id);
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

      final validAlbumIds = albumIds
          .where((aid) => _albums.any((a) => a.id == aid))
          .toSet()
          .toList(growable: false);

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
        albumIds: validAlbumIds,
        note: note.trim(),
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
      return record;
    });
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
      final files = [for (final img in matched) resolveFile(img)];
      _images.removeWhere((img) => img.sourceKey == sourceKey);
      await _persistManifest();
      for (final file in files) {
        if (file != null) await _safeDeleteFile(file);
      }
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
      final files = [for (final img in removed) resolveFile(img)];
      _images.removeWhere((img) => idSet.contains(img.id));
      await _persistManifest();
      for (final file in files) {
        if (file != null) await _safeDeleteFile(file);
      }
      notifyListeners();
      return removed.length;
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

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final prev = _writeTail;
    final completer = Completer<T>();
    Future<void> run() async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    }

    final next = prev == null
        ? run()
        : prev.catchError((_) {}).then((_) => run());
    _writeTail = next;
    unawaited(
      next.whenComplete(() {
        if (identical(_writeTail, next)) _writeTail = null;
      }),
    );
    return completer.future;
  }

  Future<void> _persistManifest() async {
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
    final tmp = File(p.join(root.path, '$manifestName.tmp'));
    final target = File(p.join(root.path, manifestName));
    await tmp.writeAsString(payload, flush: true);
    await tmp.rename(target.path);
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
