import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart'
    show
        DoubleTapGestureRecognizer,
        PointerDeviceKind,
        PointerDownEvent,
        TapGestureRecognizer,
        VelocityTracker;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/chapter.dart';
import '../models/chapter_comment.dart';
import '../models/favorite_image.dart';
import '../models/pica_models.dart';
import '../models/pica_settings.dart';
import '../models/reader_settings.dart';
import '../models/sr_profile.dart';
import '../models/sr_queue_models.dart';
import '../models/user_manager.dart';
import '../repositories/comic_detail_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_spacing.dart';
import '../theme/reader_chrome.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import '../utils/bookmark_store.dart';
import '../utils/comic_theme_index.dart';
import '../utils/download_manager.dart';
import '../utils/favorite_image_stitcher.dart';
import '../utils/favorite_image_store.dart';
import '../utils/fling_brake_tap_guard.dart';
import '../utils/image_load_stats.dart';
import '../utils/network_error.dart';
import '../utils/pica_id.dart';
import '../utils/reader_image_saver.dart';
import '../utils/reader_system_ui.dart';
import '../utils/reading_history.dart';
import '../utils/reading_stats.dart';
import '../utils/shared_reader_image_cache.dart';
import '../utils/sr_disk_cache.dart';
import '../utils/sr_queue_manager.dart';
import '../utils/toast.dart';
import '../utils/volume_key_channel.dart';
import '../widgets/app_sheet.dart';
import '../widgets/comic_reader_settings_body.dart';
import '../widgets/double_page_icon.dart';
import '../widgets/image_reveal_hold.dart';
import '../widgets/pinch_zoomable.dart';
import '../widgets/reader_status_overlay.dart';
import '../widgets/settings_section.dart';
import 'chapter_comments_sheet.dart';
import 'favorite_images/favorite_album_sheets.dart';
import 'pica/pica_comments_sheet.dart';
import 'pica/pica_ui_helpers.dart';
import 'reader/chain_scroll_layout.dart';
import 'reader/reader_contents_sheet.dart';
import 'reader/reader_custom_spread_sheet.dart';
import 'reader/reader_image_enhancer.dart';
import 'reader/reader_image_viewer.dart';
import 'reader/reader_inline_comments.dart';
import 'reader/reader_long_press_zoom.dart';
import 'reader/reader_ncnn_sr_engine.dart';
import 'reader/reader_quality_panel.dart';
import 'reader/reader_restore_engine.dart';
import 'reader/reader_spread.dart';
import 'reader/reader_spread_viewer.dart';
import 'reader/reader_sr_model_manager.dart';
import 'reader/reader_sr_model_sheet.dart';
import 'reader/reader_sr_models.dart';

part 'reader/reader_auto_scroll.dart';
part 'reader/reader_bottom_bar.dart';
part 'reader/reader_chain.dart';
part 'reader/reader_chapter_data.dart';
part 'reader/reader_chapter_widgets.dart';
part 'reader/reader_comments_data.dart';
part 'reader/reader_image_pipeline.dart';
part 'reader/reader_page_mode.dart';
part 'reader/reader_scroll_mode.dart';
part 'reader/reader_settings_panel.dart';
part 'reader/reader_stats_tracker.dart';
part 'reader/reader_top_bar.dart';
part 'reader/reader_widgets.dart';

/// 阅读统计：漫画 pathWord → 漫画名/标签/作者/来源（懒填充），供可见页与时长统计复用，
/// 避免每次埋点都重复读取详情缓存或本地下载清单。
final Map<
  String,
  ({String name, List<String> tags, List<String> authors, String source})
>
_statsComicMetaByPath = {};

class ReaderPage extends StatefulWidget {
  final String pathWord;
  final String? comicName;
  final String? group;
  final String chapterUuid;
  final String chapterName;
  final int? chapterListPage;
  final int initialPage;

  /// 栈底没有本漫画目录页（章节列表）时为 true，「我的」继续阅读、书签等
  /// 直入入口使用；详情页入口保持 false。「返回目录」统一出口
  /// [_ReaderPageState._exitToCatalog] 据此决定 pop 还是原地替换详情页。
  final bool noCatalogBelow;

  /// 可选注入的离线快速增强计算后端（生产默认使用 Android Vulkan FFI，测试可注入替身）。
  final ReaderRestoreBackend? restoreBackend;

  /// 可选注入的 AI 2× 超分计算后端（生产默认使用 Android ncnn FFI，测试可注入替身）。
  final ReaderSuperResBackend? superResBackend;

  /// 可选注入的 AI 模型管理器（测试可注入临时目录实例）。
  final ReaderSrModelManager? srModelManager;

  const ReaderPage({
    super.key,
    required this.pathWord,
    this.comicName,
    this.group,
    required this.chapterUuid,
    required this.chapterName,
    this.chapterListPage,
    this.initialPage = 1,
    this.noCatalogBelow = false,
    this.restoreBackend,
    this.superResBackend,
    this.srModelManager,
  });

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  VolumeKeyLease? _volumeKeyLease;
  final _systemUi = ReaderSystemUi();
  static const _hiddenToolbarSlideOffset = 1.05;

  bool get _isPicaComic => PicaId.isPica(widget.pathWord);

  /// 哔咔为整本漫画级评论而非分话评论，章末动作自动从内嵌分话评论降级为章末过渡页。
  ReaderChapterEndAction get _effectiveChapterEndAction {
    final configured = _user.reader.chapterEndAction;
    if (_isPicaComic && configured == ReaderChapterEndAction.inlineComments) {
      return ReaderChapterEndAction.endPage;
    }
    return configured;
  }

  /// 滚动模式整视图缩放上限。放大的是整个阅读视图（图片、间隙、分隔条
  /// 一起变），太大会导致可视内容过少，3x 足够看清细节。
  static const _scrollZoomMaxScale = 3.0;
  static CacheManager? _cachedImageManager;
  static int _cachedImageManagerTimeout = -1;

  /// 滚动模式整视图缩放控制器。放大后的单指横向平移由原始指针事件驱动
  /// （见 _handleScrollPointerPan），纵向滚动仍由列表负责；惯性滑行在
  /// 控制器内部实现。
  final _scrollZoomController = PinchZoomController(
    maxScale: _scrollZoomMaxScale,
  );

  /// 滚动模式阅读区当前按下的手指数（含鼠标），供单指平移判定。
  int _scrollTouchFingers = 0;

  /// 放大后单指平移的速度采样：抬手时交给控制器启动惯性滑行。
  /// 每段触摸（按下）重建实例，避免上一段的旧样本混入本段松手速度。
  VelocityTracker _panVelocityTracker = VelocityTracker.withKind(
    PointerDeviceKind.touch,
  );
  bool _scrollPanGestureActive = false;

  final _api = ApiClient();
  final _downloads = DownloadManager();
  final _user = UserManager();
  final _bookmarks = BookmarkStore();
  final _favoriteImages = FavoriteImageStore();
  bool _favoritingImage = false;
  ScaffoldMessengerState? _readerMessenger;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
  _activeReaderSnackBar;
  final _itemScrollController = ItemScrollController();
  final _itemPositionsListener = ItemPositionsListener.create();
  final _scrollOffsetController = ScrollOffsetController();
  Future<void>? _wakeQueue;
  bool _autoScrollEnabled = false;
  bool _autoScrollActive = false;
  Timer? _autoScrollResumeTimer;
  Ticker? _smoothAutoScrollTicker;
  Duration? _lastSmoothTickElapsed;
  int _lastPreloadAnchor = -1;
  // 每次重启/打断滚动时自增，用于丢弃在途的旧滚动回调，避免章节切换后多条链并行。
  int _autoScrollGeneration = 0;
  // 覆盖层（设置面板/评论面板）打开期间暂停自动滚动
  bool _autoScrollPausedForOverlay = false;
  PageController _pageController = PageController();
  ChapterDetail? _detail;
  bool _loading = true;
  bool _refreshingChapter = false;
  bool _showToolbar = false;
  String? _loadError;

  /// extension part 文件里的成员不是 State 子类成员，不能直接调用受保护的
  /// [setState]，统一经由这个转发方法。
  void _setState(VoidCallback fn) => setState(fn);

  void _trackReaderSnackBar(
    ScaffoldMessengerState? messenger,
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? controller,
  ) {
    _readerMessenger = messenger;
    _activeReaderSnackBar = controller;
    if (controller == null) return;
    unawaited(
      controller.closed.whenComplete(() {
        if (identical(_activeReaderSnackBar, controller)) {
          _activeReaderSnackBar = null;
        }
      }),
    );
  }

  void _dismissActiveReaderSnackBar({bool deferIfLocked = false}) {
    if (_activeReaderSnackBar == null) return;
    _activeReaderSnackBar = null;
    final messenger = _readerMessenger;
    if (messenger == null || !messenger.mounted) return;
    void hide() {
      if (messenger.mounted) {
        messenger.hideCurrentSnackBar();
      }
    }

    if (deferIfLocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => hide());
    } else {
      hide();
    }
  }

  void _toggleToolbar() {
    _showToolbar = !_showToolbar;
    if (!_showToolbar) {
      _dismissActiveReaderSnackBar();
    }
    _systemUi.setToolbarVisible(_showToolbar);
    setState(() {});
  }

  /// 猛滑后点一下只是给惯性刹车，这种点击不切换工具栏。
  final _flingBrakeGuard = FlingBrakeTapGuard();

  /// 阅读区域（图片、图片间空白）的单击入口。
  void _handleReadingSurfaceTap() {
    _durationTracker.markActivity();
    if (_qualityPanelOpen) return;
    if (_flingBrakeGuard.consumeTap()) return;
    _toggleToolbar();
  }

  /// 是否允许双击图片打开查看器：需用户在设置中显式开启，且画质预览面板关闭。
  bool get _doubleTapImageViewerEnabled =>
      _user.reader.doubleTapImageViewer && !_qualityPanelOpen;

  static const _doubleTapZoomDuration = Duration(milliseconds: 220);

  /// 双击漫画页切换缩放（未放大时以点击处为中心平滑放大至 1.75×，已放大时平滑复位 1.0× 并恢复翻页）。
  void _handleReaderDoubleTapZoom(Offset? globalPosition) {
    _durationTracker.markActivity();
    final controller = _isPageMode
        ? _activePageZoomController
        : _scrollZoomController;
    final duration = adaptiveDuration(context, _doubleTapZoomDuration);
    if (controller.zoomed) {
      controller.animateReset(duration: duration);
    } else {
      controller.animateZoomTo(
        kReaderQuickZoomScale,
        focal: controller.globalToLocal(globalPosition),
        duration: duration,
      );
    }
  }

  void _recordFlingBrakeScroll(ScrollNotification notification) {
    if (notification case ScrollUpdateNotification(
      :final scrollDelta,
      :final dragDetails,
    ) when (scrollDelta ?? 0) != 0) {
      // 仅真实手指拖动刷新活跃态，避免自动滚动触发程序化位移导致无限挂机计时。
      if (dragDetails != null) {
        _durationTracker.markActivity();
      }
      _flingBrakeGuard.recordScroll(
        isDrag: dragDetails != null,
        at: DateTime.now(),
      );
    }
  }

  Widget _buildLongPressZoomSurface(Widget child, {bool active = true}) {
    return ReaderLongPressZoomSurface(
      enabled: _user.reader.longPressZoomEnabled && active,
      panSensitivity: _user.reader.longPressZoomPanSensitivity,
      contentScrollAxis: _isPageMode
          ? null
          : (_isHorizontalScrollMode ? Axis.horizontal : Axis.vertical),
      // 已捏合放大时继续沿用原有平移，避免两套缩放叠加位移。
      canStart: () =>
          !(_isPageMode ? _pageImageZoomed : _scrollZoomController.zoomed) &&
          !_flingBrakeGuard.consumeTap(),
      onZoomStarted: _pauseAutoScrollForOverlay,
      onZoomEnded: _resumeAutoScrollAfterOverlay,
      child: child,
    );
  }

  late String _currentUuid;
  String? _activeGroup;
  int? _activeChapterListPage;
  final _tocSessionCache = ReaderContentsSessionCache();
  int _currentPage = 1;
  bool _isDraggingSlider = false;
  bool _autoAdvancingChapter = false;

  /// 滚动模式尾部的 item 索引（-1 表示无尾部/有下一话）。
  int _scrollTailIndex = -1;
  // 无动画翻页：拖动过程中的累计位移与是否已翻页标记。
  double _instantTurnDragDelta = 0;
  bool _instantTurnCommitted = false;
  int _scrollModeInitialIndex = 0;
  // 列表因裁剪重建时保留当前可见项在视口中的相对位置，避免突然顶对齐。
  double _scrollModeInitialAlignment = 0.0;
  int _scrollWidgetVersion = 0;
  bool _lastIsPageMode = false;
  int _lastScrollDirection = 0;

  // 阅读时长与可见页停留统计状态：仅当正文已加载、应用在前台、路由当前可见、开启统计且非无痕时累计。
  late final ReadingDurationTracker _durationTracker =
      _createComicDurationTracker();
  bool _statsIncognito = false;
  final Map<String, Timer> _pageDwellTimers = {};
  bool _readerForeground = true;
  ModalRoute<dynamic>? _readerRoute;
  // 路由进场动画期间暂缓原生 Vulkan/ncnn 超分启动，避免首帧与 Impeller 争抢 GPU 驱动。
  Animation<double>? _routeTransitionAnimation;
  bool _holdingRouteTransitionUiBusy = false;

  // 翻页模式：当前页图片处于捏合放大状态。放大期间单指拖动用于平移图片，
  // 需暂时禁用翻页手势（PageView 滑动/无动画翻页拖拽），否则翻页手势会因
  // slop 更小（18px < 36px）抢先接管拖动。
  bool _pageImageZoomed = false;

  // 连续阅读：按阅读顺序拼接的章节链。首项为用户进入时打开的章节。
  // _chainIndex 指向当前"所在章节"（用于导航栏显示与历史记录）。
  // 加载下一话时追加到链尾，不重建视图，从而避免闪屏与状态丢失。
  // 为避免长会话内存与主线程开销无限增长，仅保留「前1后1」窗口：
  // 当前章 + 前一话 + 后一话（最多 3 章）。
  static const int _maxChainChaptersBehind = 1;
  static const int _maxChainChaptersAhead = 1;
  static const int _maxImageNaturalSizes = 400;

  final List<ChapterDetail> _chain = [];
  int _chainIndex = 0;
  bool _loadingNextChainChapter = false;
  bool _loadingPrevChainChapter = false;
  Future<bool>? _nextChainAppendFuture;
  String? _nextChainAppendTargetUuid;
  bool _nextChainAppendNotifyOnError = false;
  String? _nextChainPrefetchCooldownUuid;
  DateTime? _nextChainPrefetchCooldownUntil;
  bool _advancingToNextChainChapter = false;
  bool _overscrollNextTriggeredForGesture = false;
  bool _suppressingPageShiftNotification = false;
  int _loadChapterSerial = 0;
  bool _switchingChapter = false;
  String? _loadingChapterTargetUuid;

  /// 仅在正文滚动期间持有，用于原位停止自动滚动，并推迟链首裁剪。
  ScrollPosition? _scrollingPosition;

  /// 有待补做的链首裁剪（滚动/翻页动画途中被推迟）。
  bool _chainPrunePending = false;

  final Map<String, int> _imageReloadVersions = {};
  final Map<String, int> _imageRetryCounts = {};
  final Map<String, String> _imageRetryTokens = {};

  // 图片原始尺寸缓存：key 为图片 URL / 本地路径。
  // 用于在竖向滚动模式下为占位符和错误 Widget 提供与真实图片一致的预估高度，
  // 以及在双页模式下识别横图并自动独占单页。
  // Map 保持插入序，超限时优先淘汰非当前阅读链的旧项。
  final Map<String, Size> _imageNaturalSizes = {};
  final Set<String> _resolvingImageSizes = {};
  double? _cachedTypicalAspectRatio;
  bool _typicalAspectRatioDirty = true;
  final Set<String> _failedImageSources = {};
  final Set<String> _mountedOriginalPageKeys = {};

  /// 阅读器会话期间将 `ImageCache` 上限扩容至 256 MiB，避免 14~18 MiB/页的超分纹理被
  /// Flutter 默认 100 MiB 上限乒乓驱逐；离开阅读器或系统内存告警时立即恢复原上限。
  static const int _readerImageCacheMaxBytes = 256 << 20;
  int? _previousImageCacheMaxBytes;

  // 翻页/滑动交互期节流与停稳后错峰预加载状态。
  static const _volumeRapidThreshold = Duration(milliseconds: 220);
  static const _volumeRapidEndDelay = Duration(milliseconds: 260);
  int _preloadGeneration = 0;
  bool _pageTurnInteracting = false;
  bool _volumeKeyRapidTurning = false;
  bool _volumeRepeatFramePending = false;
  Timer? _volumeRapidEndTimer;
  DateTime? _lastVolumeKeyEventAt;
  int? _programmaticTargetPageItem;
  int _programmaticTurnSerial = 0;
  bool _programmaticPageAnimating = false;
  int _onPageChangedSeq = 0;
  Timer? _pageSettleTimer;
  VoidCallback? _deferredPageSettleWork;

  // 双页拼页与翻页条目状态：按章节 UUID 记录自定义强制配对，不跨章配对。
  final Map<String, List<ReaderCustomSpreadPair>> _customSpreadPairs = {};
  List<ReaderSpreadPageEntry> _spreadPages = const [];
  List<ReaderSpread> _spreads = const [];
  List<ReaderPageItem> _pageItems = const [];
  final Map<String, int> _pageItemIndexByKey = {};

  /// 翻页模式当前是否停留在某话的独立章末过渡页（null 表示停在正常图片页）。
  String? _activeChapterEndUuid;
  bool _lastSpreadActive = false;
  bool _lastFirstPageSingle = true;
  bool _spreadRelayoutScheduled = false;
  bool _spreadVisibilityRefreshScheduled = false;

  // 画质增强（L3 AI ncnn 2× + L2 离线 Vulkan 1×/2× + L1 GPU 防光晕锐化）与全局超分调度器联动。
  SrQueueManager? _localTestSrQueue;
  Directory? _localTestSrTempDir;
  SrQueueManager get _srQueue => _localTestSrQueue ?? SrQueueManager.instance;
  ReaderSrModelManager get _srModelManager =>
      widget.srModelManager ?? ReaderSrModelManager.instance;
  InstalledSrModel? _activeAiSrModel;
  final Set<String> _autoChainedFromChapters = {};
  final PinchZoomController _activePageZoomController = PinchZoomController();
  bool _qualityPanelOpen = false;
  bool _qualityCompareOriginal = false;
  ReaderRestoreStatus _restoreStatus = const ReaderRestoreStatus(
    ReaderRestoreStage.original,
  );
  ReaderRestoreStatus _aiSrStatus = const ReaderRestoreStatus(
    ReaderRestoreStage.original,
  );
  bool _sharpenApplied = true;

  bool get _aiSrActive => _user.reader.aiSrEnabled && _activeAiSrModel != null;

  SrProfile? get _activeSrProfile => SrProfile.fromReaderSettings(
    _user.reader,
    installedAiModel: _activeAiSrModel,
  );

  bool get _hasAnyImageEnhancement =>
      _aiSrActive ||
      _user.reader.fastUpscaleMode != ReaderFastUpscaleMode.off ||
      _user.reader.restoreMode != ReaderRestoreMode.off ||
      _user.reader.sharpness > 0;

  // 评论缓存按章节 uuid 存放，连续阅读链中各章均可独立缓存，
  // 供分隔区评论按钮显示数量并避免重复打开时重新加载。
  final Map<String, List<ChapterComment>> _commentCache = {};
  final Map<String, int> _commentTotalCache = {};

  // 滚动列表结构缓存：仅在章节链变化时重建，避免每次 setState 全量 new 列表。
  List<ChainScrollItem> _scrollItems = const [];
  // 每章第一张图的全局图片索引 / 滚动 item 索引，支持 O(log n) 定位。
  final List<int> _chapterImageStarts = [];
  final List<int> _chapterScrollStarts = [];
  int _cachedChainImageCount = 0;

  bool get _isPageMode => _user.readerMode == 1;
  bool get _isVerticalPageMode =>
      _isPageMode && _user.readerScrollDirection == 2;
  // 状态组件位置：0左上 1顶中 2右上 3右下 4底中 5左下
  bool get _statusOverlayIsTop => _user.reader.statusOverlayPosition < 3;
  bool get _statusOverlayIsLeft =>
      {
        0: true,
        5: true,
        2: false,
        3: false,
      }[_user.reader.statusOverlayPosition] ??
      false;
  // 顶中/底中时水平铺满（left+right 都为 0）。
  bool get _statusOverlayIsCenter =>
      _user.reader.statusOverlayPosition == 1 ||
      _user.reader.statusOverlayPosition == 4;

  /// 状态组件置顶且为竖向滚动模式时，首图上方预留与组件等高的留白，
  /// 避免状态组件遮挡第一页顶部；横滚/翻页/置底/关闭时留白为 0。
  double get _statusOverlayTopInset =>
      (_user.reader.statusOverlay &&
          _statusOverlayIsTop &&
          !_isHorizontalScrollMode &&
          !_isPageMode)
      ? ReaderStatusOverlay.reservedHeightFor(context)
      : 0.0;
  bool get _isDarkMode => Theme.of(context).brightness == Brightness.dark;
  bool get _isHorizontalScrollMode =>
      !_isPageMode && _user.readerScrollDirection != 2;
  bool get _isReversedScrollMode =>
      !_isPageMode && _user.readerScrollDirection == 1;

  /// 图片加载过渡时长：fadeIn/fadeOut 与过渡撑块的保持时长共用同一个
  /// 值，撑块在占位符淡出结束的同一时刻移除，item 尺寸只回落一次。
  /// 250ms 在保留柔和淡入的同时缩短灰罩停留，尺寸纠正也更及时。
  static const _imageTransitionDuration = Duration(milliseconds: 250);

  /// 过渡期间真图的对齐方向：贴住已读侧边缘（RTL 横向=右缘，
  /// LTR 横向=左缘，竖向=顶缘）。占位尺寸估算失误时，真图与占位区域
  /// 的差值全部落在未读侧，列表跳动只影响尚未阅读的内容。
  Alignment get _imageRevealAlignment {
    if (_isHorizontalScrollMode) {
      return _isReversedScrollMode
          ? Alignment.centerRight
          : Alignment.centerLeft;
    }
    return Alignment.topCenter;
  }

  bool get _continuousReading => _isPageMode || _user.readerContinuousReading;

  bool _isFirstLoad = true;

  void _syncReadingDurationTracker() {
    final active =
        mounted &&
        !_loading &&
        _detail != null &&
        _readerForeground &&
        (_readerRoute?.isCurrent ?? true) &&
        ReadingStats.isEnabled &&
        !_statsIncognito;
    _durationTracker.setActive(active);
    if (!active) {
      _cancelAllPageDwellTimers();
    } else {
      _scheduleVisibleComicPagesEvaluation();
    }
  }

  void _onRouteTransitionStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      _releaseRouteTransitionUiBusy();
    }
  }

  void _releaseRouteTransitionUiBusy() {
    if (!_holdingRouteTransitionUiBusy) return;
    _holdingRouteTransitionUiBusy = false;
    _routeTransitionAnimation?.removeStatusListener(_onRouteTransitionStatus);
    _routeTransitionAnimation = null;
    if (!_pageTurnInteracting && !_volumeKeyRapidTurning) {
      _srQueue.setUiInteractionActive(false);
    }
  }

  void _expandReaderImageCache() {
    final cache = PaintingBinding.instance.imageCache;
    if (_previousImageCacheMaxBytes != null) return;
    if (cache.maximumSizeBytes < _readerImageCacheMaxBytes) {
      _previousImageCacheMaxBytes = cache.maximumSizeBytes;
      cache.maximumSizeBytes = _readerImageCacheMaxBytes;
    }
  }

  void _restoreReaderImageCache() {
    final prev = _previousImageCacheMaxBytes;
    if (prev == null) return;
    _previousImageCacheMaxBytes = null;
    final cache = PaintingBinding.instance.imageCache;
    if (cache.maximumSizeBytes == _readerImageCacheMaxBytes) {
      cache.maximumSizeBytes = prev;
    }
  }

  @override
  void initState() {
    super.initState();
    _expandReaderImageCache();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _readerForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (widget.restoreBackend != null || widget.superResBackend != null) {
      final tmp = Directory.systemTemp.createTempSync('kira_sr_reader_test_');
      _localTestSrTempDir = tmp;
      _localTestSrQueue = SrQueueManager.isolated(
        diskCache: SrDiskCache.isolated(tmp),
        restoreBackend: widget.restoreBackend,
        superResBackend: widget.superResBackend,
        modelResolver: _srModelManager.resolveInstalled,
      );
    }
    _srQueue.diskCache.addListener(_onSrStateChanged);
    _srQueue.addListener(_onSrStateChanged);
    unawaited(_srQueue.init());
    unawaited(_refreshActiveAiSrModel());
    WidgetsBinding.instance.addObserver(this);
    _user.reader.addListener(_onScreenOnSettingsChanged);
    _setScreenOn(_user.reader.keepScreenOn);
    _currentUuid = widget.chapterUuid;
    _activeGroup = widget.group;
    _activeChapterListPage = widget.chapterListPage;
    _lastIsPageMode = _isPageMode;
    _lastScrollDirection = _user.readerScrollDirection;
    _lastFirstPageSingle = _user.reader.firstPageSingle;
    _bookmarks.addListener(_onBookmarksChanged);
    unawaited(_bookmarks.ensureLoaded());
    _favoriteImages.addListener(_onFavoriteImagesChanged);
    unawaited(_favoriteImages.ensureLoaded());
    // 书签入口不传 group：提前读取详情缓存的分组供历史记录回退。
    if (widget.group == null || widget.group!.trim().isEmpty) {
      unawaited(_loadCachedSelectedGroup());
    }
    _itemPositionsListener.itemPositions.addListener(_onItemPositionsChanged);
    // 放大后平移/惯性滑行期间喂给刹车守卫，让紧跟着的点击视为刹车，
    // 否则横向惯性滑动时点击屏幕会误触工具栏（纵向列表惯性已有此处理）。
    _scrollZoomController.addListener(_onScrollZoomControllerChanged);
    // 阅读器读了 readerMode / 滚动方向 / 音量翻页 / 评论预载等一批设置，
    // 此前只靠设置面板手动回调刷新——从其他入口改设置时阅读页不会更新。
    _user.addListener(_onUserSettingsChanged);
    _loadChapter();
    _systemUi.enter();
    _systemUi.setToolbarVisible(_showToolbar, force: true);
    _volumeKeyLease = VolumeKeyChannel.instance.acquire(
      onMethodCall: _handleVolumeMethod,
      source: 'reader.volume_keys',
      enabled: _isPageMode && _user.readerVolumeKey,
    );
  }

  void _releaseVolumeKeyLease() {
    _volumeKeyLease?.dispose();
    _volumeKeyLease = null;
  }

  void _onFavoriteImagesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _readerRoute = route;
    // 首次进入路由转场动画期间短暂挂起原生 Vulkan/ncnn 推理，等路由过渡结束再启动，
    // 防止进漫画瞬间同时初始化 Vulkan 计算实例与 Impeller 转场渲染引发驱动崩溃或闪退。
    if (_routeTransitionAnimation == null && !_holdingRouteTransitionUiBusy) {
      final anim = route?.animation;
      if (anim != null &&
          anim.status != AnimationStatus.completed &&
          anim.status != AnimationStatus.dismissed) {
        _routeTransitionAnimation = anim;
        _holdingRouteTransitionUiBusy = true;
        _srQueue.setUiInteractionActive(
          true,
          maxHold: const Duration(milliseconds: 500),
        );
        anim.addStatusListener(_onRouteTransitionStatus);
      }
    }
    _syncReadingDurationTracker();
  }

  @override
  void dispose() {
    _preloadGeneration++;
    _stopSmoothAutoScrollTicker();
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    _volumeRapidEndTimer?.cancel();
    _volumeRapidEndTimer = null;
    _volumeKeyRapidTurning = false;
    _volumeRepeatFramePending = false;
    _programmaticTargetPageItem = null;
    _programmaticTurnSerial++;
    _deferredPageSettleWork = null;
    _pageTurnInteracting = false;
    _routeTransitionAnimation?.removeStatusListener(_onRouteTransitionStatus);
    _routeTransitionAnimation = null;
    _holdingRouteTransitionUiBusy = false;
    _srQueue.setUiInteractionActive(false);
    _restoreReaderImageCache();
    WidgetsBinding.instance.removeObserver(this);
    _user.reader.removeListener(_onScreenOnSettingsChanged);
    _setScreenOn(false);
    _cancelAllPageDwellTimers();
    // 进度与阅读时长统计均为防抖落盘，离开阅读页必须立刻冲刷。
    unawaited(ReadingHistory.flush());
    unawaited(_durationTracker.dispose().then((_) => ReadingStats.flush()));
    _srQueue.diskCache.removeListener(_onSrStateChanged);
    _srQueue.removeListener(_onSrStateChanged);
    _srQueue.clearForegroundQueue();
    _srQueue.setActiveReadingChapters(const []);
    final testQueue = _localTestSrQueue;
    final testDir = _localTestSrTempDir;
    if (testQueue != null) {
      unawaited(
        testQueue.dispose().whenComplete(() {
          try {
            if (testDir != null && testDir.existsSync()) {
              testDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        }),
      );
    }
    _releaseVolumeKeyLease();
    _dismissActiveReaderSnackBar(deferIfLocked: true);
    _systemUi.restore();
    _bookmarks.removeListener(_onBookmarksChanged);
    _favoriteImages.removeListener(_onFavoriteImagesChanged);
    _user.removeListener(_onUserSettingsChanged);
    _scrollZoomController.removeListener(_onScrollZoomControllerChanged);
    _itemPositionsListener.itemPositions.removeListener(
      _onItemPositionsChanged,
    );
    _autoScrollGeneration++;
    _autoScrollResumeTimer?.cancel();
    _pageController.dispose();
    _activePageZoomController.dispose();
    _scrollZoomController.dispose();
    super.dispose();
  }

  void _onSrStateChanged() {
    if (!mounted) return;
    // 单页原图升级由 ReaderEnhancedImage 独立监听并无闪切换；整页仅在工具栏/画质面板打开时刷新计数，
    // 避免每算完一页都整页重绘或强拆正在显示的页面组件引发闪屏。
    if (_qualityPanelOpen || _showToolbar) {
      setState(() {});
    }
  }

  Future<void> _refreshActiveAiSrModel() async {
    final modelId = _user.reader.aiSrModelId;
    InstalledSrModel? resolved;
    if (modelId.isNotEmpty) {
      try {
        resolved = await _srModelManager.resolveInstalled(modelId);
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'reader.resolve_ai_sr_model',
          ),
        );
        resolved = null;
      }
    }
    if (!mounted) return;
    if (_activeAiSrModel?.spec.id != resolved?.spec.id ||
        _activeAiSrModel?.paramPath != resolved?.paramPath) {
      _activeAiSrModel = resolved;
      if (!_loading) {
        setState(() {});
        unawaited(_syncSrChapterIndices());
      }
    }
  }

  void _onScreenOnSettingsChanged() {
    _setScreenOn(_user.reader.keepScreenOn);
    _syncReadingDurationTracker();
  }

  void _setScreenOn(bool enabled) {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final shouldEnable =
        enabled &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    Future<void> toggle() async {
      try {
        await WakelockPlus.toggle(enable: shouldEnable);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'reader.screen_on',
          ),
        );
      }
    }

    final operation = _wakeQueue?.then((_) => toggle()) ?? toggle();
    late final Future<void> tail;
    tail = operation.whenComplete(() {
      if (identical(_wakeQueue, tail)) _wakeQueue = null;
    });
    _wakeQueue = tail;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _readerForeground = state == AppLifecycleState.resumed;
    _syncReadingDurationTracker();
    _setScreenOn(
      state == AppLifecycleState.resumed && _user.reader.keepScreenOn,
    );
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_durationTracker.flush().then((_) => ReadingStats.flush()));
      _volumeRapidEndTimer?.cancel();
      _volumeRapidEndTimer = null;
      _volumeKeyRapidTurning = false;
      _volumeRepeatFramePending = false;
      _programmaticTargetPageItem = null;
      _programmaticTurnSerial++;
      _srQueue.setUiInteractionActive(false);
      _srQueue.clearForegroundQueue();
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    _restoreReaderImageCache();
  }

  void _handleRestoreStatusChanged(ReaderRestoreStatus status) {
    if (!mounted || status == _restoreStatus) return;
    _restoreStatus = status;
    if (_qualityPanelOpen) setState(() {});
  }

  void _handleAiSrStatusChanged(ReaderRestoreStatus status) {
    if (!mounted || status == _aiSrStatus) return;
    _aiSrStatus = status;
    if (_qualityPanelOpen) setState(() {});
  }

  void _handleSharpenAppliedChanged(bool applied) {
    if (!mounted || applied == _sharpenApplied) return;
    _sharpenApplied = applied;
    if (_qualityPanelOpen) setState(() {});
  }

  Future<void> _openSrModelSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ReaderSrModelSheet(
        activeModelId: _user.reader.aiSrModelId,
        manager: _srModelManager,
        onModelSelected: (modelId) async {
          await _user.reader.setAiSrModelId(modelId);
          await _user.reader.setAiSrEnabled(true);
          _srQueue.clearForegroundQueue();
          await _refreshActiveAiSrModel();
          if (mounted) setState(() {});
        },
        onModelDeleted: (deletedId) async {
          if (_user.reader.aiSrModelId == deletedId) {
            await _user.reader.setAiSrEnabled(false);
            await _user.reader.setAiSrModelId('');
          }
          await _srQueue.onModelDeleted(deletedId);
          await _refreshActiveAiSrModel();
          if (mounted) setState(() {});
        },
      ),
    );
    await _refreshActiveAiSrModel();
  }

  void _openQualityPanel() {
    if (!mounted || _qualityPanelOpen) return;
    _pauseAutoScrollForOverlay();
    unawaited(_refreshActiveAiSrModel());
    setState(() {
      _qualityPanelOpen = true;
      _qualityCompareOriginal = false;
      _showToolbar = false;
    });
    _systemUi.setToolbarVisible(false);
    // 进入实时画质调节面板时仅自动放大一次，方便观察细线、小字与网点；
    // 退出面板时自动复位为 1.0×，避免用户还要手动双指捏回原比例。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_qualityPanelOpen) return;
      if (_isPageMode) {
        if (!_activePageZoomController.zoomed) {
          _activePageZoomController.zoomTo(3.0);
        }
      } else {
        if (!_scrollZoomController.zoomed) {
          _scrollZoomController.zoomTo(2.5);
        }
      }
    });
  }

  void _closeQualityPanel() {
    if (!mounted || !_qualityPanelOpen) return;
    _activePageZoomController.reset();
    _scrollZoomController.reset();
    setState(() {
      _qualityPanelOpen = false;
      _qualityCompareOriginal = false;
      _pageImageZoomed = false;
    });
    if (_activeSrProfile == null) {
      _srQueue.clearForegroundQueue();
      if (!_srQueue.hasActiveBackgroundWork) {
        unawaited(_srQueue.releaseIdleResources());
      }
    }
    _resumeAutoScrollAfterOverlay();
  }

  /// 「目录」统一入口：在当前阅读画面上弹出底部目录弹层，直接切换分组、分页与章节；
  /// 仅当用户主动点击弹层底部「漫画详情」按钮时才经 [_exitToCatalog] 退出到漫画详情页。
  Future<void> _showContentsSheet() async {
    if (!mounted) return;
    _pauseAutoScrollForOverlay();
    final initialGroup =
        (_activeGroup != null && _activeGroup!.trim().isNotEmpty)
        ? _activeGroup
        : _cachedSelectedGroup;
    final selection = await showAppSheet<Object?>(
      context,
      heightFactor: 0.85,
      child: ReaderContentsSheet(
        pathWord: widget.pathWord,
        currentChapterUuid: _currentUuid,
        comicName: widget.comicName ?? _cachedComicName,
        initialGroup: initialGroup,
        initialChapterListPage: _activeChapterListPage,
        currentChapterIndex: _detail?.index,
        sessionCache: _tocSessionCache,
        downloads: _downloads,
      ),
    );
    if (!mounted) return;
    if (selection is ReaderCatalogExit) {
      _exitToCatalog();
      return;
    }
    if (selection is ReaderContentsSelection) {
      _activeGroup = selection.group;
      _activeChapterListPage = selection.chapterListPage;
      if (selection.chapterUuid != _currentUuid) {
        _autoScrollPausedForOverlay = false;
        _autoScrollActive = _autoScrollEnabled;
        if (_showToolbar) {
          setState(() => _showToolbar = false);
          _systemUi.setToolbarVisible(false);
        } else {
          _systemUi.setToolbarVisible(false);
        }
        _goChapter(selection.chapterUuid);
        return;
      }
    }
    _systemUi.setToolbarVisible(_showToolbar);
    _resumeAutoScrollAfterOverlay();
  }

  /// 「返回漫画详情页」统一出口：目录弹层「漫画详情」按钮、末话继续翻页、
  /// 滚动越界返回全部收口到这里，新增触发点也应改此方法。
  ///
  /// 正常入口下漫画详情页在栈底，pop 即可；无详情页直入时 pop 只会落回
  /// 来源列表页，改为原地替换成详情页。替换会触发本页 dispose 落盘阅读进度，
  /// 详情页随后从本地历史恢复继续阅读位置。
  void _exitToCatalog() {
    if (!mounted) return;
    if (!widget.noCatalogBelow) {
      Navigator.pop(context);
      return;
    }
    // 替换路由不会触发 PopScope，必须在目标页面开始布局前恢复。
    _releaseVolumeKeyLease();
    _systemUi.restore();
    context.pushReplacementNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': widget.pathWord},
      extra: ComicDetailExtra(
        lastBrowseId: _currentUuid,
        lastBrowseName: _detail?.name ?? widget.chapterName,
      ),
    );
  }

  /// 详情本地缓存中的选中分组（_comicMetaFromCache 顺带填充），
  /// 供 widget.group 为空时（书签入口）回退使用。
  String? _cachedSelectedGroup;

  /// 详情本地缓存中的漫画名（_comicMetaFromCache 顺带填充），
  /// 供阅读记录写入「继续阅读」副标题展示；widget.comicName 为空时回退。
  String? _cachedComicName;
  void _onSettingsChanged() {
    final page = _currentPage;
    final wasPageMode = _lastIsPageMode;
    final wasScrollDirection = _lastScrollDirection;
    final wasContinuousChainDropped = !_continuousReading && _chain.length > 1;
    final viewportAnchor =
        (!wasPageMode &&
            !_isPageMode &&
            wasScrollDirection == _user.readerScrollDirection)
        ? _captureLeadingScrollAnchor()
        : null;
    final anchorBase = viewportAnchor != null
        ? _currentChapterScrollStart()
        : 0;
    _lastIsPageMode = _isPageMode;
    _lastScrollDirection = _user.readerScrollDirection;

    _updateVolumeIntercept();
    if (_isPageMode && _autoScrollEnabled) {
      _setAutoScroll(false);
    }
    // 关闭连续阅读时丢弃已拼接的后续章节，仅保留当前章。
    if (wasContinuousChainDropped && _detail != null) {
      _chain
        ..clear()
        ..add(_detail!);
      _chainIndex = 0;
    }
    if (mounted) {
      _lastSpreadActive = shouldUseSpreadLayout(
        layout: _user.reader.pageLayout,
        isPageMode: _isPageMode,
        viewportSize: MediaQuery.sizeOf(context),
      );
      _lastFirstPageSingle = _user.reader.firstPageSingle;
    }
    if (_user.reader.chapterEndAction == ReaderChapterEndAction.nextChapter) {
      _activeChapterEndUuid = null;
    }
    _rebuildChainStructure();
    if (_isPageMode) {
      final oldController = _pageController;
      final initialItem = _currentPageItemIndex;
      _programmaticTargetPageItem = null;
      _programmaticPageAnimating = false;
      _programmaticTurnSerial++;
      _pageController = PageController(initialPage: initialItem);
      // 必须递增版本键让 PageView 重新挂载：复用旧 key 仅替换 controller 时，
      // ScrollableState 会调用 absorb(oldPosition) 沿用旧页索引并忽略 initialPage，
      // 切换章末接续方式（移除/插入前置章末页）会直接导致往后/往前跳一页。
      _bumpScrollWidgetVersion();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldController.dispose();
      });
    } else {
      // 滚动模式:同向保留当前视口锚点与偏移，避免切换章末接续方式等设置时顶对齐跳页。
      _activeChapterEndUuid = null;
      final shift = viewportAnchor != null
          ? _currentChapterScrollStart() - anchorBase
          : 0;
      final targetIndex = viewportAnchor != null
          ? viewportAnchor.index + shift
          : -1;
      final canReuseAnchor =
          viewportAnchor != null &&
          _scrollItems.isNotEmpty &&
          (!wasContinuousChainDropped || viewportAnchor.index >= anchorBase) &&
          targetIndex >= 0 &&
          targetIndex < _scrollItems.length;
      if (canReuseAnchor) {
        _scrollModeInitialIndex = targetIndex;
        _scrollModeInitialAlignment = viewportAnchor.alignment;
      } else {
        _scrollModeInitialIndex = _scrollItemIndexFor(
          chainIndex: _chainIndex,
          page: page,
        );
        _scrollModeInitialAlignment = 0.0;
      }
      _bumpScrollWidgetVersion();
    }
    setState(() {});
    _scheduleVisibleComicPagesEvaluation();
    // 修改滚动设置会重建列表从而打断动画，重建后若仍开启则续滚
    if (_autoScrollEnabled && !_isPageMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _autoScrollEnabled && !_isPageMode) {
          _restartAutoScroll();
        }
      });
    }
  }

  void _showSettingsPanel() {
    // 打开设置面板期间暂停自动滚动，避免调整设置时画面继续滚动
    _pauseAutoScrollForOverlay();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      isScrollControlled: true,
      sheetAnimationStyle: prefersReducedMotion(context)
          ? AnimationStyle.noAnimation
          : null,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      builder: (_) => _ReaderSettingsPanel(
        onChanged: _onSettingsChanged,
        onAutoScrollVisibilityChanged: _onUserSettingsChanged,
        onOpenQualityPanel: _openQualityPanel,
        isPicaComic: _isPicaComic,
        onPicaQualityChanged: () => unawaited(_loadChapter(forceRefresh: true)),
        statsIncognito: _statsIncognito,
        onStatsIncognitoChanged: _setStatsIncognito,
      ),
    ).whenComplete(() {
      if (!mounted) return;
      if (!_qualityPanelOpen) {
        _resumeAutoScrollAfterOverlay();
      }
    });
  }

  // ── 自动滚动（仅滚动模式） ──

  // 每段滚动时长：配合 easeOutCubic 实现"快速上滑后缓缓停稳"的手感。
  static const _autoScrollSegmentDuration = Duration(milliseconds: 700);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final viewportSize = MediaQuery.sizeOf(context);
    final spreadActive = shouldUseSpreadLayout(
      layout: _user.reader.pageLayout,
      isPageMode: _isPageMode,
      viewportSize: viewportSize,
    );
    final firstPageSingle = _user.reader.firstPageSingle;
    if (spreadActive != _lastSpreadActive ||
        firstPageSingle != _lastFirstPageSingle) {
      _lastSpreadActive = spreadActive;
      _lastFirstPageSingle = firstPageSingle;
      if (_chain.isNotEmpty) {
        final anchorEndUuid = _activeChapterEndUuid;
        final anchorGlobal = _currentGlobalPageIndex;
        _rebuildSpreads(spreadActive: spreadActive);
        final int targetItem;
        if (anchorEndUuid != null) {
          final endIdx = pageItemIndexForChapterEnd(_pageItems, anchorEndUuid);
          targetItem = endIdx >= 0
              ? endIdx
              : pageItemIndexForGlobalPage(_pageItems, anchorGlobal);
        } else {
          targetItem = pageItemIndexForGlobalPage(_pageItems, anchorGlobal);
        }
        if (_isPageMode) {
          // 同步切换新 PageController 并递增版本键重挂 PageView，
          // 彻底杜绝单双页条数变化瞬间沿用旧页下标引发错页/误退目录。
          final oldController = _pageController;
          _programmaticTargetPageItem = null;
          _programmaticPageAnimating = false;
          _programmaticTurnSerial++;
          _pageImageZoomed = false;
          _pageController = PageController(initialPage: targetItem);
          _scrollWidgetVersion++;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            oldController.dispose();
          });
        }
      }
    }

    final effectiveShowToolbar = _showToolbar && !_qualityPanelOpen;
    final canOpenCustomSpread =
        _detail != null &&
        _detail!.contents.length >= 2 &&
        (!_isPageMode || _activeChapterEndUuid == null);
    final quickPairingActive =
        canOpenCustomSpread && _hasCustomPairingForCurrentChapter;

    final content = AnnotatedRegion<SystemUiOverlayStyle>(
      value: effectiveShowToolbar
          ? ReaderChrome.systemUiToolbar
          : ReaderChrome.systemUiImmersive,
      child: Scaffold(
        backgroundColor: ReaderChrome.surface,
        body: Stack(
          children: [
            if (_loading)
              const Center(child: ExpressiveLoadingIndicator())
            else if (_detail != null)
              _isPageMode ? _buildPageMode() : _buildScrollMode()
            else
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.cloud_off,
                        size: 64,
                        color: ReaderChrome.onSurfaceMuted,
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        _loadError ??
                            AppLocalizations.of(context)!.loadingFailed,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: ReaderChrome.onSurface,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          foregroundColor: ReaderChrome.onSurface,
                          backgroundColor: ReaderChrome.actionPrimaryFill,
                        ),
                        onPressed: () => _loadChapter(),
                        child: Text(AppLocalizations.of(context)!.retryButton),
                      ),
                    ],
                  ),
                ),
              ),
            if (_switchingChapter)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: ReaderChrome.surface.withValues(alpha: 0.45),
                    child: const Center(child: ExpressiveLoadingIndicator()),
                  ),
                ),
              ),
            // 状态显示（时间/电量/网络/页码/帧率）：默认关闭，开启后按设置停在六位之一
            if (_user.reader.statusOverlay && !_qualityPanelOpen)
              Positioned(
                top: _statusOverlayIsTop ? 0 : null,
                bottom: _statusOverlayIsTop ? null : 0,
                left: _statusOverlayIsCenter || _statusOverlayIsLeft ? 0 : null,
                right: _statusOverlayIsCenter || !_statusOverlayIsLeft
                    ? 0
                    : null,
                child: RepaintBoundary(
                  child: _statusOverlayIsCenter
                      ? Align(
                          alignment: _statusOverlayIsTop
                              ? Alignment.topCenter
                              : Alignment.bottomCenter,
                          child: ReaderStatusOverlay(
                            currentPage: _currentPage,
                            totalPages: _detail?.contents.length ?? 0,
                          ),
                        )
                      : ReaderStatusOverlay(
                          currentPage: _currentPage,
                          totalPages: _detail?.contents.length ?? 0,
                        ),
                ),
              ),
            _ReaderTopBar(
              showToolbar: effectiveShowToolbar,
              chapterName: _detail?.name ?? widget.chapterName,
              slideOffset: _hiddenToolbarSlideOffset,
              onBack: () => Navigator.pop(context),
              isBookmarked: _bookmarks.isBookmarked(_currentUuid, _currentPage),
              onToggleBookmark: _detail == null ? null : _toggleBookmark,
              isRefreshing: _refreshingChapter,
              onRefresh: _detail == null ? null : _refreshChapter,
              quickPairingActive: quickPairingActive,
              onToggleQuickPairing: canOpenCustomSpread
                  ? _openCustomSpreadSheet
                  : null,
              onOpenImageViewer:
                  _detail != null &&
                      _detail!.contents.isNotEmpty &&
                      (!_isPageMode || _activeChapterEndUuid == null)
                  ? _openCurrentImageViewer
                  : null,
              isImageFavorited: _isCurrentPageImageFavorited,
              isFavoritingImage: _favoritingImage,
              onToggleFavoriteImage:
                  _detail != null &&
                      _detail!.contents.isNotEmpty &&
                      (!_isPageMode || _activeChapterEndUuid == null)
                  ? _toggleFavoriteCurrentPage
                  : null,
              onLongPressFavoriteImage:
                  _detail != null &&
                      _detail!.contents.isNotEmpty &&
                      (!_isPageMode || _activeChapterEndUuid == null)
                  ? _longPressFavoriteCurrentPage
                  : null,
            ),
            if (_detail != null)
              _ReaderBottomBar(
                showToolbar: effectiveShowToolbar,
                currentPage: _currentPage,
                totalPage: _detail!.contents.length,
                hasPrev: _detail!.prev != null,
                hasNext: _detail!.next != null,
                commentCount: _commentCount,
                isPageMode: _isPageMode,
                autoScrollEnabled: _autoScrollEnabled,
                autoScrollActive: _autoScrollActive,
                showAutoScrollButton:
                    !_isPageMode && _user.readerAutoScrollEnabled,
                slideOffset: _hiddenToolbarSlideOffset,
                colorScheme: cs,
                onPageChanged: (page) {
                  setState(() {
                    _activeChapterEndUuid = null;
                    _currentPage = page;
                  });
                  if (_isPageMode) {
                    final rawGlobal = _continuousReading
                        ? _chainChapterStart(_chainIndex) + (page - 1)
                        : (page - 1);
                    final targetItem = pageItemIndexForGlobalPage(
                      _pageItems,
                      rawGlobal,
                    );
                    _pageController.jumpToPage(targetItem);
                  } else {
                    _jumpToScrollPage(
                      page,
                      totalPages: _detail!.contents.length,
                    );
                  }
                },
                onDragStart: () {
                  _isDraggingSlider = true;
                  _cancelAllPageDwellTimers();
                },
                onDragEnd: () {
                  _isDraggingSlider = false;
                  // 拖进度条期间不允许重建列表，松手后补做被推迟的链首裁剪。
                  _flushPendingChainPrune();
                  _scheduleVisibleComicPagesEvaluation();
                },
                onPrevChapter: _detail!.prev != null
                    ? () => _goChapter(_detail!.prev)
                    : null,
                onCatalog: _showContentsSheet,
                onToggleAutoScroll: () => _setAutoScroll(!_autoScrollEnabled),
                onComments: _showChapterComments,
                onSettings: _showSettingsPanel,
                onNextChapter: () => _goChapter(
                  _detail!.next,
                  fromChapter: _detail,
                  isNext: true,
                ),
              ),
            if (_qualityPanelOpen)
              ReaderQualityPanel(
                settings: _user.reader,
                restoreStatus: _restoreStatus,
                restoreUnavailableReason: _srQueue.restoreUnavailableReason,
                aiSrStatus: _aiSrStatus,
                aiSrUnavailableReason: _srQueue.aiSrUnavailableReason,
                activeAiSrModel: _activeAiSrModel,
                sharpenSupported: !ReaderSharpenProgram.failed,
                sharpenApplied: _sharpenApplied,
                compareOriginal: _qualityCompareOriginal,
                onToggleCompare: () => setState(
                  () => _qualityCompareOriginal = !_qualityCompareOriginal,
                ),
                onAiSrEnabledChanged: (enabled) async {
                  await _user.reader.setAiSrEnabled(enabled);
                  _srQueue.clearForegroundQueue();
                  unawaited(_syncSrChapterIndices());
                  if (mounted) setState(() {});
                },
                onManageAiSrModels: _openSrModelSheet,
                onRestoreModeChanged: (mode) async {
                  await _user.reader.setRestoreMode(mode);
                  _srQueue.clearForegroundQueue();
                  unawaited(_syncSrChapterIndices());
                  if (mounted) setState(() {});
                },
                onRestoreLevelChanged: (level) async {
                  await _user.reader.setActiveRestoreLevel(level);
                  _srQueue.clearForegroundQueue();
                  unawaited(_syncSrChapterIndices());
                  if (mounted) setState(() {});
                },
                onFastUpscaleModeChanged: (mode) async {
                  await _user.reader.setFastUpscaleMode(mode);
                  _srQueue.clearForegroundQueue();
                  unawaited(_syncSrChapterIndices());
                  if (mounted) setState(() {});
                },
                onSrOnlyLowResChanged: (value) async {
                  await _user.reader.setSrOnlyLowRes(value);
                  if (mounted) setState(() {});
                },
                onSrPrefetchNextChanged: (value) async {
                  await _user.reader.setSrPrefetchNext(value);
                  if (!value) {
                    _srQueue.setPrefetchPages(const []);
                  } else {
                    _scheduleNextPageEnhancementPrefetch();
                  }
                  if (mounted) setState(() {});
                },
                onSrPrefetchCountChanged: (count) async {
                  await _user.reader.setSrPrefetchCount(count);
                  if (count <= 0) {
                    _srQueue.setPrefetchPages(const []);
                  } else {
                    _scheduleNextPageEnhancementPrefetch();
                  }
                  if (mounted) setState(() {});
                },
                onSrAutoQueueChaptersChanged: (count) async {
                  await _user.reader.setSrAutoQueueChapters(count);
                  if (count > 0) {
                    unawaited(_enqueueAutoChainChapters());
                  }
                  if (mounted) setState(() {});
                },
                onSrPerformanceModeChanged: (mode) async {
                  await _user.reader.setSrPerformanceMode(mode);
                  if (mounted) setState(() {});
                },
                onSrCacheFormatChanged: (format) async {
                  await _user.reader.setSrCacheFormat(format);
                  if (mounted) setState(() {});
                },
                onSrReuseAnyProfileChanged: (value) async {
                  await _user.reader.setSrReuseAnyProfile(value);
                  unawaited(_syncSrChapterIndices());
                  if (mounted) setState(() {});
                },
                onSrProtectDownloadedCacheChanged: (value) async {
                  await _user.reader.setSrProtectDownloadedCache(value);
                  if (mounted) setState(() {});
                },
                onSrPersistVulkanCacheChanged: (value) async {
                  await _user.reader.setSrPersistVulkanCache(value);
                  if (mounted) setState(() {});
                },
                currentChapterCachedPages: _currentChapterSrCachedCount,
                currentChapterTotalPages: _detail?.contents.length ?? 0,
                currentChapterQueued: _isCurrentChapterInSrQueue,
                onEnqueueCurrentChapter: _enqueueCurrentChapterToSrQueue,
                onSharpnessChanged: (value) async {
                  await _user.reader.setSharpness(value);
                  if (mounted) setState(() {});
                },
                onResetSharpness: () async {
                  await _user.reader.resetSharpness();
                  if (mounted) setState(() {});
                },
                onClose: _closeQualityPanel,
              ),
          ],
        ),
      ),
    );
    return PopScope(
      canPop: !_qualityPanelOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _qualityPanelOpen) {
          _closeQualityPanel();
          return;
        }
        if (didPop) {
          _releaseVolumeKeyLease();
          _systemUi.restore();
        }
      },
      child: content,
    );
  }
}

// ── 设置面板 ──
