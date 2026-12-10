import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../models/comic.dart' as comic_model;
import '../models/general_settings.dart';
import 'app_logger.dart';
import 'app_storage.dart';

/// 轻量本地漫画标签索引缓存（LRU，持久化在 `AppStorage.cache`）。
///
/// 目的：首页、榜单、关键词搜索等接口返回的漫画对象常常不包含 `theme` 字段。
/// 在「发现」页列表或漫画详情页拿到 `themes` 时顺手写入本索引，即可在不发任何
/// 额外网络请求、不触发风控的前提下，让首页与搜索页也能识别并屏蔽这些漫画。
class ComicThemeIndex extends ChangeNotifier {
  static final ComicThemeIndex instance = ComicThemeIndex._();
  factory ComicThemeIndex() => instance;
  ComicThemeIndex._();

  static const cacheKey = 'comic_theme_index_v1';
  static const cacheTtl = Duration(days: 30);
  static const maxComicEntries = 2500;
  static const maxThemeNameEntries = 500;

  final LinkedHashMap<String, List<String>> _themesByComic =
      LinkedHashMap<String, List<String>>();
  final Map<String, String> _themeNames = <String, String>{};

  bool _loaded = false;
  Future<void>? _loadFuture;
  bool _writeScheduled = false;
  bool _flushing = false;
  bool _dirty = false;
  int _revision = 0;

  int get revision => _revision;

  /// 异步惰性加载本地标签索引；不阻塞冷启动首帧，多次并发调用共用同一 Future。
  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadFromCache();
  }

  Future<void> _loadFromCache() async {
    try {
      final raw = await AppStorage.cache.get(cacheKey);
      if (raw is Map) {
        var addedAny = false;
        final rawNames = raw['names'];
        if (rawNames is Map) {
          for (final entry in rawNames.entries) {
            final pw = GeneralSettings.normalizeThemePathWord(
              entry.key.toString(),
            );
            final name = entry.value?.toString().trim() ?? '';
            if (pw.isEmpty || name.isEmpty) continue;
            if (!_themeNames.containsKey(pw)) {
              _themeNames[pw] = name;
            }
          }
        }
        final rawComics = raw['comics'];
        if (rawComics is Map) {
          for (final entry in rawComics.entries) {
            final comicPathWord = entry.key.toString().trim();
            if (comicPathWord.isEmpty || entry.value is! List) continue;
            // 内存里已有的（本次会话新记录的）优先，不被旧盘数据覆盖。
            if (_themesByComic.containsKey(comicPathWord)) continue;
            final themes = _normalizeThemeList(
              (entry.value as List).map((e) => e.toString()),
            );
            if (themes.isEmpty) continue;
            _themesByComic[comicPathWord] = themes;
            addedAny = true;
          }
          _trimToCapacity();
        }
        if (addedAny) {
          _revision++;
          notifyListeners();
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_theme_index.load',
        ),
      );
    } finally {
      _loaded = true;
      _loadFuture = null;
    }
  }

  /// 查询某部漫画缓存的题材 `pathWord` 列表（O(1)）。
  List<String> themesFor(String pathWord) {
    final key = pathWord.trim();
    if (key.isEmpty) return const [];
    return _themesByComic[key] ?? const [];
  }

  /// 根据 `pathWord` 反查已知中文展示名，用于已屏蔽芯片展示与关键词匹配。
  String? displayNameForTheme(String pathWord) {
    final normalized = GeneralSettings.normalizeThemePathWord(pathWord);
    if (normalized.isEmpty) return null;
    return _themeNames[normalized];
  }

  /// 记录官方题材字典（如来自发现页 `SearchInitRepository`）。
  void recordKnownThemes(Iterable<comic_model.Theme> themes) {
    var changed = false;
    for (final theme in themes) {
      final pw = GeneralSettings.normalizeThemePathWord(theme.pathWord);
      final name = theme.name.trim();
      if (pw.isEmpty || name.isEmpty) continue;
      if (_themeNames[pw] != name) {
        _themeNames[pw] = name;
        changed = true;
      }
    }
    if (!changed) return;
    _trimThemeNames();
    _scheduleSave();
  }

  /// 记录单部漫画的题材标签（仅在 `comic.themes` 非空时生效）。
  void recordComic(comic_model.Comic comic) => recordComics([comic]);

  /// 批量记录漫画列表的题材标签；有实质新增/变化时合并落盘并通知监听者。
  void recordComics(Iterable<comic_model.Comic> comics) {
    var changed = false;
    for (final comic in comics) {
      final comicPathWord = comic.pathWord.trim();
      if (comicPathWord.isEmpty || comic.themes.isEmpty) continue;

      final pathWords = <String>[];
      final seen = <String>{};
      for (final theme in comic.themes) {
        final pw = GeneralSettings.normalizeThemePathWord(theme.pathWord);
        if (pw.isEmpty || !seen.add(pw)) continue;
        pathWords.add(pw);
        final name = theme.name.trim();
        if (name.isNotEmpty && _themeNames[pw] != name) {
          _themeNames[pw] = name;
          changed = true;
        }
      }
      if (pathWords.isEmpty) continue;

      final existing = _themesByComic.remove(comicPathWord);
      final immutable = List<String>.unmodifiable(pathWords);
      _themesByComic[comicPathWord] = immutable;
      if (existing == null || !_listEquals(existing, immutable)) {
        changed = true;
      }
    }

    if (!changed) return;
    _trimToCapacity();
    _trimThemeNames();
    _revision++;
    _scheduleSave();
    notifyListeners();
  }

  void _trimToCapacity() {
    while (_themesByComic.length > maxComicEntries) {
      _themesByComic.remove(_themesByComic.keys.first);
    }
  }

  void _trimThemeNames() {
    while (_themeNames.length > maxThemeNameEntries) {
      _themeNames.remove(_themeNames.keys.first);
    }
  }

  void _scheduleSave() {
    _dirty = true;
    if (_writeScheduled) return;
    _writeScheduled = true;
    scheduleMicrotask(() {
      _writeScheduled = false;
      unawaited(flush());
    });
  }

  /// 立即将未落盘的变更串行写入 `AppStorage.cache`。
  Future<void> flush() async {
    if (_flushing || !_dirty) return;
    _flushing = true;
    try {
      while (_dirty) {
        _dirty = false;
        try {
          await AppStorage.cache.put(cacheKey, <String, dynamic>{
            'comics': <String, List<String>>{
              for (final entry in _themesByComic.entries)
                entry.key: List<String>.of(entry.value),
            },
            'names': Map<String, String>.of(_themeNames),
          }, ttl: cacheTtl);
        } catch (e, stack) {
          _dirty = true;
          unawaited(
            AppLogger.instance.recordWarning(
              e,
              stackTrace: stack,
              source: 'comic_theme_index.flush',
            ),
          );
          break;
        }
      }
    } finally {
      _flushing = false;
    }
  }

  static List<String> _normalizeThemeList(Iterable<String> raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      final pw = GeneralSettings.normalizeThemePathWord(item);
      if (pw.isEmpty || !seen.add(pw)) continue;
      result.add(pw);
    }
    return List<String>.unmodifiable(result);
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @visibleForTesting
  void resetForTest() {
    _themesByComic.clear();
    _themeNames.clear();
    _loaded = false;
    _loadFuture = null;
    _writeScheduled = false;
    _flushing = false;
    _dirty = false;
    _revision = 0;
  }
}
