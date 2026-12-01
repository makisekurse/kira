import '../download_manager.dart';
import '../json_helpers.dart';

/// 导入时遇到目标设备已有同章节数据时的冲突处理策略。
enum OfflinePackConflictPolicy { skipExisting, overwrite }

/// 可导出的单章资源选项（合并离线原图与超分磁盘缓存）。
class OfflinePackChapterOption {
  final String comicPathWord;
  final String comicName;
  final String chapterUuid;
  final String chapterName;
  final DownloadedChapterSummary? downloadSummary;
  final bool hasOriginals;
  final int originalFileCount;
  final int originalBytes;
  final bool hasSrCache;
  final List<String> srProfileIds;
  final int srPageCount;
  final int srBytes;

  const OfflinePackChapterOption({
    required this.comicPathWord,
    required this.comicName,
    required this.chapterUuid,
    required this.chapterName,
    this.downloadSummary,
    required this.hasOriginals,
    required this.originalFileCount,
    required this.originalBytes,
    required this.hasSrCache,
    required this.srProfileIds,
    required this.srPageCount,
    required this.srBytes,
  });

  String get selectionKey => '$comicPathWord|$chapterUuid';
  int get totalBytes => originalBytes + srBytes;
}

/// 可导出的漫画分组选项。
class OfflinePackComicOption {
  final String comicPathWord;
  final String comicName;
  final String? coverPath;
  final List<OfflinePackChapterOption> chapters;

  const OfflinePackComicOption({
    required this.comicPathWord,
    required this.comicName,
    this.coverPath,
    required this.chapters,
  });

  int get totalOriginalBytes =>
      chapters.fold<int>(0, (sum, c) => sum + c.originalBytes);
  int get totalSrBytes => chapters.fold<int>(0, (sum, c) => sum + c.srBytes);
  int get totalBytes => totalOriginalBytes + totalSrBytes;
  int get srChapterCount => chapters.where((c) => c.hasSrCache).length;
}

/// `.kirapack` 内部清单中的单章条目。
class OfflinePackManifestChapter {
  final String chapterUuid;
  final String chapterName;
  final String safeSegment;
  final DownloadedChapterSummary? summary;
  final String? originalDirPrefix;
  final int originalFileCount;
  final int originalBytes;
  final String? srDirPrefix;
  final List<String> srProfiles;
  final int srPageCount;
  final int srBytes;

  const OfflinePackManifestChapter({
    required this.chapterUuid,
    required this.chapterName,
    required this.safeSegment,
    this.summary,
    this.originalDirPrefix,
    required this.originalFileCount,
    required this.originalBytes,
    this.srDirPrefix,
    required this.srProfiles,
    required this.srPageCount,
    required this.srBytes,
  });

  Map<String, dynamic> toJson() => {
    'chapter_uuid': chapterUuid,
    'chapter_name': chapterName,
    'safe_segment': safeSegment,
    if (summary != null) 'summary': summary!.toJson(),
    if (originalDirPrefix != null) 'original_dir_prefix': originalDirPrefix,
    'original_file_count': originalFileCount,
    'original_bytes': originalBytes,
    if (srDirPrefix != null) 'sr_dir_prefix': srDirPrefix,
    'sr_profiles': srProfiles,
    'sr_page_count': srPageCount,
    'sr_bytes': srBytes,
  };

  factory OfflinePackManifestChapter.fromJson(Map<String, dynamic> json) {
    final summaryMap = jsonMap(json, 'summary');
    return OfflinePackManifestChapter(
      chapterUuid: jsonString(json, 'chapter_uuid'),
      chapterName: jsonString(json, 'chapter_name'),
      safeSegment: jsonString(json, 'safe_segment'),
      summary: summaryMap == null
          ? null
          : DownloadedChapterSummary.fromJson(summaryMap),
      originalDirPrefix: jsonString(json, 'original_dir_prefix').nullIfEmpty(),
      originalFileCount: jsonInt(json, 'original_file_count'),
      originalBytes: jsonInt(json, 'original_bytes'),
      srDirPrefix: jsonString(json, 'sr_dir_prefix').nullIfEmpty(),
      srProfiles: jsonList(
        json,
        'sr_profiles',
      ).map((e) => e.toString()).where((s) => s.isNotEmpty).toList(),
      srPageCount: jsonInt(json, 'sr_page_count'),
      srBytes: jsonInt(json, 'sr_bytes'),
    );
  }
}

/// `.kirapack` 内部清单中的单部漫画条目。
class OfflinePackManifestComic {
  final String pathWord;
  final String comicName;
  final String safeSegment;
  final String? comicMetaEntry;
  final String? coverEntry;
  final String? coverFileName;
  final List<OfflinePackManifestChapter> chapters;

  const OfflinePackManifestComic({
    required this.pathWord,
    required this.comicName,
    required this.safeSegment,
    this.comicMetaEntry,
    this.coverEntry,
    this.coverFileName,
    required this.chapters,
  });

  int get totalOriginalBytes =>
      chapters.fold<int>(0, (sum, c) => sum + c.originalBytes);
  int get totalSrBytes => chapters.fold<int>(0, (sum, c) => sum + c.srBytes);

  Map<String, dynamic> toJson() => {
    'path_word': pathWord,
    'comic_name': comicName,
    'safe_segment': safeSegment,
    if (comicMetaEntry != null) 'comic_meta_entry': comicMetaEntry,
    if (coverEntry != null) 'cover_entry': coverEntry,
    if (coverFileName != null) 'cover_file_name': coverFileName,
    'chapters': [for (final c in chapters) c.toJson()],
  };

  factory OfflinePackManifestComic.fromJson(Map<String, dynamic> json) {
    final chapters = <OfflinePackManifestChapter>[];
    for (final raw in jsonList(json, 'chapters')) {
      if (raw is Map) {
        chapters.add(
          OfflinePackManifestChapter.fromJson(
            Map<String, dynamic>.from(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            ),
          ),
        );
      }
    }
    return OfflinePackManifestComic(
      pathWord: jsonString(json, 'path_word'),
      comicName: jsonString(json, 'comic_name'),
      safeSegment: jsonString(json, 'safe_segment'),
      comicMetaEntry: jsonString(json, 'comic_meta_entry').nullIfEmpty(),
      coverEntry: jsonString(json, 'cover_entry').nullIfEmpty(),
      coverFileName: jsonString(json, 'cover_file_name').nullIfEmpty(),
      chapters: chapters,
    );
  }
}

/// `.kirapack` 根清单（`pack_manifest.json`）。
class OfflinePackManifest {
  static const int currentFormatVersion = 1;
  static const String manifestEntryName = 'pack_manifest.json';

  final int formatVersion;
  final DateTime createdAt;
  final String sourcePlatform;
  final bool includesOriginals;
  final bool includesSrCache;
  final List<OfflinePackManifestComic> comics;

  const OfflinePackManifest({
    required this.formatVersion,
    required this.createdAt,
    required this.sourcePlatform,
    required this.includesOriginals,
    required this.includesSrCache,
    required this.comics,
  });

  int get totalComics => comics.length;
  int get totalChapters =>
      comics.fold<int>(0, (sum, c) => sum + c.chapters.length);
  int get totalOriginalChapters => comics.fold<int>(
    0,
    (sum, c) =>
        sum + c.chapters.where((ch) => ch.originalDirPrefix != null).length,
  );
  int get totalSrChapters => comics.fold<int>(
    0,
    (sum, c) => sum + c.chapters.where((ch) => ch.srDirPrefix != null).length,
  );
  int get totalOriginalBytes =>
      comics.fold<int>(0, (sum, c) => sum + c.totalOriginalBytes);
  int get totalSrBytes => comics.fold<int>(0, (sum, c) => sum + c.totalSrBytes);
  int get totalBytes => totalOriginalBytes + totalSrBytes;

  Set<String> get allSrProfiles => {
    for (final c in comics)
      for (final ch in c.chapters) ...ch.srProfiles,
  };

  Map<String, dynamic> toJson() => {
    'format_version': formatVersion,
    'created_at': createdAt.toIso8601String(),
    'source_platform': sourcePlatform,
    'includes_originals': includesOriginals,
    'includes_sr_cache': includesSrCache,
    'comics': [for (final c in comics) c.toJson()],
  };

  factory OfflinePackManifest.fromJson(Map<String, dynamic> json) {
    final version = jsonInt(json, 'format_version');
    if (version != currentFormatVersion) {
      throw FormatException('不支持的资源包版本：$version');
    }
    final comics = <OfflinePackManifestComic>[];
    for (final raw in jsonList(json, 'comics')) {
      if (raw is Map) {
        comics.add(
          OfflinePackManifestComic.fromJson(
            Map<String, dynamic>.from(
              raw.map((k, v) => MapEntry(k.toString(), v)),
            ),
          ),
        );
      }
    }
    return OfflinePackManifest(
      formatVersion: version,
      createdAt:
          DateTime.tryParse(jsonString(json, 'created_at')) ??
          DateTime.fromMillisecondsSinceEpoch(0),
      sourcePlatform: jsonString(json, 'source_platform', fallback: 'unknown'),
      includesOriginals: jsonBool(json, 'includes_originals'),
      includesSrCache: jsonBool(json, 'includes_sr_cache'),
      comics: comics,
    );
  }
}

/// 导出/导入过程进度快照。
class OfflinePackProgress {
  final String stage;
  final int completedFiles;
  final int totalFiles;
  final int completedBytes;
  final int totalBytes;
  final String currentLabel;

  const OfflinePackProgress({
    required this.stage,
    required this.completedFiles,
    required this.totalFiles,
    required this.completedBytes,
    required this.totalBytes,
    required this.currentLabel,
  });

  double get ratio {
    if (totalBytes > 0) {
      return (completedBytes / totalBytes).clamp(0.0, 1.0);
    }
    if (totalFiles > 0) {
      return (completedFiles / totalFiles).clamp(0.0, 1.0);
    }
    return 0.0;
  }
}

/// 导出结果摘要。
class OfflinePackExportResult {
  final String outputPath;
  final OfflinePackManifest manifest;
  final int fileSizeBytes;

  const OfflinePackExportResult({
    required this.outputPath,
    required this.manifest,
    required this.fileSizeBytes,
  });
}

/// 导入结果摘要。
class OfflinePackImportResult {
  final int importedComics;
  final int importedOriginalChapters;
  final int skippedOriginalChapters;
  final int importedSrChapters;
  final int skippedSrChapters;
  final int importedSrPages;
  final int importedSrBytes;

  const OfflinePackImportResult({
    required this.importedComics,
    required this.importedOriginalChapters,
    required this.skippedOriginalChapters,
    required this.importedSrChapters,
    required this.skippedSrChapters,
    required this.importedSrPages,
    required this.importedSrBytes,
  });
}
