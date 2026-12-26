import 'package:shared_preferences/shared_preferences.dart';

import '../utils/zh_search_normalizer.dart';
import 'prefs_store.dart';

/// General app behavior settings.
class GeneralSettings extends PrefsStore {
  static final GeneralSettings _instance = GeneralSettings._();
  factory GeneralSettings() => _instance;
  GeneralSettings._();

  static const _keyAutoCheckClipboardSharedLinks =
      'auto_check_clipboard_shared_links';
  static const keyDiscoverListView = 'discover_list_view';
  static const keyComicFilterEnabled = 'comic_filter_enabled';
  static const keyComicBlockedThemes = 'comic_filter_blocked_themes';
  static const keyComicBlockedKeywords = 'comic_filter_blocked_keywords';

  static final RegExp _pureAsciiWord = RegExp(r'^[a-z0-9]+$');

  bool _autoCheckClipboardSharedLinks = false;
  bool _discoverListView = false;
  bool _comicFilterEnabled = true;
  List<String> _comicBlockedThemes = const [];
  Set<String> _comicBlockedThemeSet = const {};
  List<String> _comicBlockedKeywords = const [];
  List<String> _comicBlockedNormalizedKeywords = const [];
  List<({String kw, bool isAscii, String display})>
  _comicBlockedCompiledKeywords = const [];
  int _comicFilterRevision = 0;

  bool get autoCheckClipboardSharedLinks => _autoCheckClipboardSharedLinks;
  bool get discoverListView => _discoverListView;
  bool get comicFilterEnabled => _comicFilterEnabled;
  List<String> get comicBlockedThemes => _comicBlockedThemes;
  Set<String> get comicBlockedThemeSet => _comicBlockedThemeSet;
  List<String> get comicBlockedKeywords => _comicBlockedKeywords;
  List<String> get comicBlockedNormalizedKeywords =>
      _comicBlockedNormalizedKeywords;

  /// 随 [comicFilterRevision] 同步更新的已编译关键词元数据，供过滤引擎零分配直读。
  List<({String kw, bool isAscii, String display})>
  get comicBlockedCompiledKeywords => _comicBlockedCompiledKeywords;

  int get comicFilterRuleCount =>
      _comicBlockedThemes.length + _comicBlockedKeywords.length;
  bool get hasComicFilterRules => comicFilterRuleCount > 0;
  bool get isComicFilterActive => _comicFilterEnabled && hasComicFilterRules;

  /// 每次屏蔽开关或规则变化递增，供页面做轻量变化比对与过滤缓存失效。
  int get comicFilterRevision => _comicFilterRevision;

  static String normalizeThemePathWord(String raw) => raw.trim().toLowerCase();

  static List<String> _sanitizeThemes(Iterable<String> raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      final normalized = normalizeThemePathWord(item);
      if (normalized.isEmpty || !seen.add(normalized)) continue;
      result.add(normalized);
    }
    return List.unmodifiable(result);
  }

  static List<String> _sanitizeKeywords(Iterable<String> raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      final trimmed = item.trim();
      if (trimmed.isEmpty) continue;
      final normalized = ZhSearchNormalizer.normalize(trimmed);
      if (normalized.isEmpty || !seen.add(normalized)) continue;
      result.add(trimmed);
    }
    return List.unmodifiable(result);
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _applyThemes(List<String> sanitized) {
    _comicBlockedThemes = sanitized;
    _comicBlockedThemeSet = Set.unmodifiable(sanitized);
  }

  void _applyKeywords(List<String> sanitized) {
    _comicBlockedKeywords = sanitized;
    if (sanitized.isEmpty) {
      _comicBlockedNormalizedKeywords = const [];
      _comicBlockedCompiledKeywords = const [];
      return;
    }
    final normalized = <String>[];
    final compiled = <({String kw, bool isAscii, String display})>[];
    for (final raw in sanitized) {
      final kw = ZhSearchNormalizer.normalize(raw);
      normalized.add(kw);
      if (kw.isNotEmpty) {
        compiled.add((
          kw: kw,
          isAscii: _pureAsciiWord.hasMatch(kw),
          display: raw,
        ));
      }
    }
    _comicBlockedNormalizedKeywords = List.unmodifiable(normalized);
    _comicBlockedCompiledKeywords = List.unmodifiable(compiled);
  }

  Future<void> initFromPrefs(SharedPreferences prefs) async {
    syncPrefs(prefs);
    _autoCheckClipboardSharedLinks =
        prefs.getBool(_keyAutoCheckClipboardSharedLinks) ?? false;
    _discoverListView = prefs.getBool(keyDiscoverListView) ?? false;
    _comicFilterEnabled = prefs.getBool(keyComicFilterEnabled) ?? true;
    _applyThemes(
      _sanitizeThemes(prefs.getStringList(keyComicBlockedThemes) ?? const []),
    );
    _applyKeywords(
      _sanitizeKeywords(
        prefs.getStringList(keyComicBlockedKeywords) ?? const [],
      ),
    );
    _comicFilterRevision++;
  }

  Future<void> setAutoCheckClipboardSharedLinks(bool enabled) async {
    if (_autoCheckClipboardSharedLinks == enabled) return;
    _autoCheckClipboardSharedLinks = enabled;
    await setBool(_keyAutoCheckClipboardSharedLinks, enabled);
  }

  Future<void> setDiscoverListView(bool enabled) async {
    if (_discoverListView == enabled) return;
    _discoverListView = enabled;
    await setBool(keyDiscoverListView, enabled);
  }

  Future<void> setComicFilterEnabled(bool enabled) async {
    if (_comicFilterEnabled == enabled) return;
    _comicFilterEnabled = enabled;
    _comicFilterRevision++;
    await setBool(keyComicFilterEnabled, enabled);
  }

  Future<void> setComicBlockedThemes(Iterable<String> pathWords) async {
    final sanitized = _sanitizeThemes(pathWords);
    if (_listEquals(_comicBlockedThemes, sanitized)) return;
    _applyThemes(sanitized);
    _comicFilterRevision++;
    await setStringList(keyComicBlockedThemes, sanitized);
  }

  Future<bool> addComicBlockedTheme(String pathWord) async {
    final normalized = normalizeThemePathWord(pathWord);
    if (normalized.isEmpty || _comicBlockedThemeSet.contains(normalized)) {
      return false;
    }
    await setComicBlockedThemes([..._comicBlockedThemes, normalized]);
    return true;
  }

  Future<bool> removeComicBlockedTheme(String pathWord) async {
    final normalized = normalizeThemePathWord(pathWord);
    if (normalized.isEmpty || !_comicBlockedThemeSet.contains(normalized)) {
      return false;
    }
    await setComicBlockedThemes(
      _comicBlockedThemes.where((item) => item != normalized),
    );
    return true;
  }

  /// 切换某个题材标签的屏蔽状态，返回切换后是否处于已屏蔽状态。
  Future<bool> toggleComicBlockedTheme(String pathWord) async {
    final normalized = normalizeThemePathWord(pathWord);
    if (normalized.isEmpty) return false;
    if (_comicBlockedThemeSet.contains(normalized)) {
      await removeComicBlockedTheme(normalized);
      return false;
    }
    await addComicBlockedTheme(normalized);
    return true;
  }

  Future<void> setComicBlockedKeywords(Iterable<String> keywords) async {
    final sanitized = _sanitizeKeywords(keywords);
    if (_listEquals(_comicBlockedKeywords, sanitized)) return;
    _applyKeywords(sanitized);
    _comicFilterRevision++;
    await setStringList(keyComicBlockedKeywords, sanitized);
  }

  Future<bool> addComicBlockedKeyword(String keyword) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return false;
    final normalized = ZhSearchNormalizer.normalize(trimmed);
    if (normalized.isEmpty ||
        _comicBlockedNormalizedKeywords.contains(normalized)) {
      return false;
    }
    await setComicBlockedKeywords([..._comicBlockedKeywords, trimmed]);
    return true;
  }

  Future<bool> removeComicBlockedKeyword(String keyword) async {
    final normalized = ZhSearchNormalizer.normalize(keyword);
    if (normalized.isEmpty) return false;
    final next = _comicBlockedKeywords
        .where((item) => ZhSearchNormalizer.normalize(item) != normalized)
        .toList();
    if (next.length == _comicBlockedKeywords.length) return false;
    await setComicBlockedKeywords(next);
    return true;
  }

  Future<void> clearComicFilterRules() async {
    if (!hasComicFilterRules) return;
    _applyThemes(const []);
    _applyKeywords(const []);
    _comicFilterRevision++;
    notifyListeners();
    final p = await prefs;
    await p.setStringList(keyComicBlockedThemes, const []);
    await p.setStringList(keyComicBlockedKeywords, const []);
  }
}
