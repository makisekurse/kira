import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'prefs_store.dart';

/// 状态组件（时间/网络/电量/章节名/页码/帧率浮层）的配置读写接口。
///
/// 漫画侧由 `ReaderSettings` 实现（`reader_status_overlay*` 键，无章节名
/// 段位），轻小说侧由 `NovelReaderStatusSettings` 实现（`novel_status_overlay*`
/// 键，含章节名段位）——两侧配置互不影响；渲染组件 `ReaderStatusOverlay`
/// 与设置组件 `ReaderStatusSettingsSection` 通过本接口复用，不感知来源。
abstract interface class ReaderStatusPrefs implements ChangeNotifier {
  bool get statusOverlay;
  bool get statusOverlayTime;
  bool get statusOverlayBattery;
  bool get statusOverlayNetwork;
  bool get statusOverlayPage;
  bool get statusOverlayFps;

  /// 章节名段位仅轻小说侧有效；漫画侧恒为 false，setter 为空实现。
  bool get statusOverlayChapter;

  /// 该侧支持的段位 id 及默认顺序；漫画不含 `chapter`。
  List<String> get statusOverlaySegmentIds;

  /// 段位显示顺序，是 [statusOverlaySegmentIds] 的一个排列。
  List<String> get statusOverlayOrder;

  /// 0=左上 1=顶部中间 2=右上 3=右下 4=底部中间 5=左下。
  int get statusOverlayPosition;

  /// 0.0（透明）~1.0（不透明），作用于背景色。
  double get statusOverlayOpacity;

  /// 前景色 ARGB；null 表示用默认（漫画白字、轻小说跟随阅读主题）。
  int? get statusOverlayForeground;

  /// 背景色 ARGB；null 表示用默认（漫画黑底、轻小说跟随阅读主题）。
  int? get statusOverlayBackground;

  /// 轻小说侧：配色跟随阅读主题（忽略手动前景/背景色）。
  /// 漫画侧不支持，恒为 false。
  bool get statusOverlayFollowTheme;

  /// 是否提供「跟随主题」能力（决定设置 UI 是否显示该开关）。
  bool get supportsStatusOverlayFollowTheme;

  Future<void> setStatusOverlay(bool value);
  Future<void> setStatusOverlayTime(bool value);
  Future<void> setStatusOverlayBattery(bool value);
  Future<void> setStatusOverlayNetwork(bool value);
  Future<void> setStatusOverlayPage(bool value);
  Future<void> setStatusOverlayFps(bool value);
  Future<void> setStatusOverlayChapter(bool value);
  Future<void> setStatusOverlayOrder(List<String> value);
  Future<void> setStatusOverlayPosition(int value);
  Future<void> setStatusOverlayOpacity(double value);
  Future<void> setStatusOverlayForeground(int? value);
  Future<void> setStatusOverlayBackground(int? value);

  /// 仅轻小说侧有效；漫画侧为空实现。
  Future<void> setStatusOverlayFollowTheme(bool value);
}

/// 漫画与轻小说状态浮层共用的偏好存储混入，消除两侧 11 组键/字段/读写重复。
mixin ReaderStatusPrefsMixin on PrefsStore implements ReaderStatusPrefs {
  @protected
  String get statusOverlayKeyPrefix;

  String get _kOverlay => statusOverlayKeyPrefix;
  String get _kTime => '${statusOverlayKeyPrefix}_time';
  String get _kBattery => '${statusOverlayKeyPrefix}_battery';
  String get _kNetwork => '${statusOverlayKeyPrefix}_network';
  String get _kPage => '${statusOverlayKeyPrefix}_page';
  String get _kFps => '${statusOverlayKeyPrefix}_fps';
  String get _kOrder => '${statusOverlayKeyPrefix}_order';
  String get _kPosition => '${statusOverlayKeyPrefix}_position';
  String get _kOpacity => '${statusOverlayKeyPrefix}_opacity';
  String get _kForeground => '${statusOverlayKeyPrefix}_foreground';
  String get _kBackground => '${statusOverlayKeyPrefix}_background';

  bool _statusOverlay = false;
  bool _statusOverlayTime = true;
  bool _statusOverlayBattery = true;
  bool _statusOverlayNetwork = true;
  bool _statusOverlayPage = false;
  bool _statusOverlayFps = false;
  late List<String> _statusOverlayOrder = List.of(statusOverlaySegmentIds);
  int _statusOverlayPosition = 2;
  double _statusOverlayOpacity = 0.7;
  int? _statusOverlayForeground;
  int? _statusOverlayBackground;

  @override
  bool get statusOverlay => _statusOverlay;
  @override
  bool get statusOverlayTime => _statusOverlayTime;
  @override
  bool get statusOverlayBattery => _statusOverlayBattery;
  @override
  bool get statusOverlayNetwork => _statusOverlayNetwork;
  @override
  bool get statusOverlayPage => _statusOverlayPage;
  @override
  bool get statusOverlayFps => _statusOverlayFps;
  @override
  List<String> get statusOverlayOrder => List.unmodifiable(_statusOverlayOrder);
  @override
  int get statusOverlayPosition => _statusOverlayPosition;
  @override
  double get statusOverlayOpacity => _statusOverlayOpacity;
  @override
  int? get statusOverlayForeground => _statusOverlayForeground;
  @override
  int? get statusOverlayBackground => _statusOverlayBackground;

  @protected
  void initStatusOverlayFromPrefs(
    SharedPreferences prefs, {
    bool resetToDefaults = true,
  }) {
    _statusOverlay =
        prefs.getBool(_kOverlay) ?? (resetToDefaults ? false : _statusOverlay);
    _statusOverlayTime =
        prefs.getBool(_kTime) ?? (resetToDefaults ? true : _statusOverlayTime);
    _statusOverlayBattery =
        prefs.getBool(_kBattery) ??
        (resetToDefaults ? true : _statusOverlayBattery);
    _statusOverlayNetwork =
        prefs.getBool(_kNetwork) ??
        (resetToDefaults ? true : _statusOverlayNetwork);
    _statusOverlayPage =
        prefs.getBool(_kPage) ?? (resetToDefaults ? false : _statusOverlayPage);
    _statusOverlayFps =
        prefs.getBool(_kFps) ?? (resetToDefaults ? false : _statusOverlayFps);
    _statusOverlayPosition =
        (prefs.getInt(_kPosition) ??
                (resetToDefaults ? 2 : _statusOverlayPosition))
            .clamp(0, 5);
    _statusOverlayOpacity =
        (prefs.getDouble(_kOpacity) ??
                (resetToDefaults ? 0.7 : _statusOverlayOpacity))
            .clamp(0.0, 1.0);
    _statusOverlayForeground = prefs.getInt(_kForeground);
    _statusOverlayBackground = prefs.getInt(_kBackground);
    final savedOrder = prefs.getStringList(_kOrder);
    if (savedOrder != null || resetToDefaults) {
      _statusOverlayOrder = sanitizeReaderStatusOrder(
        savedOrder ?? const [],
        statusOverlaySegmentIds,
      );
    }
  }

  @protected
  void seedCommonStatusOverlayFrom(
    ReaderStatusPrefs source, {
    required List<String> order,
    bool clearManualColors = false,
  }) {
    _statusOverlay = source.statusOverlay;
    _statusOverlayTime = source.statusOverlayTime;
    _statusOverlayBattery = source.statusOverlayBattery;
    _statusOverlayNetwork = source.statusOverlayNetwork;
    _statusOverlayPage = source.statusOverlayPage;
    _statusOverlayFps = source.statusOverlayFps;
    _statusOverlayPosition = source.statusOverlayPosition;
    _statusOverlayOpacity = source.statusOverlayOpacity;
    _statusOverlayForeground = clearManualColors
        ? null
        : source.statusOverlayForeground;
    _statusOverlayBackground = clearManualColors
        ? null
        : source.statusOverlayBackground;
    _statusOverlayOrder = order;
  }

  @protected
  Future<void> persistCommonStatusOverlaySnapshot(
    SharedPreferences prefs,
  ) async {
    await prefs.setBool(_kOverlay, _statusOverlay);
    await prefs.setBool(_kTime, _statusOverlayTime);
    await prefs.setBool(_kBattery, _statusOverlayBattery);
    await prefs.setBool(_kNetwork, _statusOverlayNetwork);
    await prefs.setBool(_kPage, _statusOverlayPage);
    await prefs.setBool(_kFps, _statusOverlayFps);
    await prefs.setStringList(_kOrder, _statusOverlayOrder);
    await prefs.setInt(_kPosition, _statusOverlayPosition);
    await prefs.setDouble(_kOpacity, _statusOverlayOpacity);
    if (_statusOverlayForeground != null) {
      await prefs.setInt(_kForeground, _statusOverlayForeground!);
    }
    if (_statusOverlayBackground != null) {
      await prefs.setInt(_kBackground, _statusOverlayBackground!);
    }
  }

  @override
  Future<void> setStatusOverlay(bool value) async {
    if (_statusOverlay == value) return;
    _statusOverlay = value;
    await setBool(_kOverlay, value);
  }

  @override
  Future<void> setStatusOverlayTime(bool value) async {
    if (_statusOverlayTime == value) return;
    _statusOverlayTime = value;
    await setBool(_kTime, value);
  }

  @override
  Future<void> setStatusOverlayBattery(bool value) async {
    if (_statusOverlayBattery == value) return;
    _statusOverlayBattery = value;
    await setBool(_kBattery, value);
  }

  @override
  Future<void> setStatusOverlayNetwork(bool value) async {
    if (_statusOverlayNetwork == value) return;
    _statusOverlayNetwork = value;
    await setBool(_kNetwork, value);
  }

  @override
  Future<void> setStatusOverlayPage(bool value) async {
    if (_statusOverlayPage == value) return;
    _statusOverlayPage = value;
    await setBool(_kPage, value);
  }

  @override
  Future<void> setStatusOverlayFps(bool value) async {
    if (_statusOverlayFps == value) return;
    _statusOverlayFps = value;
    await setBool(_kFps, value);
  }

  @override
  Future<void> setStatusOverlayOrder(List<String> value) async {
    final sanitized = sanitizeReaderStatusOrder(value, statusOverlaySegmentIds);
    if (listEquals(_statusOverlayOrder, sanitized)) return;
    _statusOverlayOrder = sanitized;
    await setStringList(_kOrder, sanitized);
  }

  @override
  Future<void> setStatusOverlayPosition(int value) async {
    final clamped = value.clamp(0, 5);
    if (_statusOverlayPosition == clamped) return;
    _statusOverlayPosition = clamped;
    await setInt(_kPosition, clamped);
  }

  @override
  Future<void> setStatusOverlayOpacity(double value) async {
    final clamped = value.clamp(0.0, 1.0);
    if (_statusOverlayOpacity == clamped) return;
    _statusOverlayOpacity = clamped;
    await setDouble(_kOpacity, clamped);
  }

  @override
  Future<void> setStatusOverlayForeground(int? value) async {
    if (_statusOverlayForeground == value) return;
    _statusOverlayForeground = value;
    await (value == null ? remove(_kForeground) : setInt(_kForeground, value));
  }

  @override
  Future<void> setStatusOverlayBackground(int? value) async {
    if (_statusOverlayBackground == value) return;
    _statusOverlayBackground = value;
    await (value == null ? remove(_kBackground) : setInt(_kBackground, value));
  }
}

/// 保留输入顺序、剔除未知 id、去重，并把缺失的段位按默认顺序补到末尾。
List<String> sanitizeReaderStatusOrder(
  List<String> input,
  List<String> segmentIds,
) {
  final seen = <String>{};
  return [
    for (final id in input)
      if (segmentIds.contains(id) && seen.add(id)) id,
    ...segmentIds.where((id) => !seen.contains(id)),
  ];
}
