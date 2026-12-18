import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Central access point for lightweight app storage.
///
/// The split keeps cache cleanup from accidentally deleting user settings:
/// - [memory] is process-local and disappears when the app restarts.
/// - [cache] is persistent but disposable, stored as per-key files under
///   `<tempDir>/kira_kv_cache` (falling back to SharedPreferences `cache_`
///   entries only when filesystem cache is unavailable, e.g. web or tests
///   without `path_provider`).
/// - [preferences] reads and writes raw SharedPreferences keys unchanged.
class AppStorage {
  AppStorage._();

  static final memory = AppMemoryCache();
  static final cache = AppPersistentCache();
  static final preferences = AppPreferences();

  /// Delegates to the plugin's own memoized instance.
  ///
  /// Holding our own copy would break tests: `setMockInitialValues` replaces the
  /// platform store and clears the plugin's completer, so a future captured
  /// before that swap resolves to a stale store (or never completes).
  static Future<SharedPreferences> sharedPreferences() =>
      SharedPreferences.getInstance();
}

class AppMemoryCache {
  final Map<String, _MemoryCacheEntry> _entries = {};

  void put(String key, Object? data, {Duration? ttl}) {
    _entries[key] = _MemoryCacheEntry(
      data,
      expiresAt: ttl == null ? null : DateTime.now().add(ttl),
    );
  }

  void set(String key, Object? data, {Duration? ttl}) {
    put(key, data, ttl: ttl);
  }

  T? get<T>(String key) {
    final data = getRaw(key);
    if (data is T) return data;
    return null;
  }

  Object? getRaw(String key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (entry.isExpired) {
      _entries.remove(key);
      return null;
    }
    return entry.data;
  }

  bool containsKey(String key) {
    final entry = _entries[key];
    if (entry == null) return false;
    if (entry.isExpired) {
      _entries.remove(key);
      return false;
    }
    return true;
  }

  void remove(String key) {
    _entries.remove(key);
  }

  void removeByPrefix(String keyPrefix) {
    _entries.removeWhere((key, _) => key.startsWith(keyPrefix));
  }

  void clearExpired() {
    _entries.removeWhere((_, entry) => entry.isExpired);
  }

  void clear() {
    _entries.clear();
  }
}

class _MemoryCacheEntry {
  const _MemoryCacheEntry(this.data, {this.expiresAt});

  final Object? data;
  final DateTime? expiresAt;

  bool get isExpired {
    final expiresAt = this.expiresAt;
    return expiresAt != null && DateTime.now().isAfter(expiresAt);
  }
}

/// 持久化业务缓存条目的只读摘要（供缓存管理页展示与分项清理）。
typedef PersistentCacheEntrySummary = ({String key, String raw, int sizeBytes});

/// Persistent JSON cache compatible with the former DataCache implementation.
///
/// 在具备原生文件系统的平台上按 key 落为 `<tempDir>/kira_kv_cache/<sha256>.json`
/// 独立文件，避免把数 MB 的业务缓存与题材屏蔽索引塞进 Android 单 XML 的
/// `FlutterSharedPreferences.xml`，拖慢每次偏好开关的 `commit()` + `fsync()`。
/// 升级前遗留在 SharedPreferences 里的 `cache_*` 键会在读取和后台维护时透明迁移并清出。
class AppPersistentCache {
  static const prefix = 'cache_';
  static const cacheDirectoryName = 'kira_kv_cache';
  static const keyMetaKey = '__cache_key__';
  static const dataKey = '__cache_data__';
  static const expiresAtKey = '__cache_expires_at__';

  /// 超过该字符数的 JSON 在独立 Isolate 中编解码，避免大对象阻塞 UI 帧。
  static const _isolateDecodeThreshold = 64 * 1024;

  /// 单部漫画详情缓存保留上限（按文件修改时间 LRU 裁剪），防止长期使用无限堆积。
  static const _maxComicDetailEntries = 120;

  Directory? _cachedDir;
  Directory? _testDirOverride;
  bool _testForcePrefsOnly = false;
  bool _dirUnavailable = false;
  int _tmpSeq = 0;
  final Map<String, Future<void>> _keyLocks = {};

  /// Matches the trailing expiry stamp written by [put].
  ///
  /// [put] encodes `{dataKey: ..., expiresAtKey: <int>}` in that order, so the
  /// stamp is always the last field — anchoring to the end keeps a same-named
  /// field inside business data from being mistaken for it.
  static final _expiresAtProbe = RegExp('"$expiresAtKey":(\\d+)\\}\$');

  String fullKey(String key) => key.startsWith(prefix) ? key : '$prefix$key';

  @visibleForTesting
  void setDirectoryOverrideForTest(Directory? dir) {
    _testDirOverride = dir;
    _testForcePrefsOnly = false;
    _dirUnavailable = false;
    _cachedDir = null;
  }

  @visibleForTesting
  void setForcePrefsOnlyForTest(bool value) {
    _testForcePrefsOnly = value;
    _dirUnavailable = false;
    _cachedDir = null;
  }

  @visibleForTesting
  void resetDirectoryCacheForTest() {
    _dirUnavailable = false;
    _cachedDir = null;
  }

  FutureOr<Directory?> _resolveCacheDir({bool create = false}) {
    if (kIsWeb || _testForcePrefsOnly || _dirUnavailable) return null;
    final override = _testDirOverride;
    if (override != null) {
      if (create && !override.existsSync()) {
        return override.create(recursive: true).then((_) => override);
      }
      return override;
    }
    final cached = _cachedDir;
    if (cached != null) {
      if (cached.existsSync()) return cached;
      // 目录被外部或测试清理后重新解析，避免写向已删除的临时路径。
      _cachedDir = null;
    }
    return _resolveCacheDirAsync(create: create);
  }

  Future<Directory?> _resolveCacheDirAsync({required bool create}) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final dir = Directory(
        '${tempDir.path}${Platform.pathSeparator}$cacheDirectoryName',
      );
      if (create && !dir.existsSync()) {
        await dir.create(recursive: true);
      }
      if (dir.existsSync()) {
        _cachedDir = dir;
      }
      return dir;
    } on MissingPluginException {
      _dirUnavailable = true;
      return null;
    } on PlatformException {
      return null;
    } on UnsupportedError {
      _dirUnavailable = true;
      return null;
    } catch (_) {
      return null;
    }
  }

  String _filePathFor(Directory dir, String cacheKey) {
    final hash = sha256.convert(utf8.encode(cacheKey)).toString();
    return '${dir.path}${Platform.pathSeparator}$hash.json';
  }

  Future<T> _serialized<T>(String cacheKey, Future<T> Function() action) {
    final previous = _keyLocks[cacheKey];
    final completer = Completer<void>();
    final tail = completer.future;
    _keyLocks[cacheKey] = tail;
    Future<T> run() async {
      try {
        return await action();
      } finally {
        if (identical(_keyLocks[cacheKey], tail)) {
          unawaited(_keyLocks.remove(cacheKey));
        }
        completer.complete();
      }
    }

    return previous == null ? run() : previous.then((_) => run());
  }

  static Future<dynamic> _decodeJson(String raw) {
    if (raw.length >= _isolateDecodeThreshold) {
      return Isolate.run(() => jsonDecode(raw));
    }
    return Future<dynamic>.value(jsonDecode(raw));
  }

  static Future<String> _encodeEnvelope({
    required String cacheKey,
    required dynamic data,
    int? expiresAtMs,
    required bool includeKeyMeta,
  }) {
    final dynamic payload = includeKeyMeta
        ? <String, dynamic>{
            keyMetaKey: cacheKey,
            dataKey: data,
            expiresAtKey: ?expiresAtMs,
          }
        : (expiresAtMs == null
              ? data
              : <String, dynamic>{dataKey: data, expiresAtKey: expiresAtMs});
    // 大型集合（如屏蔽题材反向索引的数千条 pathWord）在后台 Isolate 编码。
    final bool shouldOffload =
        data is Map &&
        data['comics'] is Iterable &&
        (data['comics'] as Iterable).length >= 500;
    if (shouldOffload) {
      return Isolate.run(() => jsonEncode(payload));
    }
    return Future<String>.value(jsonEncode(payload));
  }

  Future<void> _atomicWriteFile(File target, String content) async {
    final parent = target.parent;
    if (!parent.existsSync()) {
      await parent.create(recursive: true);
    }
    final tmp = File('${target.path}.${++_tmpSeq}.tmp');
    try {
      await tmp.writeAsString(content);
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> put(String key, dynamic data, {Duration? ttl}) async {
    final cacheKey = fullKey(key);
    final expiresAtMs = ttl == null
        ? null
        : DateTime.now().add(ttl).millisecondsSinceEpoch;
    final dir = await _resolveCacheDir(create: true);
    if (dir == null) {
      final prefs = await AppStorage.sharedPreferences();
      final encoded = await _encodeEnvelope(
        cacheKey: cacheKey,
        data: data,
        expiresAtMs: expiresAtMs,
        includeKeyMeta: false,
      );
      await prefs.setString(cacheKey, encoded);
      return;
    }

    await _serialized(cacheKey, () async {
      final encoded = await _encodeEnvelope(
        cacheKey: cacheKey,
        data: data,
        expiresAtMs: expiresAtMs,
        includeKeyMeta: true,
      );
      await _atomicWriteFile(File(_filePathFor(dir, cacheKey)), encoded);
      // 同步清掉升级前遗留在 SharedPreferences 里的同名旧键。
      try {
        final prefs = await AppStorage.sharedPreferences();
        if (prefs.containsKey(cacheKey)) {
          await prefs.remove(cacheKey);
        }
      } catch (_) {}
    });
  }

  Future<void> set(String key, dynamic data, {Duration? ttl}) {
    return put(key, data, ttl: ttl);
  }

  Future<dynamic> get(String key) async {
    final cacheKey = fullKey(key);
    final resolved = _resolveCacheDir();
    final dir = resolved is Future<Directory?> ? await resolved : resolved;
    if (dir != null) {
      final file = File(_filePathFor(dir, cacheKey));
      if (file.existsSync()) {
        try {
          final raw = await file.readAsString();
          final decoded = await _decodeJson(raw);
          return await _unwrapAndValidate(
            decoded,
            onExpired: () async {
              try {
                if (file.existsSync()) await file.delete();
              } catch (_) {}
            },
          );
        } catch (_) {
          try {
            if (file.existsSync()) await file.delete();
          } catch (_) {}
        }
      }
      // 升级过渡读穿：文件尚未迁移时回读旧 SharedPreferences，命中后迁至文件并异步清出 XML。
      final legacy = await _readFromLegacyPrefs(cacheKey, migrateToDir: dir);
      if (legacy != null) return legacy;
      return null;
    }

    return _readFromLegacyPrefs(cacheKey);
  }

  Future<dynamic> _readFromLegacyPrefs(
    String cacheKey, {
    Directory? migrateToDir,
  }) async {
    final prefs = await AppStorage.sharedPreferences();
    final raw = prefs.getString(cacheKey);
    if (raw == null) return null;

    final dynamic decoded;
    try {
      decoded = await _decodeJson(raw);
    } catch (_) {
      await prefs.remove(cacheKey);
      return null;
    }
    int? expiresAtMs;
    if (decoded is Map && decoded.containsKey(dataKey)) {
      expiresAtMs = (decoded[expiresAtKey] as num?)?.toInt();
    }
    final data = await _unwrapAndValidate(
      decoded,
      onExpired: () => prefs.remove(cacheKey),
    );
    if (data != null && migrateToDir != null) {
      unawaited(
        _migrateSingleLegacyEntry(
          dir: migrateToDir,
          cacheKey: cacheKey,
          data: data,
          expiresAtMs: expiresAtMs,
          prefs: prefs,
        ),
      );
    }
    return data;
  }

  Future<void> _migrateSingleLegacyEntry({
    required Directory dir,
    required String cacheKey,
    required dynamic data,
    required int? expiresAtMs,
    required SharedPreferences prefs,
  }) async {
    try {
      await _serialized(cacheKey, () async {
        final target = File(_filePathFor(dir, cacheKey));
        if (!target.existsSync()) {
          final encoded = await _encodeEnvelope(
            cacheKey: cacheKey,
            data: data,
            expiresAtMs: expiresAtMs,
            includeKeyMeta: true,
          );
          await _atomicWriteFile(target, encoded);
        }
        if (prefs.containsKey(cacheKey)) {
          await prefs.remove(cacheKey);
        }
      });
    } catch (_) {}
  }

  Future<dynamic> _unwrapAndValidate(
    dynamic decoded, {
    required Future<void> Function() onExpired,
  }) async {
    if (decoded is Map && decoded.containsKey(dataKey)) {
      final expiresAt = (decoded[expiresAtKey] as num?)?.toInt();
      if (expiresAt != null &&
          DateTime.now().millisecondsSinceEpoch > expiresAt) {
        await onExpired();
        return null;
      }
      return decoded[dataKey];
    }
    return decoded;
  }

  Future<T?> getAs<T>(String key) async {
    final data = await get(key);
    if (data is T) return data;
    return null;
  }

  Future<bool> containsKey(String key) async {
    final cacheKey = fullKey(key);
    final dir = await _resolveCacheDir();
    if (dir != null) {
      final file = File(_filePathFor(dir, cacheKey));
      if (file.existsSync()) {
        final value = await get(key);
        return value != null || file.existsSync();
      }
    }
    final prefs = await AppStorage.sharedPreferences();
    if (!prefs.containsKey(cacheKey)) return false;
    final value = await get(key);
    return value != null || prefs.containsKey(cacheKey);
  }

  Future<void> remove(String key) async {
    final cacheKey = fullKey(key);
    final dir = await _resolveCacheDir();
    if (dir != null) {
      await _serialized(cacheKey, () async {
        final file = File(_filePathFor(dir, cacheKey));
        if (file.existsSync()) {
          try {
            await file.delete();
          } catch (_) {}
        }
      });
    }
    final prefs = await AppStorage.sharedPreferences();
    if (prefs.containsKey(cacheKey)) {
      await prefs.remove(cacheKey);
    }
  }

  Future<void> removeByPrefix(String keyPrefix) async {
    final fullPrefix = fullKey(keyPrefix);
    final dir = await _resolveCacheDir();
    if (dir != null && dir.existsSync()) {
      final path = dir.path;
      await Isolate.run(() => _deleteFilesByPrefixSync(path, fullPrefix));
    }
    final prefs = await AppStorage.sharedPreferences();
    final keys = prefs
        .getKeys()
        .where((key) => key.startsWith(fullPrefix))
        .toList(growable: false);
    if (keys.isNotEmpty) {
      await Future.wait(keys.map(prefs.remove));
    }
  }

  /// 列举文件型业务缓存条目，供缓存管理页按前缀分组展示与单独清理。
  Future<List<PersistentCacheEntrySummary>> listEntries() async {
    final dir = await _resolveCacheDir();
    if (dir == null || !dir.existsSync()) return const [];
    final path = dir.path;
    return Isolate.run(() => _listFileEntriesSync(path));
  }

  /// Removes entries whose TTL has passed, enforces detail cache LRU cap,
  /// and drains legacy `cache_*` keys out of SharedPreferences largest-first.
  Future<int> clearExpired() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final dir = await _resolveCacheDir();
    var removed = 0;

    if (dir != null && dir.existsSync()) {
      final path = dir.path;
      removed += await Isolate.run(
        () => _clearExpiredFilesSync(path, now, _maxComicDetailEntries),
      );
    }

    final prefs = await AppStorage.sharedPreferences();
    final legacyKeys = prefs
        .getKeys()
        .where((key) => key.startsWith(prefix))
        .toList(growable: false);

    if (dir == null) {
      // 回退模式（Web 或无 path_provider 测试）：仅清理过期 prefs 缓存项。
      for (final key in legacyKeys) {
        final raw = prefs.getString(key);
        if (raw == null || raw.isEmpty) continue;
        if (_isRawExpired(raw, now)) {
          await prefs.remove(key);
          removed++;
        }
      }
      return removed;
    }

    if (legacyKeys.isEmpty) return removed;

    // 原生平台升级后：将遗留在 SharedPreferences 里的 cache_* 键按体积从大到小
    // 迁入独立文件并清出 XML，最先摘除数 MB 的屏蔽索引桶，立刻释放 commit() 耗时。
    final sized = <({String key, String raw})>[];
    for (final key in legacyKeys) {
      final raw = prefs.getString(key);
      if (raw == null) {
        await prefs.remove(key);
        continue;
      }
      sized.add((key: key, raw: raw));
    }
    sized.sort((a, b) => b.raw.length.compareTo(a.raw.length));

    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }

    for (var i = 0; i < sized.length; i++) {
      final item = sized[i];
      if (_isRawExpired(item.raw, now)) {
        await prefs.remove(item.key);
        removed++;
      } else {
        try {
          final target = File(_filePathFor(dir, item.key));
          if (!target.existsSync()) {
            final wrapped = await Isolate.run(
              () => _rewrapLegacyJsonSync(item.key, item.raw),
            );
            if (wrapped != null) {
              await _atomicWriteFile(target, wrapped);
            }
          }
          await prefs.remove(item.key);
        } catch (_) {
          // 迁移异常时不丢数据，下次启动再试。
        }
      }
      // 每次移除后短暂让步，避免用户刚点设置的 prefs 写入排在整批清理末尾。
      if (i + 1 < sized.length) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }
    return removed;
  }

  static bool _isRawExpired(String raw, int nowMs) {
    final tail = raw.length > 64 ? raw.substring(raw.length - 64) : raw;
    final match = _expiresAtProbe.firstMatch(tail);
    if (match == null) return false;
    final expiresAt = int.tryParse(match.group(1) ?? '');
    return expiresAt != null && nowMs > expiresAt;
  }

  static String? _rewrapLegacyJsonSync(String cacheKey, String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded.containsKey(dataKey)) {
        final expiresAt = (decoded[expiresAtKey] as num?)?.toInt();
        return jsonEncode(<String, dynamic>{
          keyMetaKey: cacheKey,
          dataKey: decoded[dataKey],
          expiresAtKey: ?expiresAt,
        });
      }
      return jsonEncode(<String, dynamic>{
        keyMetaKey: cacheKey,
        dataKey: decoded,
      });
    } catch (_) {
      return null;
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
    final detailFiles = <({File file, DateTime modified})>[];
    final staleTmpCutoff = nowMs - const Duration(minutes: 10).inMilliseconds;

    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final path = entity.path;
      if (path.endsWith('.tmp')) {
        try {
          final mtime = entity.lastModifiedSync().millisecondsSinceEpoch;
          if (mtime < staleTmpCutoff) entity.deleteSync();
        } catch (_) {}
        continue;
      }
      if (!path.endsWith('.json')) continue;
      try {
        final raw = entity.readAsStringSync();
        if (_isRawExpired(raw, nowMs)) {
          entity.deleteSync();
          removed++;
          continue;
        }
        final head = raw.length > 160 ? raw.substring(0, 160) : raw;
        if (head.contains('"${prefix}comic_detail_')) {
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
    final marker =
        '"$keyMetaKey":${encodedPrefix.substring(0, encodedPrefix.length - 1)}';
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final raw = entity.readAsStringSync();
        final head = raw.length > 256 ? raw.substring(0, 256) : raw;
        if (head.contains(marker)) {
          entity.deleteSync();
        }
      } catch (_) {}
    }
  }

  static List<PersistentCacheEntrySummary> _listFileEntriesSync(
    String dirPath,
  ) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];
    final results = <PersistentCacheEntrySummary>[];
    final keyPattern = RegExp('"$keyMetaKey":("(?:[^"\\\\]|\\\\.)*")');
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final bytes = entity.readAsBytesSync();
        final raw = utf8.decode(bytes, allowMalformed: true);
        final head = raw.length > 512 ? raw.substring(0, 512) : raw;
        final match = keyPattern.firstMatch(head);
        final literal = match?.group(1);
        if (literal == null) continue;
        final key = jsonDecode(literal);
        if (key is! String || key.isEmpty) continue;
        results.add((key: key, raw: raw, sizeBytes: bytes.length));
      } catch (_) {}
    }
    return results;
  }
}

/// Thin wrapper around SharedPreferences that preserves existing raw keys.
class AppPreferences {
  Future<Object?> get(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.get(key);
  }

  Future<String?> getString(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.getString(key);
  }

  Future<bool?> getBool(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.getBool(key);
  }

  Future<int?> getInt(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.getInt(key);
  }

  Future<double?> getDouble(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.getDouble(key);
  }

  Future<List<String>?> getStringList(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.getStringList(key);
  }

  Future<dynamic> getJson(String key) async {
    final raw = await getString(key);
    if (raw == null || raw.isEmpty) return null;
    return jsonDecode(raw);
  }

  Future<bool> setString(String key, String value) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.setString(key, value);
  }

  Future<bool> setBool(String key, bool value) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.setBool(key, value);
  }

  Future<bool> setInt(String key, int value) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.setInt(key, value);
  }

  Future<bool> setDouble(String key, double value) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.setDouble(key, value);
  }

  Future<bool> setStringList(String key, List<String> value) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.setStringList(key, value);
  }

  Future<bool> setJson(String key, Object? value) async {
    return setString(key, jsonEncode(value));
  }

  Future<bool> containsKey(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.containsKey(key);
  }

  Future<bool> remove(String key) async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.remove(key);
  }

  Future<Set<String>> keys() async {
    final prefs = await AppStorage.sharedPreferences();
    return prefs.getKeys();
  }
}
