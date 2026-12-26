import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/novel_reading_progress.dart';
import 'app_logger.dart';
import 'serial_async_queue.dart';

/// 按书保存轻小说阅读位置，每次读取当前 prefs，并基于 prefs/raw 引用恒等做零拷贝解码缓存。
class NovelReadingStore {
  NovelReadingStore({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance();

  /// 与漫画的 reading_history_ 独立，不能被漫画继续阅读入口识别。
  static const prefix = 'novel_reading_history_';

  /// 进度变更通知，供「我的」继续阅读等常驻页面刷新；与漫画的
  /// [ReadingHistory.changes] 各管各的数据。
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// 写入成功后自增，供调用方在完成时刷新界面。
  static void notifyChanged() => changes.value++;

  // 默认 prefs 在实例间共享，因此队列也在实例间共享。读取和删除同样排队，
  // 避免慢写完成前读出旧位置，或删除后又被此前的异步写入恢复。
  static final SerialAsyncQueue _queue = SerialAsyncQueue();
  final Future<SharedPreferences> _prefs;

  // ── 进程内解码与索引缓存（按 prefs 引用与原始字符串 identical 自动失效）──
  static SharedPreferences? _cachedPrefs;
  static int _cachedKeyCount = -1;
  static List<String> _cachedNovelKeys = const [];
  static final Map<String, ({String raw, NovelReadingProgress? record})>
  _decodeCache = {};
  static bool _cachedLatestValid = false;
  static NovelReadingProgress? _cachedLatest;

  static void _invalidateCache() {
    _cachedKeyCount = -1;
    _cachedNovelKeys = const [];
    _decodeCache.clear();
    _cachedLatestValid = false;
    _cachedLatest = null;
  }

  static void _ensureKeyIndex(SharedPreferences prefs) {
    final allKeys = prefs.getKeys();
    if (identical(_cachedPrefs, prefs) && _cachedKeyCount == allKeys.length) {
      return;
    }
    if (!identical(_cachedPrefs, prefs)) {
      _decodeCache.clear();
    }
    _cachedPrefs = prefs;
    _cachedKeyCount = allKeys.length;
    _cachedNovelKeys = [
      for (final key in allKeys)
        if (key.startsWith(prefix)) key,
    ];
    _cachedLatestValid = false;
    _cachedLatest = null;
  }

  Future<NovelReadingProgress?> readProgress(String pathWord) async {
    if (_queue.isIdle) {
      final prefs = await _prefs;
      if (_queue.isIdle) {
        return _read(prefs, '$prefix$pathWord');
      }
    }
    return _enqueue((prefs) => _read(prefs, '$prefix$pathWord'));
  }

  /// 批量查询累计已读卷；旧记录的当前卷也视为已读。
  Future<Map<String, Set<String>>> readVolumeIdsForBooks(
    Iterable<String> pathWords,
  ) async {
    final wanted = pathWords.toSet();
    if (wanted.isEmpty) return const <String, Set<String>>{};
    if (_queue.isIdle) {
      final prefs = await _prefs;
      if (_queue.isIdle) {
        return _readVolumeIdsSync(prefs, wanted);
      }
    }
    return _enqueue((prefs) => _readVolumeIdsSync(prefs, wanted));
  }

  static Map<String, Set<String>> _readVolumeIdsSync(
    SharedPreferences prefs,
    Set<String> pathWords,
  ) {
    final volumes = <String, Set<String>>{};
    for (final pathWord in pathWords) {
      final record = _read(prefs, '$prefix$pathWord');
      if (record == null) continue;
      volumes[pathWord] = {...record.readVolumeIds, record.volumeId};
    }
    return volumes;
  }

  Future<List<NovelReadingProgress>> readRecent({int? limit = 30}) async {
    if (limit != null && limit <= 0) {
      return const <NovelReadingProgress>[];
    }
    if (_queue.isIdle) {
      final prefs = await _prefs;
      if (_queue.isIdle) {
        return _readRecentSync(prefs, limit: limit);
      }
    }
    return _enqueue((prefs) => _readRecentSync(prefs, limit: limit));
  }

  static List<NovelReadingProgress> _readRecentSync(
    SharedPreferences prefs, {
    int? limit,
  }) {
    if (limit != null && limit <= 0) {
      return const <NovelReadingProgress>[];
    }
    _ensureKeyIndex(prefs);
    if (limit == 1) {
      final latest = _readLatestSync(prefs);
      return latest == null
          ? const <NovelReadingProgress>[]
          : List<NovelReadingProgress>.unmodifiable([latest]);
    }
    final records = <NovelReadingProgress>[];
    for (final key in _cachedNovelKeys) {
      final record = _read(prefs, key);
      if (record != null) records.add(record);
    }
    records.sort(_compareByLatest);
    if (_cachedNovelKeys.isNotEmpty) {
      _cachedLatest = records.isEmpty ? null : records.first;
      _cachedLatestValid = true;
    }
    return List<NovelReadingProgress>.unmodifiable(
      limit == null ? records : records.take(limit),
    );
  }

  static NovelReadingProgress? _readLatestSync(SharedPreferences prefs) {
    if (_cachedLatestValid) return _cachedLatest;
    NovelReadingProgress? best;
    for (final key in _cachedNovelKeys) {
      final record = _read(prefs, key);
      if (record == null) continue;
      if (best == null || _compareByLatest(record, best) < 0) {
        best = record;
      }
    }
    _cachedLatest = best;
    _cachedLatestValid = true;
    return best;
  }

  static int _compareByLatest(NovelReadingProgress a, NovelReadingProgress b) {
    final byTime = b.updatedAt.compareTo(a.updatedAt);
    return byTime != 0 ? byTime : a.pathWord.compareTo(b.pathWord);
  }

  /// 完成的 Future 表示已经写入；同书较旧的事件不会覆盖较新的位置。
  Future<void> saveProgress(NovelReadingProgress progress) => _enqueue((
    prefs,
  ) async {
    if (progress.pathWord.trim().isEmpty || progress.volumeId.trim().isEmpty) {
      throw ArgumentError('Novel progress requires book and volume IDs');
    }
    final key = '$prefix${progress.pathWord}';
    final existing = _read(prefs, key);
    if (existing != null && progress.updatedAt.isBefore(existing.updatedAt)) {
      return;
    }
    // 已读卷集合只增不减：并入旧记录的集合后加上当前卷，详情页据此淡化
    // 已读章节卡片；旧记录没有该字段时也能从当前卷开始积累。
    final merged = progress.copyWith(
      readVolumeIds: {
        ...?existing?.readVolumeIds,
        ...progress.readVolumeIds,
        progress.volumeId,
      },
    );
    final isNewKey = !prefs.containsKey(key);
    final encoded = jsonEncode(merged.toJson());
    if (!await prefs.setString(key, encoded)) {
      throw StateError('Novel reading progress persistence failed');
    }
    if (identical(_cachedPrefs, prefs)) {
      if (isNewKey) {
        _cachedKeyCount = -1;
      }
      _decodeCache[key] = (raw: encoded, record: merged);
      _cachedLatestValid = false;
      _cachedLatest = null;
    }
    notifyChanged();
  });

  Future<void> removeProgress(String pathWord) => _enqueue((prefs) async {
    final key = '$prefix$pathWord';
    if (!await prefs.remove(key)) {
      throw StateError('Novel reading progress removal failed');
    }
    if (identical(_cachedPrefs, prefs)) {
      _cachedKeyCount = -1;
      _decodeCache.remove(key);
      _cachedLatestValid = false;
      _cachedLatest = null;
    }
    notifyChanged();
  });

  /// 仅清理轻小说阅读历史，不影响漫画历史、阅读设置或其他缓存。
  Future<void> clear() => _enqueue((prefs) async {
    final keys = prefs
        .getKeys()
        .where((key) => key.startsWith(prefix))
        .toList();
    for (final key in keys) {
      if (!await prefs.remove(key)) {
        throw StateError('Novel reading history clearing failed');
      }
    }
    _invalidateCache();
    notifyChanged();
  });

  Future<T> _enqueue<T>(FutureOr<T> Function(SharedPreferences prefs) action) =>
      _queue.enqueue(
        () async => action(await _prefs),
        onError: (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'novel_reading_store',
            ),
          );
        },
      );

  static NovelReadingProgress? _read(SharedPreferences prefs, String key) {
    if (!identical(_cachedPrefs, prefs)) {
      _decodeCache.clear();
      _cachedPrefs = prefs;
      _cachedKeyCount = -1;
      _cachedLatestValid = false;
      _cachedLatest = null;
    }
    try {
      final raw = prefs.get(key);
      if (raw == null) {
        _decodeCache.remove(key);
        return null;
      }
      if (raw is! String) {
        throw const FormatException('Novel reading progress must be JSON text');
      }
      final cached = _decodeCache[key];
      if (cached != null && identical(cached.raw, raw)) {
        return cached.record;
      }
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) {
        throw const FormatException('Novel reading progress must be an object');
      }
      final record = NovelReadingProgress.fromJson(json);
      if (key != '$prefix${record.pathWord}') {
        throw const FormatException('Novel reading progress key mismatch');
      }
      _decodeCache[key] = (raw: raw, record: record);
      return record;
    } catch (error, stack) {
      // 不记录原始 JSON/地址，避免损坏内容或签名参数进入日志。
      unawaited(
        AppLogger.instance.recordWarning(
          'Skipped invalid novel reading progress (${error.runtimeType})',
          stackTrace: stack,
          source: 'novel_reading_store.read',
        ),
      );
      return null;
    }
  }
}
