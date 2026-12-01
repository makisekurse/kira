import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import 'prefs_store.dart';
import 'reader_status_prefs.dart';

/// 漫画翻页模式的页面布局方式。
enum ReaderPageLayout {
  single('single'),
  doublePage('double'),
  auto('auto');

  final String storageValue;
  const ReaderPageLayout(this.storageValue);

  static ReaderPageLayout fromStorage(String? value) => switch (value) {
    'double' => ReaderPageLayout.doublePage,
    'auto' => ReaderPageLayout.auto,
    _ => ReaderPageLayout.single,
  };
}

/// 漫画章末接续行为（翻页模式与滚动模式通用）。
enum ReaderChapterEndAction {
  /// 看完本章后在阅读流末尾内嵌展示本章评论区（拷贝同款），看完可继续翻/滑进下一话。
  inlineComments('inline_comments'),

  /// 跳过章末页与评论区，看完最后一页直接无缝进入下一话。
  nextChapter('next_chapter'),

  /// 保留原有独立章末过渡页（目录 / 评论 / 下一话按钮）。
  endPage('end_page');

  final String storageValue;
  const ReaderChapterEndAction(this.storageValue);

  static ReaderChapterEndAction fromStorage(String? value) => switch (value) {
    'next_chapter' => ReaderChapterEndAction.nextChapter,
    'end_page' => ReaderChapterEndAction.endPage,
    _ => ReaderChapterEndAction.inlineComments,
  };
}

/// 漫画画质修复模式（Anime4K 同尺寸修复）。
enum ReaderRestoreMode {
  off('off'),
  restore('restore'),
  soft('soft');

  final String storageValue;
  const ReaderRestoreMode(this.storageValue);

  static ReaderRestoreMode fromStorage(String? value) => switch (value) {
    'restore' => ReaderRestoreMode.restore,
    'soft' => ReaderRestoreMode.soft,
    _ => ReaderRestoreMode.off,
  };
}

/// Anime4K 同尺寸修复网络档位。
enum ReaderRestoreLevel {
  s('S'),
  m('M'),
  l('L'),
  vl('VL'),
  ul('UL');

  final String label;
  const ReaderRestoreLevel(this.label);

  static ReaderRestoreLevel fromStorage(String? value) => switch (value) {
    'S' => ReaderRestoreLevel.s,
    'L' => ReaderRestoreLevel.l,
    'VL' => ReaderRestoreLevel.vl,
    'UL' => ReaderRestoreLevel.ul,
    _ => ReaderRestoreLevel.m,
  };
}

/// 离线 2× Vulkan 快速超分模式（ArtCNN / Anime4K 2×）。
enum ReaderFastUpscaleMode {
  off('off'),
  artcnnDn('artcnn_dn'),
  artcnn('artcnn'),
  anime4kM('anime4k_x2_m'),
  anime4kL('anime4k_x2_l');

  final String storageValue;
  const ReaderFastUpscaleMode(this.storageValue);

  static ReaderFastUpscaleMode fromStorage(String? value) => switch (value) {
    'artcnn_dn' => ReaderFastUpscaleMode.artcnnDn,
    'artcnn' => ReaderFastUpscaleMode.artcnn,
    'anime4k_x2_m' => ReaderFastUpscaleMode.anime4kM,
    'anime4k_x2_l' => ReaderFastUpscaleMode.anime4kL,
    _ => ReaderFastUpscaleMode.off,
  };
}

/// 超分推理性能档位（控制原生 Vulkan 分块 Tile 大小上限）。
enum SrPerformanceMode {
  balanced('balanced'),
  performance('performance'),
  ultra('ultra');

  final String storageValue;
  const SrPerformanceMode(this.storageValue);

  int get maxNcnnTileSize => switch (this) {
    SrPerformanceMode.balanced => 192,
    SrPerformanceMode.performance => 256,
    SrPerformanceMode.ultra => 384,
  };

  int get maxRestoreTileSize => switch (this) {
    SrPerformanceMode.balanced => 256,
    SrPerformanceMode.performance => 320,
    SrPerformanceMode.ultra => 384,
  };

  static SrPerformanceMode fromStorage(String? value) => switch (value) {
    'balanced' => SrPerformanceMode.balanced,
    'ultra' => SrPerformanceMode.ultra,
    _ => SrPerformanceMode.performance,
  };
}

/// 超分磁盘缓存图片编码格式。
enum SrCacheFormat {
  /// 无透明通道走硬件加速 JPEG(q=92)，含透明通道自动回退 WebP。
  autoJpeg('auto_jpeg'),

  /// 强制使用 WebP(q=90) 优先省空间。
  webp('webp');

  final String storageValue;
  const SrCacheFormat(this.storageValue);

  String get nativeCodecFormat => this == SrCacheFormat.webp ? 'webp' : 'jpeg';
  String get defaultExtension => this == SrCacheFormat.webp ? 'webp' : 'jpg';
  int get defaultQuality => this == SrCacheFormat.webp ? 90 : 92;

  static SrCacheFormat fromStorage(String? value) => switch (value) {
    'webp' => SrCacheFormat.webp,
    _ => SrCacheFormat.autoJpeg,
  };
}

/// Reader-specific settings, extracted from UserManager.
///
/// Each field change notifies only the listeners of *this* store,
/// not the entire app — enabling fine-grained rebuilds.
class ReaderSettings extends PrefsStore implements ReaderStatusPrefs {
  static final ReaderSettings _instance = ReaderSettings._();
  factory ReaderSettings() => _instance;
  ReaderSettings._();

  static const double defaultSharpness = 0.0;
  static const double defaultSharpnessRestore = 0.20;
  static const double minSharpnessRestore = 0.05;
  static const double maxSharpness = 1.0;

  // ── Preference keys ────────────────────────────────────────────────

  static const _keyMode = 'reader_mode';
  static const _keyScrollDirection = 'reader_scroll_direction';
  static const _keyPageLayout = 'reader_page_layout';
  static const _keyFirstPageSingle = 'reader_first_page_single';
  static const _keySharpness = 'reader_sharpness';
  static const _keySharpnessRestore = 'reader_sharpness_restore';
  static const _keyRestoreMode = 'reader_restore_mode';
  static const _keyRestoreLastMode = 'reader_restore_last_mode';
  static const _keyRestoreLevel = 'reader_restore_level';
  static const _keyRestoreSoftLevel = 'reader_restore_soft_level';
  static const _keyFastUpscaleMode = 'reader_fast_upscale_mode';
  static const _keyAiSrEnabled = 'reader_ai_sr_enabled';
  static const _keyAiSrModelId = 'reader_ai_sr_model_id';
  static const _keySrOnlyLowRes = 'reader_sr_only_low_res';
  static const _keySrPrefetchNext = 'reader_sr_prefetch_next';
  static const _keySrPrefetchCount = 'reader_sr_prefetch_count';
  static const _keySrCacheLimitMb = 'reader_sr_cache_limit_mb';
  static const _keySrAutoQueueChapters = 'reader_sr_auto_queue_chapters';
  static const _keySrBgChargingOnly = 'reader_sr_bg_charging_only';
  static const _keySrBgPauseLowBattery = 'reader_sr_bg_pause_low_battery';
  static const _keySrPerformanceMode = 'reader_sr_performance_mode';
  static const _keySrCacheFormat = 'reader_sr_cache_format';
  static const _keySrReuseAnyProfile = 'reader_sr_reuse_any_profile';
  static const _keySrProtectDownloadedCache =
      'reader_sr_protect_downloaded_cache';
  static const _keySrPersistVulkanCache = 'reader_sr_persist_vulkan_cache';
  static const _keyImageGap = 'reader_image_gap';
  static const _keyVolumeKey = 'reader_volume_key';
  static const _keyKeepScreenOn = 'reader_keep_screen_on';
  static const _keyInstantPageTurn = 'reader_instant_page_turn';
  static const _keyLongPressZoomEnabled = 'reader_long_press_zoom_enabled';
  static const _keyLongPressZoomPanSensitivity =
      'reader_long_press_zoom_pan_sensitivity';
  static const _keyPageRTL = 'reader_page_rtl';
  static const _keyPageVertical = 'reader_page_vertical';
  static const _keyDimming = 'reader_dimming';
  static const _keyAutoScrollEnabled = 'reader_auto_scroll_enabled';
  static const _keyAutoScrollPause = 'reader_auto_scroll_pause';
  static const _keyAutoScrollResume = 'reader_auto_scroll_resume';
  static const _keyAutoScrollResumeDelay = 'reader_auto_scroll_resume_delay';
  static const _keyAutoScrollDistance = 'reader_auto_scroll_distance';
  static const _keyContinuousReading = 'reader_continuous_reading';
  static const _keyChapterEndAction = 'reader_chapter_end_action';
  static const _keyDoubleTapImageViewer = 'reader_double_tap_image_viewer';
  static const _keyViewerAutoRotateLandscape =
      'image_viewer_auto_rotate_landscape';
  static const _keyViewerLandscapeRotation = 'image_viewer_landscape_rotation';
  static const _keyImageLoadTimeout = 'image_load_timeout';
  static const _keyImageRetryCount = 'image_retry_count';
  static const _keyStatusOverlay = 'reader_status_overlay';
  static const _keyStatusOverlayTime = 'reader_status_overlay_time';
  static const _keyStatusOverlayBattery = 'reader_status_overlay_battery';
  static const _keyStatusOverlayNetwork = 'reader_status_overlay_network';
  static const _keyStatusOverlayPage = 'reader_status_overlay_page';
  static const _keyStatusOverlayFps = 'reader_status_overlay_fps';
  static const _keyStatusOverlayOrder = 'reader_status_overlay_order';
  static const _keyStatusOverlayPosition = 'reader_status_overlay_position';
  static const _keyStatusOverlayOpacity = 'reader_status_overlay_opacity';
  static const _keyStatusOverlayForeground = 'reader_status_overlay_foreground';
  static const _keyStatusOverlayBackground = 'reader_status_overlay_background';
  static const _keyReadingStatsEnabled = 'reader_reading_stats_enabled';
  static const _keyReadingStatsChartStyle = 'reader_reading_stats_chart_style';
  static const _keyReadingStatsShowOverview =
      'reader_reading_stats_show_overview';
  static const _keyReadingStatsShowTags = 'reader_reading_stats_show_tags';
  static const _keyReadingStatsShowActivityChart =
      'reader_reading_stats_show_activity_chart';
  static const _keyReadingStatsSectionOrder =
      'reader_reading_stats_section_order';
  static const _keyReadingStatsShowComics = 'reader_reading_stats_show_comics';
  static const _keyReadingStatsShowNovels = 'reader_reading_stats_show_novels';
  static const _keyNovelReadingStatsChartStyle =
      'reader_reading_stats_novel_chart_style';
  static const _keyNovelReadingStatsShowOverview =
      'reader_reading_stats_novel_show_overview';
  static const _keyNovelReadingStatsShowTags =
      'reader_reading_stats_novel_show_tags';
  static const _keyNovelReadingStatsShowActivityChart =
      'reader_reading_stats_novel_show_activity_chart';
  static const _keyNovelReadingStatsSectionOrder =
      'reader_reading_stats_novel_section_order';

  /// 统计页三个组件的默认显示顺序（与开关独立）。
  static const List<String> defaultReadingStatsSectionOrder = [
    'overview',
    'tags',
    'activity',
  ];

  /// 状态显示各段位的默认显示顺序（时间/网络/电量/页码/帧率）。
  static const List<String> defaultStatusOverlayOrder = [
    'time',
    'network',
    'battery',
    'page',
    'fps',
  ];

  // ── Fields ─────────────────────────────────────────────────────────

  int _mode = 0;
  int _scrollDirection = 2;
  ReaderPageLayout _pageLayout = ReaderPageLayout.single;
  bool _firstPageSingle = true;
  double _sharpness = defaultSharpness;
  double _sharpnessRestore = defaultSharpnessRestore;
  ReaderRestoreMode _restoreMode = ReaderRestoreMode.off;
  ReaderRestoreMode _restoreLastMode = ReaderRestoreMode.restore;
  ReaderRestoreLevel _restoreLevel = ReaderRestoreLevel.m;
  ReaderRestoreLevel _restoreSoftLevel = ReaderRestoreLevel.m;
  ReaderFastUpscaleMode _fastUpscaleMode = ReaderFastUpscaleMode.off;
  ReaderFastUpscaleMode _fastUpscaleLastMode = ReaderFastUpscaleMode.artcnnDn;
  bool _aiSrEnabled = false;
  String _aiSrModelId = '';
  bool _srOnlyLowRes = true;
  bool _srPrefetchNext = true;
  int _srPrefetchCount = 1;
  int _srCacheLimitMb = 512;
  int _srAutoQueueChapters = 0;
  bool _srBgChargingOnly = false;
  bool _srBgPauseLowBattery = true;
  SrPerformanceMode _srPerformanceMode = SrPerformanceMode.performance;
  SrCacheFormat _srCacheFormat = SrCacheFormat.autoJpeg;
  bool _srReuseAnyProfile = true;
  bool _srProtectDownloadedCache = true;
  bool _srPersistVulkanCache = false;
  double _imageGap = 0.0;
  bool _volumeKey = true;
  bool _keepScreenOn = true;
  bool _instantPageTurn = false;
  bool _longPressZoomEnabled = true;
  double _longPressZoomPanSensitivity = 2.0;
  bool _pageRTL = false;
  bool _pageVertical = false;
  double _dimming = 0.3;
  bool _autoScrollEnabled = false;
  double _autoScrollPause = 3.0;
  bool _autoScrollResume = false;
  double _autoScrollResumeDelay = 2.0;
  double _autoScrollDistance = 0.8;
  bool _continuousReading = true;
  ReaderChapterEndAction _chapterEndAction =
      ReaderChapterEndAction.inlineComments;
  bool _doubleTapImageViewer = false;
  bool _viewerAutoRotateLandscape = false;
  int _viewerLandscapeRotation = 1;
  int _imageLoadTimeout = 15;
  int _imageRetryCount = 1;
  bool _statusOverlay = false;
  bool _statusOverlayTime = true;
  bool _statusOverlayBattery = true;
  bool _statusOverlayNetwork = true;
  bool _statusOverlayPage = false;
  bool _statusOverlayFps = false;
  List<String> _statusOverlayOrder = List.of(defaultStatusOverlayOrder);
  // 0=左上 1=顶部中间 2=右上(默认) 3=右下 4=底部中间 5=左下
  int _statusOverlayPosition = 2;
  // 0.0(透明)~1.0(全黑)，默认即原 Color(0xB3000000) 的 alpha≈0.7
  double _statusOverlayOpacity = 0.7;

  /// null=默认配色（白字黑底）；手动指定后以 ARGB 覆盖。
  int? _statusOverlayForeground;
  int? _statusOverlayBackground;
  bool _readingStatsEnabled = false;

  /// 阅读活跃度图表样式：0=热力图（默认），1=条形图。
  /// 见 [readingStatsChartStyle] / [setReadingStatsChartStyle]。
  int _readingStatsChartStyle = 0;

  /// 统计页三个组件是否显示，默认全开。至少保留一个由 UI 层强制。
  bool _readingStatsShowOverview = true;
  bool _readingStatsShowTags = true;
  bool _readingStatsShowActivityChart = true;
  List<String> _readingStatsSectionOrder = List.of(
    defaultReadingStatsSectionOrder,
  );

  // 两类显示开关只控制展示，不改变共用的记录闸门。
  bool _readingStatsShowComics = true;
  bool _readingStatsShowNovels = true;
  int _novelReadingStatsChartStyle = 0;
  bool _novelReadingStatsShowOverview = true;
  bool _novelReadingStatsShowTags = true;
  bool _novelReadingStatsShowActivityChart = true;
  List<String> _novelReadingStatsSectionOrder = List.of(
    defaultReadingStatsSectionOrder,
  );

  // 串行检查显示约束与落盘，避免并发关闭时两边都读到旧值。
  Future<void> _readingStatsWrites = Future.value();

  // ── Getters ────────────────────────────────────────────────────────

  int get mode => _mode;
  int get scrollDirection => _scrollDirection;
  ReaderPageLayout get pageLayout => _pageLayout;
  bool get firstPageSingle => _firstPageSingle;
  double get sharpness => _sharpness;
  double get sharpnessRestore => _sharpnessRestore;
  ReaderRestoreMode get restoreMode => _restoreMode;
  ReaderRestoreMode get restoreLastMode => _restoreLastMode;
  ReaderRestoreLevel get restoreLevel => _restoreLevel;
  ReaderRestoreLevel get restoreSoftLevel => _restoreSoftLevel;

  /// 当前生效（或关闭时上次使用）模式对应的修复档位。
  ReaderRestoreLevel get activeRestoreLevel {
    final effective = _restoreMode == ReaderRestoreMode.off
        ? _restoreLastMode
        : _restoreMode;
    return effective == ReaderRestoreMode.soft
        ? _restoreSoftLevel
        : _restoreLevel;
  }

  ReaderFastUpscaleMode get fastUpscaleMode => _fastUpscaleMode;
  ReaderFastUpscaleMode get fastUpscaleLastMode => _fastUpscaleLastMode;
  bool get aiSrEnabled => _aiSrEnabled;
  String get aiSrModelId => _aiSrModelId;
  bool get srOnlyLowRes => _srOnlyLowRes;
  bool get srPrefetchNext => _srPrefetchNext;
  int get srPrefetchCount => _srPrefetchCount;

  /// 结构化超分磁盘缓存上限（MB，0 表示不限）。
  static const List<int> srCacheLimitMbOptions = <int>[
    256,
    512,
    1024,
    2048,
    4096,
    0,
  ];
  static const List<int> srAutoQueueChapterOptions = <int>[0, 1, 3, 5, 10];

  int get srCacheLimitMb => _srCacheLimitMb;
  int get srAutoQueueChapters => _srAutoQueueChapters;
  bool get srBgChargingOnly => _srBgChargingOnly;
  bool get srBgPauseLowBattery => _srBgPauseLowBattery;
  SrPerformanceMode get srPerformanceMode => _srPerformanceMode;
  SrCacheFormat get srCacheFormat => _srCacheFormat;
  bool get srReuseAnyProfile => _srReuseAnyProfile;
  bool get srProtectDownloadedCache => _srProtectDownloadedCache;
  bool get srPersistVulkanCache => _srPersistVulkanCache;

  /// L2 离线快速增强是否启用（1× 修复或 2× 超分）。
  bool get hasOfflineEnhance =>
      _fastUpscaleMode != ReaderFastUpscaleMode.off ||
      _restoreMode != ReaderRestoreMode.off;

  /// L3 AI 超分是否处于激活配置（需已勾选且指定了模型 ID）。
  bool get hasAiSrConfigured => _aiSrEnabled && _aiSrModelId.isNotEmpty;

  double get imageGap => _imageGap;
  bool get volumeKey => _volumeKey;
  bool get keepScreenOn => _keepScreenOn;
  bool get instantPageTurn => _instantPageTurn;
  bool get longPressZoomEnabled => _longPressZoomEnabled;
  double get longPressZoomPanSensitivity => _longPressZoomPanSensitivity;
  bool get pageRTL => _pageRTL;
  bool get pageVertical => _pageVertical;
  double get dimming => _dimming;
  bool get autoScrollEnabled => _autoScrollEnabled;
  double get autoScrollPause => _autoScrollPause;
  bool get autoScrollResume => _autoScrollResume;
  double get autoScrollResumeDelay => _autoScrollResumeDelay;
  double get autoScrollDistance => _autoScrollDistance;
  bool get continuousReading => _continuousReading;
  ReaderChapterEndAction get chapterEndAction => _chapterEndAction;
  bool get doubleTapImageViewer => _doubleTapImageViewer;
  bool get viewerAutoRotateLandscape => _viewerAutoRotateLandscape;
  int get viewerLandscapeRotation => _viewerLandscapeRotation;
  int get imageLoadTimeout => _imageLoadTimeout;
  int get imageRetryCount => _imageRetryCount;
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
  int get statusOverlayPosition => _statusOverlayPosition;
  @override
  double get statusOverlayOpacity => _statusOverlayOpacity;
  @override
  int? get statusOverlayForeground => _statusOverlayForeground;
  @override
  int? get statusOverlayBackground => _statusOverlayBackground;
  bool get readingStatsEnabled => _readingStatsEnabled;

  /// 漫画侧无章节名段位。
  @override
  bool get statusOverlayChapter => false;

  /// 漫画侧固定黑白配色，不提供「跟随主题」。
  @override
  bool get statusOverlayFollowTheme => false;

  @override
  bool get supportsStatusOverlayFollowTheme => false;

  /// 阅读活跃度图表样式：0=热力图（默认），1=条形图。
  int get readingStatsChartStyle => _readingStatsChartStyle;

  bool get readingStatsShowOverview => _readingStatsShowOverview;
  bool get readingStatsShowTags => _readingStatsShowTags;
  bool get readingStatsShowActivityChart => _readingStatsShowActivityChart;

  /// 统计组件显示顺序（未知 id 剔除、去重，缺失的按默认顺序补到末尾）。
  List<String> get readingStatsSectionOrder =>
      List.unmodifiable(_readingStatsSectionOrder);

  bool get readingStatsShowComics => _readingStatsShowComics;
  bool get readingStatsShowNovels => _readingStatsShowNovels;

  /// 小说独立图表样式：0=热力图（默认），1=条形图，不继承漫画偏好。
  int get novelReadingStatsChartStyle => _novelReadingStatsChartStyle;
  bool get novelReadingStatsShowOverview => _novelReadingStatsShowOverview;
  bool get novelReadingStatsShowTags => _novelReadingStatsShowTags;
  bool get novelReadingStatsShowActivityChart =>
      _novelReadingStatsShowActivityChart;
  List<String> get novelReadingStatsSectionOrder =>
      List.unmodifiable(_novelReadingStatsSectionOrder);

  /// 状态显示段位顺序（未知 id 会被剔除，缺失的段位按默认顺序补到末尾）。
  @override
  List<String> get statusOverlayOrder => List.unmodifiable(_statusOverlayOrder);

  /// 漫画侧段位集合与默认顺序（不含轻小说专属的 `chapter`）。
  @override
  List<String> get statusOverlaySegmentIds => defaultStatusOverlayOrder;

  // ── Init (called from UserManager.init) ────────────────────────────

  Future<void> initFromPrefs(SharedPreferences prefs) async {
    syncPrefs(prefs);
    _mode = prefs.getInt(_keyMode) ?? 0;
    _scrollDirection = prefs.getInt(_keyScrollDirection) ?? 2;
    _pageLayout = ReaderPageLayout.fromStorage(prefs.getString(_keyPageLayout));
    _firstPageSingle = prefs.getBool(_keyFirstPageSingle) ?? true;
    _sharpness = normalizeSharpness(
      prefs.getDouble(_keySharpness) ?? defaultSharpness,
    );
    _sharpnessRestore = normalizeSharpnessRestore(
      prefs.getDouble(_keySharpnessRestore) ?? defaultSharpnessRestore,
    );
    _restoreMode = ReaderRestoreMode.fromStorage(
      prefs.getString(_keyRestoreMode),
    );
    final rawLastMode = ReaderRestoreMode.fromStorage(
      prefs.getString(_keyRestoreLastMode),
    );
    _restoreLastMode = rawLastMode == ReaderRestoreMode.off
        ? ReaderRestoreMode.restore
        : rawLastMode;
    _restoreLevel = ReaderRestoreLevel.fromStorage(
      prefs.getString(_keyRestoreLevel),
    );
    _restoreSoftLevel = ReaderRestoreLevel.fromStorage(
      prefs.getString(_keyRestoreSoftLevel),
    );
    _fastUpscaleMode = ReaderFastUpscaleMode.fromStorage(
      prefs.getString(_keyFastUpscaleMode),
    );
    if (_fastUpscaleMode != ReaderFastUpscaleMode.off) {
      _fastUpscaleLastMode = _fastUpscaleMode;
    }
    _aiSrEnabled = prefs.getBool(_keyAiSrEnabled) ?? false;
    _aiSrModelId = (prefs.getString(_keyAiSrModelId) ?? '').trim();
    _srOnlyLowRes = prefs.getBool(_keySrOnlyLowRes) ?? true;
    _srPrefetchNext = prefs.getBool(_keySrPrefetchNext) ?? true;
    final storedCount = prefs.getInt(_keySrPrefetchCount);
    _srPrefetchCount = storedCount != null
        ? storedCount.clamp(0, 5)
        : (_srPrefetchNext ? 1 : 0);
    _srPrefetchNext = _srPrefetchCount > 0;
    final storedLimit = prefs.getInt(_keySrCacheLimitMb) ?? 512;
    _srCacheLimitMb = srCacheLimitMbOptions.contains(storedLimit)
        ? storedLimit
        : (storedLimit <= 0 ? 0 : storedLimit.clamp(256, 4096));
    _srAutoQueueChapters = (prefs.getInt(_keySrAutoQueueChapters) ?? 0).clamp(
      0,
      10,
    );
    _srBgChargingOnly = prefs.getBool(_keySrBgChargingOnly) ?? false;
    _srBgPauseLowBattery = prefs.getBool(_keySrBgPauseLowBattery) ?? true;
    _srPerformanceMode = SrPerformanceMode.fromStorage(
      prefs.getString(_keySrPerformanceMode),
    );
    _srCacheFormat = SrCacheFormat.fromStorage(
      prefs.getString(_keySrCacheFormat),
    );
    _srReuseAnyProfile = prefs.getBool(_keySrReuseAnyProfile) ?? true;
    _srProtectDownloadedCache =
        prefs.getBool(_keySrProtectDownloadedCache) ?? true;
    _srPersistVulkanCache = prefs.getBool(_keySrPersistVulkanCache) ?? false;
    _imageGap = prefs.getDouble(_keyImageGap) ?? 0.0;
    _volumeKey = prefs.getBool(_keyVolumeKey) ?? true;
    _keepScreenOn = prefs.getBool(_keyKeepScreenOn) ?? true;
    _instantPageTurn = prefs.getBool(_keyInstantPageTurn) ?? false;
    _longPressZoomEnabled = prefs.getBool(_keyLongPressZoomEnabled) ?? true;
    _longPressZoomPanSensitivity =
        (prefs.getDouble(_keyLongPressZoomPanSensitivity) ?? 2.0).clamp(
          1.0,
          3.0,
        );
    _pageRTL = prefs.getBool(_keyPageRTL) ?? false;
    _pageVertical = prefs.getBool(_keyPageVertical) ?? false;
    _dimming = prefs.getDouble(_keyDimming) ?? 0.3;
    _autoScrollEnabled = prefs.getBool(_keyAutoScrollEnabled) ?? false;
    _autoScrollPause = (prefs.getDouble(_keyAutoScrollPause) ?? 3.0).clamp(
      0.5,
      8.0,
    );
    _autoScrollResume = prefs.getBool(_keyAutoScrollResume) ?? false;
    _autoScrollResumeDelay = (prefs.getDouble(_keyAutoScrollResumeDelay) ?? 2.0)
        .clamp(1.0, 5.0);
    _autoScrollDistance = (prefs.getDouble(_keyAutoScrollDistance) ?? 0.8)
        .clamp(0.2, 1.0);
    _continuousReading = prefs.getBool(_keyContinuousReading) ?? true;
    _chapterEndAction = ReaderChapterEndAction.fromStorage(
      prefs.getString(_keyChapterEndAction),
    );
    _doubleTapImageViewer = prefs.getBool(_keyDoubleTapImageViewer) ?? false;
    _viewerAutoRotateLandscape =
        prefs.getBool(_keyViewerAutoRotateLandscape) ?? false;
    final savedRotation = prefs.getInt(_keyViewerLandscapeRotation) ?? 1;
    _viewerLandscapeRotation = savedRotation < 0 ? -1 : 1;
    _imageLoadTimeout = prefs.getInt(_keyImageLoadTimeout) ?? 15;
    _imageRetryCount = prefs.getInt(_keyImageRetryCount) ?? 1;
    _statusOverlay = prefs.getBool(_keyStatusOverlay) ?? false;
    _statusOverlayTime = prefs.getBool(_keyStatusOverlayTime) ?? true;
    _statusOverlayBattery = prefs.getBool(_keyStatusOverlayBattery) ?? true;
    _statusOverlayNetwork = prefs.getBool(_keyStatusOverlayNetwork) ?? true;
    _statusOverlayPage = prefs.getBool(_keyStatusOverlayPage) ?? false;
    _statusOverlayFps = prefs.getBool(_keyStatusOverlayFps) ?? false;
    _statusOverlayPosition = (prefs.getInt(_keyStatusOverlayPosition) ?? 2)
        .clamp(0, 5);
    _statusOverlayOpacity = (prefs.getDouble(_keyStatusOverlayOpacity) ?? 0.7)
        .clamp(0.0, 1.0);
    _statusOverlayForeground = prefs.getInt(_keyStatusOverlayForeground);
    _statusOverlayBackground = prefs.getInt(_keyStatusOverlayBackground);
    final savedOrder = prefs.getStringList(_keyStatusOverlayOrder) ?? const [];
    _statusOverlayOrder = _sanitizeStatusOverlayOrder(savedOrder);
    _readingStatsEnabled = prefs.getBool(_keyReadingStatsEnabled) ?? false;
    _readingStatsChartStyle = prefs.getInt(_keyReadingStatsChartStyle) ?? 0;
    _readingStatsShowOverview =
        prefs.getBool(_keyReadingStatsShowOverview) ?? true;
    _readingStatsShowTags = prefs.getBool(_keyReadingStatsShowTags) ?? true;
    _readingStatsShowActivityChart =
        prefs.getBool(_keyReadingStatsShowActivityChart) ?? true;
    final savedSectionOrder =
        prefs.getStringList(_keyReadingStatsSectionOrder) ?? const [];
    _readingStatsSectionOrder = _sanitizeReadingStatsSectionOrder(
      savedSectionOrder,
    );
    _readingStatsShowComics = prefs.getBool(_keyReadingStatsShowComics) ?? true;
    _readingStatsShowNovels = prefs.getBool(_keyReadingStatsShowNovels) ?? true;
    // 旧备份或异常值不能让整页消失；加载只兜底内存，不改写持久化。
    if (!_readingStatsShowComics && !_readingStatsShowNovels) {
      _readingStatsShowComics = true;
    }
    _novelReadingStatsChartStyle =
        prefs.getInt(_keyNovelReadingStatsChartStyle) ?? 0;
    _novelReadingStatsShowOverview =
        prefs.getBool(_keyNovelReadingStatsShowOverview) ?? true;
    _novelReadingStatsShowTags =
        prefs.getBool(_keyNovelReadingStatsShowTags) ?? true;
    _novelReadingStatsShowActivityChart =
        prefs.getBool(_keyNovelReadingStatsShowActivityChart) ?? true;
    _novelReadingStatsSectionOrder = _sanitizeReadingStatsSectionOrder(
      prefs.getStringList(_keyNovelReadingStatsSectionOrder) ?? const [],
    );
  }

  static double normalizeSharpness(double value) {
    if (!value.isFinite || value <= 0) return 0.0;
    final clamped = value.clamp(0.0, maxSharpness);
    return (clamped * 20).round() / 20.0;
  }

  static double normalizeSharpnessRestore(double value) {
    final normalized = normalizeSharpness(value);
    return normalized < minSharpnessRestore
        ? defaultSharpnessRestore
        : normalized;
  }

  // ── Setters ────────────────────────────────────────────────────────

  Future<void> setMode(int value) async {
    _mode = value;
    await setInt(_keyMode, value);
  }

  Future<void> setScrollDirection(int value) async {
    _scrollDirection = value;
    await setInt(_keyScrollDirection, value);
  }

  Future<void> setPageLayout(ReaderPageLayout value) async {
    if (_pageLayout == value) return;
    _pageLayout = value;
    await setString(_keyPageLayout, value.storageValue);
  }

  Future<void> setFirstPageSingle(bool value) async {
    if (_firstPageSingle == value) return;
    _firstPageSingle = value;
    await setBool(_keyFirstPageSingle, value);
  }

  Future<void> setSharpness(double value) async {
    final normalized = normalizeSharpness(value);
    final nextRestore = normalized > 0 ? normalized : _sharpnessRestore;
    final changed =
        _sharpness != normalized || _sharpnessRestore != nextRestore;
    if (!changed) return;
    _sharpness = normalized;
    _sharpnessRestore = nextRestore;
    final storage = await prefs;
    await storage.setDouble(_keySharpness, normalized);
    await storage.setDouble(_keySharpnessRestore, nextRestore);
    notifyListeners();
  }

  Future<void> resetSharpness() async {
    if (_sharpness == defaultSharpness &&
        _sharpnessRestore == defaultSharpnessRestore) {
      return;
    }
    _sharpness = defaultSharpness;
    _sharpnessRestore = defaultSharpnessRestore;
    final storage = await prefs;
    await storage.setDouble(_keySharpness, _sharpness);
    await storage.setDouble(_keySharpnessRestore, _sharpnessRestore);
    notifyListeners();
  }

  Future<void> setRestoreMode(ReaderRestoreMode value) async {
    final nextLast = value == ReaderRestoreMode.off ? _restoreLastMode : value;
    if (_restoreMode == value && _restoreLastMode == nextLast) return;
    _restoreMode = value;
    _restoreLastMode = nextLast;
    final storage = await prefs;
    await storage.setString(_keyRestoreMode, value.storageValue);
    await storage.setString(_keyRestoreLastMode, nextLast.storageValue);
    notifyListeners();
  }

  Future<void> setRestoreLevel(ReaderRestoreLevel value) async {
    if (_restoreLevel == value) return;
    _restoreLevel = value;
    await setString(_keyRestoreLevel, value.label);
  }

  Future<void> setRestoreSoftLevel(ReaderRestoreLevel value) async {
    if (_restoreSoftLevel == value) return;
    _restoreSoftLevel = value;
    await setString(_keyRestoreSoftLevel, value.label);
  }

  /// 按当前（或关闭前记忆的）修复模式写入对应档位。
  Future<void> setActiveRestoreLevel(ReaderRestoreLevel value) {
    final targetMode = _restoreMode == ReaderRestoreMode.off
        ? _restoreLastMode
        : _restoreMode;
    return targetMode == ReaderRestoreMode.soft
        ? setRestoreSoftLevel(value)
        : setRestoreLevel(value);
  }

  Future<void> setFastUpscaleMode(ReaderFastUpscaleMode value) async {
    final nextLast = value == ReaderFastUpscaleMode.off
        ? _fastUpscaleLastMode
        : value;
    if (_fastUpscaleMode == value && _fastUpscaleLastMode == nextLast) return;
    _fastUpscaleMode = value;
    _fastUpscaleLastMode = nextLast;
    await setString(_keyFastUpscaleMode, value.storageValue);
  }

  Future<void> setAiSrEnabled(bool value) async {
    if (_aiSrEnabled == value) return;
    _aiSrEnabled = value;
    await setBool(_keyAiSrEnabled, value);
  }

  Future<void> setAiSrModelId(String value) async {
    final trimmed = value.trim();
    if (_aiSrModelId == trimmed) return;
    _aiSrModelId = trimmed;
    await setString(_keyAiSrModelId, trimmed);
  }

  Future<void> setSrOnlyLowRes(bool value) async {
    if (_srOnlyLowRes == value) return;
    _srOnlyLowRes = value;
    await setBool(_keySrOnlyLowRes, value);
  }

  Future<void> setSrPrefetchNext(bool value) async {
    final targetCount = value
        ? (_srPrefetchCount > 0 ? _srPrefetchCount : 1)
        : 0;
    if (_srPrefetchNext == value && _srPrefetchCount == targetCount) return;
    _srPrefetchNext = value;
    _srPrefetchCount = targetCount;
    await setBool(_keySrPrefetchNext, value);
    await setInt(_keySrPrefetchCount, targetCount);
  }

  Future<void> setSrPrefetchCount(int value) async {
    final clamped = value.clamp(0, 5);
    final enabled = clamped > 0;
    if (_srPrefetchCount == clamped && _srPrefetchNext == enabled) return;
    _srPrefetchCount = clamped;
    _srPrefetchNext = enabled;
    await setInt(_keySrPrefetchCount, clamped);
    await setBool(_keySrPrefetchNext, enabled);
  }

  Future<void> setSrCacheLimitMb(int value) async {
    final normalized = srCacheLimitMbOptions.contains(value)
        ? value
        : (value <= 0 ? 0 : value.clamp(256, 4096));
    if (_srCacheLimitMb == normalized) return;
    _srCacheLimitMb = normalized;
    await setInt(_keySrCacheLimitMb, normalized);
  }

  Future<void> setSrAutoQueueChapters(int value) async {
    final clamped = value.clamp(0, 10);
    if (_srAutoQueueChapters == clamped) return;
    _srAutoQueueChapters = clamped;
    await setInt(_keySrAutoQueueChapters, clamped);
  }

  Future<void> setSrBgChargingOnly(bool value) async {
    if (_srBgChargingOnly == value) return;
    _srBgChargingOnly = value;
    await setBool(_keySrBgChargingOnly, value);
  }

  Future<void> setSrBgPauseLowBattery(bool value) async {
    if (_srBgPauseLowBattery == value) return;
    _srBgPauseLowBattery = value;
    await setBool(_keySrBgPauseLowBattery, value);
  }

  Future<void> setSrPerformanceMode(SrPerformanceMode value) async {
    if (_srPerformanceMode == value) return;
    _srPerformanceMode = value;
    await setString(_keySrPerformanceMode, value.storageValue);
  }

  Future<void> setSrCacheFormat(SrCacheFormat value) async {
    if (_srCacheFormat == value) return;
    _srCacheFormat = value;
    await setString(_keySrCacheFormat, value.storageValue);
  }

  Future<void> setSrReuseAnyProfile(bool value) async {
    if (_srReuseAnyProfile == value) return;
    _srReuseAnyProfile = value;
    await setBool(_keySrReuseAnyProfile, value);
  }

  Future<void> setSrProtectDownloadedCache(bool value) async {
    if (_srProtectDownloadedCache == value) return;
    _srProtectDownloadedCache = value;
    await setBool(_keySrProtectDownloadedCache, value);
  }

  Future<void> setSrPersistVulkanCache(bool value) async {
    if (_srPersistVulkanCache == value) return;
    _srPersistVulkanCache = value;
    await setBool(_keySrPersistVulkanCache, value);
  }

  Future<void> setImageGap(double value) async {
    _imageGap = value;
    await setDouble(_keyImageGap, value);
  }

  Future<void> setVolumeKey(bool value) async {
    _volumeKey = value;
    await setBool(_keyVolumeKey, value);
  }

  Future<void> setKeepScreenOn(bool value) async {
    if (_keepScreenOn == value) return;
    _keepScreenOn = value;
    await setBool(_keyKeepScreenOn, value);
  }

  Future<void> setInstantPageTurn(bool value) async {
    _instantPageTurn = value;
    await setBool(_keyInstantPageTurn, value);
  }

  Future<void> setLongPressZoomEnabled(bool value) async {
    if (_longPressZoomEnabled == value) return;
    _longPressZoomEnabled = value;
    await setBool(_keyLongPressZoomEnabled, value);
  }

  Future<void> setLongPressZoomPanSensitivity(double value) async {
    final clamped = value.clamp(1.0, 3.0);
    if (_longPressZoomPanSensitivity == clamped) return;
    _longPressZoomPanSensitivity = clamped;
    await setDouble(_keyLongPressZoomPanSensitivity, clamped);
  }

  Future<void> setPageRTL(bool value) async {
    _pageRTL = value;
    await setBool(_keyPageRTL, value);
  }

  Future<void> setPageVertical(bool value) async {
    _pageVertical = value;
    await setBool(_keyPageVertical, value);
  }

  Future<void> setDimming(double value) async {
    _dimming = value;
    await setDouble(_keyDimming, value);
  }

  Future<void> setAutoScrollEnabled(bool value) async {
    _autoScrollEnabled = value;
    await setBool(_keyAutoScrollEnabled, value);
  }

  Future<void> setAutoScrollPause(double value) async {
    _autoScrollPause = value;
    await setDouble(_keyAutoScrollPause, value);
  }

  Future<void> setAutoScrollResume(bool value) async {
    _autoScrollResume = value;
    await setBool(_keyAutoScrollResume, value);
  }

  Future<void> setAutoScrollResumeDelay(double value) async {
    _autoScrollResumeDelay = value;
    await setDouble(_keyAutoScrollResumeDelay, value);
  }

  Future<void> setAutoScrollDistance(double value) async {
    _autoScrollDistance = value;
    await setDouble(_keyAutoScrollDistance, value);
  }

  Future<void> setContinuousReading(bool value) async {
    _continuousReading = value;
    await setBool(_keyContinuousReading, value);
  }

  Future<void> setChapterEndAction(ReaderChapterEndAction value) async {
    if (_chapterEndAction == value) return;
    _chapterEndAction = value;
    await setString(_keyChapterEndAction, value.storageValue);
  }

  Future<void> setDoubleTapImageViewer(bool value) async {
    if (_doubleTapImageViewer == value) return;
    _doubleTapImageViewer = value;
    await setBool(_keyDoubleTapImageViewer, value);
  }

  Future<void> setViewerAutoRotateLandscape(bool value) async {
    if (_viewerAutoRotateLandscape == value) return;
    _viewerAutoRotateLandscape = value;
    await setBool(_keyViewerAutoRotateLandscape, value);
  }

  Future<void> setViewerLandscapeRotation(int value) async {
    final next = value < 0 ? -1 : 1;
    if (_viewerLandscapeRotation == next) return;
    _viewerLandscapeRotation = next;
    await setInt(_keyViewerLandscapeRotation, next);
  }

  Future<void> setImageLoadTimeout(int value) async {
    _imageLoadTimeout = value;
    await setInt(_keyImageLoadTimeout, value);
  }

  Future<void> setImageRetryCount(int value) async {
    _imageRetryCount = value;
    await setInt(_keyImageRetryCount, value);
  }

  @override
  Future<void> setStatusOverlay(bool value) async {
    _statusOverlay = value;
    await setBool(_keyStatusOverlay, value);
  }

  @override
  Future<void> setStatusOverlayTime(bool value) async {
    _statusOverlayTime = value;
    await setBool(_keyStatusOverlayTime, value);
  }

  @override
  Future<void> setStatusOverlayBattery(bool value) async {
    _statusOverlayBattery = value;
    await setBool(_keyStatusOverlayBattery, value);
  }

  @override
  Future<void> setStatusOverlayNetwork(bool value) async {
    _statusOverlayNetwork = value;
    await setBool(_keyStatusOverlayNetwork, value);
  }

  @override
  Future<void> setStatusOverlayPage(bool value) async {
    _statusOverlayPage = value;
    await setBool(_keyStatusOverlayPage, value);
  }

  @override
  Future<void> setStatusOverlayFps(bool value) async {
    _statusOverlayFps = value;
    await setBool(_keyStatusOverlayFps, value);
  }

  @override
  Future<void> setStatusOverlayOrder(List<String> value) async {
    final sanitized = _sanitizeStatusOverlayOrder(value);
    if (_listEquals(_statusOverlayOrder, sanitized)) return;
    _statusOverlayOrder = sanitized;
    await setStringList(_keyStatusOverlayOrder, sanitized);
  }

  @override
  Future<void> setStatusOverlayPosition(int value) async {
    final clamped = value.clamp(0, 5);
    _statusOverlayPosition = clamped;
    await setInt(_keyStatusOverlayPosition, clamped);
  }

  @override
  Future<void> setStatusOverlayOpacity(double value) async {
    final clamped = value.clamp(0.0, 1.0);
    _statusOverlayOpacity = clamped;
    await setDouble(_keyStatusOverlayOpacity, clamped);
  }

  @override
  Future<void> setStatusOverlayForeground(int? value) async {
    if (_statusOverlayForeground == value) return;
    _statusOverlayForeground = value;
    if (value == null) {
      await remove(_keyStatusOverlayForeground);
    } else {
      await setInt(_keyStatusOverlayForeground, value);
    }
  }

  @override
  Future<void> setStatusOverlayBackground(int? value) async {
    if (_statusOverlayBackground == value) return;
    _statusOverlayBackground = value;
    if (value == null) {
      await remove(_keyStatusOverlayBackground);
    } else {
      await setInt(_keyStatusOverlayBackground, value);
    }
  }

  /// 漫画侧无章节名段位，恒为关闭。
  @override
  Future<void> setStatusOverlayChapter(bool value) async {}

  /// 漫画侧不支持跟随主题，为空实现。
  @override
  Future<void> setStatusOverlayFollowTheme(bool value) async {}

  Future<void> setReadingStatsEnabled(bool value) async {
    _readingStatsEnabled = value;
    await setBool(_keyReadingStatsEnabled, value);
  }

  Future<void> setReadingStatsChartStyle(int value) async {
    _readingStatsChartStyle = value;
    await setInt(_keyReadingStatsChartStyle, value);
  }

  Future<void> setReadingStatsShowOverview(bool value) async {
    _readingStatsShowOverview = value;
    await setBool(_keyReadingStatsShowOverview, value);
  }

  Future<void> setReadingStatsShowTags(bool value) async {
    _readingStatsShowTags = value;
    await setBool(_keyReadingStatsShowTags, value);
  }

  Future<void> setReadingStatsShowActivityChart(bool value) async {
    _readingStatsShowActivityChart = value;
    await setBool(_keyReadingStatsShowActivityChart, value);
  }

  Future<void> setReadingStatsSectionOrder(List<String> value) async {
    final sanitized = _sanitizeReadingStatsSectionOrder(value);
    if (_listEquals(_readingStatsSectionOrder, sanitized)) return;
    _readingStatsSectionOrder = sanitized;
    await setStringList(_keyReadingStatsSectionOrder, sanitized);
  }

  /// 不允许关闭最后一类；拒绝时保持原值，由 UI 提示。
  Future<void> setReadingStatsShowComics(bool value) =>
      _writeReadingStatsPreference(
        _keyReadingStatsShowComics,
        value,
        shouldWrite: () =>
            _readingStatsShowComics != value &&
            (value || _readingStatsShowNovels),
        onSaved: () => _readingStatsShowComics = value,
      );

  Future<void> setReadingStatsShowNovels(bool value) =>
      _writeReadingStatsPreference(
        _keyReadingStatsShowNovels,
        value,
        shouldWrite: () =>
            _readingStatsShowNovels != value &&
            (value || _readingStatsShowComics),
        onSaved: () => _readingStatsShowNovels = value,
      );

  Future<void> setNovelReadingStatsChartStyle(int value) =>
      _writeReadingStatsPreference(
        _keyNovelReadingStatsChartStyle,
        value,
        shouldWrite: () => _novelReadingStatsChartStyle != value,
        onSaved: () => _novelReadingStatsChartStyle = value,
      );

  Future<void> setNovelReadingStatsShowOverview(bool value) =>
      _writeReadingStatsPreference(
        _keyNovelReadingStatsShowOverview,
        value,
        shouldWrite: () => _novelReadingStatsShowOverview != value,
        onSaved: () => _novelReadingStatsShowOverview = value,
      );

  Future<void> setNovelReadingStatsShowTags(bool value) =>
      _writeReadingStatsPreference(
        _keyNovelReadingStatsShowTags,
        value,
        shouldWrite: () => _novelReadingStatsShowTags != value,
        onSaved: () => _novelReadingStatsShowTags = value,
      );

  Future<void> setNovelReadingStatsShowActivityChart(bool value) =>
      _writeReadingStatsPreference(
        _keyNovelReadingStatsShowActivityChart,
        value,
        shouldWrite: () => _novelReadingStatsShowActivityChart != value,
        onSaved: () => _novelReadingStatsShowActivityChart = value,
      );

  Future<void> setNovelReadingStatsSectionOrder(List<String> value) {
    final sanitized = _sanitizeReadingStatsSectionOrder(value);
    return _writeReadingStatsPreference(
      _keyNovelReadingStatsSectionOrder,
      sanitized,
      shouldWrite: () =>
          !_listEquals(_novelReadingStatsSectionOrder, sanitized),
      onSaved: () => _novelReadingStatsSectionOrder = sanitized,
    );
  }

  Future<void> _writeReadingStatsPreference(
    String key,
    Object value, {
    required bool Function() shouldWrite,
    required void Function() onSaved,
  }) async {
    final previous = _readingStatsWrites;
    final completed = Completer<void>();
    _readingStatsWrites = completed.future;
    try {
      await previous;
      if (!shouldWrite()) return;
      final storage = await prefs;
      try {
        // PrefsStore 的通用 helper 不检查 bool 结果，此处直接检查落盘成功。
        final saved = await switch (value) {
          bool() => storage.setBool(key, value),
          int() => storage.setInt(key, value),
          List<String>() => storage.setStringList(key, value),
          _ => throw ArgumentError.value(value, 'value'),
        };
        if (!saved) throw StateError('Failed to save $key');
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'reader.settings',
          ),
        );
        // SharedPreferences 写失败也可能先改本地缓存，重载后再向调用者报错。
        try {
          await storage.reload();
        } catch (reloadError, reloadStack) {
          unawaited(
            AppLogger.instance.recordWarning(
              reloadError,
              stackTrace: reloadStack,
              source: 'reader.settings.reload',
            ),
          );
        }
        rethrow;
      }
      onSaved();
      notifyListeners();
    } finally {
      // 前一笔失败不阻塞后续修改，异常仍由原调用者接收。
      completed.complete();
    }
  }
}

/// 保留输入顺序、剔除未知 id、去重，并把缺失的段位按默认顺序补到末尾。
List<String> _sanitizeStatusOverlayOrder(List<String> input) =>
    sanitizeReaderStatusOrder(input, ReaderSettings.defaultStatusOverlayOrder);

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 保留输入顺序、剔除未知 id、去重，并把缺失的段位按默认顺序补到末尾。
List<String> _sanitizeReadingStatsSectionOrder(List<String> input) {
  final seen = <String>{};
  final sanitized = [
    for (final id in input)
      if (ReaderSettings.defaultReadingStatsSectionOrder.contains(id) &&
          seen.add(id))
        id,
    ...ReaderSettings.defaultReadingStatsSectionOrder.where(
      (id) => !seen.contains(id),
    ),
  ];
  return sanitized;
}
