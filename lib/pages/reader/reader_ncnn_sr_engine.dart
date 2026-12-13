import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import 'native_image_worker.dart';
import 'reader_restore_engine.dart';
import 'reader_sr_model_manager.dart';

/// 2× 超分安全预算：输入不超过 3.5 MP，输出不超过 12 MP、单边不超过 16384。
const int kReaderUpscaleMaxInputPixels = 3500000;
const int kReaderUpscaleMaxOutputPixels = 12 * 1024 * 1024;

/// 「仅对低清图启用 2×」短边阈值：短边 >= 1200px 视为已高清并跳过超分。
const int kReaderSrLowResShortEdgeThreshold = 1200;

/// 已超分图像内存 LRU 缓存上限：最多保留 3 张输出，总计不超过 96 MiB RGBA8。
const int kReaderSrMaxCachedOutputs = 3;
const int kReaderSrMaxCacheBytes = 96 * 1024 * 1024;

bool isUpscaleImageSizeAllowed(int width, int height, {int scale = 2}) {
  if (width < 16 || height < 16 || scale < 1 || scale > 4) return false;
  final outW = width * scale;
  final outH = height * scale;
  if (outW > kReaderRestoreMaxDimension || outH > kReaderRestoreMaxDimension) {
    return false;
  }
  if (width * height > kReaderUpscaleMaxInputPixels) return false;
  if (outW * outH > kReaderUpscaleMaxOutputPixels) return false;
  return true;
}

bool isLowResForUpscale(int width, int height) =>
    math.min(width, height) < kReaderSrLowResShortEdgeThreshold;

class ReaderSuperResRawOutput {
  final Uint8List rgba;
  final int width;
  final int height;
  final String backendName;

  const ReaderSuperResRawOutput({
    required this.rgba,
    required this.width,
    required this.height,
    required this.backendName,
  });
}

class ReaderSuperResFileOutput {
  final int width;
  final int height;
  final String backendName;
  final int tileSize;
  final int heapBudgetMb;
  final bool? hasAlpha;

  const ReaderSuperResFileOutput({
    required this.width,
    required this.height,
    required this.backendName,
    this.tileSize = 0,
    this.heapBudgetMb = 0,
    this.hasAlpha,
  });
}

class ReaderSuperResOutput {
  final ui.Image image;
  final int elapsedMs;
  final bool cacheHit;
  final String backendName;

  const ReaderSuperResOutput({
    required this.image,
    required this.elapsedMs,
    required this.cacheHit,
    required this.backendName,
  });
}

/// 底层 ncnn 超分计算后端抽象（生产走 Android `libkira_ncnn_sr.so`，测试可注入替身）。
abstract interface class ReaderSuperResBackend {
  String? get unavailableReason;
  String? get activeBackendName;

  Future<ReaderSuperResRawOutput> upscaleRgba({
    required InstalledSrModel model,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
  });

  void notifyGenerationChanged(int generation);

  /// 通知引擎 UI 正处于翻页/滑动交互期：原生 ncnn 在 Tile 边界暂停提交新 GPU 任务，不取消进度。
  void setUiBusy(bool busy);

  Future<void> releaseResources();

  Future<void> dispose();
}

/// 支持在 Worker Isolate 内直接读写原始 RGBA 临时文件的后端接口（零像素数据经过 UI 线程）。
abstract interface class ReaderSuperResFileBackend
    implements ReaderSuperResBackend {
  Future<ReaderSuperResFileOutput> upscaleRawFile({
    required InstalledSrModel model,
    required String rawInPath,
    required String rawOutPath,
    required int width,
    required int height,
    required int requestGeneration,
    int tileSize = 0,
    bool deleteRawInAfter = true,
  });
}

// ── Native C ABI FFI 签名 ──────────────────────────────────────────────

typedef _NcnnCreateNative =
    ffi.Pointer<ffi.Void> Function(
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
    );
typedef _NcnnCreateDart =
    ffi.Pointer<ffi.Void> Function(
      int,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      int,
    );
typedef _NcnnIntQueryNative = ffi.Int32 Function(ffi.Pointer<ffi.Void>);
typedef _NcnnIntQueryDart = int Function(ffi.Pointer<ffi.Void>);
typedef _NcnnTrimNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _NcnnTrimDart = void Function(ffi.Pointer<ffi.Void>);
typedef _NcnnLoadModelNative =
    ffi.Int32 Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Int32,
      ffi.Int32,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
    );
typedef _NcnnLoadModelDart =
    int Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
    );
typedef _NcnnUpscaleNative =
    ffi.Int32 Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Int32,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Int32,
      ffi.Pointer<ffi.Int32>,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
    );
typedef _NcnnUpscaleDart =
    int Function(
      ffi.Pointer<ffi.Void>,
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      ffi.Pointer<ffi.Int32>,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
    );

/// 专职串行后台 Isolate：托管 `libkira_ncnn_sr.so`（Vulkan FP16 存储 + 池化显存分配器 + 原子取消 + CPU 回退）。
class NcnnSuperResBackend implements ReaderSuperResFileBackend {
  final String? libraryPath;
  final int useGpuMode;

  NcnnSuperResBackend({this.libraryPath, this.useGpuMode = 1});

  String? _unavailableReason;
  String? _activeBackendName;
  int _heapBudgetMb = 0;
  int _lastTileSize = 0;
  final _worker = NativeWorkerHost();
  late final _hooks = NativeControlHooks(
    libraryPath: libraryPath ?? 'libkira_ncnn_sr.so',
    bumpSymbol: 'kira_ncnn_bump_generation',
    currentSymbol: 'kira_ncnn_current_generation',
    uiBusySymbol: 'kira_ncnn_set_ui_busy',
  );
  int _currentGeneration = 0;
  bool _disposed = false;

  int _nextJobId = 1;
  final Map<int, Completer<ReaderSuperResRawOutput>> _pending = {};
  final Map<int, Completer<ReaderSuperResFileOutput>> _pendingFile = {};

  @override
  String? get unavailableReason {
    if (_unavailableReason != null) return _unavailableReason;
    if (libraryPath == null && !Platform.isAndroid) {
      return 'AI 超分引擎仅支持 Android 端';
    }
    return null;
  }

  @override
  String? get activeBackendName => _activeBackendName;

  int get heapBudgetMb => _heapBudgetMb;
  int get lastTileSize => _lastTileSize;

  @override
  void notifyGenerationChanged(int generation) {
    _currentGeneration = generation;
    _hooks.bumpGeneration(available: unavailableReason == null);
  }

  @override
  void setUiBusy(bool busy) =>
      _hooks.setUiBusy(busy, available: unavailableReason == null);

  /// 提前预热后台 Worker 与 Vulkan 设备（可在章节数据加载同时并发调用）。
  Future<void> warmUp() async {
    if (_disposed || unavailableReason != null) return;
    try {
      await _ensureWorker();
    } catch (_) {}
  }

  /// 修剪临时 GPU 显存池与复用的原生像素缓冲，保留已加载模型与管线温热状态。
  void trimMemory() {
    _worker.workerPort?.send(const <String, Object?>{'type': 'trim'});
  }

  void _handleWorkerMessage(Map<dynamic, dynamic> message) {
    final type = message['type'] as String?;
    if (type != 'result' && type != 'fileResult') return;
    final jobId = message['jobId'] as int;
    final isFile = type == 'fileResult';
    final Completer<dynamic>? job = isFile
        ? _pendingFile.remove(jobId)
        : _pending.remove(jobId);
    if (job == null || job.isCompleted) return;
    final status = message['status'] as String;
    if (status == 'ok') {
      final backend = message['backend'] as String? ?? '';
      if (backend.isNotEmpty) _activeBackendName = backend;
      final tile = (message['tileSize'] as num?)?.toInt() ?? 0;
      if (tile > 0) _lastTileSize = tile;
      if (isFile) {
        final budget = (message['heapBudgetMb'] as num?)?.toInt() ?? 0;
        if (budget > 0) _heapBudgetMb = budget;
        final hasAlpha = message['hasAlpha'] as bool?;
        (job as Completer<ReaderSuperResFileOutput>).complete(
          ReaderSuperResFileOutput(
            width: message['width'] as int,
            height: message['height'] as int,
            backendName: backend,
            tileSize: tile,
            heapBudgetMb: budget,
            hasAlpha: hasAlpha,
          ),
        );
      } else {
        final ttd = message['rgba'] as TransferableTypedData;
        (job as Completer<ReaderSuperResRawOutput>).complete(
          ReaderSuperResRawOutput(
            rgba: ttd.materialize().asUint8List(),
            width: message['width'] as int,
            height: message['height'] as int,
            backendName: backend,
          ),
        );
      }
    } else if (status == 'cancelled') {
      job.completeError(const ReaderRestoreCancelledException());
    } else if (status == 'unavailable') {
      final reason = message['error'] as String? ?? 'ncnn 超分引擎不可用';
      _unavailableReason = reason;
      job.completeError(ReaderRestoreUnavailableException(reason));
    } else {
      job.completeError(StateError(message['error'] as String? ?? 'ncnn 推理失败'));
    }
  }

  Future<void> _ensureWorker() {
    if (_worker.workerPort != null && !_disposed) return Future<void>.value();
    return _worker.lifecycleQueue.enqueue<void>(() async {
      if (_disposed) {
        throw const ReaderRestoreUnavailableException('AI 超分引擎已释放');
      }
      if (unavailableReason != null) {
        throw ReaderRestoreUnavailableException(unavailableReason!);
      }
      if (_worker.workerPort != null) return;

      _hooks.ensureResolved(available: true);
      final cacheDir = await resolveNativePipelineCacheDir('kira_ncnn_cache');
      final ready = await _worker.spawn(
        entryPoint: _ncnnWorkerEntry,
        initArgs: <String, Object?>{
          'libraryPath': libraryPath ?? 'libkira_ncnn_sr.so',
          'useGpuMode': useGpuMode,
          'cacheDir': cacheDir,
        },
        debugName: 'kira-ncnn-sr',
        onMessage: _handleWorkerMessage,
      );
      if (ready['ok'] != true) {
        final reason = ready['error'] as String? ?? '无法初始化 ncnn 超分引擎';
        _unavailableReason = reason;
        await _shutdownWorkerLocked();
        throw ReaderRestoreUnavailableException(reason);
      }
      _activeBackendName = ready['backend'] as String?;
      _heapBudgetMb = (ready['heapBudgetMb'] as num?)?.toInt() ?? 0;
    });
  }

  Map<String, Object?> _modelArgs(
    InstalledSrModel model,
    int jobId,
    int width,
    int height,
    int tileSize,
  ) => <String, Object?>{
    'jobId': jobId,
    'modelId': model.spec.id,
    'paramPath': model.paramPath,
    'binPath': model.binPath,
    'inputBlob': model.spec.inputBlob,
    'outputBlob': model.spec.outputBlob,
    'scale': model.spec.scale,
    'prepadding': model.spec.prepadding,
    'syncGap': model.spec.syncGap ? 1 : 0,
    'tileSize': tileSize,
    'width': width,
    'height': height,
    'nativeGen': _hooks.currentGeneration(),
  };

  @override
  Future<ReaderSuperResRawOutput> upscaleRgba({
    required InstalledSrModel model,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
    int tileSize = 0,
  }) async {
    await _ensureWorker();
    if (_currentGeneration != requestGeneration) {
      throw const ReaderRestoreCancelledException();
    }
    final port = _worker.workerPort;
    if (port == null) {
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'ncnn 超分引擎不可用',
      );
    }

    final jobId = _nextJobId++;
    final completer = Completer<ReaderSuperResRawOutput>();
    _pending[jobId] = completer;
    port.send(<String, Object?>{
      'type': 'run',
      ..._modelArgs(model, jobId, width, height, tileSize),
      'rgba': TransferableTypedData.fromList([srcRgba]),
    });
    return completer.future;
  }

  @override
  Future<ReaderSuperResFileOutput> upscaleRawFile({
    required InstalledSrModel model,
    required String rawInPath,
    required String rawOutPath,
    required int width,
    required int height,
    required int requestGeneration,
    int tileSize = 0,
    bool deleteRawInAfter = true,
  }) async {
    await _ensureWorker();
    if (_currentGeneration != requestGeneration) {
      if (deleteRawInAfter) unawaited(tryDeleteFileAsync(rawInPath));
      throw const ReaderRestoreCancelledException();
    }
    final port = _worker.workerPort;
    if (port == null) {
      if (deleteRawInAfter) unawaited(tryDeleteFileAsync(rawInPath));
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'ncnn 超分引擎不可用',
      );
    }

    final jobId = _nextJobId++;
    final completer = Completer<ReaderSuperResFileOutput>();
    _pendingFile[jobId] = completer;
    port.send(<String, Object?>{
      'type': 'runFile',
      ..._modelArgs(model, jobId, width, height, tileSize),
      'rawInPath': rawInPath,
      'rawOutPath': rawOutPath,
      'deleteRawInAfter': deleteRawInAfter,
    });
    return completer.future;
  }

  Future<void> _shutdownWorkerLocked() {
    return _worker.shutdown(
      beforeShutdown: () {
        setUiBusy(false);
        _hooks.bumpGeneration(available: unavailableReason == null);
      },
      pendingCompleters: [..._pending.values, ..._pendingFile.values],
      onCleared: () {
        _pending.clear();
        _pendingFile.clear();
      },
    );
  }

  @override
  Future<void> releaseResources() =>
      _worker.lifecycleQueue.enqueue<void>(_shutdownWorkerLocked);

  @override
  Future<void> dispose() async {
    _disposed = true;
    await releaseResources();
  }
}

void _ncnnWorkerEntry(Map<String, Object?> args) {
  final replyPort = args['replyPort'] as SendPort;
  final libPath = args['libraryPath'] as String;
  final useGpuMode = args['useGpuMode'] as int;
  final cacheDir = args['cacheDir'] as String? ?? '';

  ffi.DynamicLibrary lib;
  try {
    lib = ffi.DynamicLibrary.open(libPath);
  } catch (e) {
    replyPort.send(<String, Object?>{
      'type': 'ready',
      'ok': false,
      'error': '无法加载 AI 超分库 ($libPath): $e',
    });
    return;
  }

  final alloc = lib.lookupFunction<NativeAllocNative, NativeAllocDart>(
    'kira_ncnn_alloc',
  );
  final free = lib.lookupFunction<NativeFreeNative, NativeFreeDart>(
    'kira_ncnn_free',
  );
  final create = lib.lookupFunction<_NcnnCreateNative, _NcnnCreateDart>(
    'kira_ncnn_create',
  );
  final destroy = lib.lookupFunction<NativeDestroyNative, NativeDestroyDart>(
    'kira_ncnn_destroy',
  );
  final backendNameFn = lib
      .lookupFunction<NativeCStrQueryNative, NativeCStrQueryDart>(
        'kira_ncnn_backend_name',
      );
  final loadModel = lib
      .lookupFunction<_NcnnLoadModelNative, _NcnnLoadModelDart>(
        'kira_ncnn_load_model',
      );
  final upscaleRgba = lib.lookupFunction<_NcnnUpscaleNative, _NcnnUpscaleDart>(
    'kira_ncnn_upscale_rgba',
  );

  _NcnnIntQueryDart? heapBudgetFn;
  _NcnnIntQueryDart? lastTileFn;
  _NcnnIntQueryDart? lastHasAlphaFn;
  NativeGenOpDart? currentGenFn;
  _NcnnTrimDart? trimMemFn;
  try {
    heapBudgetFn = lib.lookupFunction<_NcnnIntQueryNative, _NcnnIntQueryDart>(
      'kira_ncnn_heap_budget_mb',
    );
  } catch (_) {}
  try {
    lastTileFn = lib.lookupFunction<_NcnnIntQueryNative, _NcnnIntQueryDart>(
      'kira_ncnn_last_tile_size',
    );
  } catch (_) {}
  try {
    lastHasAlphaFn = lib.lookupFunction<_NcnnIntQueryNative, _NcnnIntQueryDart>(
      'kira_ncnn_last_has_alpha',
    );
  } catch (_) {}
  try {
    currentGenFn = lib.lookupFunction<NativeGenOpNative, NativeGenOpDart>(
      'kira_ncnn_current_generation',
    );
  } catch (_) {}
  try {
    trimMemFn = lib.lookupFunction<_NcnnTrimNative, _NcnnTrimDart>(
      'kira_ncnn_trim_memory',
    );
  } catch (_) {}

  const errCap = 512;
  final errPtr = alloc(errCap).cast<ffi.Uint8>();
  final cacheDirPtr = allocNativeCString(alloc, cacheDir);
  final engine = create(useGpuMode, cacheDirPtr, errPtr, errCap);
  free(cacheDirPtr.cast());

  if (engine == ffi.nullptr) {
    final msg = readNativeCString(errPtr, errCap);
    free(errPtr.cast());
    replyPort.send(<String, Object?>{
      'type': 'ready',
      'ok': false,
      'error': msg.isEmpty ? '无法初始化 ncnn 超分引擎' : msg,
    });
    return;
  }

  String? loadedModelKey;
  final srcScratch = NativeScratchBuffer(alloc, free);
  final dstScratch = NativeScratchBuffer(alloc, free);
  final cmdPort = ReceivePort();

  replyPort.send(<String, Object?>{
    'type': 'ready',
    'ok': true,
    'port': cmdPort.sendPort,
    'backend': readNativeCString(backendNameFn(engine), 128),
    'heapBudgetMb': heapBudgetFn?.call(engine) ?? 0,
  });

  cmdPort.listen((dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type'] as String?;
    if (type == 'trim') {
      srcScratch.release();
      dstScratch.release();
      trimMemFn?.call(engine);
      return;
    }
    if (type == 'shutdown') {
      final ack = raw['ack'] as SendPort?;
      srcScratch.release();
      dstScratch.release();
      destroy(engine);
      free(errPtr.cast());
      cmdPort.close();
      ack?.send(true);
      return;
    }
    if (type != 'run' && type != 'runFile') return;

    final modelId = raw['modelId'] as String;
    final paramPath = raw['paramPath'] as String;
    final binPath = raw['binPath'] as String;
    final inputBlob = raw['inputBlob'] as String;
    final outputBlob = raw['outputBlob'] as String;
    final scale = raw['scale'] as int;
    final prepadding = raw['prepadding'] as int;
    final syncGap = raw['syncGap'] as int;
    final tileSize = (raw['tileSize'] as num?)?.toInt() ?? 0;

    handleNativeImageWorkerJob(
      raw: raw,
      replyPort: replyPort,
      srcScratch: srcScratch,
      dstScratch: dstScratch,
      oomError: '内存不足，无法分配超分缓冲区',
      currentGenFn: currentGenFn,
      ensureModelAndScale: () {
        final modelKey =
            '$modelId|$paramPath|$binPath|$scale|$prepadding|$syncGap';
        if (loadedModelKey != modelKey) {
          final paramPtr = allocNativeCString(alloc, paramPath);
          final binPtr = allocNativeCString(alloc, binPath);
          final inPtr = allocNativeCString(alloc, inputBlob);
          final outPtr = allocNativeCString(alloc, outputBlob);
          final rc = loadModel(
            engine,
            paramPtr,
            binPtr,
            inPtr,
            outPtr,
            scale,
            prepadding,
            syncGap,
            errPtr,
            errCap,
          );
          free(paramPtr.cast());
          free(binPtr.cast());
          free(inPtr.cast());
          free(outPtr.cast());
          if (rc != 0) {
            return (scale: scale, error: readNativeCString(errPtr, errCap));
          }
          loadedModelKey = modelKey;
        }
        return (scale: scale, error: null);
      },
      runPixels: (srcPtr, dstPtr, width, height, expectedNativeGen, _) {
        final rc = upscaleRgba(
          engine,
          srcPtr,
          width,
          height,
          dstPtr,
          tileSize,
          ffi.nullptr,
          expectedNativeGen,
          errPtr,
          errCap,
        );
        if (rc == 1) {
          return (
            status: 'cancelled',
            error: null,
            fileExtra: const {},
            memExtra: const {},
          );
        }
        if (rc != 0) {
          return (
            status: 'error',
            error: readNativeCString(errPtr, errCap),
            fileExtra: const {},
            memExtra: const {},
          );
        }
        final backendName = readNativeCString(backendNameFn(engine), 128);
        final actualTile = lastTileFn?.call(engine) ?? tileSize;
        final budgetMb = heapBudgetFn?.call(engine) ?? 0;
        final hasAlphaCode = lastHasAlphaFn?.call(engine) ?? -1;
        final common = <String, Object?>{
          'width': width * scale,
          'height': height * scale,
          'backend': backendName,
          'tileSize': actualTile,
        };
        return (
          status: 'ok',
          error: null,
          fileExtra: {
            ...common,
            'heapBudgetMb': budgetMb,
            if (hasAlphaCode >= 0) 'hasAlpha': hasAlphaCode != 0,
          },
          memExtra: common,
        );
      },
    );
  });
}

/// 协调 ncnn AI 2× 超分推理、内存 LRU、持久化磁盘缓存、低清过滤与多页预热。
class ReaderSuperResController {
  final ReaderSuperResBackend _backend;
  late final ReaderImageProcessCoordinator _coordinator;

  ReaderSuperResController({ReaderSuperResBackend? backend})
    : _backend = backend ?? NcnnSuperResBackend() {
    _coordinator = ReaderImageProcessCoordinator(
      maxOutputs: kReaderSrMaxCachedOutputs,
      maxBytes: kReaderSrMaxCacheBytes,
      onGenerationChanged: _backend.notifyGenerationChanged,
    );
  }

  String? get unavailableReason => _backend.unavailableReason;
  String? get activeBackendName => _backend.activeBackendName;

  String _cacheKey(String sourceKey, int width, int height, String modelId) =>
      '$sourceKey|$width|$height|$modelId';

  ReaderSuperResOutput? peekCached({
    required String sourceKey,
    required int width,
    required int height,
    required String modelId,
  }) {
    final entry = _coordinator.touchCached(
      _cacheKey(sourceKey, width, height, modelId),
    );
    if (entry == null) return null;
    return ReaderSuperResOutput(
      image: entry.image.clone(),
      elapsedMs: 0,
      cacheHit: true,
      backendName: entry.backendName,
    );
  }

  /// 供图片查看器按 sourceKey 取回已缓存的 AI 超分图（调用方负责 dispose）。
  ui.Image? peekCachedForViewer(String sourceKey) =>
      _coordinator.peekCachedForViewer(sourceKey);

  int bumpGeneration() => _coordinator.bumpGeneration();

  Future<ReaderSuperResOutput> upscaleImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required InstalledSrModel model,
    required bool onlyLowRes,
  }) async {
    final width = sourceImage.width;
    final height = sourceImage.height;
    if (!isUpscaleImageSizeAllowed(width, height, scale: model.spec.scale)) {
      throw const ReaderRestoreUnavailableException('too_large');
    }
    if (onlyLowRes && !isLowResForUpscale(width, height)) {
      throw const ReaderRestoreUnavailableException('skipped_high_res');
    }
    final result = await _coordinator.processImage(
      key: _cacheKey(sourceKey, width, height, model.spec.id),
      sourceKey: sourceKey,
      sourceImage: sourceImage,
      unavailableReason: unavailableReason,
      diskBackendName: () => _backend.activeBackendName ?? 'AI 2×',
      runBackend: (srcRgba, reqGen) async {
        final raw = await _backend.upscaleRgba(
          model: model,
          srcRgba: srcRgba,
          width: width,
          height: height,
          requestGeneration: reqGen,
        );
        return (
          rgba: raw.rgba,
          width: raw.width,
          height: raw.height,
          backendName: raw.backendName,
        );
      },
    );
    return ReaderSuperResOutput(
      image: result.image,
      elapsedMs: result.elapsedMs,
      cacheHit: result.cacheHit,
      backendName: result.backendName,
    );
  }

  /// 后台预热（支持多页与「预热本话」）：仅在空闲且未命中内存/磁盘缓存时运行。
  Future<void> prefetchImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required InstalledSrModel model,
    required bool onlyLowRes,
    bool forceDiskWarmup = false,
  }) {
    final width = sourceImage.width;
    final height = sourceImage.height;
    if (!isUpscaleImageSizeAllowed(width, height, scale: model.spec.scale)) {
      return Future<void>.value();
    }
    if (onlyLowRes && !isLowResForUpscale(width, height)) {
      return Future<void>.value();
    }
    return _coordinator.prefetchImage(
      key: _cacheKey(sourceKey, width, height, model.spec.id),
      sourceKey: sourceKey,
      sourceImage: sourceImage,
      unavailableReason: unavailableReason,
      forceDiskWarmup: forceDiskWarmup,
      diskBackendName: () => _backend.activeBackendName ?? 'AI 2×',
      runBackend: (srcRgba, reqGen) async {
        final raw = await _backend.upscaleRgba(
          model: model,
          srcRgba: srcRgba,
          width: width,
          height: height,
          requestGeneration: reqGen,
        );
        return (
          rgba: raw.rgba,
          width: raw.width,
          height: raw.height,
          backendName: raw.backendName,
        );
      },
    );
  }

  Future<void> releaseResources() async {
    bumpGeneration();
    clearCache();
    await _backend.releaseResources();
  }

  void clearCache() => _coordinator.clearCache();

  Future<void> dispose() async {
    bumpGeneration();
    clearCache();
    await _backend.dispose();
  }
}
