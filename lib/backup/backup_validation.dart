import 'dart:convert';

import '../utils/novel_bookmark_store.dart';
import 'backup_document.dart';
import 'backup_error.dart';

/// Runtime loaders often replace malformed JSON records with defaults. Refuse
/// those records before writing, rather than silently "restoring" empty data.
void validateBackupRecords(Map<String, BackupPreference> preferences) {
  for (final entry in preferences.entries) {
    final key = entry.key;
    final isMap =
        key.startsWith('reading_history_') ||
        key.startsWith('novel_reading_history_') ||
        key == 'bookshelf_seen_chapters_v1' ||
        key == 'novel_bookshelf_seen_chapters_v1' ||
        key == 'reader_novel_settings_v1' ||
        key == 'reading_stats_v1' ||
        key == 'copy_home_section_collapsed';
    final isList = const {
      'comic_bookmarks_v1',
      'novel_bookmarks_v1',
      'comic_bookmark_groups_v1',
      'novel_bookmark_groups_v1',
      'saved_credentials',
    }.contains(key);
    if (!isMap && !isList) continue;
    final value = entry.value.value;
    if (value is! String) _invalid();
    final Object? decoded;
    try {
      decoded = jsonDecode(value);
    } on FormatException {
      _invalid();
    }
    if (isMap && decoded is! Map<String, dynamic>) _invalid();
    if (isList) {
      if (decoded is! List) _invalid();
      if (key == NovelBookmarkStore.storageKey &&
          decoded.length > NovelBookmarkStore.maxBookmarks) {
        _invalid();
      }
      final ids = <String>{};
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) _invalid();
        final required = switch (key) {
          'saved_credentials' => const ['username', 'password'],
          'comic_bookmarks_v1' => const ['pathWord', 'chapterUuid'],
          'comic_bookmark_groups_v1' ||
          'novel_bookmark_groups_v1' => const ['pathWord'],
          _ => const <String>[],
        };
        for (final field in required) {
          if (item[field] is! String) _invalid();
        }
        if (key == NovelBookmarkStore.storageKey) {
          try {
            final bookmark = NovelBookmark.fromJson(item);
            if (!ids.add(bookmark.id)) _invalid();
          } on FormatException {
            _invalid();
          } on ArgumentError {
            _invalid();
          }
        }
      }
    }
  }
}

Never _invalid() => throw const SettingsBackupException(
  SettingsBackupErrorCode.invalidFieldFormat,
);
