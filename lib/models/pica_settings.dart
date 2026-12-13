import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import '../utils/json_helpers.dart';
import '../utils/pica_id.dart';
import 'pica_models.dart';
import 'prefs_store.dart';
import 'secure_credential_store.dart';

/// 哔咔源偏好、屏蔽配置与独立账号会话管理。
///
/// - 线路、画质、隐藏入口、分区黑名单、可见分类、屏蔽标签持久化于 prefs 并登记到备份白名单；
/// - 邮箱、密码、Token 走 [SecureCredentialStore] 独立存储，绝不混入普通设置备份。
class PicaSettings extends PrefsStore {
  static final PicaSettings _instance = PicaSettings._();
  factory PicaSettings() => _instance;
  PicaSettings._();

  static const keyApiRoute = 'pica_api_route';
  static const keyCustomApiHost = 'pica_custom_api_host';
  static const keyImageQuality = 'pica_image_quality';
  static const keyHideEntry = 'pica_hide_entry';
  static const keyAutoPunchIn = 'pica_auto_punch_in';
  static const keyLastPunchDate = 'pica_last_punch_date';
  static const keyBlockedCategories = 'pica_blocked_categories';
  static const keyHiddenCategories = 'pica_hidden_categories';
  static const keyBlockedTags = 'pica_blocked_tags';

  PicaApiRoute _apiRoute = PicaApiRoute.go2778;
  String _customApiHost = '';
  PicaImageQuality _imageQuality = PicaImageQuality.original;
  bool _hideEntry = false;
  bool _autoPunchIn = true;
  String _lastPunchDate = '';

  List<String> _blockedCategories = const [];
  Set<String> _blockedCategoryNormSet = const {};
  List<String> _hiddenCategories = const [];
  Set<String> _hiddenCategorySet = const {};
  List<String> _blockedTags = const [];
  Set<String> _blockedTagNormSet = const {};
  int _filterRevision = 0;

  String _email = '';
  String _password = '';
  String _token = '';
  PicaUserProfile? _profile;

  PicaApiRoute get apiRoute => _apiRoute;
  String get customApiHost => _customApiHost;
  PicaImageQuality get imageQuality => _imageQuality;
  bool get hideEntry => _hideEntry;
  bool get autoPunchIn => _autoPunchIn;
  String get lastPunchDate => _lastPunchDate;

  List<String> get blockedCategories => _blockedCategories;
  Set<String> get blockedCategoryNormSet => _blockedCategoryNormSet;
  List<String> get hiddenCategories => _hiddenCategories;
  Set<String> get hiddenCategorySet => _hiddenCategorySet;
  List<String> get blockedTags => _blockedTags;
  Set<String> get blockedTagNormSet => _blockedTagNormSet;
  int get filterRevision => _filterRevision;
  int get blockedRuleCount => _blockedCategories.length + _blockedTags.length;
  bool get hasBlockedRules => blockedRuleCount > 0;

  String get email => _email;
  String get password => _password;
  String get token => _token;
  PicaUserProfile? get profile => _profile;
  bool get isLoggedIn => _token.isNotEmpty;
  bool get hasSavedCredentials => _email.isNotEmpty && _password.isNotEmpty;

  /// 解析当前生效的 API 根地址（始终带结尾 `/`）。
  String get activeBaseUrl {
    if (_apiRoute == PicaApiRoute.custom) {
      final normalized = normalizeCustomBaseUrl(_customApiHost);
      if (normalized.isNotEmpty) return normalized;
    }
    return _apiRoute == PicaApiRoute.picacomic
        ? PicaApiRoute.picacomic.defaultBaseUrl
        : PicaApiRoute.go2778.defaultBaseUrl;
  }

  /// 图片地址是否应使用 `go2778` 代理域名。
  PicaApiRoute get effectiveImageRoute =>
      _apiRoute == PicaApiRoute.picacomic || _apiRoute == PicaApiRoute.custom
      ? PicaApiRoute.picacomic
      : PicaApiRoute.go2778;

  static String normalizeCustomBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final withScheme = trimmed.contains('://') ? trimmed : 'https://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) return '';
    return withScheme.endsWith('/') ? withScheme : '$withScheme/';
  }

  bool isCategoryBlocked(String category) {
    final norm = PicaId.normalizeLabel(category);
    return norm.isNotEmpty && _blockedCategoryNormSet.contains(norm);
  }

  bool isCategoryHidden(String category) =>
      _hiddenCategorySet.contains(category.trim());

  bool isTagBlocked(String tag) {
    final norm = PicaId.normalizeLabel(tag);
    return norm.isNotEmpty && _blockedTagNormSet.contains(norm);
  }

  Future<void> initFromPrefs(SharedPreferences prefs) async {
    syncPrefs(prefs);
    _apiRoute = PicaApiRoute.fromStorage(prefs.getString(keyApiRoute));
    _customApiHost = prefs.getString(keyCustomApiHost) ?? '';
    _imageQuality = PicaImageQuality.fromStorage(
      prefs.getString(keyImageQuality),
    );
    _hideEntry = prefs.getBool(keyHideEntry) ?? false;
    _autoPunchIn = prefs.getBool(keyAutoPunchIn) ?? true;
    _lastPunchDate = prefs.getString(keyLastPunchDate) ?? '';
    _applyBlockedCategories(
      prefs.getStringList(keyBlockedCategories) ?? const [],
    );
    _applyHiddenCategories(
      prefs.getStringList(keyHiddenCategories) ?? const [],
    );
    _applyBlockedTags(prefs.getStringList(keyBlockedTags) ?? const []);
    await _loadCredentials();
  }

  Future<void> _loadCredentials() async {
    try {
      final raw = await SecureCredentialStore().readPicaAccount();
      if (raw == null || raw.isEmpty) {
        _email = '';
        _password = '';
        _token = '';
        _profile = null;
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      _email = jsonString(map, 'email').trim();
      _password = jsonString(map, 'password');
      _token = jsonString(map, 'token').trim();
      final profileMap = jsonMap(map, 'profile');
      _profile = profileMap == null
          ? null
          : PicaUserProfile.fromJson(profileMap, effectiveImageRoute);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'pica_settings.load_credentials',
        ),
      );
    }
  }

  Future<void> _persistCredentials() async {
    if (_email.isEmpty && _password.isEmpty && _token.isEmpty) {
      await SecureCredentialStore().writePicaAccount(null);
      return;
    }
    final payload = jsonEncode({
      'email': _email,
      'password': _password,
      'token': _token,
      if (_profile != null) 'profile': _profile!.toJson(),
    });
    await SecureCredentialStore().writePicaAccount(payload);
  }

  Future<void> saveSession({
    required String email,
    required String password,
    required String token,
    PicaUserProfile? profile,
  }) async {
    _email = email.trim();
    _password = password;
    _token = token.trim();
    if (profile != null) _profile = profile;
    await _persistCredentials();
    notifyListeners();
  }

  Future<void> updateToken(String token) async {
    _token = token.trim();
    await _persistCredentials();
    notifyListeners();
  }

  Future<void> updateProfile(PicaUserProfile profile) async {
    _profile = profile;
    await _persistCredentials();
    notifyListeners();
  }

  Future<void> clearSession({bool keepCredentials = false}) async {
    _token = '';
    _profile = null;
    if (!keepCredentials) {
      _email = '';
      _password = '';
    }
    await _persistCredentials();
    notifyListeners();
  }

  Future<void> setApiRoute(PicaApiRoute route) async {
    if (_apiRoute == route) return;
    _apiRoute = route;
    await setString(keyApiRoute, route.storageValue);
  }

  Future<void> setCustomApiHost(String host) async {
    final normalized = normalizeCustomBaseUrl(host);
    if (_customApiHost == normalized) return;
    _customApiHost = normalized;
    await setString(keyCustomApiHost, normalized);
  }

  Future<void> setImageQuality(PicaImageQuality quality) async {
    if (_imageQuality == quality) return;
    _imageQuality = quality;
    await setString(keyImageQuality, quality.headerValue);
  }

  Future<void> setHideEntry(bool value) async {
    if (_hideEntry == value) return;
    _hideEntry = value;
    await setBool(keyHideEntry, value);
  }

  Future<void> setAutoPunchIn(bool value) async {
    if (_autoPunchIn == value) return;
    _autoPunchIn = value;
    await setBool(keyAutoPunchIn, value);
  }

  Future<void> markPunchedToday(String dayKey) async {
    if (_lastPunchDate == dayKey) return;
    _lastPunchDate = dayKey;
    await setString(keyLastPunchDate, dayKey);
  }

  Future<bool> toggleBlockedCategory(String category) async {
    final trimmed = category.trim();
    if (trimmed.isEmpty) return false;
    final norm = PicaId.normalizeLabel(trimmed);
    final next = List<String>.of(_blockedCategories);
    final existsIdx = next.indexWhere((e) => PicaId.normalizeLabel(e) == norm);
    final added = existsIdx < 0;
    if (added) {
      next.add(trimmed);
    } else {
      next.removeAt(existsIdx);
    }
    _applyBlockedCategories(next);
    _filterRevision++;
    await setStringList(keyBlockedCategories, _blockedCategories);
    return added;
  }

  Future<bool> toggleHiddenCategory(String category) async {
    final trimmed = category.trim();
    if (trimmed.isEmpty) return false;
    final next = List<String>.of(_hiddenCategories);
    final added = !next.contains(trimmed);
    if (added) {
      next.add(trimmed);
    } else {
      next.remove(trimmed);
    }
    _applyHiddenCategories(next);
    _filterRevision++;
    await setStringList(keyHiddenCategories, _hiddenCategories);
    return added;
  }

  Future<bool> toggleBlockedTag(String tag) async {
    final trimmed = tag.trim();
    if (trimmed.isEmpty) return false;
    final norm = PicaId.normalizeLabel(trimmed);
    final next = List<String>.of(_blockedTags);
    final existsIdx = next.indexWhere((e) => PicaId.normalizeLabel(e) == norm);
    final added = existsIdx < 0;
    if (added) {
      next.add(trimmed);
    } else {
      next.removeAt(existsIdx);
    }
    _applyBlockedTags(next);
    _filterRevision++;
    await setStringList(keyBlockedTags, _blockedTags);
    return added;
  }

  void _applyBlockedCategories(Iterable<String> raw) {
    final seen = <String>{};
    final list = <String>[];
    for (final item in raw) {
      final trimmed = item.trim();
      final norm = PicaId.normalizeLabel(trimmed);
      if (trimmed.isEmpty || norm.isEmpty || !seen.add(norm)) continue;
      list.add(trimmed);
    }
    _blockedCategories = List.unmodifiable(list);
    _blockedCategoryNormSet = Set.unmodifiable(seen);
  }

  void _applyHiddenCategories(Iterable<String> raw) {
    final seen = <String>{};
    final list = <String>[];
    for (final item in raw) {
      final trimmed = item.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      list.add(trimmed);
    }
    _hiddenCategories = List.unmodifiable(list);
    _hiddenCategorySet = Set.unmodifiable(seen);
  }

  void _applyBlockedTags(Iterable<String> raw) {
    final seen = <String>{};
    final list = <String>[];
    for (final item in raw) {
      final trimmed = item.trim();
      final norm = PicaId.normalizeLabel(trimmed);
      if (trimmed.isEmpty || norm.isEmpty || !seen.add(norm)) continue;
      list.add(trimmed);
    }
    _blockedTags = List.unmodifiable(list);
    _blockedTagNormSet = Set.unmodifiable(seen);
  }
}
