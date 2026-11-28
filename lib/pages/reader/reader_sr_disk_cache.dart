import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 超分/修复结果持久化磁盘缓存（`<tmp>/kira_sr_disk_cache/`，上限 256 MiB LRU）。
///
/// 供「后台多页预热」与「提前预热本话」落盘，下次进入阅读时约 15ms 直接解码复用，
/// 无需重新跑 Vulkan/ncnn 计算。
class ReaderSrDiskCache {
  ReaderSrDiskCache._();

  static final ReaderSrDiskCache instance = ReaderSrDiskCache._();

  static const int maxBytes = 256 * 1024 * 1024;
  static const String dirName = 'kira_sr_disk_cache';

  Directory? _cachedDir;
  bool _pruning = false;

  Future<Directory?> _resolveDir({bool create = false}) async {
    if (_cachedDir != null) {
      if (create && !await _cachedDir!.exists()) {
        await _cachedDir!.create(recursive: true);
      }
      return _cachedDir;
    }
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, dirName));
      if (create && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cachedDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  String _fileNameFor(String cacheKey) =>
      '${sha1.convert(utf8.encode(cacheKey))}.png';

  Future<bool> contains(String cacheKey) async {
    final dir = await _resolveDir();
    if (dir == null) return false;
    return File(p.join(dir.path, _fileNameFor(cacheKey))).exists();
  }

  /// 命中时返回已解码的 `ui.Image`（调用方负责 dispose）。
  Future<ui.Image?> readImage(String cacheKey) async {
    try {
      final dir = await _resolveDir();
      if (dir == null) return null;
      final file = File(p.join(dir.path, _fileNameFor(cacheKey)));
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      // 刷新 mtime 以维持磁盘 LRU 序
      unawaited(file.setLastModified(DateTime.now()).catchError((_) => file));
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        return frame.image;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  /// 将增强后的 `ui.Image`（内部先 clone，不依赖调用方生命周期）异步写入磁盘缓存。
  Future<void> writeImage(String cacheKey, ui.Image image) async {
    final owned = image.clone();
    try {
      final dir = await _resolveDir(create: true);
      if (dir == null) return;
      final pngData = await owned.toByteData(format: ui.ImageByteFormat.png);
      if (pngData == null) return;
      final bytes = pngData.buffer.asUint8List(
        pngData.offsetInBytes,
        pngData.lengthInBytes,
      );
      final target = File(p.join(dir.path, _fileNameFor(cacheKey)));
      final tmp = File(
        '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await tmp.writeAsBytes(bytes);
      await tmp.rename(target.path);
      unawaited(_pruneIfNeeded(dir));
    } catch (_) {
      // 磁盘缓存写入失败不影响前台阅读。
    } finally {
      owned.dispose();
    }
  }

  Future<void> _pruneIfNeeded(Directory dir) async {
    if (_pruning) return;
    _pruning = true;
    try {
      if (!await dir.exists()) return;
      final files = <(File, int, DateTime)>[];
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        total += stat.size;
        files.add((entity, stat.size, stat.modified));
      }
      if (total <= maxBytes) return;
      files.sort((a, b) => a.$3.compareTo(b.$3));
      for (final (file, size, _) in files) {
        if (total <= (maxBytes * 0.8).round()) break;
        try {
          await file.delete();
          total -= size;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _pruning = false;
    }
  }

  Future<void> clear() async {
    try {
      final dir = await _resolveDir();
      if (dir != null && await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }
}
