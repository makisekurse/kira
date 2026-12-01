import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/sr_profile.dart';
import '../pages/reader/reader_sr_disk_cache.dart';

part 'sr_disk_cache_inventory.dart';

/// 结构化 WebP 超分持久化磁盘缓存。
///
/// 目录布局：`<app_support>/sr_cache/<comic>/<chapter>/<profileId>/<pageIndex>.webp`。
/// 缓存键完全与屏幕分辨率、横竖屏、线路域名及在线/离线来源解耦，
/// 在线阅读与离线下载共享同一份缓存，原图保持只读不可变。
class SrDiskCache extends ChangeNotifier {
  SrDiskCache._({Directory? rootOverride, Directory? legacyTempOverride})
    : _rootOverride = rootOverride,
      _legacyTempOverride = legacyTempOverride;

  static final SrDiskCache instance = SrDiskCache._();

  @visibleForTesting
  factory SrDiskCache.forTesting(
    Directory rootDir, {
    Directory? legacyTempDir,
  }) => SrDiskCache._(rootOverride: rootDir, legacyTempOverride: legacyTempDir);

  /// 创建独立目录实例（供注入自定义后端的场景隔离全局缓存）。
  factory SrDiskCache.isolated(Directory rootDir, {Directory? legacyTempDir}) =>
      SrDiskCache._(rootOverride: rootDir, legacyTempOverride: legacyTempDir);

  void _notifyChanged() => notifyListeners();

  static const String rootDirName = 'sr_cache';
  static const String _metaFileName = '_meta.json';
  static final RegExp _safeChars = RegExp(r'[^A-Za-z0-9._-]');

  final Directory? _rootOverride;
  final Directory? _legacyTempOverride;

  String? _resolvedRootPath;
  Future<String?>? _initFuture;
  bool _pruning = false;
  DateTime _lastPruneAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 内存章节已超分页索引：`"$comicPathWord|$chapterUuid|$profileId"` -> 已落盘页码集合。
  final Map<String, Set<int>> _chapterIndex = {};

  /// 已写入过 `_meta.json` 的键缓存，避免逐页重复覆写元数据文件。
  final Set<String> _writtenMetaKeys = {};

  /// 将任意标识转为文件系统安全的目录段，同时避免长名或特殊字符碰撞。
  static String safeSegment(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') {
      return '_${sha1.convert(utf8.encode(raw)).toString().substring(0, 12)}';
    }
    final sanitized = trimmed.replaceAll(_safeChars, '_');
    if (sanitized == trimmed && sanitized.length <= 72) {
      return sanitized;
    }
    final digest = sha1.convert(utf8.encode(raw)).toString().substring(0, 8);
    final head = sanitized.length > 56 ? sanitized.substring(0, 56) : sanitized;
    return '${head}_$digest';
  }

  static String chapterScopeKey(String comicPathWord, String chapterUuid) =>
      '$comicPathWord|$chapterUuid';

  static String _indexKey(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) => '$comicPathWord|$chapterUuid|$profileId';

  /// 解析并缓存根目录路径，之后 [peekCachedFileSync] 可 0ms 同步直出。
  Future<String?> ensureInitialized() async {
    if (_resolvedRootPath != null) return _resolvedRootPath;
    if (_initFuture != null) return _initFuture;
    final future = _resolveRootPath();
    _initFuture = future;
    try {
      final path = await future;
      _resolvedRootPath = path;
      return path;
    } finally {
      _initFuture = null;
    }
  }

  /// 重新解析默认应用支持目录（仅在未注入 [_rootOverride] 时生效）。
  /// 当目录发生变化（如测试切换临时目录或系统变更路径）时清空旧索引。
  Future<String?> refreshRootPath() async {
    if (_rootOverride != null) {
      _resolvedRootPath = _rootOverride.path;
      return _resolvedRootPath;
    }
    final next = await _resolveRootPath();
    if (next != _resolvedRootPath) {
      _resolvedRootPath = next;
      _chapterIndex.clear();
      _writtenMetaKeys.clear();
    }
    return _resolvedRootPath;
  }

  Future<String?> _resolveRootPath() async {
    if (_rootOverride != null) return _rootOverride.path;
    try {
      final support = await getApplicationSupportDirectory();
      return p.join(support.path, rootDirName);
    } catch (_) {
      return null;
    }
  }

  String? comicDirPathSync(String comicPathWord) {
    final root = _resolvedRootPath;
    if (root == null) return null;
    return p.join(root, safeSegment(comicPathWord));
  }

  String? chapterDirPathSync(String comicPathWord, String chapterUuid) {
    final comicDir = comicDirPathSync(comicPathWord);
    if (comicDir == null) return null;
    return p.join(comicDir, safeSegment(chapterUuid));
  }

  String? profileDirPathSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) {
    final chapterDir = chapterDirPathSync(comicPathWord, chapterUuid);
    if (chapterDir == null) return null;
    return p.join(chapterDir, safeSegment(profileId));
  }

  String? pageFilePathSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) {
    final profileDir = profileDirPathSync(
      comicPathWord,
      chapterUuid,
      profileId,
    );
    if (profileDir == null) return null;
    return p.join(profileDir, '$pageIndex.webp');
  }

  Future<String?> resolvePageFilePath(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) async {
    await ensureInitialized();
    return pageFilePathSync(comicPathWord, chapterUuid, profileId, pageIndex);
  }

  /// 一次性扫描章节指定 `profileId` 目录并刷新内存索引。
  Future<Set<int>> loadChapterIndex(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) async {
    final root = await ensureInitialized();
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    if (root == null) {
      _chapterIndex[key] = <int>{};
      return const <int>{};
    }
    final dirPath = profileDirPathSync(comicPathWord, chapterUuid, profileId)!;
    final dir = Directory(dirPath);
    final pages = <int>{};
    try {
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!name.endsWith('.webp')) continue;
          final stem = name.substring(0, name.length - 5);
          final pageIndex = int.tryParse(stem);
          if (pageIndex != null && pageIndex >= 0) {
            pages.add(pageIndex);
          }
        }
      }
    } catch (_) {}
    _chapterIndex[key] = pages;
    return Set<int>.unmodifiable(pages);
  }

  /// 同步检查该页是否命中磁盘 WebP 缓存；命中时返回对应 `File` 供首帧 `FileImage` 直出。
  File? peekCachedFileSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    final indexed = _chapterIndex[key];
    if (indexed == null || !indexed.contains(pageIndex)) return null;
    final path = pageFilePathSync(
      comicPathWord,
      chapterUuid,
      profileId,
      pageIndex,
    );
    if (path == null) return null;
    return File(path);
  }

  bool hasCachedPageSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    return _chapterIndex[key]?.contains(pageIndex) ?? false;
  }

  int cachedPageCountSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    return _chapterIndex[key]?.length ?? 0;
  }

  /// 扫描整部漫画各话已缓存的最高超分页数（不区分模型），供详情页与本地漫画展示超分徽标。
  Future<Map<String, int>> scanComicChapterCounts(String comicPathWord) async {
    final root = await ensureInitialized();
    if (root == null) return const {};
    final comicDir = Directory(comicDirPathSync(comicPathWord)!);
    if (!await comicDir.exists()) return const {};

    final result = <String, int>{};
    try {
      await for (final chapterEntity in comicDir.list(followLinks: false)) {
        if (chapterEntity is! Directory) continue;
        final chapterMeta = await _readMeta(chapterEntity.path);
        final chapterUuid =
            (chapterMeta?['chapterUuid'] as String?)?.trim() ??
            p.basename(chapterEntity.path);
        var maxPages = 0;
        await for (final profileEntity in chapterEntity.list(
          followLinks: false,
        )) {
          if (profileEntity is! Directory) continue;
          var count = 0;
          await for (final pageEntity in profileEntity.list(
            followLinks: false,
          )) {
            if (pageEntity is File && pageEntity.path.endsWith('.webp')) {
              count++;
            }
          }
          if (count > maxPages) maxPages = count;
        }
        if (maxPages > 0) {
          result[chapterUuid] = maxPages;
        }
      }
    } catch (_) {}
    return result;
  }

  /// 页面新落盘后调用：更新内存索引、懒写元数据、驱逐旧图片缓存并触发节流 LRU 清理。
  Future<void> markPageCached({
    required String comicPathWord,
    String? comicName,
    required String chapterUuid,
    String? chapterName,
    int? totalPages,
    required SrProfile profile,
    required int pageIndex,
    int limitMb = 512,
    Set<String> protectedChapterKeys = const {},
  }) async {
    final root = await ensureInitialized();
    if (root == null) return;
    final key = _indexKey(comicPathWord, chapterUuid, profile.id);
    final set = _chapterIndex.putIfAbsent(key, () => <int>{});
    set.add(pageIndex);

    final filePath = pageFilePathSync(
      comicPathWord,
      chapterUuid,
      profile.id,
      pageIndex,
    );
    if (filePath != null) {
      _evictFileFromImageCache(File(filePath));
    }

    await _ensureMetadata(
      comicPathWord: comicPathWord,
      comicName: comicName,
      chapterUuid: chapterUuid,
      chapterName: chapterName,
      totalPages: totalPages,
      profile: profile,
    );
    notifyListeners();

    if (limitMb > 0) {
      final now = DateTime.now();
      if (now.difference(_lastPruneAt) > const Duration(seconds: 15)) {
        _lastPruneAt = now;
        unawaited(
          pruneIfNeeded(
            limitMb: limitMb,
            protectedChapterKeys: protectedChapterKeys,
          ),
        );
      }
    }
  }

  /// 命中阅读时刷新章节最近访问时间，使热读章节在 LRU 中排在最后被淘汰。
  Future<void> touchChapter(
    String comicPathWord,
    String chapterUuid, {
    String? chapterName,
    int? totalPages,
  }) async {
    final root = await ensureInitialized();
    if (root == null) return;
    final chapterDir = Directory(
      chapterDirPathSync(comicPathWord, chapterUuid)!,
    );
    if (!await chapterDir.exists()) return;
    final meta = await _readMeta(chapterDir.path) ?? <String, dynamic>{};
    meta['chapterUuid'] = chapterUuid;
    if (chapterName != null && chapterName.trim().isNotEmpty) {
      meta['chapterName'] = chapterName.trim();
    }
    if (totalPages != null && totalPages > 0) {
      meta['totalPages'] = totalPages;
    }
    meta['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    await _writeMeta(chapterDir.path, meta);
  }

  /// 按章节粒度执行 LRU 容量回收，优先保留 [protectedChapterKeys] 中的在读/在队章节。
  Future<SrPruneResult> pruneIfNeeded({
    required int limitMb,
    Set<String> protectedChapterKeys = const {},
  }) async {
    if (limitMb <= 0 || _pruning) {
      return const SrPruneResult(deletedChapters: 0, freedBytes: 0);
    }
    _pruning = true;
    try {
      final root = await ensureInitialized();
      if (root == null) {
        return const SrPruneResult(deletedChapters: 0, freedBytes: 0);
      }
      final rootDir = Directory(root);
      if (!await rootDir.exists()) {
        return const SrPruneResult(deletedChapters: 0, freedBytes: 0);
      }

      final limitBytes = limitMb * 1024 * 1024;
      final targetBytes = (limitBytes * 0.85).round();
      final candidates = <_ChapterLruCandidate>[];
      var totalBytes = 0;

      await for (final comicEntity in rootDir.list(followLinks: false)) {
        if (comicEntity is! Directory) continue;
        final comicMeta = await _readMeta(comicEntity.path);
        final comicKey =
            (comicMeta?['comicPathWord'] as String?)?.trim() ??
            p.basename(comicEntity.path);

        await for (final chapterEntity in comicEntity.list(
          followLinks: false,
        )) {
          if (chapterEntity is! Directory) continue;
          final chapterMeta = await _readMeta(chapterEntity.path);
          final chapterKey =
              (chapterMeta?['chapterUuid'] as String?)?.trim() ??
              p.basename(chapterEntity.path);
          final measure = await _measureDir(chapterEntity);
          totalBytes += measure.bytes;
          final metaUpdated = (chapterMeta?['updatedAt'] as num?)?.toInt();
          final updatedAt = metaUpdated != null
              ? DateTime.fromMillisecondsSinceEpoch(metaUpdated)
              : measure.latestModified;
          candidates.add(
            _ChapterLruCandidate(
              dir: chapterEntity,
              comicPathWord: comicKey,
              chapterUuid: chapterKey,
              bytes: measure.bytes,
              updatedAt: updatedAt,
            ),
          );
        }
      }

      if (totalBytes <= limitBytes) {
        return const SrPruneResult(deletedChapters: 0, freedBytes: 0);
      }

      candidates.sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      var deletedChapters = 0;
      var freedBytes = 0;

      for (final item in candidates) {
        if (totalBytes <= targetBytes) break;
        final scope = chapterScopeKey(item.comicPathWord, item.chapterUuid);
        if (protectedChapterKeys.contains(scope)) continue;
        await _evictDirectoryImages(item.dir);
        try {
          await item.dir.delete(recursive: true);
        } catch (_) {}
        _invalidateChapterIndex(item.comicPathWord, item.chapterUuid);
        await _pruneEmptyParentDir(item.dir.parent);
        totalBytes -= item.bytes;
        freedBytes += item.bytes;
        deletedChapters++;
      }

      if (deletedChapters > 0) {
        notifyListeners();
      }
      return SrPruneResult(
        deletedChapters: deletedChapters,
        freedBytes: freedBytes,
      );
    } catch (_) {
      return const SrPruneResult(deletedChapters: 0, freedBytes: 0);
    } finally {
      _pruning = false;
    }
  }

  Future<void> _ensureMetadata({
    required String comicPathWord,
    String? comicName,
    required String chapterUuid,
    String? chapterName,
    int? totalPages,
    required SrProfile profile,
  }) async {
    final comicDir = comicDirPathSync(comicPathWord);
    final chapterDir = chapterDirPathSync(comicPathWord, chapterUuid);
    final profileDir = profileDirPathSync(
      comicPathWord,
      chapterUuid,
      profile.id,
    );
    if (comicDir == null || chapterDir == null || profileDir == null) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final comicMetaKey = 'c|$comicPathWord|${comicName ?? ''}';
    if (_writtenMetaKeys.add(comicMetaKey)) {
      final existing = await _readMeta(comicDir) ?? <String, dynamic>{};
      existing['comicPathWord'] = comicPathWord;
      if (comicName != null && comicName.trim().isNotEmpty) {
        existing['comicName'] = comicName.trim();
      }
      existing['updatedAt'] = nowMs;
      await _writeMeta(comicDir, existing);
    }

    final chapterMetaKey =
        'ch|$comicPathWord|$chapterUuid|${chapterName ?? ''}|${totalPages ?? 0}';
    if (_writtenMetaKeys.add(chapterMetaKey)) {
      final existing = await _readMeta(chapterDir) ?? <String, dynamic>{};
      existing['chapterUuid'] = chapterUuid;
      if (chapterName != null && chapterName.trim().isNotEmpty) {
        existing['chapterName'] = chapterName.trim();
      }
      if (totalPages != null && totalPages > 0) {
        existing['totalPages'] = totalPages;
      }
      existing['updatedAt'] = nowMs;
      await _writeMeta(chapterDir, existing);
    }

    final profileMetaKey = 'p|$comicPathWord|$chapterUuid|${profile.id}';
    if (_writtenMetaKeys.add(profileMetaKey)) {
      await _writeMeta(profileDir, <String, dynamic>{
        'profileId': profile.id,
        'displayName': profile.displayName,
        'updatedAt': nowMs,
      });
    }
  }

  void _invalidateChapterIndex(String comicPathWord, String chapterUuid) {
    final prefix = '$comicPathWord|$chapterUuid|';
    _chapterIndex.removeWhere((k, _) => k.startsWith(prefix));
    _writtenMetaKeys.removeWhere(
      (k) => k.contains('|$comicPathWord|$chapterUuid|'),
    );
  }

  void _invalidateComicIndex(String comicPathWord) {
    final prefix = '$comicPathWord|';
    _chapterIndex.removeWhere((k, _) => k.startsWith(prefix));
    _writtenMetaKeys.removeWhere((k) => k.contains('|$comicPathWord|'));
  }

  static void _evictFileFromImageCache(File file) {
    try {
      PaintingBinding.instance.imageCache.evict(FileImage(file));
    } catch (_) {
      // 尚未初始化 WidgetsBinding（纯 Dart 单测）时忽略。
    }
  }

  static Future<void> _evictDirectoryImages(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File && entity.path.endsWith('.webp')) {
          _evictFileFromImageCache(entity);
        }
      }
    } catch (_) {}
  }

  static Future<void> _pruneEmptyParentDir(Directory dir) async {
    try {
      if (!await dir.exists()) return;
      var hasSubDirOrWebp = false;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is Directory) {
          hasSubDirOrWebp = true;
          break;
        }
        if (entity is File && p.basename(entity.path) != _metaFileName) {
          hasSubDirOrWebp = true;
          break;
        }
      }
      if (!hasSubDirOrWebp) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> _readMeta(String dirPath) async {
    try {
      final file = File(p.join(dirPath, _metaFileName));
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  static Future<void> _writeMeta(
    String dirPath,
    Map<String, dynamic> data,
  ) async {
    try {
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final target = File(p.join(dirPath, _metaFileName));
      final tmp = File(
        '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await tmp.writeAsString(jsonEncode(data));
      try {
        await tmp.rename(target.path);
      } catch (_) {
        await tmp.copy(target.path);
        await tmp.delete();
      }
    } catch (_) {}
  }
}

class _ChapterLruCandidate {
  final Directory dir;
  final String comicPathWord;
  final String chapterUuid;
  final int bytes;
  final DateTime updatedAt;

  const _ChapterLruCandidate({
    required this.dir,
    required this.comicPathWord,
    required this.chapterUuid,
    required this.bytes,
    required this.updatedAt,
  });
}
