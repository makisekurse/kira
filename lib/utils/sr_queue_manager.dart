import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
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
import 'sr_disk_cache.dart';
import 'sr_image_codec.dart';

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

/// 全局单例「三档优先级 + 在途复用」单通道超分调度器。
///
/// 统一托管 L2 Vulkan（1×/2×）与 L3 ncnn AI（2×）推理引擎，脱离 `ReaderPage`
/// 生命周期；单通道串行消除 GPU 并发争抢与 OOM，并通过 P0/P1/P2 三档调度与
/// 持久化结构化 WebP 缓存实现无感首帧直出与后台多话续算。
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
  CacheManager? _sharedImageCache;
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

  /// 是否存在活跃或排队的 P2 后台超分工作（用于 Android 前台服务保活与后台 GPU 保活）。
  bool get hasActiveBackgroundWork {
    if (_globalPaused || _guardPauseReason != SrGuardPauseReason.none) {
      return false;
    }
    return _p2Tasks.any((t) => t.isRunnable);
  }

  /// 供 Android 前台服务展示的超分进度文案（无活跃 P2 时返回 `null`）。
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

  /// 标记当前阅读器正在阅读的章节范围，LRU 淘汰时绝对保护不删。
  void setActiveReadingChapters(Iterable<String> chapterScopeKeys) {
    _activeReadingChapterScopes
      ..clear()
      ..addAll(chapterScopeKeys);
  }

  /// 同步检查该页是否已在磁盘 WebP 缓存命中（0ms 首帧直出入口）。
  File? peekCachedPageSync(
    String comicPathWord,
    String chapterUuid,
    String profileId,
    int pageIndex,
  ) => diskCache.peekCachedFileSync(
    comicPathWord,
    chapterUuid,
    profileId,
    pageIndex,
  );

  /// P0：前台当前观看页请求。
  ///
  /// - 磁盘已命中 → 立即返回 `cacheHit`；
  /// - 该页正在计算中（无论原本是 P0/P1/P2）→ **在途去重复用**，直接 await 同一结果，绝不杀掉重算；
  /// - 正在算 P2 批量页 → 立即打断 P2 让出 GPU；
  /// - 正在算另一页 P0/P1 → 延迟 [_cancelSettleDelay]（默认 200ms）确认停稳后再取消旧任务。
  Future<SrPageResult> requestForegroundPage(SrPageSpec spec) async {
    await init();
    if (_disposed) {
      return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
    }

    final cached = diskCache.peekCachedFileSync(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.profile.id,
      spec.pageIndex,
    );
    if (cached != null && await cached.exists()) {
      return SrPageResult(
        status: SrPageOutcomeStatus.cacheHit,
        file: cached,
        backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
      );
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
    // 新请求的当前页放队首；保留最多 3 个 P0（兼容双页跨页与短时切页）。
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
    };

    final ordered = <_QueuedPageJob>[];
    for (final spec in specs) {
      if (diskCache.hasCachedPageSync(
        spec.comicPathWord,
        spec.chapterUuid,
        spec.profile.id,
        spec.pageIndex,
      )) {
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

  /// 退出阅读器或关闭画质增强时清空前台 P0/P1 队列，不影响后台 P2 任务。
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
  }

  void _handleForegroundPreemption(String targetPageKey) {
    if (_inFlightPageKey == null || _inFlightPageKey == targetPageKey) return;
    if (_inFlightPriority == SrPriority.p2Batch) {
      // P0 绝对优先于 P2：立刻打断后台批处理页面并让出 GPU。
      _settleCancelTimer?.cancel();
      _settleCancelTimer = null;
      _bumpGeneration();
      return;
    }
    // 正在算另一页 P0/P1：停稳 settleDelay 后若仍未完成再取消，避免快速滑页把快算完的页白白杀掉。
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

  void _schedulePump() {
    if (_pumping || _disposed || _cacheLockDepth > 0) return;
    unawaited(_pumpLoop());
  }

  Future<void> _pumpLoop() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (!_disposed && _cacheLockDepth == 0) {
        if (_p0Queue.isNotEmpty) {
          final job = _p0Queue.removeAt(0);
          await _runQueuedJob(job, SrPriority.p0Foreground);
          continue;
        }
        if (_p1Queue.isNotEmpty) {
          final job = _p1Queue.removeAt(0);
          await _runQueuedJob(job, SrPriority.p1Prefetch);
          continue;
        }
        final nextP2 = await _pickNextRunnableP2Task();
        if (nextP2 != null) {
          await _runOneP2Step(nextP2);
          continue;
        }
        break;
      }
    } finally {
      _pumping = false;
      if (!_disposed &&
          _cacheLockDepth == 0 &&
          (_p0Queue.isNotEmpty || _p1Queue.isNotEmpty)) {
        _schedulePump();
      }
    }
  }

  Future<void> _runQueuedJob(_QueuedPageJob job, SrPriority priority) async {
    final result = await _computePage(job.spec, priority);
    if (!job.completer.isCompleted) {
      job.completer.complete(result);
    }
  }

  Future<SrPageResult> _computePage(
    SrPageSpec spec,
    SrPriority priority,
  ) async {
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

    final targetPath = await diskCache.resolvePageFilePath(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.profile.id,
      spec.pageIndex,
    );
    if (targetPath == null) {
      return const SrPageResult(
        status: SrPageOutcomeStatus.failed,
        error: '无法定位超分缓存目录',
      );
    }
    final targetFile = File(targetPath);
    if (await targetFile.exists() && await targetFile.length() > 0) {
      await diskCache.markPageCached(
        comicPathWord: spec.comicPathWord,
        comicName: spec.comicName,
        chapterUuid: spec.chapterUuid,
        chapterName: spec.chapterName,
        totalPages: spec.totalPages,
        profile: spec.profile,
        pageIndex: spec.pageIndex,
        limitMb: _readerSettings.srCacheLimitMb,
        protectedChapterKeys: _protectedChapterScopes,
      );
      return SrPageResult(
        status: SrPageOutcomeStatus.cacheHit,
        file: targetFile,
        backendName: spec.profile.isAiNcnn ? activeAiBackendName : null,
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
    _restoreBackend.notifyGenerationChanged(reqGen);
    _superResBackend.notifyGenerationChanged(reqGen);

    final seq = ++_workSeq;
    final workDir = await _resolveWorkDir();
    final rawInPath = p.join(workDir.path, 'in_$seq.raw');
    final rawOutPath = p.join(workDir.path, 'out_$seq.raw');
    final sw = Stopwatch()..start();

    SrPageResult result;
    try {
      // 1. 解析磁盘原图（离线直接读本地文件，在线复用 readerImageCache）。
      final srcFile = await _resolveSourceFile(spec);
      if (reqGen != _generation || _disposed) {
        result = const SrPageResult(status: SrPageOutcomeStatus.cancelled);
      } else if (srcFile == null || !await srcFile.exists()) {
        result = const SrPageResult(
          status: SrPageOutcomeStatus.failed,
          error: '原图尚未下载或缓存缺失',
        );
      } else {
        // 2. 离屏解码至临时 raw RGBA（带低清门槛与像素安全上限检查）。
        final decode = await _codec.decodeToRawFile(
          inputPath: srcFile.path,
          rawOutPath: rawInPath,
          scale: spec.profile.scale,
          onlyLowRes: spec.onlyLowRes,
        );
        if (reqGen != _generation || _disposed) {
          result = const SrPageResult(status: SrPageOutcomeStatus.cancelled);
        } else if (decode.status == SrDecodeStatus.skippedHighRes) {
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
          // 3. 执行原生 L3 ncnn 或 L2 Vulkan 推理（Worker 直接读写 raw 文件）。
          result = await _runNativeInferenceAndEncode(
            spec: spec,
            rawInPath: rawInPath,
            rawOutPath: rawOutPath,
            targetPath: targetPath,
            srcWidth: decode.width,
            srcHeight: decode.height,
            reqGen: reqGen,
            stopwatch: sw,
          );
        }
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
      _tryDeleteQuietly(rawOutPath);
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

  Future<SrPageResult> _runNativeInferenceAndEncode({
    required SrPageSpec spec,
    required String rawInPath,
    required String rawOutPath,
    required String targetPath,
    required int srcWidth,
    required int srcHeight,
    required int reqGen,
    required Stopwatch stopwatch,
  }) async {
    late int outW;
    late int outH;
    String? backendName;

    if (spec.profile.isAiNcnn) {
      final unavailable = _superResBackend.unavailableReason;
      if (unavailable != null) {
        return SrPageResult(
          status: SrPageOutcomeStatus.unavailable,
          error: unavailable,
        );
      }
      final modelId = spec.profile.aiModelId ?? '';
      final installed = await _modelResolver(modelId);
      if (installed == null) {
        return const SrPageResult(
          status: SrPageOutcomeStatus.unavailable,
          error: 'AI 超分模型未安装或已被移除',
        );
      }
      if (reqGen != _generation) {
        return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
      }
      final backend = _superResBackend;
      if (backend is ReaderSuperResFileBackend) {
        final out = await backend.upscaleRawFile(
          model: installed,
          rawInPath: rawInPath,
          rawOutPath: rawOutPath,
          width: srcWidth,
          height: srcHeight,
          requestGeneration: reqGen,
        );
        outW = out.width;
        outH = out.height;
        backendName = out.backendName;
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
        await File(rawOutPath).writeAsBytes(out.rgba);
      }
    } else {
      final unavailable = _restoreBackend.unavailableReason;
      if (unavailable != null) {
        return SrPageResult(
          status: SrPageOutcomeStatus.unavailable,
          error: unavailable,
        );
      }
      final selection = spec.profile.restoreSelection;
      if (selection == null || !selection.isActive) {
        return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
      }
      final packBytes = _packCache[selection.assetPath] ??= await _packLoader(
        selection.assetPath,
      );
      if (reqGen != _generation) {
        return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
      }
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
        );
        outW = out.width;
        outH = out.height;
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
        await File(rawOutPath).writeAsBytes(outRgba);
      }
    }

    if (reqGen != _generation || _disposed) {
      return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
    }

    // 4. 离屏原生 WebP 原子编码落盘（严禁写回已取消或被缓存清理锁拦截的任务）。
    if (_cacheLockDepth > 0) {
      return const SrPageResult(status: SrPageOutcomeStatus.cancelled);
    }
    final encode = await _codec.encodeRawFileToWebp(
      rawInPath: rawOutPath,
      outputPath: targetPath,
      width: outW,
      height: outH,
    );
    if (!encode.ok) {
      return SrPageResult(
        status: SrPageOutcomeStatus.failed,
        error: encode.error ?? 'WebP 编码落盘失败',
      );
    }

    stopwatch.stop();
    await diskCache.markPageCached(
      comicPathWord: spec.comicPathWord,
      comicName: spec.comicName,
      chapterUuid: spec.chapterUuid,
      chapterName: spec.chapterName,
      totalPages: spec.totalPages,
      profile: spec.profile,
      pageIndex: spec.pageIndex,
      limitMb: _readerSettings.srCacheLimitMb,
      protectedChapterKeys: _protectedChapterScopes,
    );
    return SrPageResult(
      status: SrPageOutcomeStatus.computed,
      file: File(targetPath),
      elapsedMs: stopwatch.elapsedMilliseconds,
      backendName: backendName,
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
      final cache = _sharedImageCache ??= CacheManager(
        Config('readerImageCache'),
      );
      return await cache.getSingleFile(spec.imageSource);
    } catch (_) {
      return null;
    }
  }

  Future<Directory> _resolveWorkDir() async {
    if (_workDirOverride != null) {
      if (!await _workDirOverride.exists()) {
        await _workDirOverride.create(recursive: true);
      }
      return _workDirOverride;
    }
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, _workDirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> _sweepOrphanWorkFiles() async {
    try {
      final dir = await _resolveWorkDir();
      if (!await dir.exists()) return;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static void _tryDeleteQuietly(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// 当前受 LRU 保护的章节作用域集合（正在阅读或仍在排队/下载中的章节）。
  Set<String> get protectedChapterKeys => _protectedChapterScopes;

  Set<String> get _protectedChapterScopes => <String>{
    ..._activeReadingChapterScopes,
    for (final task in _p2Tasks)
      if (task.isRunnable || task.status == SrChapterTaskStatus.waitingDownload)
        task.chapterScopeKey,
  };

  /// 供 `CacheManagementPage` 清理超分缓存前串行化加锁，防止在途任务写回脏文件。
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
      return await action();
    } finally {
      _cacheLockDepth = (_cacheLockDepth - 1).clamp(0, 999);
      if (_cacheLockDepth == 0) {
        _schedulePump();
      }
    }
  }

  /// 应用退后台/恢复时的 GPU 生命周期管理：有活跃 P2 后台超分时保持存活，否则及时释放。
  Future<void> onAppLifecycleChanged(AppLifecycleState state) async {
    if (_disposed) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      clearForegroundQueue();
      if (!hasActiveBackgroundWork) {
        await releaseIdleResources();
      }
    } else if (state == AppLifecycleState.resumed) {
      await _refreshBatteryGuard(force: true);
      _schedulePump();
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
      _notifyAndPersist();
    }
  }

  Future<void> releaseIdleResources() async {
    if (_inFlightPageKey != null) return;
    await _restoreBackend.releaseGpuResources();
    await _superResBackend.releaseResources();
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    clearForegroundQueue();
    _downloadManager.removeListener(_onDownloadManagerChanged);
    _readerSettings.removeListener(_onReaderSettingsChanged);
    await _batterySub?.cancel();
    _batterySub = null;
    _bumpGeneration();
    await _restoreBackend.dispose();
    await _superResBackend.dispose();
    super.dispose();
  }
}
