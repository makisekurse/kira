import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../models/chapter.dart';
import '../models/comic.dart';
import '../models/reader_settings.dart';
import '../models/sr_profile.dart';
import '../models/sr_queue_models.dart';
import '../pages/reader/reader_ncnn_sr_engine.dart';
import '../pages/reader/reader_restore_engine.dart';
import '../pages/reader/reader_sr_model_manager.dart';
import 'app_logger.dart';
import 'download_manager.dart';
import 'shared_reader_image_cache.dart';
import 'sr_diagnostics.dart';
import 'sr_disk_cache.dart';
import 'sr_image_codec.dart';

export 'sr_disk_cache.dart' show SrChapterCacheInfo;

part 'sr_queue_batch.dart';

typedef SrSourceFileResolver = Future<File?> Function(SrPageSpec spec);
typedef SrChapterDetailResolver =
    Future<ChapterDetail?> Function(String comicPathWord, String chapterUuid);
typedef SrModelResolver = Future<InstalledSrModel?> Function(String modelId);
typedef SrBatteryReader = Future<({int level, bool charging})> Function();

class _QueuedPageJob {
  final SrPageSpec spec;
  final Completer<SrPageResult> completer;

  _QueuedPageJob(this.spec, this.completer);
}

class _PreDecodedPage {
  final String rawInPath;
  final SrDecodeResult decode;
  final int decodeMs;

  const _PreDecodedPage({
    required this.rawInPath,
    required this.decode,
    required this.decodeMs,
  });
}

/// 全局单例「三档优先级 + 三级流水线并行 + 在途复用」单通道超分调度器。
///
/// 统一托管 L2 Vulkan（1×/2×）与 L3 ncnn AI（2×）推理引擎，脱离 `ReaderPage`
/// 生命周期；GPU 计算阶段单通道串行消除显存争抢，同时将「下页预解码 ‖ 当页 GPU 推理 ‖
/// 上页异步编码落盘」三级重叠并行，充分释放旗舰机型性能。
class SrQueueManager extends ChangeNotifier {
  SrQueueManager._({
    SrDiskCache? diskCache,
    SrImageCodec? codec,
    ReaderRestoreBackend? restoreBackend,
    ReaderSuperResBackend? superResBackend,
    Future<Uint8List> Function(String assetPath)? packLoader,
    SrSourceFileResolver? sourceFileResolver,
    SrChapterDetailResolver? chapterDetailResolver,
    SrModelResolver? modelResolver,
    SrBatteryReader? batteryReader,
    DownloadManager? downloadManager,
    ReaderSettings? readerSettings,
    Directory? workDirOverride,
    bool enablePersistence = true,
    Duration cancelSettleDelay = const Duration(milliseconds: 200),
  }) : diskCache = diskCache ?? SrDiskCache.instance,
       _codec = codec ?? const PlatformSrImageCodec(),
       _restoreBackend = restoreBackend ?? VulkanRestoreBackend(),
       _superResBackend = superResBackend ?? NcnnSuperResBackend(),
       _packLoader = packLoader ?? _defaultPackLoader,
       _sourceFileResolver = sourceFileResolver,
       _chapterDetailResolver = chapterDetailResolver,
       _modelResolver =
           modelResolver ?? ReaderSrModelManager.instance.resolveInstalled,
       _batteryReader = batteryReader,
       _downloadManager = downloadManager ?? DownloadManager(),
       _readerSettings = readerSettings ?? ReaderSettings(),
       _workDirOverride = workDirOverride,
       _enablePersistence = enablePersistence,
       _cancelSettleDelay = cancelSettleDelay;

  static final SrQueueManager instance = SrQueueManager._();

  @visibleForTesting
  factory SrQueueManager.forTesting({
    required SrDiskCache diskCache,
    SrImageCodec? codec,
    ReaderRestoreBackend? restoreBackend,
    ReaderSuperResBackend? superResBackend,
    Future<Uint8List> Function(String assetPath)? packLoader,
    SrSourceFileResolver? sourceFileResolver,
    SrChapterDetailResolver? chapterDetailResolver,
    SrModelResolver? modelResolver,
    SrBatteryReader? batteryReader,
    DownloadManager? downloadManager,
    ReaderSettings? readerSettings,
    Directory? workDir,
    bool enablePersistence = false,
    Duration cancelSettleDelay = const Duration(milliseconds: 20),
  }) => SrQueueManager._(
    diskCache: diskCache,
    codec: codec ?? const DartSrImageCodec(),
    restoreBackend: restoreBackend,
    superResBackend: superResBackend,
    packLoader: packLoader,
    sourceFileResolver: sourceFileResolver,
    chapterDetailResolver: chapterDetailResolver,
    modelResolver: modelResolver,
    batteryReader: batteryReader,
    downloadManager: downloadManager,
    readerSettings: readerSettings,
    workDirOverride: workDir,
    enablePersistence: enablePersistence,
    cancelSettleDelay: cancelSettleDelay,
  );

  /// 创建独立调度器实例（供阅读器注入自定义后端时隔离全局队列与磁盘目录）。
  factory SrQueueManager.isolated({
    required SrDiskCache diskCache,
    SrImageCodec? codec,
    ReaderRestoreBackend? restoreBackend,
    ReaderSuperResBackend? superResBackend,
    SrModelResolver? modelResolver,
  }) => SrQueueManager._(
    diskCache: diskCache,
    codec: codec ?? const DartSrImageCodec(),
    restoreBackend: restoreBackend,
    superResBackend: superResBackend,
    modelResolver: modelResolver,
    enablePersistence: false,
    cancelSettleDelay: const Duration(milliseconds: 20),
  );

  void _notifyChanged() => notifyListeners();

  static const String _keyQueueState = 'sr_queue_state_v1';
  static const int _queueStateVersion = 1;
  static const String _workDirName = 'kira_sr_work';
  static const String _ephemeralDirName = 'ephemeral';
  static const int _maxEphemeralPages = 8;
  static const int _maxConcurrentEncodes = 1;

  final SrDiskCache diskCache;
  final SrImageCodec _codec;
  final ReaderRestoreBackend _restoreBackend;
  final ReaderSuperResBackend _superResBackend;
  final Future<Uint8List> Function(String assetPath) _packLoader;
  final SrSourceFileResolver? _sourceFileResolver;
  final SrChapterDetailResolver? _chapterDetailResolver;
  final SrModelResolver _modelResolver;
  final SrBatteryReader? _batteryReader;
  final DownloadManager _downloadManager;
  final ReaderSettings _readerSettings;
  final Directory? _workDirOverride;
  final bool _enablePersistence;
  final Duration _cancelSettleDelay;

  final Map<String, Uint8List> _packCache = {};
  final Map<String, ChapterDetail> _chapterDetailCache = {};

  final List<_QueuedPageJob> _p0Queue = [];
  final List<_QueuedPageJob> _p1Queue = [];
  final List<SrChapterTask> _p2Tasks = [];

  // 三级流水线并行状态：预解码槽 + 异步在途编码队列（限制并发上限避免临时磁盘膨胀）。
  final Map<String, Future<_PreDecodedPage?>> _preDecodedInputs = {};
  final Set<Future<void>> _pendingEncodeFutures = {};
  final Map<String, Future<void>> _pendingEncodesByPageKey = {};
  final Set<String> _encodingPageKeys = {};

  // 非 AI（Vulkan）阅后即删临时会话缓存：仅在当前阅读会话滑动保留最近数页，退页/切章即删。
  final Map<String, File> _ephemeralFiles = <String, File>{};
  final ValueNotifier<int> ephemeralRevision = ValueNotifier<int>(0);
  int _ephemeralGeneration = 0;

  // 阅读器翻页/手动滑动交互期让路门控：不取消在途推理，在 Tile/步骤边界挂起把 GPU 让给 Flutter Impeller。
  final ValueNotifier<bool> uiInteractionActive = ValueNotifier<bool>(false);
  Completer<void>? _uiIdleCompleter;
  Timer? _uiInteractionSafetyTimer;
  Directory? _cachedWorkDir;
  Timer? _persistDebounceTimer;
  Future<void> _persistTail = Future<void>.value();

  bool _initialized = false;
  Future<void>? _initFuture;
  bool _disposed = false;
  bool _pumping = false;
  bool _globalPaused = false;
  int _generation = 0;
  int _workSeq = 0;
  int _cacheLockDepth = 0;

  String? _inFlightPageKey;
  SrPriority? _inFlightPriority;
  String? _inFlightProfileId;
  Completer<SrPageResult>? _inFlightCompleter;
  Completer<void>? _inFlightDone;
  Timer? _settleCancelTimer;

  SrGuardPauseReason _guardPauseReason = SrGuardPauseReason.none;
  DateTime _lastBatteryCheckAt = DateTime.fromMillisecondsSinceEpoch(0);
  StreamSubscription<BatteryState>? _batterySub;
  Battery? _battery;
  final Set<String> _activeReadingChapterScopes = {};

  static Future<Uint8List> _defaultPackLoader(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  String? get restoreUnavailableReason => _restoreBackend.unavailableReason;
  String? get aiSrUnavailableReason => _superResBackend.unavailableReason;
  String? get activeAiBackendName => _superResBackend.activeBackendName;

  List<SrChapterTask> get batchTasks => List.unmodifiable(_p2Tasks);
  bool get isGlobalPaused => _globalPaused;
  SrGuardPauseReason get guardPauseReason => _guardPauseReason;

  /// 是否存在活跃、排队中或等待下载衔接的 P2 后台超分工作（用于 Android 前台服务零断档保活）。
  bool get hasActiveBackgroundWork {
    if (_globalPaused || _guardPauseReason != SrGuardPauseReason.none) {
      return false;
    }
    return _p2Tasks.any(
      (t) => t.isRunnable || t.status == SrChapterTaskStatus.waitingDownload,
    );
  }

  /// 供 Android 前台服务展示的超分进度文案（仅当已有可运行超分任务时返回文案；
  /// 全部处于 `waitingDownload` 时返回 `null` 以便展示下载进度并保持同一前台服务不断开）。
  String? get foregroundNotificationText {
    if (!hasActiveBackgroundWork) return null;
    final activeTasks = _p2Tasks.where((t) => t.isRunnable).toList();
    if (activeTasks.isEmpty) return null;
    final current = activeTasks.firstWhere(
      (t) => t.status == SrChapterTaskStatus.running,
      orElse: () => activeTasks.first,
    );
    final finishedSameBatch = _p2Tasks
        .where(
          (t) =>
              t.comicPathWord == current.comicPathWord &&
              t.status == SrChapterTaskStatus.completed,
        )
        .length;
    final totalSameBatch = _p2Tasks
        .where(
          (t) =>
              t.comicPathWord == current.comicPathWord &&
              (t.isRunnable ||
                  t.status == SrChapterTaskStatus.completed ||
                  t.status == SrChapterTaskStatus.waitingDownload),
        )
        .length;
    final chapterIdx = (finishedSameBatch + 1).clamp(
      1,
      totalSameBatch > 0 ? totalSameBatch : 1,
    );
    final chapterPart = totalSameBatch > 1
        ? '第 $chapterIdx/$totalSameBatch 话'
        : current.chapterName;
    final pagePart = current.totalPages > 0
        ? ' · ${current.processedPages}/${current.totalPages} 页'
        : '';
    return '正在超分《${current.comicName}》$chapterPart$pagePart';
  }

  Future<void> init() async {
    if (_initialized) return;
    if (_initFuture != null) return _initFuture;
    final future = _doInit();
    _initFuture = future;
    try {
      await future;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _doInit() async {
    await diskCache.ensureInitialized();
    await SrDiagnostics.instance.init();
    // 若上次原生推理阶段出现异常中断（驱动闪退/强杀），自动清理落盘 Vulkan 管线缓存，
    // 防止损坏的驱动二进制管线导致下次进入漫画循环闪退。
    if (SrDiagnostics.instance.previousInterruptedBreadcrumb != null) {
      await _purgeCorruptedVulkanPipelineCaches();
    }
    await _sweepOrphanWorkFiles();
    if (_enablePersistence) {
      await _loadPersistedQueue();
    }
    _downloadManager.addListener(_onDownloadManagerChanged);
    _readerSettings.addListener(_onReaderSettingsChanged);
    _attachBatteryWatcher();
    _initialized = true;
    await _refreshBatteryGuard(force: true);
    _promoteDownloadedWaitingTasks();
    _schedulePump();
  }

  Future<void> _purgeCorruptedVulkanPipelineCaches() async {
    if (_workDirOverride != null) return;
    try {
      final tmp = await getTemporaryDirectory();
      final targets = [
        File(
          p.join(tmp.path, 'kira_ncnn_cache', 'kira_ncnn_vk_pipeline.cache'),
        ),
        File(
          p.join(
            tmp.path,
            'kira_restore_cache',
            'kira_restore_vk_pipeline.cache',
          ),
        ),
      ];
      for (final f in targets) {
        if (await f.exists()) {
          await f.delete();
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_queue.purge_vk_pipeline_cache',
        ),
      );
    }
  }

  /// 提前预热对应引擎的后台 Isolate（进章节加载元数据同时并发调用，减少首张等待）。
  Future<void> warmUpForProfile(SrProfile? profile) async {
    if (_disposed || profile == null) return;
    if (profile.isAiNcnn) {
      final backend = _superResBackend;
      if (backend is NcnnSuperResBackend) {
        await backend.warmUp();
      }
    } else {
      final backend = _restoreBackend;
      if (backend is VulkanRestoreBackend) {
        await backend.warmUp();
      }
    }
  }

  /// 该页是否应写入持久化 `SrDiskCache`（AI 精修与 P2 后台批处理始终落盘；
  /// Vulkan 前台/预热默认阅后即删，仅在用户开启 `srPersistVulkanCache` 时落盘）。
  bool _shouldPersistToDisk(SrPageSpec spec, SrPriority priority) {
    if (spec.profile.isAiNcnn || priority == SrPriority.p2Batch) return true;
    return _readerSettings.srPersistVulkanCache;
  }

  static String _ephemeralKey(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) => '$comicPathWord|$chapterUuid|$profileId|$pageIndex';

  bool isEphemeralFile(File file) =>
      _ephemeralFiles.values.any((f) => f.path == file.path);

  File? _peekEphemeralFileSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) {
    final key = _ephemeralKey(comicPathWord, chapterUuid, profileId, pageIndex);
    return _ephemeralFiles[key];
  }

  static void _evictEphemeralImage(File file) {
    SrDiskCache.evictFileFromImageCache(file);
  }

  void _storeEphemeralFile(SrPageSpec spec, File file) {
    final key = spec.pageKey;
    final existing = _ephemeralFiles.remove(key);
    if (existing != null && existing.path != file.path) {
      _evictEphemeralImage(existing);
      _tryDeleteQuietly(existing.path);
    }
    _ephemeralFiles[key] = file;
    while (_ephemeralFiles.length > _maxEphemeralPages) {
      final oldestKey = _ephemeralFiles.keys.first;
      final oldest = _ephemeralFiles.remove(oldestKey);
      if (oldest != null) {
        _evictEphemeralImage(oldest);
        _tryDeleteQuietly(oldest.path);
      }
    }
    if (!_disposed) {
      ephemeralRevision.value++;
    }
  }

  /// 立即清空并删除所有非 AI（Vulkan）临时会话增强文件（阅后即删）。
  void clearEphemeralCache() {
    final sweepGen = ++_ephemeralGeneration;
    final hadEntries = _ephemeralFiles.isNotEmpty;
    if (hadEntries) {
      final files = List<File>.of(_ephemeralFiles.values);
      _ephemeralFiles.clear();
      for (final file in files) {
        _evictEphemeralImage(file);
        _tryDeleteQuietly(file.path);
      }
      if (!_disposed) {
        ephemeralRevision.value++;
      }
    }
    unawaited(_sweepEphemeralDir(sweepGen));
  }

  void _pruneEphemeralOutsideActiveChapters() {
    if (_ephemeralFiles.isEmpty) return;
    if (_activeReadingChapterScopes.isEmpty) {
      clearEphemeralCache();
      return;
    }
    final staleKeys = <String>[];
    for (final key in _ephemeralFiles.keys) {
      final parts = key.split('|');
      if (parts.length < 2) {
        staleKeys.add(key);
        continue;
      }
      final scope = SrDiskCache.chapterScopeKey(parts[0], parts[1]);
      if (!_activeReadingChapterScopes.contains(scope)) {
        staleKeys.add(key);
      }
    }
    if (staleKeys.isEmpty) return;
    for (final key in staleKeys) {
      final file = _ephemeralFiles.remove(key);
      if (file != null) {
        _evictEphemeralImage(file);
        _tryDeleteQuietly(file.path);
      }
    }
    if (!_disposed) {
      ephemeralRevision.value++;
    }
  }

  /// 标记当前阅读器正在阅读的章节范围，LRU 淘汰时绝对保护不删，并即时回收已离开章节的临时 Vulkan 文件。
  void setActiveReadingChapters(Iterable<String> chapterScopeKeys) {
    _activeReadingChapterScopes
      ..clear()
      ..addAll(chapterScopeKeys);
    _pruneEphemeralOutsideActiveChapters();
  }

  /// 同步检查该页是否已在临时会话或磁盘缓存命中（0ms 首帧直出入口）。
  File? peekCachedPageSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) =>
      _peekEphemeralFileSync(
        comicPathWord,
        chapterUuid,
        profileId,
        pageIndex,
      ) ??
      diskCache.peekCachedFileSync(
        comicPathWord,
        chapterUuid,
        profileId,
        pageIndex,
      );

  /// 同步按优先级查找该页最佳可用超分缓存（支持跨模型直出，如平板导入的高清缓存直接供手机零重算展示）。
  ({File file, String profileId, bool reusedOtherProfile})?
  peekBestCachedPageSync(
    String comicPathWord,
    String chapterUuid,
    int pageIndex, {
    String? preferredProfileId,
  }) {
    if (preferredProfileId != null && preferredProfileId.isNotEmpty) {
      final ephemeral = _peekEphemeralFileSync(
        comicPathWord,
        chapterUuid,
        preferredProfileId,
        pageIndex,
      );
      if (ephemeral != null) {
        return (
          file: ephemeral,
          profileId: preferredProfileId,
          reusedOtherProfile: false,
        );
      }
    }
    return diskCache.peekBestCachedPageSync(
      comicPathWord,
      chapterUuid,
      pageIndex,
      preferredProfileId: preferredProfileId,
      allowCrossProfile: _readerSettings.srReuseAnyProfile,
    );
  }

  /// P0：前台当前观看页请求。
  Future<SrPageResult> requestForegroundPage(SrPageSpec spec) async {
    await init();
    if (_disposed) {
      return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
    }

    final bestHit = peekBestCachedPageSync(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.pageIndex,
      preferredProfileId: spec.profile.id,
    );
    if (bestHit != null && await bestHit.file.exists()) {
      return SrPageResult(
        status: SrPageOutcomeStatus.cacheHit,
        file: bestHit.file,
        backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
      );
    }

    // 0. 若该页刚完成 GPU 并处于后台异步编码落盘阶段，先等落盘完成即可 0ms 直出。
    final pendingEncode = _pendingEncodesByPageKey[spec.pageKey];
    if (pendingEncode != null) {
      await pendingEncode;
      if (_disposed) {
        return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
      }
      final hitAfterEncode = peekBestCachedPageSync(
        spec.comicPathWord,
        spec.chapterUuid,
        spec.pageIndex,
        preferredProfileId: spec.profile.id,
      );
      if (hitAfterEncode != null && await hitAfterEncode.file.exists()) {
        return SrPageResult(
          status: SrPageOutcomeStatus.cacheHit,
          file: hitAfterEncode.file,
          backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
        );
      }
    }

    // 1. 在途去重复用：同一页已在计算时直接复用，严禁取消重算。
    if (_inFlightPageKey == spec.pageKey && _inFlightCompleter != null) {
      _inFlightPriority = SrPriority.p0Foreground;
      _settleCancelTimer?.cancel();
      _settleCancelTimer = null;
      return _inFlightCompleter!.future;
    }

    // 2. 已在 P0 队列中等待：直接复用。
    for (final existing in _p0Queue) {
      if (existing.spec.pageKey == spec.pageKey) {
        return existing.completer.future;
      }
    }

    // 3. 已在 P1 预热队列中等待：无损提权到 P0。
    for (var i = 0; i < _p1Queue.length; i++) {
      if (_p1Queue[i].spec.pageKey == spec.pageKey) {
        final promoted = _p1Queue.removeAt(i);
        _p0Queue.insert(0, promoted);
        _handleForegroundPreemption(spec.pageKey);
        _schedulePump();
        return promoted.completer.future;
      }
    }

    final completer = Completer<SrPageResult>();
    _p0Queue.insert(0, _QueuedPageJob(spec, completer));
    while (_p0Queue.length > 3) {
      final dropped = _p0Queue.removeLast();
      if (!dropped.completer.isCompleted) {
        dropped.completer.complete(
          const SrPageResult(status: SrPageOutcomeStatus.cancelled),
        );
      }
    }

    _handleForegroundPreemption(spec.pageKey);
    _schedulePump();
    return completer.future;
  }

  /// P1：设置自动近邻预热序列（按顺序推进，如 `+1 / +2 / +3` 及跨章首页）。
  void setPrefetchPages(List<SrPageSpec> specs) {
    if (_disposed) return;
    _settleCancelTimer?.cancel();
    _settleCancelTimer = null;

    final wantedKeys = <String>{for (final s in specs) s.pageKey};
    _p1Queue.removeWhere((job) {
      if (wantedKeys.contains(job.spec.pageKey)) return false;
      if (!job.completer.isCompleted) {
        job.completer.complete(
          const SrPageResult(status: SrPageOutcomeStatus.cancelled),
        );
      }
      return true;
    });

    final existingKeys = <String>{
      for (final j in _p0Queue) j.spec.pageKey,
      for (final j in _p1Queue) j.spec.pageKey,
      ?_inFlightPageKey,
      ..._encodingPageKeys,
    };

    final ordered = <_QueuedPageJob>[];
    for (final spec in specs) {
      final hit = peekBestCachedPageSync(
        spec.comicPathWord,
        spec.chapterUuid,
        spec.pageIndex,
        preferredProfileId: spec.profile.id,
      );
      if (hit != null) {
        continue;
      }
      final existingIdx = _p1Queue.indexWhere(
        (j) => j.spec.pageKey == spec.pageKey,
      );
      if (existingIdx >= 0) {
        ordered.add(_p1Queue.removeAt(existingIdx));
        continue;
      }
      if (existingKeys.contains(spec.pageKey)) continue;
      existingKeys.add(spec.pageKey);
      ordered.add(_QueuedPageJob(spec, Completer<SrPageResult>()));
    }
    _p1Queue
      ..clear()
      ..addAll(ordered);

    if (_p1Queue.isNotEmpty && _inFlightPriority == SrPriority.p2Batch) {
      _bumpGeneration();
    }
    _schedulePump();
  }

  /// 退出阅读器或关闭画质增强时清空前台 P0/P1 队列并即刻删除非持久 Vulkan 临时缓存，不影响后台 P2 任务。
  void clearForegroundQueue({bool interruptInFlightForeground = true}) {
    _settleCancelTimer?.cancel();
    _settleCancelTimer = null;
    for (final job in _p0Queue) {
      if (!job.completer.isCompleted) {
        job.completer.complete(
          const SrPageResult(status: SrPageOutcomeStatus.cancelled),
        );
      }
    }
    _p0Queue.clear();
    for (final job in _p1Queue) {
      if (!job.completer.isCompleted) {
        job.completer.complete(
          const SrPageResult(status: SrPageOutcomeStatus.cancelled),
        );
      }
    }
    _p1Queue.clear();
    if (interruptInFlightForeground &&
        (_inFlightPriority == SrPriority.p0Foreground ||
            _inFlightPriority == SrPriority.p1Prefetch)) {
      _bumpGeneration();
    }
    clearEphemeralCache();
  }

  void _handleForegroundPreemption(String targetPageKey) {
    if (_inFlightPageKey == null || _inFlightPageKey == targetPageKey) return;
    if (_inFlightPriority == SrPriority.p2Batch) {
      _settleCancelTimer?.cancel();
      _settleCancelTimer = null;
      _bumpGeneration();
      return;
    }
    _settleCancelTimer?.cancel();
    final staleKey = _inFlightPageKey;
    _settleCancelTimer = Timer(_cancelSettleDelay, () {
      _settleCancelTimer = null;
      if (_disposed) return;
      if (_inFlightPageKey == staleKey &&
          _p0Queue.isNotEmpty &&
          _p0Queue.first.spec.pageKey != staleKey) {
        _bumpGeneration();
      }
    });
  }

  int _bumpGeneration() {
    _generation++;
    _restoreBackend.notifyGenerationChanged(_generation);
    _superResBackend.notifyGenerationChanged(_generation);
    return _generation;
  }

  /// 通知调度器阅读器正处于翻页/手动滑动交互期：
  /// - 立即通过原生原子标志让在途 ncnn 推理于 Tile 边界无损挂起，把 Adreno GPU 让给 Flutter Impeller；
  /// - 暂停拉起新的 P0/P1/P2 解码与推理步骤，停稳释放后微秒级无缝续算；
  /// - 内置 [maxHold] 安全超时看门狗，防止异常手势取消导致队列永久停滞。
  void setUiInteractionActive(
    bool active, {
    Duration maxHold = const Duration(milliseconds: 650),
  }) {
    if (_disposed) return;
    void notifyNativeUiBusy(bool busy) {
      _superResBackend.setUiBusy(busy);
      final restore = _restoreBackend;
      if (restore is VulkanRestoreBackend) {
        restore.setUiBusy(busy);
      }
    }

    if (active) {
      _uiInteractionSafetyTimer?.cancel();
      _uiInteractionSafetyTimer = Timer(maxHold, () {
        _uiInteractionSafetyTimer = null;
        if (!_disposed && uiInteractionActive.value) {
          setUiInteractionActive(false);
        }
      });
      if (!uiInteractionActive.value) {
        uiInteractionActive.value = true;
        _uiIdleCompleter ??= Completer<void>();
        notifyNativeUiBusy(true);
      }
      return;
    }

    _uiInteractionSafetyTimer?.cancel();
    _uiInteractionSafetyTimer = null;
    if (!uiInteractionActive.value) return;
    uiInteractionActive.value = false;
    notifyNativeUiBusy(false);
    final idle = _uiIdleCompleter;
    _uiIdleCompleter = null;
    if (idle != null && !idle.isCompleted) {
      idle.complete();
    }
    _schedulePump();
  }

  Future<void> _waitForUiIdle() async {
    while (!_disposed && uiInteractionActive.value) {
      final completer = _uiIdleCompleter ??= Completer<void>();
      await completer.future;
    }
  }

  void _schedulePump() {
    if (_pumping || _disposed || _cacheLockDepth > 0) return;
    if (uiInteractionActive.value) return;
    unawaited(_pumpLoop());
  }

  Future<void> _pumpLoop() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (!_disposed && _cacheLockDepth == 0) {
        if (uiInteractionActive.value) {
          await _waitForUiIdle();
          if (_disposed || _cacheLockDepth > 0) break;
        }
        if (_p0Queue.isNotEmpty) {
          final job = _p0Queue.removeAt(0);
          final nextHint = _p0Queue.isNotEmpty
              ? _p0Queue.first.spec
              : (_p1Queue.isNotEmpty ? _p1Queue.first.spec : null);
          await _runQueuedJob(job, SrPriority.p0Foreground, nextHint: nextHint);
          continue;
        }
        if (_p1Queue.isNotEmpty) {
          final job = _p1Queue.removeAt(0);
          final nextHint = _p1Queue.isNotEmpty ? _p1Queue.first.spec : null;
          await _runQueuedJob(
            job,
            SrPriority.p1Prefetch,
            nextHint: nextHint,
            asyncEncode: true,
          );
          continue;
        }
        final nextP2 = await _pickNextRunnableP2Task();
        if (nextP2 != null) {
          await _runOneP2Step(nextP2);
          continue;
        }
        break;
      }
      if (_preDecodedInputs.isNotEmpty) {
        await _discardUnusedPreDecodes();
      }
    } finally {
      _pumping = false;
      final hasRunnableP2 =
          !_globalPaused &&
          _guardPauseReason == SrGuardPauseReason.none &&
          _p2Tasks.any((t) => t.isRunnable);
      if (!_disposed &&
          _cacheLockDepth == 0 &&
          !uiInteractionActive.value &&
          (_p0Queue.isNotEmpty || _p1Queue.isNotEmpty || hasRunnableP2)) {
        _schedulePump();
      }
    }
  }

  Future<void> _runQueuedJob(
    _QueuedPageJob job,
    SrPriority priority, {
    SrPageSpec? nextHint,
    bool asyncEncode = false,
  }) async {
    final result = await _computePage(
      job.spec,
      priority,
      nextHint: nextHint,
      asyncEncode: asyncEncode,
    );
    if (!job.completer.isCompleted) {
      job.completer.complete(result);
    }
  }

  void _schedulePreDecode(SrPageSpec nextSpec) {
    if (_disposed || _cacheLockDepth > 0 || uiInteractionActive.value) return;
    if (_preDecodedInputs.containsKey(nextSpec.pageKey)) return;
    if (_peekEphemeralFileSync(
              nextSpec.comicPathWord,
              nextSpec.chapterUuid,
              nextSpec.profile.id,
              nextSpec.pageIndex,
            ) !=
            null ||
        diskCache.hasCachedPageSync(
          nextSpec.comicPathWord,
          nextSpec.chapterUuid,
          nextSpec.profile.id,
          nextSpec.pageIndex,
        )) {
      return;
    }
    // 保持最多 1 份预解码在途，避免临时 raw 文件占满磁盘。
    if (_preDecodedInputs.isNotEmpty) return;

    final future = () async {
      final sw = Stopwatch()..start();
      final srcFile = await _resolveSourceFile(nextSpec);
      if (srcFile == null || !await srcFile.exists() || _disposed) {
        return null;
      }
      final seq = ++_workSeq;
      final workDir = await _resolveWorkDir();
      final rawInPath = p.join(workDir.path, 'in_$seq.raw');
      final decode = await _codec.decodeToRawFile(
        inputPath: srcFile.path,
        rawOutPath: rawInPath,
        scale: nextSpec.profile.scale,
        onlyLowRes: nextSpec.onlyLowRes,
      );
      sw.stop();
      if (!decode.isOk) {
        _tryDeleteQuietly(rawInPath);
      }
      return _PreDecodedPage(
        rawInPath: rawInPath,
        decode: decode,
        decodeMs: sw.elapsedMilliseconds,
      );
    }();
    _preDecodedInputs[nextSpec.pageKey] = future;
    unawaited(future.catchError((_) => null));
  }

  Future<void> _discardUnusedPreDecodes() async {
    if (_preDecodedInputs.isEmpty) return;
    final entries = List<Future<_PreDecodedPage?>>.of(_preDecodedInputs.values);
    _preDecodedInputs.clear();
    for (final fut in entries) {
      try {
        final pre = await fut;
        if (pre != null) _tryDeleteQuietly(pre.rawInPath);
      } catch (_) {}
    }
  }

  Future<void> _waitEncodeSlot() async {
    while (_pendingEncodeFutures.length >= _maxConcurrentEncodes) {
      await Future.any(_pendingEncodeFutures);
    }
  }

  Future<void> _drainPendingEncodes() async {
    while (_pendingEncodeFutures.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_pendingEncodeFutures));
    }
  }

  Future<SrPageResult> _computePage(
    SrPageSpec spec,
    SrPriority priority, {
    SrPageSpec? nextHint,
    bool asyncEncode = false,
    void Function(bool ok, String? error)? onAsyncEncodeDone,
  }) async {
    final ephemeralHit = _peekEphemeralFileSync(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.profile.id,
      spec.pageIndex,
    );
    if (ephemeralHit != null && await ephemeralHit.exists()) {
      return SrPageResult(
        status: SrPageOutcomeStatus.cacheHit,
        file: ephemeralHit,
        backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
      );
    }

    final existingFile = diskCache.peekCachedFileSync(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.profile.id,
      spec.pageIndex,
    );
    if (existingFile != null && await existingFile.exists()) {
      return SrPageResult(
        status: SrPageOutcomeStatus.cacheHit,
        file: existingFile,
        backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
      );
    }

    final persistToDisk = _shouldPersistToDisk(spec, priority);
    final cacheFormat = _readerSettings.srCacheFormat;
    late final String targetPath;
    if (persistToDisk) {
      final resolved = await diskCache.resolvePageFilePath(
        spec.comicPathWord,
        spec.chapterUuid,
        spec.profile.id,
        spec.pageIndex,
        extension: cacheFormat.defaultExtension,
      );
      if (resolved == null) {
        return const SrPageResult(
          status: SrPageOutcomeStatus.failed,
          error: '无法定位超分缓存目录',
        );
      }
      targetPath = resolved;

      // 兼容检查 .jpg 与 .webp 磁盘已有文件，避免重复算图。
      for (final ext in <String>[cacheFormat.defaultExtension, 'webp', 'jpg']) {
        final candidatePath = diskCache.pageFilePathSync(
          spec.comicPathWord,
          spec.chapterUuid,
          spec.profile.id,
          spec.pageIndex,
          extension: ext,
        );
        if (candidatePath == null) continue;
        final candidateFile = File(candidatePath);
        if (await candidateFile.exists() && await candidateFile.length() > 0) {
          await diskCache.markPageCached(
            comicPathWord: spec.comicPathWord,
            comicName: spec.comicName,
            chapterUuid: spec.chapterUuid,
            chapterName: spec.chapterName,
            totalPages: spec.totalPages,
            profile: spec.profile,
            pageIndex: spec.pageIndex,
            actualFilePath: candidatePath,
            limitMb: _readerSettings.srCacheLimitMb,
            protectedChapterKeysProvider: () => _protectedChapterScopes,
          );
          return SrPageResult(
            status: SrPageOutcomeStatus.cacheHit,
            file: candidateFile,
            backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
          );
        }
      }
    } else {
      final ephemeralDir = await _resolveEphemeralDir();
      final ephSeq = ++_workSeq;
      targetPath = p.join(
        ephemeralDir.path,
        'eph_${ephSeq}_${spec.pageIndex}.${cacheFormat.defaultExtension}',
      );
    }

    final jobCompleter = Completer<SrPageResult>();
    final doneCompleter = Completer<void>();
    _inFlightPageKey = spec.pageKey;
    _inFlightPriority = priority;
    _inFlightProfileId = spec.profile.id;
    _inFlightCompleter = jobCompleter;
    _inFlightDone = doneCompleter;

    final reqGen = _generation;
    final ephGen = _ephemeralGeneration;
    _restoreBackend.notifyGenerationChanged(reqGen);
    _superResBackend.notifyGenerationChanged(reqGen);

    final seq = ++_workSeq;
    final workDir = await _resolveWorkDir();
    var rawInPath = p.join(workDir.path, 'in_$seq.raw');
    final rawOutPath = p.join(workDir.path, 'out_$seq.raw');
    var rawOutTransferredToAsyncEncoder = false;
    final totalSw = Stopwatch()..start();

    SrPageResult result;
    try {
      // 1. 尝试命中上一页计算期间并行完成的预解码结果；未命中则实时解码。
      SrDecodeResult? decode;
      var decodeMs = 0;
      final preFuture = _preDecodedInputs.remove(spec.pageKey);
      if (preFuture != null) {
        final pre = await preFuture;
        if (pre != null) {
          rawInPath = pre.rawInPath;
          decode = pre.decode;
          decodeMs = pre.decodeMs;
        }
      }
      // 清理无关的旧预解码残留，随后立即异步预解码下一页。
      if (_preDecodedInputs.isNotEmpty &&
          (nextHint == null ||
              !_preDecodedInputs.containsKey(nextHint.pageKey))) {
        unawaited(_discardUnusedPreDecodes());
      }

      if (decode == null) {
        final decodeSw = Stopwatch()..start();
        final srcFile = await _resolveSourceFile(spec);
        if (reqGen != _generation || _disposed) {
          result = const SrPageResult(status: SrPageOutcomeStatus.cancelled);
        } else if (srcFile == null || !await srcFile.exists()) {
          result = const SrPageResult(
            status: SrPageOutcomeStatus.failed,
            error: '原图尚未下载或缓存缺失',
          );
        } else {
          decode = await _codec.decodeToRawFile(
            inputPath: srcFile.path,
            rawOutPath: rawInPath,
            scale: spec.profile.scale,
            onlyLowRes: spec.onlyLowRes,
          );
          decodeSw.stop();
          decodeMs = decodeSw.elapsedMilliseconds;
        }
      }

      if (decode != null) {
        if (reqGen != _generation || _disposed) {
          result = const SrPageResult(status: SrPageOutcomeStatus.cancelled);
        } else if (decode.status == SrDecodeStatus.skippedHighRes ||
            decode.status == SrDecodeStatus.tooSmall) {
          result = const SrPageResult(
            status: SrPageOutcomeStatus.skippedHighRes,
          );
        } else if (decode.status == SrDecodeStatus.tooLarge) {
          result = const SrPageResult(status: SrPageOutcomeStatus.tooLarge);
        } else if (!decode.isOk) {
          result = SrPageResult(
            status: SrPageOutcomeStatus.failed,
            error: decode.error ?? '原图解码失败',
          );
        } else {
          // 首次冷启动 AI 超分引擎（Vulkan 实例与管线编译峰值内存最高）时跳过并行预解码，
          // 避免与 Bitmap/DirectByteBuffer 叠加引发低内存强杀；引擎温热后恢复流水线重叠预解码。
          final isColdFirstAiInit =
              spec.profile.isAiNcnn && activeAiBackendName == null;
          if (!isColdFirstAiInit &&
              nextHint != null &&
              nextHint.pageKey != spec.pageKey) {
            _schedulePreDecode(nextHint);
          }

          final runOutcome = await _runNativeInferenceAndEncode(
            spec: spec,
            priority: priority,
            rawInPath: rawInPath,
            rawOutPath: rawOutPath,
            targetPath: targetPath,
            persistToDisk: persistToDisk,
            ephemeralGen: ephGen,
            cacheFormat: cacheFormat,
            srcWidth: decode.width,
            srcHeight: decode.height,
            decodeMs: decodeMs,
            reqGen: reqGen,
            totalStopwatch: totalSw,
            asyncEncode: asyncEncode,
            onAsyncEncodeDone: onAsyncEncodeDone,
          );
          result = runOutcome.result;
          rawOutTransferredToAsyncEncoder = runOutcome.asyncEncodeHandedOff;
        }
      } else {
        // 已在上方被置为 cancelled / failed
        result = reqGen != _generation || _disposed
            ? const SrPageResult(status: SrPageOutcomeStatus.cancelled)
            : const SrPageResult(
                status: SrPageOutcomeStatus.failed,
                error: '原图尚未下载或缓存缺失',
              );
      }
    } on ReaderRestoreCancelledException {
      result = const SrPageResult(status: SrPageOutcomeStatus.cancelled);
    } on ReaderRestoreUnavailableException catch (e) {
      result = SrPageResult(
        status: SrPageOutcomeStatus.unavailable,
        error: e.message,
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'sr_queue.compute_page',
        ),
      );
      result = SrPageResult(
        status: SrPageOutcomeStatus.failed,
        error: '$error',
      );
    } finally {
      _tryDeleteQuietly(rawInPath);
      if (!rawOutTransferredToAsyncEncoder) {
        _tryDeleteQuietly(rawOutPath);
      }
      _settleCancelTimer?.cancel();
      _settleCancelTimer = null;
      _inFlightPageKey = null;
      _inFlightPriority = null;
      _inFlightProfileId = null;
      _inFlightCompleter = null;
      _inFlightDone = null;
    }

    if (!jobCompleter.isCompleted) {
      jobCompleter.complete(result);
    }
    if (!doneCompleter.isCompleted) {
      doneCompleter.complete();
    }
    return result;
  }

  Future<({SrPageResult result, bool asyncEncodeHandedOff})>
  _runNativeInferenceAndEncode({
    required SrPageSpec spec,
    required SrPriority priority,
    required String rawInPath,
    required String rawOutPath,
    required String targetPath,
    required bool persistToDisk,
    required int ephemeralGen,
    required SrCacheFormat cacheFormat,
    required int srcWidth,
    required int srcHeight,
    required int decodeMs,
    required int reqGen,
    required Stopwatch totalStopwatch,
    required bool asyncEncode,
    void Function(bool ok, String? error)? onAsyncEncodeDone,
  }) async {
    late int outW;
    late int outH;
    String? backendName;
    bool? outputHasAlpha;
    var actualTileSize = 0;

    final perfMode = _readerSettings.srPerformanceMode;
    final gpuSw = Stopwatch()..start();

    if (spec.profile.isAiNcnn) {
      final unavailable = _superResBackend.unavailableReason;
      if (unavailable != null) {
        return (
          result: SrPageResult(
            status: SrPageOutcomeStatus.unavailable,
            error: unavailable,
          ),
          asyncEncodeHandedOff: false,
        );
      }
      final modelId = spec.profile.aiModelId ?? '';
      final installed = await _modelResolver(modelId);
      if (installed == null) {
        return (
          result: const SrPageResult(
            status: SrPageOutcomeStatus.unavailable,
            error: 'AI 超分模型未安装或已被移除',
          ),
          asyncEncodeHandedOff: false,
        );
      }
      if (reqGen != _generation) {
        return (
          result: const SrPageResult(status: SrPageOutcomeStatus.cancelled),
          asyncEncodeHandedOff: false,
        );
      }
      // 阅读器前台打开时，P1 预热与 P2 后台顺延队列收紧单块 Tile 上限以压低触屏首帧 GPU 尾延迟；
      // 退出阅读器后的后台离线批处理自动恢复完整性能档 Tile 吞吐。
      final interactiveBackground =
          priority != SrPriority.p0Foreground &&
          _activeReadingChapterScopes.isNotEmpty;
      final requestedTile = interactiveBackground
          ? (perfMode == SrPerformanceMode.ultra ? 192 : 160)
          : perfMode.maxNcnnTileSize;
      SrDiagnostics.instance.markNativeStageStarted(
        stage: 'ncnn_upscale',
        profileName: spec.profile.displayName,
        backendName: activeAiBackendName ?? 'ncnn',
        width: srcWidth,
        height: srcHeight,
        tileSize: requestedTile,
      );
      final backend = _superResBackend;
      if (backend is ReaderSuperResFileBackend) {
        final out = await backend.upscaleRawFile(
          model: installed,
          rawInPath: rawInPath,
          rawOutPath: rawOutPath,
          width: srcWidth,
          height: srcHeight,
          requestGeneration: reqGen,
          tileSize: requestedTile,
        );
        outW = out.width;
        outH = out.height;
        backendName = out.backendName;
        outputHasAlpha = out.hasAlpha;
        actualTileSize = out.tileSize > 0 ? out.tileSize : requestedTile;
        SrDiagnostics.instance.updateEngineMetadata(
          backendName: out.backendName,
          tileSize: actualTileSize,
          heapBudgetMb: out.heapBudgetMb,
        );
      } else {
        final srcBytes = await File(rawInPath).readAsBytes();
        _tryDeleteQuietly(rawInPath);
        final out = await backend.upscaleRgba(
          model: installed,
          srcRgba: srcBytes,
          width: srcWidth,
          height: srcHeight,
          requestGeneration: reqGen,
        );
        outW = out.width;
        outH = out.height;
        backendName = out.backendName;
        actualTileSize = requestedTile;
        await File(rawOutPath).writeAsBytes(out.rgba);
      }
      SrDiagnostics.instance.markNativeStageCompleted(
        stage: 'ncnn_upscale',
        profileName: spec.profile.displayName,
        backendName: backendName,
        width: srcWidth,
        height: srcHeight,
        tileSize: actualTileSize,
      );
    } else {
      final unavailable = _restoreBackend.unavailableReason;
      if (unavailable != null) {
        return (
          result: SrPageResult(
            status: SrPageOutcomeStatus.unavailable,
            error: unavailable,
          ),
          asyncEncodeHandedOff: false,
        );
      }
      final selection = spec.profile.restoreSelection;
      if (selection == null || !selection.isActive) {
        return (
          result: const SrPageResult(status: SrPageOutcomeStatus.cancelled),
          asyncEncodeHandedOff: false,
        );
      }
      final packBytes = _packCache[selection.assetPath] ??= await _packLoader(
        selection.assetPath,
      );
      if (reqGen != _generation) {
        return (
          result: const SrPageResult(status: SrPageOutcomeStatus.cancelled),
          asyncEncodeHandedOff: false,
        );
      }
      final requestedTile = perfMode.maxRestoreTileSize;
      SrDiagnostics.instance.markNativeStageStarted(
        stage: 'vulkan_restore',
        profileName: spec.profile.displayName,
        backendName: 'Vulkan',
        width: srcWidth,
        height: srcHeight,
        tileSize: requestedTile,
      );
      final backend = _restoreBackend;
      if (backend is ReaderRestoreFileBackend) {
        final out = await backend.processRawFile(
          modelId: selection.modelId,
          packBytes: packBytes,
          rawInPath: rawInPath,
          rawOutPath: rawOutPath,
          width: srcWidth,
          height: srcHeight,
          requestGeneration: reqGen,
          tileSize: requestedTile,
        );
        outW = out.width;
        outH = out.height;
        backendName = out.backendName;
        actualTileSize = requestedTile;
      } else {
        final srcBytes = await File(rawInPath).readAsBytes();
        _tryDeleteQuietly(rawInPath);
        final outRgba = await backend.processRgba(
          modelId: selection.modelId,
          packBytes: packBytes,
          srcRgba: srcBytes,
          width: srcWidth,
          height: srcHeight,
          requestGeneration: reqGen,
        );
        outW = srcWidth * selection.scale;
        outH = srcHeight * selection.scale;
        backendName = 'Vulkan';
        actualTileSize = requestedTile;
        await File(rawOutPath).writeAsBytes(outRgba);
      }
      SrDiagnostics.instance.markNativeStageCompleted(
        stage: 'vulkan_restore',
        profileName: spec.profile.displayName,
        backendName: backendName,
        width: srcWidth,
        height: srcHeight,
        tileSize: actualTileSize,
      );
    }

    gpuSw.stop();
    final gpuMs = gpuSw.elapsedMilliseconds;

    if (reqGen != _generation || _disposed || _cacheLockDepth > 0) {
      return (
        result: const SrPageResult(status: SrPageOutcomeStatus.cancelled),
        asyncEncodeHandedOff: false,
      );
    }

    // 4. 编码落盘：前台 P0 同步等待以便立刻渲染；P1 预热与 P2 后台批处理走异步并发编码，
    //    让 GPU 零空等直接推进下一页。
    Future<
      ({
        bool ok,
        String? actualPath,
        String format,
        int encodeMs,
        String? error,
      })
    >
    performEncodeAndCommit() async {
      final encodeSw = Stopwatch()..start();
      final encode = await _codec.encodeRawFile(
        rawInPath: rawOutPath,
        outputPath: targetPath,
        width: outW,
        height: outH,
        format: cacheFormat.nativeCodecFormat,
        quality: cacheFormat.defaultQuality,
        knownOpaque: outputHasAlpha == null ? null : !outputHasAlpha,
      );
      encodeSw.stop();
      final encodeMs = encodeSw.elapsedMilliseconds;
      if (!encode.ok) {
        SrDiagnostics.instance.recordPage(
          SrPageTimingRecord(
            at: DateTime.now(),
            comicName: spec.comicName,
            chapterName: spec.chapterName,
            pageIndex: spec.pageIndex,
            profileName: spec.profile.displayName,
            backendName: backendName ?? '',
            inputWidth: srcWidth,
            inputHeight: srcHeight,
            outputWidth: outW,
            outputHeight: outH,
            tileSize: actualTileSize,
            cacheFormat: encode.format,
            decodeMs: decodeMs,
            gpuMs: gpuMs,
            encodeMs: encodeMs,
            totalMs: decodeMs + gpuMs + encodeMs,
            status: 'error',
            error: encode.error,
          ),
        );
        return (
          ok: false,
          actualPath: null,
          format: encode.format,
          encodeMs: encodeMs,
          error: encode.error,
        );
      }
      final writtenPath = encode.outputPath ?? targetPath;
      if (persistToDisk) {
        if (!_disposed && _cacheLockDepth == 0) {
          await diskCache.markPageCached(
            comicPathWord: spec.comicPathWord,
            comicName: spec.comicName,
            chapterUuid: spec.chapterUuid,
            chapterName: spec.chapterName,
            totalPages: spec.totalPages,
            profile: spec.profile,
            pageIndex: spec.pageIndex,
            actualFilePath: writtenPath,
            limitMb: _readerSettings.srCacheLimitMb,
            protectedChapterKeysProvider: () => _protectedChapterScopes,
          );
        }
      } else {
        if (!_disposed &&
            _cacheLockDepth == 0 &&
            ephemeralGen == _ephemeralGeneration) {
          _storeEphemeralFile(spec, File(writtenPath));
        } else {
          _tryDeleteQuietly(writtenPath);
        }
      }
      SrDiagnostics.instance.recordPage(
        SrPageTimingRecord(
          at: DateTime.now(),
          comicName: spec.comicName,
          chapterName: spec.chapterName,
          pageIndex: spec.pageIndex,
          profileName: spec.profile.displayName,
          backendName: backendName ?? '',
          inputWidth: srcWidth,
          inputHeight: srcHeight,
          outputWidth: outW,
          outputHeight: outH,
          tileSize: actualTileSize,
          cacheFormat: encode.format,
          decodeMs: decodeMs,
          gpuMs: gpuMs,
          encodeMs: encodeMs,
          totalMs: decodeMs + gpuMs + encodeMs,
          status: 'ok',
        ),
      );
      return (
        ok: true,
        actualPath: writtenPath,
        format: encode.format,
        encodeMs: encodeMs,
        error: null,
      );
    }

    if (asyncEncode && _inFlightPriority != SrPriority.p0Foreground) {
      await _waitEncodeSlot();
      _encodingPageKeys.add(spec.pageKey);
      late final Future<void> taskFuture;
      taskFuture = () async {
        try {
          final outcome = await performEncodeAndCommit();
          onAsyncEncodeDone?.call(outcome.ok, outcome.error);
        } catch (e) {
          onAsyncEncodeDone?.call(false, '$e');
        } finally {
          _tryDeleteQuietly(rawOutPath);
          _encodingPageKeys.remove(spec.pageKey);
          _pendingEncodeFutures.remove(taskFuture);
          if (identical(_pendingEncodesByPageKey[spec.pageKey], taskFuture)) {
            unawaited(_pendingEncodesByPageKey.remove(spec.pageKey));
          }
        }
      }();
      _pendingEncodeFutures.add(taskFuture);
      _pendingEncodesByPageKey[spec.pageKey] = taskFuture;
      totalStopwatch.stop();
      return (
        result: SrPageResult(
          status: SrPageOutcomeStatus.computed,
          file: File(targetPath),
          elapsedMs: totalStopwatch.elapsedMilliseconds,
          backendName: backendName,
        ),
        asyncEncodeHandedOff: true,
      );
    }

    final encOutcome = await performEncodeAndCommit();
    if (!encOutcome.ok) {
      return (
        result: SrPageResult(
          status: SrPageOutcomeStatus.failed,
          error: encOutcome.error ?? '超分图编码落盘失败',
        ),
        asyncEncodeHandedOff: false,
      );
    }
    totalStopwatch.stop();
    return (
      result: SrPageResult(
        status: SrPageOutcomeStatus.computed,
        file: File(encOutcome.actualPath ?? targetPath),
        elapsedMs: totalStopwatch.elapsedMilliseconds,
        backendName: backendName,
      ),
      asyncEncodeHandedOff: false,
    );
  }

  Future<File?> _resolveSourceFile(SrPageSpec spec) async {
    if (_sourceFileResolver != null) {
      return _sourceFileResolver(spec);
    }
    if (spec.isDownloaded) {
      final file = File(spec.imageSource);
      return await file.exists() ? file : null;
    }
    if (spec.imageSource.isEmpty) return null;
    try {
      final cache = SharedReaderImageCache.obtain(
        timeoutSeconds: _readerSettings.imageLoadTimeout,
      );
      return await cache.getSingleFile(spec.imageSource);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_queue.resolve_source_file',
        ),
      );
      return null;
    }
  }

  Future<Directory> _resolveWorkDir() async {
    final cached = _cachedWorkDir;
    if (cached != null) {
      if (!await cached.exists()) {
        await cached.create(recursive: true);
      }
      return cached;
    }
    if (_workDirOverride != null) {
      if (!await _workDirOverride.exists()) {
        await _workDirOverride.create(recursive: true);
      }
      _cachedWorkDir = _workDirOverride;
      return _workDirOverride;
    }
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, _workDirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cachedWorkDir = dir;
    return dir;
  }

  Future<Directory> _resolveEphemeralDir() async {
    final workDir = await _resolveWorkDir();
    final dir = Directory(p.join(workDir.path, _ephemeralDirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _sweepEphemeralDir(int capturedGen) async {
    try {
      if (capturedGen != _ephemeralGeneration) return;
      final workDir = await _resolveWorkDir();
      if (capturedGen != _ephemeralGeneration) return;
      final dir = Directory(p.join(workDir.path, _ephemeralDirName));
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (capturedGen != _ephemeralGeneration) return;
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _sweepOrphanWorkFiles() async {
    try {
      final dir = await _resolveWorkDir();
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  static void _tryDeleteQuietly(String path) {
    unawaited(() async {
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }());
  }

  /// 当前受 LRU 保护的章节作用域集合（在读、在队，以及用户开启保护后的全部已下载/已导入离线章节）。
  Set<String> get protectedChapterKeys => _protectedChapterScopes;

  Set<String> get _protectedChapterScopes => <String>{
    ..._activeReadingChapterScopes,
    for (final task in _p2Tasks)
      if (task.isRunnable || task.status == SrChapterTaskStatus.waitingDownload)
        task.chapterScopeKey,
    if (_readerSettings.srProtectDownloadedCache)
      ..._downloadManager.allDownloadedChapterScopeKeys(),
  };

  /// 供 `CacheManagementPage` 与导入服务清理/修改超分缓存前串行化加锁，防止在途任务写回脏文件。
  Future<T> runWithCacheLock<T>(Future<T> Function() action) async {
    _cacheLockDepth++;
    try {
      if (_inFlightPageKey != null) {
        _bumpGeneration();
        await _inFlightDone?.future.timeout(
          const Duration(seconds: 8),
          onTimeout: () {},
        );
      }
      await _discardUnusedPreDecodes();
      await _drainPendingEncodes();
      return await action();
    } finally {
      _cacheLockDepth = (_cacheLockDepth - 1).clamp(0, 999);
      if (_cacheLockDepth == 0) {
        _schedulePump();
      }
    }
  }

  /// 应用退后台/恢复时的 GPU 生命周期管理：
  /// - 有活跃 P2 后台超分或等待下载衔接时保持引擎全速运行；
  /// - 空闲切后台只修剪临时显存池（不频繁销毁重建 Vulkan 设备，彻底避免重启驱动崩溃）；
  /// - 仅在系统内存紧张 [onMemoryPressure] 或删除模型时释放全部原生句柄。
  Future<void> onAppLifecycleChanged(AppLifecycleState state) async {
    if (_disposed) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      setUiInteractionActive(false);
      clearForegroundQueue();
      if (!hasActiveBackgroundWork) {
        await _trimIdleMemory();
      }
    } else if (state == AppLifecycleState.resumed) {
      await _refreshBatteryGuard(force: true);
      _schedulePump();
    }
  }

  /// 系统发出内存告警时安全回收闲置 GPU 资源；阅读会话或前台队列活跃期间绝不销毁重建原生设备。
  Future<void> onMemoryPressure() async {
    if (_disposed) return;
    if (!hasActiveBackgroundWork &&
        _inFlightPageKey == null &&
        _activeReadingChapterScopes.isEmpty &&
        _p0Queue.isEmpty &&
        _p1Queue.isEmpty) {
      await releaseIdleResources();
    } else {
      await _trimIdleMemory();
    }
  }

  Future<void> _trimIdleMemory() async {
    await _discardUnusedPreDecodes();
    await _drainPendingEncodes();
    final backend = _superResBackend;
    if (backend is NcnnSuperResBackend) {
      backend.trimMemory();
    }
  }

  /// 删除已安装 AI 模型时中断对应在途/排队任务并释放 ncnn 引擎句柄。
  Future<void> onModelDeleted(String modelId) async {
    final targetProfileId = 'ncnn_$modelId';
    var changed = false;
    for (final task in _p2Tasks) {
      if (task.profile.id == targetProfileId && !task.isFinished) {
        task.status = SrChapterTaskStatus.failed;
        task.lastError = '所选 AI 模型已被删除';
        task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
        changed = true;
      }
    }
    if (_inFlightProfileId == targetProfileId) {
      _bumpGeneration();
      await _inFlightDone?.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () {},
      );
    }
    await _superResBackend.releaseResources();
    if (changed) {
      _notifyAndPersist(immediate: true);
    }
  }

  Future<void> releaseIdleResources() async {
    await _discardUnusedPreDecodes();
    await _drainPendingEncodes();
    if (_inFlightPageKey != null) return;
    await _restoreBackend.releaseGpuResources();
    if (_inFlightPageKey != null) return;
    await _superResBackend.releaseResources();
  }

  @override
  Future<void> dispose() async {
    await _flushPersistQueue();
    setUiInteractionActive(false);
    _disposed = true;
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = null;
    _uiInteractionSafetyTimer?.cancel();
    _uiInteractionSafetyTimer = null;
    final idle = _uiIdleCompleter;
    _uiIdleCompleter = null;
    if (idle != null && !idle.isCompleted) {
      idle.complete();
    }
    clearForegroundQueue();
    _downloadManager.removeListener(_onDownloadManagerChanged);
    _readerSettings.removeListener(_onReaderSettingsChanged);
    await _batterySub?.cancel();
    _batterySub = null;
    _bumpGeneration();
    await _discardUnusedPreDecodes();
    await _drainPendingEncodes();
    clearEphemeralCache();
    ephemeralRevision.dispose();
    uiInteractionActive.dispose();
    await _restoreBackend.dispose();
    await _superResBackend.dispose();
    super.dispose();
  }
}
