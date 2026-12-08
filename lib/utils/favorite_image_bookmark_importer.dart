import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../api/api_client.dart';
import '../models/chapter.dart';
import '../models/favorite_image.dart';
import '../models/sr_profile.dart';
import '../models/sr_queue_models.dart';
import '../models/user_manager.dart';
import '../pages/reader/reader_sr_model_manager.dart';
import 'app_logger.dart';
import 'bookmark_store.dart';
import 'download_manager.dart';
import 'favorite_image_store.dart';
import 'shared_reader_image_cache.dart';
import 'sr_queue_manager.dart';

/// 漫画书签批量导入进度快照。
class BookmarkImportProgress {
  const BookmarkImportProgress({
    required this.processed,
    required this.total,
    required this.imported,
    required this.enhanced,
    required this.skipped,
    required this.failed,
    this.currentBookmark,
  });

  final int processed;
  final int total;
  final int imported;
  final int enhanced;
  final int skipped;
  final int failed;
  final ComicBookmark? currentBookmark;
}

/// 漫画书签批量导入最终结果。
class BookmarkImportResult {
  const BookmarkImportResult({
    required this.total,
    required this.imported,
    required this.enhanced,
    required this.skipped,
    required this.failed,
    required this.cancelled,
  });

  final int total;
  final int imported;
  final int enhanced;
  final int skipped;
  final int failed;
  final bool cancelled;
}

typedef BookmarkChapterResolver =
    Future<ChapterDetail> Function(String pathWord, String chapterUuid);
typedef BookmarkImageResolver =
    Future<({Uint8List bytes, bool isEnhanced, String? enhancedLabel})>
    Function(ComicBookmark bookmark, ChapterDetail chapter, int pageIndex);

/// 将漫画书签无缝迁移至「图片收藏」的导入服务。
///
/// - 按 `(pathWord, chapterUuid)` 缓存章节详情，同一章节多个书签只查一次；
/// - 默认优先读取本地下载和已有超分磁盘缓存（含跨模型复用）；
/// - 开启 [runSuperResolution] 且存在可用超分配置时，可对未命中缓存的书签自动跑超分；
/// - 可选在每张图片成功落盘后自动移除原书签，并支持随时中止与后续断点续导。
class FavoriteImageBookmarkImporter {
  FavoriteImageBookmarkImporter({
    FavoriteImageStore? favoriteStore,
    BookmarkStore? bookmarkStore,
    BookmarkChapterResolver? chapterResolver,
    BookmarkImageResolver? imageResolver,
  }) : _favoriteStore = favoriteStore ?? FavoriteImageStore(),
       _bookmarkStore = bookmarkStore ?? BookmarkStore(),
       _chapterResolver = chapterResolver,
       _imageResolver = imageResolver;

  final FavoriteImageStore _favoriteStore;
  final BookmarkStore _bookmarkStore;
  final BookmarkChapterResolver? _chapterResolver;
  final BookmarkImageResolver? _imageResolver;

  /// 解析当前设备激活的超分配置（用于 UI 展示和可选的在线现算超分）。
  static Future<SrProfile?> resolveActiveSrProfile() async {
    final user = UserManager();
    InstalledSrModel? installedAi;
    if (user.reader.aiSrEnabled) {
      try {
        installedAi = await ReaderSrModelManager.instance.resolveInstalled(
          user.reader.aiSrModelId,
        );
      } catch (_) {}
    }
    return SrProfile.fromReaderSettings(
      user.reader,
      installedAiModel: installedAi,
    );
  }

  /// 过滤出尚未在图片收藏中存在的待导入漫画书签。
  Future<List<ComicBookmark>> pendingBookmarks() async {
    await _bookmarkStore.ensureLoaded();
    await _favoriteStore.ensureLoaded();
    return [
      for (final bookmark in _bookmarkStore.bookmarks)
        if (!_favoriteStore.isComicPageCollected(
          bookmark.chapterUuid,
          bookmark.page,
        ))
          bookmark,
    ];
  }

  Future<BookmarkImportResult> importBookmarks(
    List<ComicBookmark> bookmarks, {
    bool runSuperResolution = false,
    bool removeImportedBookmarks = false,
    List<String> albumIds = const [],
    bool Function()? isCancelled,
    void Function(BookmarkImportProgress progress)? onProgress,
  }) async {
    await _favoriteStore.ensureLoaded();
    final total = bookmarks.length;
    if (total == 0) {
      return const BookmarkImportResult(
        total: 0,
        imported: 0,
        enhanced: 0,
        skipped: 0,
        failed: 0,
        cancelled: false,
      );
    }

    SrProfile? activeProfile;
    if (_imageResolver == null) {
      activeProfile = await resolveActiveSrProfile();
    }

    final chapterCache = <String, ChapterDetail>{};
    final loadedSrChapters = <String>{};
    var processed = 0;
    var imported = 0;
    var enhanced = 0;
    var skipped = 0;
    var failed = 0;
    var cancelled = false;

    for (final bookmark in bookmarks) {
      if (isCancelled?.call() == true) {
        cancelled = true;
        break;
      }
      onProgress?.call(
        BookmarkImportProgress(
          processed: processed,
          total: total,
          imported: imported,
          enhanced: enhanced,
          skipped: skipped,
          failed: failed,
          currentBookmark: bookmark,
        ),
      );

      if (_favoriteStore.isComicPageCollected(
        bookmark.chapterUuid,
        bookmark.page,
      )) {
        skipped++;
        processed++;
        continue;
      }

      try {
        final chapterKey = '${bookmark.pathWord}:${bookmark.chapterUuid}';
        final chapter = chapterCache.containsKey(chapterKey)
            ? chapterCache[chapterKey]!
            : chapterCache[chapterKey] = await _resolveChapter(
                bookmark.pathWord,
                bookmark.chapterUuid,
              );

        if (isCancelled?.call() == true) {
          cancelled = true;
          break;
        }

        final pageIndex = bookmark.page - 1;
        if (pageIndex < 0 || pageIndex >= chapter.contents.length) {
          throw RangeError.index(pageIndex, chapter.contents, 'pageIndex');
        }

        final resolved = _imageResolver != null
            ? await _imageResolver(bookmark, chapter, pageIndex)
            : await _resolveDefaultImageBytes(
                bookmark: bookmark,
                chapter: chapter,
                pageIndex: pageIndex,
                activeProfile: activeProfile,
                runSuperResolution: runSuperResolution,
                loadedSrChapters: loadedSrChapters,
              );

        if (isCancelled?.call() == true) {
          cancelled = true;
          break;
        }

        final context = FavoriteImageContext(
          sourceKind: FavoriteImageSourceKind.comic,
          workPathWord: bookmark.pathWord,
          workName: bookmark.comicName.trim().isNotEmpty
              ? bookmark.comicName.trim()
              : bookmark.pathWord,
          workCover: bookmark.cover,
          group: bookmark.group,
          chapterOrVolumeId: bookmark.chapterUuid,
          chapterOrVolumeName: bookmark.chapterName.trim().isNotEmpty
              ? bookmark.chapterName.trim()
              : chapter.name,
          pageNumber: bookmark.page,
          sourceIdentity: chapter.contents[pageIndex],
          isEnhanced: resolved.isEnhanced,
          enhancedLabel: resolved.enhancedLabel,
        );

        await _favoriteStore.addImage(
          bytes: resolved.bytes,
          context: context,
          albumIds: albumIds,
        );
        imported++;
        if (resolved.isEnhanced) enhanced++;
        if (removeImportedBookmarks) {
          await _bookmarkStore.remove(bookmark.id);
        }
      } catch (error, stack) {
        failed++;
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'favorite_images.import_bookmark',
          ),
        );
      }
      processed++;
      onProgress?.call(
        BookmarkImportProgress(
          processed: processed,
          total: total,
          imported: imported,
          enhanced: enhanced,
          skipped: skipped,
          failed: failed,
          currentBookmark: bookmark,
        ),
      );
    }

    return BookmarkImportResult(
      total: total,
      imported: imported,
      enhanced: enhanced,
      skipped: skipped,
      failed: failed,
      cancelled: cancelled,
    );
  }

  Future<ChapterDetail> _resolveChapter(
    String pathWord,
    String chapterUuid,
  ) async {
    if (_chapterResolver != null) {
      return _chapterResolver(pathWord, chapterUuid);
    }
    final downloaded = await DownloadManager().getDownloadedChapterDetail(
      pathWord,
      chapterUuid,
    );
    if (downloaded != null) return downloaded;
    return ApiClient().manga.getChapterDetail(pathWord, chapterUuid);
  }

  Future<({Uint8List bytes, bool isEnhanced, String? enhancedLabel})>
  _resolveDefaultImageBytes({
    required ComicBookmark bookmark,
    required ChapterDetail chapter,
    required int pageIndex,
    required SrProfile? activeProfile,
    required bool runSuperResolution,
    required Set<String> loadedSrChapters,
  }) async {
    final srQueue = SrQueueManager.instance;
    await srQueue.init();
    final scopeKey = '${bookmark.pathWord}:${bookmark.chapterUuid}';
    if (loadedSrChapters.add(scopeKey)) {
      await srQueue.diskCache.loadChapterAllProfiles(
        bookmark.pathWord,
        bookmark.chapterUuid,
      );
    }

    final cachedHit = srQueue.diskCache.peekBestCachedPageSync(
      bookmark.pathWord,
      bookmark.chapterUuid,
      pageIndex,
      preferredProfileId: activeProfile?.id,
    );
    if (cachedHit != null && await cachedHit.file.exists()) {
      final label = cachedHit.reusedOtherProfile
          ? SrProfile.labelForProfileId(cachedHit.profileId)
          : (activeProfile?.shortLabel ??
                SrProfile.labelForProfileId(cachedHit.profileId));
      return (
        bytes: await cachedHit.file.readAsBytes(),
        isEnhanced: true,
        enhancedLabel: label,
      );
    }

    if (runSuperResolution && activeProfile != null) {
      try {
        final spec = SrPageSpec(
          comicPathWord: bookmark.pathWord,
          comicName: bookmark.comicName.trim().isNotEmpty
              ? bookmark.comicName.trim()
              : bookmark.pathWord,
          chapterUuid: bookmark.chapterUuid,
          chapterName: bookmark.chapterName.isNotEmpty
              ? bookmark.chapterName
              : chapter.name,
          pageIndex: pageIndex,
          totalPages: chapter.contents.length,
          imageSource: chapter.contents[pageIndex],
          isDownloaded: chapter.isDownloaded,
          profile: activeProfile,
          onlyLowRes: UserManager().reader.srOnlyLowRes,
        );
        final srResult = await srQueue.requestForegroundPage(spec);
        final srFile = srResult.file;
        if (srFile != null && await srFile.exists()) {
          return (
            bytes: await srFile.readAsBytes(),
            isEnhanced: true,
            enhancedLabel: activeProfile.shortLabel,
          );
        }
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'favorite_images.import_bookmark.sr',
          ),
        );
      }
    }

    final imageSource = chapter.contents[pageIndex];
    if (chapter.isDownloaded) {
      return (
        bytes: await File(imageSource).readAsBytes(),
        isEnhanced: false,
        enhancedLabel: null,
      );
    }
    final cacheManager = SharedReaderImageCache.obtain(
      timeoutSeconds: UserManager().imageLoadTimeout,
    );
    final file = await cacheManager.getSingleFile(imageSource);
    return (
      bytes: await file.readAsBytes(),
      isEnhanced: false,
      enhancedLabel: null,
    );
  }
}
