import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/sr_profile.dart';
import '../pages/reader/reader_sr_disk_cache.dart';
import 'app_logger.dart';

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

  /// 内存章节已超分页索引：`"$comicPathWord|$chapterUuid|$profileId"` -> `{pageIndex: fileName}`。
  final Map<String, Map<int, String>> _chapterIndex = {};

  /// 章节下已扫描到的所有可用 `profileId`（按画质优先级降序），供跨模型零重算直出复用。
  final Map<String, List<String>> _chapterProfilesIndex = {};

  /// 已写入过 `_meta.json` 的键缓存，避免逐页重复覆写元数据文件。
  final Set<String> _writtenMetaKeys = {};

  static int? parseCachedPageIndex(String fileName) {
    final lower = fileName.toLowerCase();
    String stem;
    if (lower.endsWith('.webp')) {
      stem = fileName.substring(0, fileName.length - 5);
    } else if (lower.endsWith('.jpg')) {
      stem = fileName.substring(0, fileName.length - 4);
    } else if (lower.endsWith('.jpeg')) {
      stem = fileName.substring(0, fileName.length - 5);
    } else {
      return null;
    }
    final index = int.tryParse(stem);
    return (index != null && index >= 0) ? index : null;
  }

  static bool isCachedPageFileName(String fileName) =>
      parseCachedPageIndex(fileName) != null;

  /// 画质优先级分数（高分优先，供跨模型零重算复用）。
  static int profilePriorityScore(String profileId) {
    final lower = profileId.toLowerCase();
    if (lower.contains('realcugan') && lower.contains('pro')) return 100;
    if (lower.contains('realcugan')) return 90;
    if (lower.contains('realesrgan')) return 85;
    if (lower.contains('waifu2x')) return 75;
    if (lower.startsWith('ai:')) return 70;
    if (lower.contains('artcnn')) return 60;
    if (lower.contains('anime4k_x2_l')) return 55;
    if (lower.contains('anime4k_x2_m')) return 50;
    if (lower.startsWith('fast:')) return 45;
    return 30;
  }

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
      _chapterProfilesIndex.clear();
      _writtenMetaKeys.clear();
    }
    return _resolvedRootPath;
  }

  /// 清空内存索引并广播变更（用于跨设备资源包导入后立即生效）。
  void invalidateAllIndices() {
    _chapterIndex.clear();
    _chapterProfilesIndex.clear();
    _writtenMetaKeys.clear();
    notifyListeners();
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
    int pageIndex, {
    String extension = 'webp',
  }) {
    final profileDir = profileDirPathSync(
      comicPathWord,
      chapterUuid,
      profileId,
    );
    if (profileDir == null) return null;
    final cleanExt = extension.startsWith('.')
        ? extension.substring(1)
        : extension;
    return p.join(profileDir, '$pageIndex.$cleanExt');
  }

  Future<String?> resolvePageFilePath(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex, {
    String extension = 'webp',
  }) async {
    await ensureInitialized();
    return pageFilePathSync(
      comicPathWord,
      chapterUuid,
      profileId,
      pageIndex,
      extension: extension,
    );
  }

  /// 一次性扫描章节指定 `profileId` 目录并刷新内存索引（同时兼容 `.jpg` 与 `.webp`）。
  Future<Set<int>> loadChapterIndex(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) async {
    final root = await ensureInitialized();
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    if (root == null) {
      _chapterIndex[key] = <int, String>{};
      return const <int>{};
    }
    final dirPath = profileDirPathSync(comicPathWord, chapterUuid, profileId)!;
    final dir = Directory(dirPath);
    final pages = <int, String>{};
    try {
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          final pageIndex = parseCachedPageIndex(name);
          if (pageIndex != null) {
            pages[pageIndex] = name;
          }
        }
      }
    } catch (_) {}
    _chapterIndex[key] = pages;
    if (pages.isNotEmpty) {
      _registerChapterProfile(comicPathWord, chapterUuid, profileId);
    }
    return Set<int>.unmodifiable(pages.keys);
  }

  /// 扫描章节目录下所有已存在的超分模型缓存（支持跨模型零重算复用，通常 < 2ms）。
  Future<List<String>> loadChapterAllProfiles(
    String comicPathWord,
    String chapterUuid,
  ) async {
    final root = await ensureInitialized();
    final scope = chapterScopeKey(comicPathWord, chapterUuid);
    if (root == null) {
      _chapterProfilesIndex[scope] = const <String>[];
      return const <String>[];
    }
    final chapterDir = Directory(
      chapterDirPathSync(comicPathWord, chapterUuid)!,
    );
    final foundProfiles = <String>[];
    try {
      if (await chapterDir.exists()) {
        await for (final entity in chapterDir.list(followLinks: false)) {
          if (entity is! Directory) continue;
          final meta = await _readMeta(entity.path);
          final profileId =
              _readMetaString(meta, 'profileId') ?? p.basename(entity.path);
          final pages = <int, String>{};
          await for (final pageEntity in entity.list(followLinks: false)) {
            if (pageEntity is! File) continue;
            final name = p.basename(pageEntity.path);
            final idx = parseCachedPageIndex(name);
            if (idx != null) {
              pages[idx] = name;
            }
          }
          final key = _indexKey(comicPathWord, chapterUuid, profileId);
          _chapterIndex[key] = pages;
          if (pages.isNotEmpty) {
            foundProfiles.add(profileId);
          }
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_disk_cache.load_chapter_all_profiles',
        ),
      );
    }

    foundProfiles.sort(
      (a, b) => profilePriorityScore(b).compareTo(profilePriorityScore(a)),
    );
    _chapterProfilesIndex[scope] = foundProfiles;
    return List<String>.unmodifiable(foundProfiles);
  }

  void _registerChapterProfile(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) {
    final scope = chapterScopeKey(comicPathWord, chapterUuid);
    final existing = _chapterProfilesIndex[scope];
    if (existing != null && existing.contains(profileId)) return;
    final list = existing == null ? <String>[] : List<String>.of(existing);
    list.add(profileId);
    list.sort(
      (a, b) => profilePriorityScore(b).compareTo(profilePriorityScore(a)),
    );
    _chapterProfilesIndex[scope] = list;
  }

  /// 同步检查该页是否命中指定模型磁盘缓存；命中时返回对应 `File` 供首帧 `FileImage` 直出。
  File? peekCachedFileSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    final fileName = _chapterIndex[key]?[pageIndex];
    if (fileName == null) return null;
    final profileDir = profileDirPathSync(
      comicPathWord,
      chapterUuid,
      profileId,
    );
    if (profileDir == null) return null;
    return File(p.join(profileDir, fileName));
  }

  /// 同步按优先级查找该页的最佳可用超分缓存：
  /// 先查 [preferredProfileId]，若未命中且允许 [allowCrossProfile]，
  /// 自动复用同章节已落盘的高画质缓存（平板导入到手机时 0ms 零重算直出）。
  ({File file, String profileId, bool reusedOtherProfile})?
  peekBestCachedPageSync(
    String comicPathWord,
    String chapterUuid,
    int pageIndex, {
    String? preferredProfileId,
    bool allowCrossProfile = true,
  }) {
    if (preferredProfileId != null && preferredProfileId.isNotEmpty) {
      final exact = peekCachedFileSync(
        comicPathWord,
        chapterUuid,
        preferredProfileId,
        pageIndex,
      );
      if (exact != null) {
        return (
          file: exact,
          profileId: preferredProfileId,
          reusedOtherProfile: false,
        );
      }
    }
    if (!allowCrossProfile) return null;
    final scope = chapterScopeKey(comicPathWord, chapterUuid);
    final profiles = _chapterProfilesIndex[scope];
    if (profiles == null || profiles.isEmpty) return null;
    for (final pid in profiles) {
      if (pid == preferredProfileId) continue;
      final file = peekCachedFileSync(
        comicPathWord,
        chapterUuid,
        pid,
        pageIndex,
      );
      if (file != null) {
        return (file: file, profileId: pid, reusedOtherProfile: true);
      }
    }
    return null;
  }

  bool hasChapterIndexLoaded(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) => _chapterIndex.containsKey(
    _indexKey(comicPathWord, chapterUuid, profileId),
  );

  Set<int> cachedPageIndicesSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    final pages = _chapterIndex[key];
    if (pages == null || pages.isEmpty) return const <int>{};
    return Set<int>.unmodifiable(pages.keys);
  }

  bool hasCachedPageSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    return _chapterIndex[key]?.containsKey(pageIndex) ?? false;
  }

  int cachedPageCountSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) {
    final key = _indexKey(comicPathWord, chapterUuid, profileId);
    return _chapterIndex[key]?.length ?? 0;
  }

  /// 扫描整部漫画各话已缓存的最高超分页数与批量完成标记（不区分模型）。
  Future<Map<String, SrChapterCacheInfo>> scanComicChapterCacheInfo(
    String comicPathWord,
  ) async {
    final root = await ensureInitialized();
    if (root == null) return const {};
    final comicDirPath = comicDirPathSync(comicPathWord)!;
    if (!await Directory(comicDirPath).exists()) return const {};
    try {
      return await Isolate.run(() => _scanComicChapterCacheSync(comicDirPath));
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_disk_cache.scan_comic_chapters',
        ),
      );
      return const {};
    }
  }

  static Map<String, SrChapterCacheInfo> _scanComicChapterCacheSync(
    String comicDirPath,
  ) {
    final comicDir = Directory(comicDirPath);
    if (!comicDir.existsSync()) return const {};
    final result = <String, SrChapterCacheInfo>{};
    for (final chapterEntity in comicDir.listSync(followLinks: false)) {
      if (chapterEntity is! Directory) continue;
      final chapterMeta = SrDiskCacheInventoryOps._readMetaSync(
        chapterEntity.path,
      );
      final chapterUuid =
          _readMetaString(chapterMeta, 'chapterUuid') ??
          p.basename(chapterEntity.path);
      final batchCompleted = chapterMeta?['batchCompleted'] == true;
      var maxPages = 0;
      for (final profileEntity in chapterEntity.listSync(followLinks: false)) {
        if (profileEntity is! Directory) continue;
        var count = 0;
        for (final pageEntity in profileEntity.listSync(followLinks: false)) {
          if (pageEntity is File &&
              isCachedPageFileName(p.basename(pageEntity.path))) {
            count++;
          }
        }
        if (count > maxPages) maxPages = count;
      }
      if (maxPages > 0) {
        result[chapterUuid] = SrChapterCacheInfo(
          maxPages: maxPages,
          batchCompleted: batchCompleted,
        );
      }
    }
    return result;
  }

  /// 扫描整部漫画各话已缓存的最高超分页数（不区分模型）。
  Future<Map<String, int>> scanComicChapterCounts(String comicPathWord) async {
    final info = await scanComicChapterCacheInfo(comicPathWord);
    return {for (final entry in info.entries) entry.key: entry.value.maxPages};
  }

  /// 标记章节的后台批量超分队列已完整完成（用于已下载章节准确展示完成星标）。
  Future<void> markChapterBatchCompleted({
    required String comicPathWord,
    required String chapterUuid,
    String? chapterName,
    int? totalPages,
  }) async {
    final root = await ensureInitialized();
    if (root == null) return;
    final chapterDirPath = chapterDirPathSync(comicPathWord, chapterUuid);
    if (chapterDirPath == null) return;
    final chapterDir = Directory(chapterDirPath);
    if (!await chapterDir.exists()) return;
    final meta = await _readMeta(chapterDir.path) ?? <String, dynamic>{};
    meta['chapterUuid'] = chapterUuid;
    if (chapterName != null && chapterName.trim().isNotEmpty) {
      meta['chapterName'] = chapterName.trim();
    }
    if (totalPages != null && totalPages > 0) {
      meta['totalPages'] = totalPages;
    }
    meta['batchCompleted'] = true;
    meta['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    await _writeMeta(chapterDir.path, meta);
    notifyListeners();
  }

  /// 标记章节超分数据为跨设备导入成果（`imported: true`），
  /// 在自动 LRU 淘汰与「一键清理可再生缓存 / 清空超分缓存」中默认跳过保护。
  Future<void> markChapterImported({
    required String comicPathWord,
    String? comicName,
    required String chapterUuid,
    String? chapterName,
    int? totalPages,
  }) async {
    final root = await ensureInitialized();
    if (root == null) return;
    final comicDirPath = comicDirPathSync(comicPathWord);
    final chapterDirPath = chapterDirPathSync(comicPathWord, chapterUuid);
    if (comicDirPath == null || chapterDirPath == null) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    final comicMeta = await _readMeta(comicDirPath) ?? <String, dynamic>{};
    comicMeta['comicPathWord'] = comicPathWord;
    if (comicName != null && comicName.trim().isNotEmpty) {
      comicMeta['comicName'] = comicName.trim();
    }
    comicMeta['updatedAt'] = nowMs;
    await _writeMeta(comicDirPath, comicMeta);

    final chapterMeta = await _readMeta(chapterDirPath) ?? <String, dynamic>{};
    chapterMeta['chapterUuid'] = chapterUuid;
    if (chapterName != null && chapterName.trim().isNotEmpty) {
      chapterMeta['chapterName'] = chapterName.trim();
    }
    if (totalPages != null && totalPages > 0) {
      chapterMeta['totalPages'] = totalPages;
    }
    chapterMeta['imported'] = true;
    chapterMeta['importedAt'] ??= nowMs;
    chapterMeta['updatedAt'] = nowMs;
    await _writeMeta(chapterDirPath, chapterMeta);
  }

  /// 页面新落盘后调用：更新内存索引、清理旧扩展名冗余、懒写元数据并触发节流 LRU 清理。
  Future<void> markPageCached({
    required String comicPathWord,
    String? comicName,
    required String chapterUuid,
    String? chapterName,
    int? totalPages,
    required SrProfile profile,
    required int pageIndex,
    String? actualFilePath,
    int limitMb = 512,
    Set<String> protectedChapterKeys = const {},
    Set<String> Function()? protectedChapterKeysProvider,
  }) async {
    final root = await ensureInitialized();
    if (root == null) return;
    final key = _indexKey(comicPathWord, chapterUuid, profile.id);
    final map = _chapterIndex.putIfAbsent(key, () => <int, String>{});
    final prevFileName = map[pageIndex];
    final fileName = actualFilePath != null && actualFilePath.isNotEmpty
        ? p.basename(actualFilePath)
        : '$pageIndex.webp';
    map[pageIndex] = fileName;
    _registerChapterProfile(comicPathWord, chapterUuid, profile.id);

    final profileDir = profileDirPathSync(
      comicPathWord,
      chapterUuid,
      profile.id,
    );
    if (profileDir != null) {
      final newFile = File(p.join(profileDir, fileName));
      evictFileFromImageCache(newFile);
      if (prevFileName != null && prevFileName != fileName) {
        final stale = File(p.join(profileDir, prevFileName));
        evictFileFromImageCache(stale);
        try {
          if (await stale.exists()) await stale.delete();
        } catch (_) {}
      }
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
      if (now.difference(_lastPruneAt) > const Duration(seconds: 30)) {
        _lastPruneAt = now;
        final protected =
            protectedChapterKeysProvider?.call() ?? protectedChapterKeys;
        unawaited(
          pruneIfNeeded(limitMb: limitMb, protectedChapterKeys: protected),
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
      // 递归 stat 与 _meta.json 扫描移至后台 Isolate，避免阅读或批量超分期间阻塞主线程。
      final scan = await Isolate.run(() => _scanLruCandidatesSync(root));
      var totalBytes = scan.totalBytes;

      if (totalBytes <= limitBytes) {
        return const SrPruneResult(deletedChapters: 0, freedBytes: 0);
      }

      final candidates = scan.candidates
        ..sort((a, b) => a.updatedAtMs.compareTo(b.updatedAtMs));
      var deletedChapters = 0;
      var freedBytes = 0;

      for (final item in candidates) {
        if (totalBytes <= targetBytes) break;
        final scope = chapterScopeKey(item.comicPathWord, item.chapterUuid);
        if (item.imported || protectedChapterKeys.contains(scope)) continue;
        final dir = Directory(item.dirPath);
        await _evictDirectoryImages(dir);
        try {
          if (await dir.exists()) await dir.delete(recursive: true);
        } catch (e, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              e,
              stackTrace: stack,
              source: 'sr_disk_cache.prune_delete',
            ),
          );
        }
        _invalidateChapterIndex(item.comicPathWord, item.chapterUuid);
        await _pruneEmptyParentDir(dir.parent);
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
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_disk_cache.prune',
        ),
      );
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
    _chapterProfilesIndex.remove(chapterScopeKey(comicPathWord, chapterUuid));
    _writtenMetaKeys.removeWhere(
      (k) => k.contains('|$comicPathWord|$chapterUuid|'),
    );
  }

  void _invalidateComicIndex(String comicPathWord) {
    final prefix = '$comicPathWord|';
    _chapterIndex.removeWhere((k, _) => k.startsWith(prefix));
    _chapterProfilesIndex.removeWhere((k, _) => k.startsWith(prefix));
    _writtenMetaKeys.removeWhere((k) => k.contains('|$comicPathWord|'));
  }

  static final Map<String, Set<ImageProvider>> _renderedProvidersByPath = {};
  static const int _maxTrackedRenderedPaths = 256;

  /// 登记为落盘超分图创建的 `ResizeImage` 等封装 Provider，确保驱逐/覆写文件时同步清理
  /// `ImageCache` 中的封顶纹理键，杜绝僵尸纹理滞留。
  static void registerRenderedImageProvider(
    String path,
    ImageProvider provider,
  ) {
    final providers =
        _renderedProvidersByPath.remove(path) ?? <ImageProvider>{};
    providers.add(provider);
    _renderedProvidersByPath[path] = providers;
    while (_renderedProvidersByPath.length > _maxTrackedRenderedPaths) {
      _renderedProvidersByPath.remove(_renderedProvidersByPath.keys.first);
    }
  }

  static void evictFileFromImageCache(File file) {
    try {
      final cache = PaintingBinding.instance.imageCache;
      cache.evict(FileImage(file));
      final tracked = _renderedProvidersByPath.remove(file.path);
      if (tracked != null) {
        for (final provider in tracked) {
          cache.evict(provider);
        }
      }
    } catch (_) {
      // 尚未初始化 WidgetsBinding（纯 Dart 单测）时忽略。
    }
  }

  static Future<void> _evictDirectoryImages(Directory dir) async {
    try {
      final cache = PaintingBinding.instance.imageCache;
      if (cache.currentSize == 0 && _renderedProvidersByPath.isEmpty) return;
      final prefix = dir.path.endsWith(Platform.pathSeparator)
          ? dir.path
          : '${dir.path}${Platform.pathSeparator}';
      final matchedPaths = <String>[
        for (final path in _renderedProvidersByPath.keys)
          if (path == dir.path || path.startsWith(prefix)) path,
      ];
      for (final path in matchedPaths) {
        evictFileFromImageCache(File(path));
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

  static String? _readMetaString(Map<String, dynamic>? meta, String key) {
    final value = meta?[key];
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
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
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_disk_cache.write_meta',
        ),
      );
    }
  }
}

class _ChapterLruCandidate {
  final String dirPath;
  final String comicPathWord;
  final String chapterUuid;
  final int bytes;
  final int updatedAtMs;
  final bool imported;

  const _ChapterLruCandidate({
    required this.dirPath,
    required this.comicPathWord,
    required this.chapterUuid,
    required this.bytes,
    required this.updatedAtMs,
    this.imported = false,
  });
}

Map<String, dynamic>? _readMetaSync(String dirPath) {
  try {
    final file = File(p.join(dirPath, SrDiskCache._metaFileName));
    if (!file.existsSync()) return null;
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is Map<String, dynamic>) return decoded;
  } catch (_) {}
  return null;
}

({int totalBytes, List<_ChapterLruCandidate> candidates})
_scanLruCandidatesSync(String rootPath) {
  final rootDir = Directory(rootPath);
  if (!rootDir.existsSync()) {
    return (totalBytes: 0, candidates: <_ChapterLruCandidate>[]);
  }
  final candidates = <_ChapterLruCandidate>[];
  var totalBytes = 0;

  for (final comicEntity in rootDir.listSync(followLinks: false)) {
    if (comicEntity is! Directory) continue;
    final comicMeta = _readMetaSync(comicEntity.path);
    final comicKey =
        SrDiskCache._readMetaString(comicMeta, 'comicPathWord') ??
        p.basename(comicEntity.path);

    for (final chapterEntity in comicEntity.listSync(followLinks: false)) {
      if (chapterEntity is! Directory) continue;
      final chapterMeta = _readMetaSync(chapterEntity.path);
      final chapterKey =
          SrDiskCache._readMetaString(chapterMeta, 'chapterUuid') ??
          p.basename(chapterEntity.path);
      final imported = chapterMeta?['imported'] == true;

      var bytes = 0;
      var latestMs = 0;
      try {
        for (final entry in chapterEntity.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (entry is! File) continue;
          final stat = entry.statSync();
          bytes += stat.size;
          final modMs = stat.modified.millisecondsSinceEpoch;
          if (modMs > latestMs) latestMs = modMs;
        }
      } catch (_) {}

      totalBytes += bytes;
      final metaUpdated = (chapterMeta?['updatedAt'] as num?)?.toInt();
      candidates.add(
        _ChapterLruCandidate(
          dirPath: chapterEntity.path,
          comicPathWord: comicKey,
          chapterUuid: chapterKey,
          bytes: bytes,
          updatedAtMs: metaUpdated ?? latestMs,
          imported: imported,
        ),
      );
    }
  }
  return (totalBytes: totalBytes, candidates: candidates);
}
