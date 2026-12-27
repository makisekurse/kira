part of '../cache_management_page.dart';

enum _KvSortMode { name, size }

class _CacheSection {
  const _CacheSection({
    required this.category,
    required this.entries,
    this.cacheGroup,
  });

  final _CacheCategory category;
  final List<_CacheEntry> entries;
  final String? cacheGroup;

  String get id => '${category.name}:${cacheGroup ?? ''}';

  String label(AppLocalizations l10n) {
    final cacheGroup = this.cacheGroup;
    final categoryLabel = category.label(l10n);
    if (category == _CacheCategory.persistentCache && cacheGroup != null) {
      return '$categoryLabel / $cacheGroup';
    }
    return categoryLabel;
  }

  int get sizeBytes =>
      entries.fold<int>(0, (sum, entry) => sum + entry.sizeBytes);
}

class _CacheEntry {
  const _CacheEntry({
    required this.key,
    required this.value,
    required this.category,
    required this.sensitive,
    required this.sizeBytes,
    this.filePath,
    this.previewSnippet,
  });

  final String key;
  final Object? value;
  final _CacheCategory category;
  final bool sensitive;
  final int sizeBytes;
  final String? filePath;
  final String? previewSnippet;

  String get typeLabel {
    final value = this.value;
    if (value is String) return 'String';
    if (value is bool) return 'bool';
    if (value is int) return 'int';
    if (value is double) return 'double';
    if (value is List<String>) return 'StringList';
    return value.runtimeType.toString();
  }
}

class _FileDetailEntry {
  const _FileDetailEntry({
    required this.path,
    required this.name,
    required this.sizeBytes,
  });

  final String path;
  final String name;
  final int sizeBytes;
}

class _FileCacheSection {
  const _FileCacheSection({
    required this.id,
    required this.cacheKey,
    required this.label,
    required this.description,
    required this.directoryPath,
    required this.fileCount,
    required this.sizeBytes,
    required this.icon,
    this.items = const [],
  });

  final String id;
  final String cacheKey;
  final String label;
  final String description;
  final String directoryPath;
  final int fileCount;
  final int sizeBytes;
  final IconData icon;
  final List<_FileDetailEntry> items;

  bool get isEmpty => fileCount == 0 && sizeBytes == 0;
}

class _DirectoryStats {
  const _DirectoryStats({
    this.fileCount = 0,
    this.sizeBytes = 0,
    this.items = const [],
  });

  final int fileCount;
  final int sizeBytes;
  final List<_FileDetailEntry> items;
}

enum _TempDiagnosticKind {
  legacySr,
  ncnnShader,
  appLogs,
  updateApk,
  exportedPacks,
}

class _TempDiagnosticItem {
  const _TempDiagnosticItem({
    required this.id,
    required this.kind,
    required this.label,
    required this.icon,
    required this.fileCount,
    required this.sizeBytes,
    required this.targetPath,
  });

  final String id;
  final _TempDiagnosticKind kind;
  final String label;
  final IconData icon;
  final int fileCount;
  final int sizeBytes;
  final String targetPath;

  bool get isEmpty => fileCount == 0 && sizeBytes == 0;
}

class _OfflineDownloadsSummary {
  const _OfflineDownloadsSummary({
    this.comicBytes = 0,
    this.comicCount = 0,
    this.novelBytes = 0,
    this.novelCount = 0,
  });

  final int comicBytes;
  final int comicCount;
  final int novelBytes;
  final int novelCount;

  int get totalBytes => comicBytes + novelBytes;
  bool get isEmpty => totalBytes == 0 && comicCount == 0 && novelCount == 0;
}

class _FontCacheEntry {
  const _FontCacheEntry({
    required this.id,
    required this.name,
    required this.sizeBytes,
  });

  final String id;
  final String name;
  final int sizeBytes;
}

class _FontCacheSection {
  const _FontCacheSection({
    required this.id,
    required this.label,
    required this.description,
    required this.fonts,
    required this.sizeBytes,
  });

  final String id;
  final String label;
  final String description;
  final List<_FontCacheEntry> fonts;
  final int sizeBytes;

  bool get isEmpty => fonts.isEmpty;
}

class _SrModelCacheEntry {
  const _SrModelCacheEntry({
    required this.id,
    required this.name,
    required this.sizeBytes,
  });

  final String id;
  final String name;
  final int sizeBytes;
}

class _SrModelCacheSection {
  const _SrModelCacheSection({
    required this.id,
    required this.label,
    required this.description,
    required this.models,
    required this.sizeBytes,
  });

  final String id;
  final String label;
  final String description;
  final List<_SrModelCacheEntry> models;
  final int sizeBytes;

  bool get isEmpty => models.isEmpty;
}

enum _CacheCategory {
  persistentCache(0, Icons.storage_rounded),
  account(1, Icons.account_circle_outlined),
  appSettings(2, Icons.tune_rounded),
  mangaHistory(3, Icons.history_edu_rounded),
  readingStats(4, Icons.bar_chart_rounded),
  novelHistory(5, Icons.auto_stories_outlined),
  aiSummaryCache(6, Icons.summarize_outlined),
  other(99, Icons.more_horiz_rounded);

  const _CacheCategory(this.order, this.icon);

  final int order;
  final IconData icon;

  String label(AppLocalizations l10n) => switch (this) {
    _CacheCategory.persistentCache => l10n.cacheCategoryPersistentCache,
    _CacheCategory.account => l10n.cacheCategoryAccount,
    _CacheCategory.appSettings => l10n.cacheCategoryAppSettings,
    _CacheCategory.mangaHistory => l10n.cacheCategoryMangaHistory,
    _CacheCategory.readingStats => l10n.statsTitle,
    _CacheCategory.novelHistory => l10n.cacheCategoryNovelHistory,
    _CacheCategory.aiSummaryCache => l10n.cacheCategoryAiSummaryCache,
    _CacheCategory.other => l10n.cacheCategoryOther,
  };
}
