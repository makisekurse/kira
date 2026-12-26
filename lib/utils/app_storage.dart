import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_logger.dart';

/// Unified storage facade for preferences and file-backed persistent cache.
///
/// - [preferences]: typed SharedPreferences wrapper for settings & user data.
/// - [cache]: persistent JSON cache with TTL, stored as per-key files under
///   `<temp>/kira_kv_cache/` (falls back to SharedPreferences in headless tests
///   without `path_provider`).
class AppStorage {
  AppStorage._();

  static final preferences = AppPreferences();
  static final cache = AppPersistentCache();

  static Future<Directory>? _supportDirFuture;

  /// SharedPreferences singleton accessor (always delegates to the plugin so
  /// test mock resets via `SharedPreferences.setMockInitialValues` are honored).
  static Future<SharedPreferences> sharedPreferences() =>
      SharedPreferences.getInstance();

  /// Cached `getApplicationSupportDirectory()` accessor shared across startup
  /// subsystems (backup journal, logger, novel cache) to avoid redundant
  /// platform-channel IPCs on cold start.
  static Future<Directory> applicationSupportDirectory() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return getApplicationSupportDirectory();
    }
    final pending = _supportDirFuture;
    if (pending != null) return pending;
    late final Future<Directory> future;
    future = getApplicationSupportDirectory().catchError((
      Object error,
      StackTrace stack,
    ) {
      if (identical(_supportDirFuture, future)) {
        _supportDirFuture = null;
      }
      Error.throwWithStackTrace(error, stack);
    });
    _supportDirFuture = future;
    return future;
  }

  /// Clear cached application support directory (for test isolation).
  @visibleForTesting
  static void resetSupportDirectoryCacheForTest() {
    _supportDirFuture = null;
  }
}

/// 缓存管理页使用的单个文件缓存元数据摘要（保留旧 Record 兼容别名）。
typedef PersistentCacheEntrySummary = ({String key, String raw, int sizeBytes});

/// 文件级持久缓存条目元数据。
///
/// 当通过 [AppPersistentCache.listFileEntries] 以 `includeRaw: false` 枚举时，
/// 仅用 `RandomAccessFile` 读取文件头尾提取键名、过期时间、体积与短预览片段，
/// [raw] 置为空串；需要查看详情时再通过 [AppPersistentCache.readFileEntryRaw]
/// 按需异步读盘。
@immutable
class PersistentCacheFileEntry {
  final String key;
  final String raw;
  final int sizeBytes;
  final String filePath;
  final int? expiresAt;
  final String? previewSnippet;

  const PersistentCacheFileEntry({
    required this.key,
    required this.raw,
    required this.sizeBytes,
    required this.filePath,
    this.expiresAt,
    this.previewSnippet,
  });
}

/// Persistent JSON cache compatible with the former DataCache implementation.
///
/// 业务缓存默认落在 `<temp>/kira_kv_cache/<sha256>.json` 独立文件：
/// - 避免大体积 JSON 灌入 Android `FlutterSharedPreferences.xml`，消除设置写入时的
///   整文件串行化与冷启动全量 XML 解析卡顿；
/// - 透明兼容旧版本残留在 `SharedPreferences` 中的 `cache_*` 键：首次命中时自动
///   迁移到文件并删除旧键，后台定期清理同样会排空旧键；
/// - 测试环境若未注册 `path_provider`，自动静默回退到 `SharedPreferences`；
/// - 仅在 [clearExpired] 时对 `comic_detail_*` 施加 LRU 数量上限（120 条），防止
///   长期浏览导致详情缓存文件无限累积。
class AppPersistentCache {
  static const prefix = 'cache_';
  static const keyPrefix = prefix;
  static const metaKey = '__cache_key__';
  static const dataKey = '__cache_data__';
  static const expiresAtKey = '__cache_expires_at__';
  static const cacheDirectoryName = 'kira_kv_cache';
  static const cacheDirName = cacheDirectoryName;
  static const _maxComicDetailEntries = 120;
  static const _largeJsonThresholdBytes = 32 * 1024;
  static const _headReadBytes = 512;
  static const _tailReadBytes = 64;
  static const _previewMaxChars = 160;
  static final RegExp _previewWhitespace = RegExp(r'\s+');

  static int _tmpCounter = 0;

  Directory? _overrideDir;
  bool _forcePrefsOnly = false;
  Directory? _cachedDir;
  bool _dirVerified = false;
  bool _dirUnavailable = false;
  Future<Directory?>? _resolvingDir;

  /// 记录已确认不含任何遗留 `cache_*` 键的 `SharedPreferences` 实例，
  /// 避免每次 `put()` 对无遗留键的场景执行冗余 prefs 检查。
  SharedPreferences? _legacyClearedPrefs;

  /// 避免同时触发多次全量遗留迁移与过期扫描。
  Future<int>? _clearingFuture;

  /// 测试用：强制将文件缓存落盘到指定临时目录，或传 `null` 恢复默认解析。
  @visibleForTesting
  void setDirectoryOverrideForTest(Directory? dir) {
    _overrideDir = dir;
    _forcePrefsOnly = false;
    _cachedDir = null;
    _dirVerified = false;
    _dirUnavailable = false;
    _resolvingDir = null;
    _legacyClearedPrefs = null;
  }

  /// 测试用：强制走 SharedPreferences 回退路径（模拟无 `path_provider` 环境）。
  @visibleForTesting
  void setForcePrefsOnlyForTest(bool value) {
    _forcePrefsOnly = value;
    _cachedDir = null;
    _dirVerified = false;
    _dirUnavailable = false;
    _resolvingDir = null;
    _legacyClearedPrefs = null;
  }

  String _fullKey(String key) =>
      key.startsWith(keyPrefix) ? key : '$keyPrefix$key';

  String _fileNameForFullKey(String fullKey) =>
      '${sha256.convert(utf8.encode(fullKey))}.json';

  Future<Directory?> _resolveCacheDir({bool create = true}) async {
    if (_forcePrefsOnly) return null;
    final override = _overrideDir;
    if (override != null) {
      if (create && !_dirVerified) {
        await override.create(recursive: true);
        _dirVerified = true;
      }
      return override;
    }
    if (_dirUnavailable) return null;
    final cached = _cachedDir;
    if (cached != null) {
      if (!create || _dirVerified) return cached;
      await cached.create(recursive: true);
      _dirVerified = true;
      return cached;
    }
    final inFlight = _resolvingDir;
    if (inFlight != null) {
      final resolved = await inFlight;
      if (resolved != null && create && !_dirVerified) {
        await resolved.create(recursive: true);
        _dirVerified = true;
      }
      return resolved;
    }
    final future = _resolveDefaultCacheDir(create: create);
    _resolvingDir = future;
    try {
      return await future;
    } finally {
      if (identical(_resolvingDir, future)) {
        _resolvingDir = null;
      }
    }
  }

  Future<Directory?> _resolveDefaultCacheDir({required bool create}) async {
    try {
      final temp = await getTemporaryDirectory();
      final dir = Directory(p.join(temp.path, cacheDirName));
      if (create) {
        await dir.create(recursive: true);
        _dirVerified = true;
        _cachedDir = dir;
        return dir;
      }
      _cachedDir = dir;
      return dir;
    } catch (_) {
      _dirUnavailable = true;
      return null;
    }
  }

  /// 文件系统缓存目录路径（供缓存管理页统计磁盘体积）；不可用时返回 `null`。
  Future<Directory?> resolveCacheDirectory({bool create = false}) =>
      _resolveCacheDir(create: create);

  static bool _isExpired(Object? expiresAt, int nowMs) {
    if (expiresAt is int) return nowMs > expiresAt;
    if (expiresAt is num) return nowMs > expiresAt.toInt();
    return false;
  }

  /// 校验单行 JSON 信封是否已过期（扫描尾部 64 字节即可命中，不解析整棵 JSON）。
  static bool _isRawEnvelopeExpired(String tail, int nowMs) {
    final expiresAt = _extractExpiresAtFromTail(tail);
    if (expiresAt == null) return false;
    return nowMs > expiresAt;
  }

  static int? _extractExpiresAtFromTail(String tail) {
    const marker = '"$expiresAtKey":';
    final idx = tail.lastIndexOf(marker);
    if (idx < 0) return null;
    var pos = idx + marker.length;
    while (pos < tail.length && tail.codeUnitAt(pos) == 0x20) {
      pos++;
    }
    var end = pos;
    while (end < tail.length) {
      final c = tail.codeUnitAt(end);
      if (c >= 0x30 && c <= 0x39) {
        end++;
      } else {
        break;
      }
    }
    if (end == pos) return null;
    return int.tryParse(tail.substring(pos, end));
  }

  static Future<dynamic> _decodeJsonString(String raw) {
    if (raw.length >= _largeJsonThresholdBytes) {
      return Isolate.run(() => jsonDecode(raw));
    }
    return Future<dynamic>.value(jsonDecode(raw));
  }

  static bool _shouldOffloadEncode(dynamic data) {
    if (data is String) return data.length >= _largeJsonThresholdBytes;
    if (data is List) return data.length >= 200;
    if (data is Map) {
      if (data.length >= 200) return true;
      for (final value in data.values) {
        if (value is Map && value.length >= 200) return true;
        if (value is Iterable && value.length >= 200) return true;
        if (value is String && value.length >= _largeJsonThresholdBytes) {
          return true;
        }
      }
    }
    return false;
  }

  static Future<String> _encodeEnvelope(
    String fullKey,
    dynamic data,
    int? expiresAt,
  ) {
    final payload = <String, dynamic>{
      metaKey: fullKey,
      dataKey: data,
      expiresAtKey: ?expiresAt,
    };
    if (_shouldOffloadEncode(data)) {
      return Isolate.run(() => jsonEncode(payload));
    }
    return Future<String>.value(jsonEncode(payload));
  }

  Future<void> _atomicWriteFile(File target, String content) async {
    final parent = target.parent;
    final tmp = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.${++_tmpCounter}.tmp',
    );
    try {
      try {
        await tmp.writeAsString(content);
      } on PathNotFoundException {
        await parent.create(recursive: true);
        _dirVerified = true;
        await tmp.writeAsString(content);
      }
      await tmp.rename(target.path);
    } catch (_) {
      try {
        await tmp.delete();
      } on PathNotFoundException {
        // Already absent.
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> put(String key, dynamic data, {Duration? ttl}) async {
    final fullKey = _fullKey(key);
    final expiresAt = ttl != null
        ? DateTime.now().add(ttl).millisecondsSinceEpoch
        : null;

    final dir = await _resolveCacheDir();
    if (dir == null) {
      final prefs = await AppStorage.sharedPreferences();
      final payload = <String, dynamic>{
        dataKey: data,
        expiresAtKey: ?expiresAt,
      };
      await prefs.setString(fullKey, jsonEncode(payload));
      return;
    }

    try {
      final encoded = await _encodeEnvelope(fullKey, data, expiresAt);
      final target = File(p.join(dir.path, _fileNameForFullKey(fullKey)));
      await _atomicWriteFile(target, encoded);
      // 顺手清理可能残留的旧 SharedPreferences 同名键，防止双份并存。
      final prefs = await AppStorage.sharedPreferences();
      if (!identical(_legacyClearedPrefs, prefs) &&
          prefs.containsKey(fullKey)) {
        await prefs.remove(fullKey);
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'app_storage.cache.put',
        ),
      );
    }
  }

  Future<dynamic> get(String key) async {
    final fullKey = _fullKey(key);
    final dir = await _resolveCacheDir(create: false);

    if (dir != null) {
      final file = File(p.join(dir.path, _fileNameForFullKey(fullKey)));
      if (!Platform.environment.containsKey('FLUTTER_TEST') ||
          file.existsSync()) {
        try {
          final raw = await file.readAsString();
          final decoded = await _decodeJsonString(raw);
          if (decoded is Map) {
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (_isExpired(decoded[expiresAtKey], nowMs)) {
              unawaited(_safeDeleteFile(file));
              return null;
            }
            if (decoded.containsKey(dataKey)) {
              return decoded[dataKey];
            }
          }
          return decoded;
        } on PathNotFoundException {
          // Not in file cache yet; fall through to legacy SharedPreferences read.
        } on FileSystemException {
          // Unreadable or deleted concurrently; fall through.
        } catch (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'app_storage.cache.get_file',
            ),
          );
          unawaited(_safeDeleteFile(file));
          return null;
        }
      }
    }

    // 透明兼容旧 SharedPreferences 中的 cache_* 键（或测试回退模式）。
    final prefs = await AppStorage.sharedPreferences();
    if (dir != null && identical(_legacyClearedPrefs, prefs)) {
      return null;
    }
    final raw = prefs.getString(fullKey);
    if (raw == null) return null;

    try {
      final decoded = await _decodeJsonString(raw);
      if (decoded is Map) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (_isExpired(decoded[expiresAtKey], nowMs)) {
          await prefs.remove(fullKey);
          return null;
        }
        final value = decoded.containsKey(dataKey) ? decoded[dataKey] : decoded;
        if (dir != null) {
          final expiresAt = decoded[expiresAtKey] is num
              ? (decoded[expiresAtKey] as num).toInt()
              : null;
          unawaited(
            _migrateSingleLegacyEntry(dir, prefs, fullKey, value, expiresAt),
          );
        }
        return value;
      }
      if (dir != null) {
        unawaited(
          _migrateSingleLegacyEntry(dir, prefs, fullKey, decoded, null),
        );
      }
      return decoded;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'app_storage.cache.get',
        ),
      );
      await prefs.remove(fullKey);
      return null;
    }
  }

  Future<void> _safeDeleteFile(File file) async {
    try {
      await file.delete();
    } on PathNotFoundException {
      // Already deleted.
    } catch (_) {}
  }

  Future<void> _migrateSingleLegacyEntry(
    Directory dir,
    SharedPreferences prefs,
    String fullKey,
    dynamic value,
    int? expiresAt,
  ) async {
    try {
      final target = File(p.join(dir.path, _fileNameForFullKey(fullKey)));
      if (!await target.exists()) {
        final encoded = await _encodeEnvelope(fullKey, value, expiresAt);
        await _atomicWriteFile(target, encoded);
      }
      await prefs.remove(fullKey);
    } catch (_) {
      // 迁移失败不影响本次读取，下次或后台清理再重试。
    }
  }

  Future<bool> containsValid(String key) async {
    final fullKey = _fullKey(key);
    final dir = await _resolveCacheDir(create: false);
    if (dir != null) {
      final file = File(p.join(dir.path, _fileNameForFullKey(fullKey)));
      if (await file.exists()) {
        final value = await get(key);
        return value != null || await file.exists();
      }
    }
    final prefs = await AppStorage.sharedPreferences();
    if (!prefs.containsKey(fullKey)) return false;
    final value = await get(key);
    return value != null || prefs.containsKey(fullKey);
  }

  Future<void> remove(String key) async {
    final fullKey = _fullKey(key);
    final dir = await _resolveCacheDir(create: false);
    if (dir != null) {
      final file = File(p.join(dir.path, _fileNameForFullKey(fullKey)));
      await _safeDeleteFile(file);
    }
    final prefs = await AppStorage.sharedPreferences();
    if (!identical(_legacyClearedPrefs, prefs) && prefs.containsKey(fullKey)) {
      await prefs.remove(fullKey);
    }
  }

  Future<void> removeByPrefix(String prefix) async {
    final fullPrefix = _fullKey(prefix);
    final dir = await _resolveCacheDir(create: false);
    if (dir != null && await dir.exists()) {
      final path = dir.path;
      await Isolate.run(() => _deleteFilesByPrefixSync(path, fullPrefix));
    }
    final prefs = await AppStorage.sharedPreferences();
    if (!identical(_legacyClearedPrefs, prefs)) {
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith(fullPrefix))
          .toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    }
  }

  /// 枚举当前文件缓存中的条目（供缓存管理页展示），后台 Isolate 扫描避免阻塞 UI。
  ///
  /// [includeRaw] 为 `false` 时仅通过 `RandomAccessFile` 读取文件头尾提取键名、
  /// 过期时间、大小与短预览片段（[PersistentCacheFileEntry.raw] 为 `''`），零整文件读入。
  Future<List<PersistentCacheFileEntry>> listFileEntries({
    bool includeRaw = true,
  }) async {
    final dir = await _resolveCacheDir(create: false);
    if (dir == null || !await dir.exists()) return const [];
    final path = dir.path;
    return Isolate.run(
      () => _listFileEntriesSync(path, includeRaw: includeRaw),
    );
  }

  /// 兼容旧调用点：返回含完整 `raw` 的摘要列表。
  Future<List<PersistentCacheEntrySummary>> listEntries() async {
    final entries = await listFileEntries();
    return [
      for (final e in entries) (key: e.key, raw: e.raw, sizeBytes: e.sizeBytes),
    ];
  }

  /// 按需异步读取单个缓存文件的完整原始 JSON 内容（供缓存管理页详情弹窗懒加载）。
  Future<String?> readFileEntryRaw(String filePath) async {
    if (filePath.isEmpty) return null;
    try {
      return await File(filePath).readAsString();
    } on FileSystemException {
      return null;
    }
  }

  /// 清理过期缓存、旧临时文件、超出上限的漫画详情缓存，并后台排空旧
  /// SharedPreferences 中残留的 `cache_*` 键。
  Future<int> clearExpired() => _clearingFuture ??= _clearExpiredImpl()
      .whenComplete(() => _clearingFuture = null);

  Future<int> _clearExpiredImpl() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    var removed = 0;

    final dir = await _resolveCacheDir(create: false);
    if (dir != null && await dir.exists()) {
      final path = dir.path;
      removed += await Isolate.run(
        () => _clearExpiredFilesSync(path, now, _maxComicDetailEntries),
      );
    }

    // 排空遗留在 SharedPreferences 中的旧 cache_* 键：
    // 过期的直接删除，有效的分批迁移为文件后从 prefs 中移除。
    final prefs = await AppStorage.sharedPreferences();
    if (!identical(_legacyClearedPrefs, prefs)) {
      final legacyKeys = prefs
          .getKeys()
          .where((k) => k.startsWith(keyPrefix))
          .toList();
      if (legacyKeys.isEmpty) {
        if (dir != null) _legacyClearedPrefs = prefs;
      } else {
        final toMigrate = <({String key, String raw})>[];
        for (final key in legacyKeys) {
          final raw = prefs.getString(key);
          if (raw == null) {
            await prefs.remove(key);
            removed++;
            continue;
          }
          final tail = raw.length > _tailReadBytes
              ? raw.substring(raw.length - _tailReadBytes)
              : raw;
          if (_isRawEnvelopeExpired(tail, now)) {
            await prefs.remove(key);
            removed++;
            continue;
          }
          if (dir != null) {
            toMigrate.add((key: key, raw: raw));
          }
        }

        if (dir != null && toMigrate.isNotEmpty) {
          final targetDir = await _resolveCacheDir();
          if (targetDir != null) {
            var allMigrated = true;
            for (final item in toMigrate) {
              try {
                final target = File(
                  p.join(targetDir.path, _fileNameForFullKey(item.key)),
                );
                if (!await target.exists()) {
                  final wrapped = await Isolate.run(
                    () => _rewrapLegacyJsonSync(item.key, item.raw),
                  );
                  if (wrapped == null) {
                    await prefs.remove(item.key);
                    removed++;
                    continue;
                  }
                  await _atomicWriteFile(target, wrapped);
                }
                await prefs.remove(item.key);
              } catch (error, stack) {
                allMigrated = false;
                unawaited(
                  AppLogger.instance.recordWarning(
                    error,
                    stackTrace: stack,
                    source: 'app_storage.cache.migrate_legacy',
                  ),
                );
              }
            }
            if (allMigrated) _legacyClearedPrefs = prefs;
          }
        } else if (dir != null) {
          _legacyClearedPrefs = prefs;
        }
      }
    }

    return removed;
  }

  static String? _rewrapLegacyJsonSync(String cacheKey, String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final expiresAt = decoded[expiresAtKey];
        return jsonEncode(<String, dynamic>{
          metaKey: cacheKey,
          dataKey: decoded.containsKey(dataKey) ? decoded[dataKey] : decoded,
          if (expiresAt is num) expiresAtKey: expiresAt.toInt(),
        });
      }
      return jsonEncode(<String, dynamic>{metaKey: cacheKey, dataKey: decoded});
    } catch (_) {
      return null;
    }
  }

  static ({String head, String tail, int sizeBytes}) _readHeadTailSync(
    File file,
  ) {
    final raf = file.openSync();
    try {
      final len = raf.lengthSync();
      if (len == 0) return (head: '', tail: '', sizeBytes: 0);
      if (len <= _headReadBytes) {
        final bytes = raf.readSync(len);
        final text = utf8.decode(bytes, allowMalformed: true);
        return (head: text, tail: text, sizeBytes: len);
      }
      final headBytes = raf.readSync(_headReadBytes);
      final head = utf8.decode(headBytes, allowMalformed: true);
      final tailLen = len < _tailReadBytes ? len : _tailReadBytes;
      raf.setPositionSync(len - tailLen);
      final tailBytes = raf.readSync(tailLen);
      final tail = utf8.decode(tailBytes, allowMalformed: true);
      return (head: head, tail: tail, sizeBytes: len);
    } finally {
      raf.closeSync();
    }
  }

  static int _clearExpiredFilesSync(
    String dirPath,
    int nowMs,
    int maxComicDetailEntries,
  ) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return 0;
    var removed = 0;
    final staleTmpCutoff = nowMs - const Duration(hours: 1).inMilliseconds;
    final detailFiles = <({File file, DateTime modified})>[];

    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.endsWith('.tmp')) {
        try {
          final mtime = entity.lastModifiedSync().millisecondsSinceEpoch;
          if (mtime < staleTmpCutoff) entity.deleteSync();
        } catch (_) {}
        continue;
      }
      if (!name.endsWith('.json')) continue;
      try {
        final probe = _readHeadTailSync(entity);
        if (probe.sizeBytes == 0 || !probe.head.trimLeft().startsWith('{')) {
          entity.deleteSync();
          removed++;
          continue;
        }
        if (_isRawEnvelopeExpired(probe.tail, nowMs)) {
          entity.deleteSync();
          removed++;
          continue;
        }
        if (probe.head.contains('"$metaKey":"${keyPrefix}comic_detail_')) {
          detailFiles.add((file: entity, modified: entity.lastModifiedSync()));
        }
      } catch (_) {
        try {
          entity.deleteSync();
          removed++;
        } catch (_) {}
      }
    }

    if (detailFiles.length > maxComicDetailEntries) {
      detailFiles.sort((a, b) => b.modified.compareTo(a.modified));
      for (var i = maxComicDetailEntries; i < detailFiles.length; i++) {
        try {
          detailFiles[i].file.deleteSync();
          removed++;
        } catch (_) {}
      }
    }
    return removed;
  }

  static void _deleteFilesByPrefixSync(String dirPath, String fullPrefix) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return;
    final encodedPrefix = jsonEncode(fullPrefix);
    final prefixContent = encodedPrefix.substring(0, encodedPrefix.length - 1);
    final needle = '"$metaKey":$prefixContent';
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final probe = _readHeadTailSync(entity);
        if (probe.head.contains(needle)) {
          entity.deleteSync();
        }
      } catch (_) {}
    }
  }

  static List<PersistentCacheFileEntry> _listFileEntriesSync(
    String dirPath, {
    required bool includeRaw,
  }) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];
    final entries = <PersistentCacheFileEntry>[];
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        if (includeRaw) {
          final bytes = entity.readAsBytesSync();
          final raw = utf8.decode(bytes, allowMalformed: true);
          final key =
              _extractKeyFromHead(raw) ??
              '$keyPrefix${p.basenameWithoutExtension(entity.path)}';
          final tail = raw.length > _tailReadBytes
              ? raw.substring(raw.length - _tailReadBytes)
              : raw;
          final expiresAt = _extractExpiresAtFromTail(tail);
          final head = raw.length > _headReadBytes
              ? raw.substring(0, _headReadBytes)
              : raw;
          entries.add(
            PersistentCacheFileEntry(
              key: key,
              raw: raw,
              sizeBytes: bytes.length,
              filePath: entity.path,
              expiresAt: expiresAt,
              previewSnippet: _extractPreviewSnippet(head),
            ),
          );
        } else {
          final probe = _readHeadTailSync(entity);
          final key =
              _extractKeyFromHead(probe.head) ??
              '$keyPrefix${p.basenameWithoutExtension(entity.path)}';
          final expiresAt = _extractExpiresAtFromTail(probe.tail);
          entries.add(
            PersistentCacheFileEntry(
              key: key,
              raw: '',
              sizeBytes: probe.sizeBytes,
              filePath: entity.path,
              expiresAt: expiresAt,
              previewSnippet: _extractPreviewSnippet(probe.head),
            ),
          );
        }
      } catch (_) {}
    }
    return entries;
  }

  static String? _extractKeyFromHead(String head) {
    const marker = '"$metaKey":';
    final idx = head.indexOf(marker);
    if (idx < 0) return null;
    final start = head.indexOf('"', idx + marker.length);
    if (start < 0) return null;
    var end = start + 1;
    var escaped = false;
    while (end < head.length) {
      final ch = head.codeUnitAt(end);
      if (escaped) {
        escaped = false;
      } else if (ch == 0x5C) {
        escaped = true;
      } else if (ch == 0x22) {
        final literal = head.substring(start, end + 1);
        final key = jsonDecode(literal);
        return key is String && key.isNotEmpty ? key : null;
      }
      end++;
    }
    return null;
  }

  static String _extractPreviewSnippet(String head) {
    if (head.isEmpty) return '';
    const dataMarker = '"$dataKey":';
    final idx = head.indexOf(dataMarker);
    final slice = idx >= 0 ? head.substring(idx + dataMarker.length) : head;
    final compact = slice.replaceAll(_previewWhitespace, ' ').trim();
    if (compact.length <= _previewMaxChars) return compact;
    return '${compact.substring(0, _previewMaxChars)}...';
  }
}

/// Typed SharedPreferences wrapper for app settings and durable user state.
class AppPreferences {
  Future<SharedPreferences> get _prefs => AppStorage.sharedPreferences();

  Future<String?> getString(String key) async => (await _prefs).getString(key);
  Future<bool> setString(String key, String value) async =>
      (await _prefs).setString(key, value);

  Future<bool?> getBool(String key) async => (await _prefs).getBool(key);
  Future<bool> setBool(String key, bool value) async =>
      (await _prefs).setBool(key, value);

  Future<int?> getInt(String key) async => (await _prefs).getInt(key);
  Future<bool> setInt(String key, int value) async =>
      (await _prefs).setInt(key, value);

  Future<double?> getDouble(String key) async => (await _prefs).getDouble(key);
  Future<bool> setDouble(String key, double value) async =>
      (await _prefs).setDouble(key, value);

  Future<List<String>?> getStringList(String key) async =>
      (await _prefs).getStringList(key);
  Future<bool> setStringList(String key, List<String> value) async =>
      (await _prefs).setStringList(key, value);

  Future<dynamic> getJson(String key) async {
    final raw = await getString(key);
    if (raw == null) return null;
    return jsonDecode(raw);
  }

  Future<bool> setJson(String key, dynamic value) =>
      setString(key, jsonEncode(value));

  Future<bool> containsKey(String key) async => (await _prefs).containsKey(key);

  Future<bool> remove(String key) async => (await _prefs).remove(key);

  Future<Set<String>> keysWithPrefix(String prefix) async {
    final prefs = await _prefs;
    return prefs.getKeys().where((k) => k.startsWith(prefix)).toSet();
  }

  Future<void> removeByPrefix(String prefix) async {
    final prefs = await _prefs;
    final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    for (final key in keys) {
      await prefs.remove(key);
    }
  }
}
