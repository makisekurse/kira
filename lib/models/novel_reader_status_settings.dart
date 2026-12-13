import 'package:shared_preferences/shared_preferences.dart';

import 'prefs_store.dart';
import 'reader_settings.dart';
import 'reader_status_prefs.dart';

/// 轻小说状态组件（时间/网络/电量/章节名/进度/帧率浮层）的独立配置，
/// 与漫画侧 `ReaderSettings` 的 `reader_status_overlay*` 互不影响。
///
/// 首次初始化（prefs 中无任何 `novel_status_overlay*` 键）时，一次性继承
/// 漫画侧现值并固化（只读初始化仅继承到内存）——老用户升级后两侧
/// 初始一致，之后各自独立演化。
class NovelReaderStatusSettings extends PrefsStore with ReaderStatusPrefsMixin {
  static final NovelReaderStatusSettings _instance =
      NovelReaderStatusSettings._();
  factory NovelReaderStatusSettings() => _instance;
  NovelReaderStatusSettings._();

  static const _prefix = 'novel_status_overlay';
  static const _keyChapter = '${_prefix}_chapter';
  static const _keyFollowTheme = '${_prefix}_follow_theme';

  /// 迁移哨兵：写入后不再从漫画侧继承。
  static const _keySeeded = '${_prefix}_seeded';

  /// 轻小说侧段位集合与默认顺序：`chapter` 排第一（一眼可扫读当前章节，
  /// 时间/网络等系统状态靠后；顺序仅是默认值，用户可拖动调整）。
  static const List<String> defaultNovelStatusOverlayOrder = [
    'chapter',
    'time',
    'network',
    'battery',
    'page',
    'fps',
  ];

  static const List<String> _allKeys = [
    _prefix,
    '${_prefix}_time',
    '${_prefix}_battery',
    '${_prefix}_network',
    _keyChapter,
    '${_prefix}_page',
    '${_prefix}_fps',
    '${_prefix}_order',
    '${_prefix}_position',
    '${_prefix}_opacity',
    '${_prefix}_foreground',
    '${_prefix}_background',
    _keyFollowTheme,
  ];

  bool _chapter = false;

  /// 配色跟随阅读主题（palette 前景/背景）；关闭后用手动颜色（未设则
  /// 黑底白字）。默认跟随。
  bool _followTheme = true;

  @override
  String get statusOverlayKeyPrefix => _prefix;
  @override
  bool get statusOverlayChapter => _chapter;
  @override
  List<String> get statusOverlaySegmentIds => defaultNovelStatusOverlayOrder;
  @override
  bool get statusOverlayFollowTheme => _followTheme;
  @override
  bool get supportsStatusOverlayFollowTheme => true;

  /// 由 `UserManager.init` 调用（与漫画侧同一 prefs 实例）。
  Future<void> initFromPrefs(
    SharedPreferences prefs, {
    bool persistMigrations = true,
  }) async {
    syncPrefs(prefs);
    final fresh =
        !_allKeys.any(prefs.containsKey) && prefs.getBool(_keySeeded) != true;
    if (fresh) {
      final manga = ReaderSettings();
      seedCommonStatusOverlayFrom(
        manga,
        order: [
          'chapter',
          ...manga.statusOverlayOrder.where((id) => id != 'chapter'),
        ],
        clearManualColors: true,
      );
      _chapter = true;
      _followTheme = true;
      if (persistMigrations) {
        await persistCommonStatusOverlaySnapshot(prefs);
        await prefs.setBool(_keyChapter, _chapter);
        await prefs.setBool(_keyFollowTheme, _followTheme);
        await prefs.setBool(_keySeeded, true);
      }
      return;
    }
    initStatusOverlayFromPrefs(prefs, resetToDefaults: false);
    _chapter = prefs.getBool(_keyChapter) ?? _chapter;
    _followTheme = prefs.getBool(_keyFollowTheme) ?? true;
  }

  @override
  Future<void> setStatusOverlayChapter(bool value) async {
    _chapter = value;
    await setBool(_keyChapter, value);
  }

  @override
  Future<void> setStatusOverlayFollowTheme(bool value) async {
    if (_followTheme == value) return;
    _followTheme = value;
    await setBool(_keyFollowTheme, value);
  }
}
