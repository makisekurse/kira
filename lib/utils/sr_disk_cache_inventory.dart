part of 'sr_disk_cache.dart';

class SrChapterCacheInfo {
  final int maxPages;
  final bool batchCompleted;

  const SrChapterCacheInfo({
    required this.maxPages,
    required this.batchCompleted,
  });

  /// 仅当整话批量超分完成或已缓存页数覆盖整话页数时，视为该章节超分完成。
  bool isCompleteFor(int totalPages) {
    if (maxPages <= 0) return false;
    if (batchCompleted) return true;
    return totalPages > 0 && maxPages >= totalPages;
  }
}

class SrPruneResult {
  final int deletedChapters;
  final int freedBytes;

  const SrPruneResult({
    required this.deletedChapters,
    required this.freedBytes,
  });
}

class SrCacheProfileEntry {
  final String comicPathWord;
  final String chapterUuid;
  final String profileId;
  final String displayName;
  final int pageCount;
  final int bytes;
  final String dirPath;

  const SrCacheProfileEntry({
    required this.comicPathWord,
    required this.chapterUuid,
    required this.profileId,
    required this.displayName,
    required this.pageCount,
    required this.bytes,
    required this.dirPath,
  });
}

class SrCacheChapterEntry {
  final String comicPathWord;
  final String chapterUuid;
  final String chapterName;
  final int? totalPages;
  final int pageCount;
  final int bytes;
  final DateTime updatedAt;
  final String dirPath;
  final List<SrCacheProfileEntry> profiles;

  const SrCacheChapterEntry({
    required this.comicPathWord,
    required this.chapterUuid,
    required this.chapterName,
    required this.totalPages,
    required this.pageCount,
    required this.bytes,
    required this.updatedAt,
    required this.dirPath,
    required this.profiles,
  });
}

class SrCacheComicEntry {
  final String comicPathWord;
  final String comicName;
  final int pageCount;
  final int bytes;
  final String dirPath;
  final List<SrCacheChapterEntry> chapters;

  const SrCacheComicEntry({
    required this.comicPathWord,
    required this.comicName,
    required this.pageCount,
    required this.bytes,
    required this.dirPath,
    required this.chapters,
  });
}

class SrCacheInventory {
  final int totalBytes;
  final int totalPages;
  final List<SrCacheComicEntry> comics;

  const SrCacheInventory({
    required this.totalBytes,
    required this.totalPages,
    required this.comics,
  });

  static const empty = SrCacheInventory(
    totalBytes: 0,
    totalPages: 0,
    comics: <SrCacheComicEntry>[],
  );
}

class _DirMeasure {
  final int bytes;
  final int webpCount;
  final DateTime latestModified;

  const _DirMeasure({
    required this.bytes,
    required this.webpCount,
    required this.latestModified,
  });
}

extension SrDiskCacheInventoryOps on SrDiskCache {
  Future<_DirMeasure> _measureDir(Directory dir) async {
    var bytes = 0;
    var webpCount = 0;
    var latest = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      if (!await dir.exists()) {
        return _DirMeasure(bytes: 0, webpCount: 0, latestModified: latest);
      }
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        bytes += stat.size;
        if (SrDiskCache.isCachedPageFileName(p.basename(entity.path))) {
          webpCount++;
        }
        if (stat.modified.isAfter(latest)) {
          latest = stat.modified;
        }
      }
    } catch (_) {}
    return _DirMeasure(
      bytes: bytes,
      webpCount: webpCount,
      latestModified: latest,
    );
  }

  /// 遍历结构化超分缓存树（「漫画 → 章节 → 模型」），按占用体积降序排列。
  Future<SrCacheInventory> inspectInventory() async {
    final root = await ensureInitialized();
    if (root == null) return SrCacheInventory.empty;
    final rootDir = Directory(root);
    if (!await rootDir.exists()) return SrCacheInventory.empty;

    final comics = <SrCacheComicEntry>[];
    var totalBytes = 0;
    var totalPages = 0;

    try {
      await for (final comicEntity in rootDir.list(followLinks: false)) {
        if (comicEntity is! Directory) continue;
        final comicMeta = await SrDiskCache._readMeta(comicEntity.path);
        final comicPathWord =
            (comicMeta?['comicPathWord'] as String?)?.trim() ??
            p.basename(comicEntity.path);
        final comicName =
            (comicMeta?['comicName'] as String?)?.trim() ?? comicPathWord;

        final chapters = <SrCacheChapterEntry>[];
        var comicBytes = 0;
        var comicPages = 0;

        await for (final chapterEntity in comicEntity.list(
          followLinks: false,
        )) {
          if (chapterEntity is! Directory) continue;
          final chapterMeta = await SrDiskCache._readMeta(chapterEntity.path);
          final chapterUuid =
              (chapterMeta?['chapterUuid'] as String?)?.trim() ??
              p.basename(chapterEntity.path);
          final chapterName =
              (chapterMeta?['chapterName'] as String?)?.trim() ?? chapterUuid;
          final chapterTotalPages = (chapterMeta?['totalPages'] as num?)
              ?.toInt();

          final profiles = <SrCacheProfileEntry>[];
          var chapterBytes = 0;
          var chapterPages = 0;
          var latest = DateTime.fromMillisecondsSinceEpoch(0);

          await for (final profileEntity in chapterEntity.list(
            followLinks: false,
          )) {
            if (profileEntity is! Directory) continue;
            final profileMeta = await SrDiskCache._readMeta(profileEntity.path);
            final profileId =
                (profileMeta?['profileId'] as String?)?.trim() ??
                p.basename(profileEntity.path);
            final displayName =
                (profileMeta?['displayName'] as String?)?.trim() ??
                SrProfile.labelForProfileId(profileId);
            final measure = await _measureDir(profileEntity);
            if (measure.webpCount == 0 && measure.bytes == 0) continue;
            if (measure.latestModified.isAfter(latest)) {
              latest = measure.latestModified;
            }
            chapterBytes += measure.bytes;
            chapterPages += measure.webpCount;
            profiles.add(
              SrCacheProfileEntry(
                comicPathWord: comicPathWord,
                chapterUuid: chapterUuid,
                profileId: profileId,
                displayName: displayName,
                pageCount: measure.webpCount,
                bytes: measure.bytes,
                dirPath: profileEntity.path,
              ),
            );
          }

          if (profiles.isEmpty) continue;
          profiles.sort((a, b) => b.bytes.compareTo(a.bytes));
          final metaUpdated = (chapterMeta?['updatedAt'] as num?)?.toInt();
          final updatedAt = metaUpdated != null
              ? DateTime.fromMillisecondsSinceEpoch(metaUpdated)
              : latest;
          comicBytes += chapterBytes;
          comicPages += chapterPages;
          chapters.add(
            SrCacheChapterEntry(
              comicPathWord: comicPathWord,
              chapterUuid: chapterUuid,
              chapterName: chapterName,
              totalPages: chapterTotalPages,
              pageCount: chapterPages,
              bytes: chapterBytes,
              updatedAt: updatedAt,
              dirPath: chapterEntity.path,
              profiles: profiles,
            ),
          );
        }

        if (chapters.isEmpty) continue;
        chapters.sort((a, b) => b.bytes.compareTo(a.bytes));
        totalBytes += comicBytes;
        totalPages += comicPages;
        comics.add(
          SrCacheComicEntry(
            comicPathWord: comicPathWord,
            comicName: comicName,
            pageCount: comicPages,
            bytes: comicBytes,
            dirPath: comicEntity.path,
            chapters: chapters,
          ),
        );
      }
    } catch (_) {}

    comics.sort((a, b) => b.bytes.compareTo(a.bytes));
    return SrCacheInventory(
      totalBytes: totalBytes,
      totalPages: totalPages,
      comics: comics,
    );
  }

  /// 删除指定「漫画 → 章节 → 模型」的持久化超分缓存。
  Future<void> deleteProfileCache({
    required String comicPathWord,
    required String chapterUuid,
    required String profileId,
    String? dirPath,
  }) async {
    await ensureInitialized();
    final targetPath =
        dirPath ?? profileDirPathSync(comicPathWord, chapterUuid, profileId);
    if (targetPath != null) {
      final dir = Directory(targetPath);
      await SrDiskCache._evictDirectoryImages(dir);
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
      await SrDiskCache._pruneEmptyParentDir(dir.parent);
      await SrDiskCache._pruneEmptyParentDir(dir.parent.parent);
    }
    _chapterIndex.remove(
      SrDiskCache._indexKey(comicPathWord, chapterUuid, profileId),
    );
    final scope = SrDiskCache.chapterScopeKey(comicPathWord, chapterUuid);
    final profiles = _chapterProfilesIndex[scope];
    if (profiles != null) {
      profiles.remove(profileId);
      if (profiles.isEmpty) {
        _chapterProfilesIndex.remove(scope);
      }
    }
    _writtenMetaKeys.remove('p|$comicPathWord|$chapterUuid|$profileId');
    _notifyChanged();
  }

  /// 删除指定章节全部模型的持久化超分缓存。
  Future<void> deleteChapterCache({
    required String comicPathWord,
    required String chapterUuid,
    String? dirPath,
  }) async {
    await ensureInitialized();
    final targetPath =
        dirPath ?? chapterDirPathSync(comicPathWord, chapterUuid);
    if (targetPath != null) {
      final dir = Directory(targetPath);
      await SrDiskCache._evictDirectoryImages(dir);
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
      await SrDiskCache._pruneEmptyParentDir(dir.parent);
    }
    _invalidateChapterIndex(comicPathWord, chapterUuid);
    _notifyChanged();
  }

  /// 删除整部漫画的持久化超分缓存。
  Future<void> deleteComicCache({
    required String comicPathWord,
    String? dirPath,
  }) async {
    await ensureInitialized();
    final targetPath = dirPath ?? comicDirPathSync(comicPathWord);
    if (targetPath != null) {
      final dir = Directory(targetPath);
      await SrDiskCache._evictDirectoryImages(dir);
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
    _invalidateComicIndex(comicPathWord);
    _notifyChanged();
  }

  /// 清空全部持久化结构化超分缓存。
  Future<void> clearAll() async {
    final root = await ensureInitialized();
    if (root != null) {
      final dir = Directory(root);
      await SrDiskCache._evictDirectoryImages(dir);
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
    _chapterIndex.clear();
    _chapterProfilesIndex.clear();
    _writtenMetaKeys.clear();
    _notifyChanged();
  }

  /// 统计旧版 `<tmp>/kira_sr_disk_cache/` 临时超分残留体积与文件数。
  Future<({int bytes, int fileCount})> inspectLegacyTempCache() async {
    try {
      final dir = await _resolveLegacyTempDir();
      if (dir == null || !await dir.exists()) return (bytes: 0, fileCount: 0);
      var bytes = 0;
      var count = 0;
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        bytes += stat.size;
        count++;
      }
      return (bytes: bytes, fileCount: count);
    } catch (_) {
      return (bytes: 0, fileCount: 0);
    }
  }

  /// 清理旧版 `<tmp>/kira_sr_disk_cache/` 临时超分残留目录。
  Future<void> clearLegacyTempCache() async {
    try {
      final dir = await _resolveLegacyTempDir();
      if (dir != null && await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  Future<Directory?> _resolveLegacyTempDir() async {
    if (_legacyTempOverride != null) return _legacyTempOverride;
    try {
      final tmp = await getTemporaryDirectory();
      return Directory(p.join(tmp.path, ReaderSrDiskCache.dirName));
    } catch (_) {
      return null;
    }
  }
}
