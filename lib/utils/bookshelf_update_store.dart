import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';
import 'serial_async_queue.dart';

/// 书架单条目的增量更新比对快照。
class BookshelfUpdateEntry {
  final String pathWord;
  final String? lastChapterId;
  final String? lastBrowseId;

  const BookshelfUpdateEntry({
    required this.pathWord,
    required this.lastChapterId,
    this.lastBrowseId,
  });
}

/// 书架「真·增量更新」基准仓库（漫画与轻小说各自独立键名）。
///
/// 与旧逻辑「只要 `lastBrowseId != lastChapterId` 就标更新」不同：
/// - 首次见到某部收藏作品时静默记录当前的 `lastChapterId` 作为已知基准，不乱标红；
/// - 只有后续刷新发现 `lastChapterId` 相比基准确实发生变化、且新话既未在本地读过
///   也不等于云端 `lastBrowseId` 时，才判定为「真有更新」；
/// - 用户点进作品详情页、阅读最新话、或一键「全部已看」后立即推进基准消标。
class BookshelfUpdateStore {
  static const comicStorageKey = 'bookshelf_seen_chapters_v1';
  static const novelStorageKey = 'novel_bookshelf_seen_chapters_v1';

  static final BookshelfUpdateStore comics = BookshelfUpdateStore._(
    comicStorageKey,
  );
  static final BookshelfUpdateStore novels = BookshelfUpdateStore._(
    novelStorageKey,
  );

  final String storageKey;

  /// 当外部主动推进已看基准（例如点进详情页、一键全部已看或备份恢复）时递增。
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  final SerialAsyncQueue _queue = SerialAsyncQueue();
  SharedPreferences? _cachePrefs;
  String? _cachedRaw;
  Map<String, String>? _cache;

  BookshelfUpdateStore._(this.storageKey);

  Future<T> _enqueue<T>(FutureOr<T> Function(SharedPreferences prefs) action) =>
      _queue.enqueue(() async => action(await SharedPreferences.getInstance()));

  Map<String, String> _readMap(SharedPreferences prefs) {
    final raw = prefs.getString(storageKey);
    if (_cache != null &&
        identical(_cachePrefs, prefs) &&
        identical(_cachedRaw, raw)) {
      return Map<String, String>.of(_cache!);
    }
    final result = <String, String>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            final k = key?.toString().trim() ?? '';
            final v = value?.toString().trim() ?? '';
            if (k.isNotEmpty && v.isNotEmpty) {
              result[k] = v;
            }
          });
        }
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'bookshelf_update_store.decode.$storageKey',
          ),
        );
      }
    }
    _cachePrefs = prefs;
    _cachedRaw = raw;
    _cache = result;
    return Map<String, String>.of(result);
  }

  Future<void> _writeMap(
    SharedPreferences prefs,
    Map<String, String> map,
  ) async {
    final encoded = jsonEncode(map);
    await prefs.setString(storageKey, encoded);
    _cachePrefs = prefs;
    _cachedRaw = encoded;
    _cache = Map<String, String>.of(map);
  }

  /// 将本次书架数据与本地已看基准比对，返回确实产生新更新的 `pathWord` 集合。
  ///
  /// 首次见到的作品或已读最新话的作品会顺手推进基准落盘，但不会触发 [changes]，
  /// 避免调用方在监听 [changes] 时出现自激刷新。
  Future<Set<String>> reconcile(
    Iterable<BookshelfUpdateEntry> entries, {
    Map<String, Set<String>> localReadIds = const {},
  }) {
    return _enqueue((prefs) async {
      final seen = _readMap(prefs);
      final updated = <String>{};
      var dirty = false;

      for (final entry in entries) {
        final pathWord = entry.pathWord.trim();
        final latestId = entry.lastChapterId?.trim();
        if (pathWord.isEmpty || latestId == null || latestId.isEmpty) continue;

        final knownId = seen[pathWord];
        if (knownId == null) {
          seen[pathWord] = latestId;
          dirty = true;
          continue;
        }
        if (knownId == latestId) continue;

        final browseId = entry.lastBrowseId?.trim();
        final alreadyRead =
            browseId == latestId ||
            (localReadIds[pathWord]?.contains(latestId) ?? false);
        if (alreadyRead) {
          seen[pathWord] = latestId;
          dirty = true;
          continue;
        }

        updated.add(pathWord);
      }

      if (dirty) {
        await _writeMap(prefs, seen);
      }
      return updated;
    });
  }

  /// 标记单部作品的最新话已被用户查看（如点进详情页或打开最新话）。
  Future<void> markSeen(String pathWord, String? lastChapterId) {
    final normalizedPath = pathWord.trim();
    final normalizedChapter = lastChapterId?.trim();
    if (normalizedPath.isEmpty ||
        normalizedChapter == null ||
        normalizedChapter.isEmpty) {
      return Future<void>.value();
    }
    return _enqueue((prefs) async {
      final seen = _readMap(prefs);
      if (seen[normalizedPath] == normalizedChapter) return;
      seen[normalizedPath] = normalizedChapter;
      await _writeMap(prefs, seen);
      changes.value++;
    });
  }

  /// 批量将当前书架全部条目标记为已看（用于「全部已看」快捷操作）。
  Future<void> markAllSeen(Iterable<BookshelfUpdateEntry> entries) {
    return _enqueue((prefs) async {
      final seen = _readMap(prefs);
      var dirty = false;
      for (final entry in entries) {
        final pathWord = entry.pathWord.trim();
        final latestId = entry.lastChapterId?.trim();
        if (pathWord.isEmpty || latestId == null || latestId.isEmpty) continue;
        if (seen[pathWord] != latestId) {
          seen[pathWord] = latestId;
          dirty = true;
        }
      }
      if (!dirty) return;
      await _writeMap(prefs, seen);
      changes.value++;
    });
  }

  void notifyRestored() {
    _cache = null;
    _cachePrefs = null;
    changes.value++;
  }
}
