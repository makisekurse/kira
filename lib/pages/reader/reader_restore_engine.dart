import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import '../../models/reader_settings.dart';
import 'native_image_worker.dart';
import 'reader_ncnn_sr_engine.dart';

/// 单张静态图 1× 画质修复像素预算：最大 4 MP、单边不超过 16384，不静默降采样。
const int kReaderRestoreMaxPixels = 4 * 1024 * 1024;
const int kReaderRestoreMaxDimension = 16384;

/// GPU 锐化表面像素预算：单边不超过 4096、总像素不超过 8 MP（约 32 MiB RGBA8）。
const int kReaderSharpenMaxPixels = 8 * 1024 * 1024;
const int kReaderSharpenMaxDimension = 4096;

/// 已增强图像结果内存缓存上限：最多保留 3 份输出，总计不超过 96 MiB RGBA8。
const int kReaderRestoreMaxCachedOutputs = 3;
const int kReaderRestoreMaxCacheBytes = 96 * 1024 * 1024;

bool isRestoreImageSizeAllowed(int width, int height, {int scale = 1}) {
  if (scale > 1) {
    return isUpscaleImageSizeAllowed(width, height, scale: scale);
  }
  return width >= 1 &&
      height >= 1 &&
      width <= kReaderRestoreMaxDimension &&
      height <= kReaderRestoreMaxDimension &&
      width * height <= kReaderRestoreMaxPixels;
}

bool isSharpenImageSizeAllowed(int width, int height) =>
    width >= 1 &&
    height >= 1 &&
    width <= kReaderSharpenMaxDimension &&
    height <= kReaderSharpenMaxDimension &&
    width * height <= kReaderSharpenMaxPixels;

class ReaderRestoreSelection {
  final ReaderRestoreMode mode;
  final ReaderRestoreLevel level;
  final ReaderFastUpscaleMode fastUpscaleMode;

  const ReaderRestoreSelection({
    required this.mode,
    required this.level,
    this.fastUpscaleMode = ReaderFastUpscaleMode.off,
  });

  bool get isUpscale2x => fastUpscaleMode != ReaderFastUpscaleMode.off;

  bool get isActive => isUpscale2x || mode != ReaderRestoreMode.off;

  int get scale => isUpscale2x ? 2 : 1;

  int get modelId {
    if (isUpscale2x) return 100 + fastUpscaleMode.index;
    if (mode == ReaderRestoreMode.off) return -1;
    final offset = mode == ReaderRestoreMode.soft ? 5 : 0;
    return offset + level.index;
  }

  String get assetPath {
    if (isUpscale2x) {
      return switch (fastUpscaleMode) {
        ReaderFastUpscaleMode.artcnnDn =>
          'assets/reader_restore/artcnn_c4f16_dn_x2.akv',
        ReaderFastUpscaleMode.artcnn =>
          'assets/reader_restore/artcnn_c4f16_x2.akv',
        ReaderFastUpscaleMode.anime4kM =>
          'assets/reader_restore/upscale_denoise_x2_m.akv',
        ReaderFastUpscaleMode.anime4kL =>
          'assets/reader_restore/upscale_denoise_x2_l.akv',
        ReaderFastUpscaleMode.off => '',
      };
    }
    final prefix = mode == ReaderRestoreMode.soft ? 'soft' : 'restore';
    return 'assets/reader_restore/${prefix}_${level.name}.akv';
  }

  String get cacheVariantKey => isUpscale2x
      ? 'x2_${fastUpscaleMode.storageValue}'
      : 'x1_${mode.name}_${level.name}';

  @override
  bool operator ==(Object other) =>
      other is ReaderRestoreSelection &&
      other.mode == mode &&
      other.level == level &&
      other.fastUpscaleMode == fastUpscaleMode;

  @override
  int get hashCode => Object.hash(mode, level, fastUpscaleMode);
}

enum ReaderRestoreStage {
  original,
  waiting,
  processing,
  ready,
  skippedHighRes,
  tooLarge,
  unavailable,
  failed,
}

class ReaderRestoreStatus {
  final ReaderRestoreStage stage;
  final int elapsedMs;
  final bool cacheHit;
  final String? detail;

  const ReaderRestoreStatus(
    this.stage, {
    this.elapsedMs = 0,
    this.cacheHit = false,
    this.detail,
  });

  @override
  bool operator ==(Object other) =>
      other is ReaderRestoreStatus &&
      other.stage == stage &&
      other.elapsedMs == elapsedMs &&
      other.cacheHit == cacheHit &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(stage, elapsedMs, cacheHit, detail);
}

class ReaderRestoreOutput {
  final ui.Image image;
  final int elapsedMs;
  final bool cacheHit;

  const ReaderRestoreOutput({
    required this.image,
    required this.elapsedMs,
    required this.cacheHit,
  });
}

class ReaderRestoreUnavailableException implements Exception {
  final String message;
  const ReaderRestoreUnavailableException(this.message);

  @override
  String toString() => 'ReaderRestoreUnavailableException: $message';
}

class ReaderRestoreCancelledException implements Exception {
  const ReaderRestoreCancelledException();
}

class ReaderRestoreFileOutput {
  final int width;
  final int height;
  final String backendName;

  const ReaderRestoreFileOutput({
    required this.width,
    required this.height,
    this.backendName = 'Vulkan',
  });
}

/// 底层 RGBA8 -> RGBA8 同尺寸/2× 修复计算后端（生产走 Android Vulkan FFI，测试可注入替身）。
abstract interface class ReaderRestoreBackend {
  String? get unavailableReason;

  Future<Uint8List> processRgba({
    required int modelId,
    required Uint8List packBytes,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
  });

  void notifyGenerationChanged(int generation);

  Future<void> releaseGpuResources();

  Future<void> dispose();
}

/// 支持在 Worker Isolate 内直接读写原始 RGBA 临时文件的 Vulkan 后端接口。
abstract interface class ReaderRestoreFileBackend
    implements ReaderRestoreBackend {
  Future<ReaderRestoreFileOutput> processRawFile({
    required int modelId,
    required Uint8List packBytes,
    required String rawInPath,
    required String rawOutPath,
    required int width,
    required int height,
    required int requestGeneration,
    int tileSize = 384,
    bool deleteRawInAfter = true,
  });
}

// ── Native C ABI FFI 签名 ──────────────────────────────────────────────

typedef _CreateNative =
    ffi.Pointer<ffi.Void> Function(ffi.Int32, ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _CreateDart =
    ffi.Pointer<ffi.Void> Function(int, ffi.Pointer<ffi.Uint8>, int);
typedef _SetCacheDirNative =
    ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Uint8>);
typedef _SetCacheDirDart =
    int Function(ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Uint8>);
typedef _LoadModelNative =
    ffi.Int32 Function(
      ffi.Pointer<ffi.Void>,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
    );
typedef _LoadModelDart =
    int Function(
      ffi.Pointer<ffi.Void>,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
    );
typedef _GetModelScaleNative =
    ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Int32);
typedef _GetModelScaleDart = int Function(ffi.Pointer<ffi.Void>, int);
typedef _RunNative =
    ffi.Int32 Function(
      ffi.Pointer<ffi.Void>,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Int32,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Int32,
      ffi.Int32,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
    );
typedef _RunDart =
    int Function(
      ffi.Pointer<ffi.Void>,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
    );

/// 专职串行后台 Isolate：持有单个 Vulkan 设备/管线缓存与 2 组模型，整图单 FFI + 原子取消。
class VulkanRestoreBackend implements ReaderRestoreFileBackend {
  final String? libraryPath;
  final bool allowSoftware;

  VulkanRestoreBackend({this.libraryPath, this.allowSoftware = false});

  String? _unavailableReason;
  String? _activeDeviceName;
  final _worker = NativeWorkerHost();
  late final _hooks = NativeControlHooks(
    libraryPath: libraryPath ?? 'libkira_restore.so',
    bumpSymbol: 'kira_restore_bump_generation',
    currentSymbol: 'kira_restore_current_generation',
    uiBusySymbol: 'kira_restore_set_ui_busy',
  );
  int _currentGeneration = 0;
  bool _disposed = false;

  // 记录后台 worker 已上传的最近 2 个模型（与原生 C++ kMaxCachedModels = 2 严格对齐），
  // 同一模型后续页跳过 packBytes IPC 拷贝。
  final List<int> _uploadedModelLru = [];
  int _nextJobId = 1;
  final Map<int, Completer<Uint8List>> _pending = {};
  final Map<int, Completer<ReaderRestoreFileOutput>> _pendingFile = {};
  final Map<int, int> _jobModelIds = {};

  @override
  String? get unavailableReason {
    if (_unavailableReason != null) return _unavailableReason;
    if (libraryPath == null && !Platform.isAndroid) {
      return '当前平台不支持 Android Vulkan 画质修复';
    }
    return null;
  }

  String? get activeDeviceName => _activeDeviceName;

  void setUiBusy(bool busy) =>
      _hooks.setUiBusy(busy, available: unavailableReason == null);

  void _recordUploadedModel(int modelId) {
    _uploadedModelLru.remove(modelId);
    _uploadedModelLru.add(modelId);
    while (_uploadedModelLru.length > 2) {
      _uploadedModelLru.removeAt(0);
    }
  }

  @override
  void notifyGenerationChanged(int generation) {
    _currentGeneration = generation;
    _hooks.bumpGeneration(available: unavailableReason == null);
  }

  Future<void> warmUp() async {
    if (_disposed || unavailableReason != null) return;
    try {
      await _ensureWorker();
    } catch (_) {}
  }

  void _handleWorkerMessage(Map<dynamic, dynamic> message) {
    final type = message['type'] as String?;
    if (type != 'result' && type != 'fileResult') return;
    final jobId = message['jobId'] as int;
    final jobModelId = _jobModelIds.remove(jobId);
    final isFile = type == 'fileResult';
    final Completer<dynamic>? job = isFile
        ? _pendingFile.remove(jobId)
        : _pending.remove(jobId);
    if (job == null || job.isCompleted) return;
    final status = message['status'] as String;
    if (status == 'ok') {
      if (jobModelId != null) _recordUploadedModel(jobModelId);
      if (isFile) {
        final dev = message['device'] as String? ?? _activeDeviceName ?? '';
        if (dev.isNotEmpty) _activeDeviceName = dev;
        (job as Completer<ReaderRestoreFileOutput>).complete(
          ReaderRestoreFileOutput(
            width: message['width'] as int,
            height: message['height'] as int,
            backendName: dev.isEmpty ? 'Vulkan' : 'Vulkan ($dev)',
          ),
        );
      } else {
        final ttd = message['rgba'] as TransferableTypedData;
        (job as Completer<Uint8List>).complete(ttd.materialize().asUint8List());
      }
    } else if (status == 'cancelled') {
      job.completeError(const ReaderRestoreCancelledException());
    } else if (status == 'unavailable') {
      final reason = message['error'] as String? ?? 'Vulkan 不可用';
      _unavailableReason = reason;
      job.completeError(ReaderRestoreUnavailableException(reason));
    } else {
      if (jobModelId != null) _uploadedModelLru.remove(jobModelId);
      job.completeError(
        StateError(message['error'] as String? ?? 'Vulkan 计算失败'),
      );
    }
  }

  Future<void> _ensureWorker() {
    if (_worker.workerPort != null && !_disposed) return Future<void>.value();
    return _worker.lifecycleQueue.enqueue<void>(() async {
      if (_disposed) {
        throw const ReaderRestoreUnavailableException('修复引擎已释放');
      }
      if (unavailableReason != null) {
        throw ReaderRestoreUnavailableException(unavailableReason!);
      }
      if (_worker.workerPort != null) return;

      _hooks.ensureResolved(available: true);
      final cacheDir = await resolveNativePipelineCacheDir(
        'kira_restore_cache',
      );
      final ready = await _worker.spawn(
        entryPoint: _vulkanWorkerEntry,
        initArgs: <String, Object?>{
          'libraryPath': libraryPath ?? 'libkira_restore.so',
          'allowSoftware': allowSoftware,
          'cacheDir': cacheDir,
        },
        debugName: 'kira-vulkan-restore',
        onMessage: _handleWorkerMessage,
      );
      if (ready['ok'] != true) {
        final reason = ready['error'] as String? ?? '设备不支持 Vulkan 修复';
        _unavailableReason = reason;
        await _shutdownWorkerLocked();
        throw ReaderRestoreUnavailableException(reason);
      }
      _activeDeviceName = ready['device'] as String?;
    });
  }

  @override
  Future<Uint8List> processRgba({
    required int modelId,
    required Uint8List packBytes,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
    int tileSize = 384,
  }) async {
    await _ensureWorker();
    if (_currentGeneration != requestGeneration) {
      throw const ReaderRestoreCancelledException();
    }
    final port = _worker.workerPort;
    if (port == null) {
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'Vulkan 修复不可用',
      );
    }

    final jobId = _nextJobId++;
    final completer = Completer<Uint8List>();
    _pending[jobId] = completer;
    _jobModelIds[jobId] = modelId;
    port.send(<String, Object?>{
      'type': 'run',
      'jobId': jobId,
      'modelId': modelId,
      if (!_uploadedModelLru.contains(modelId))
        'pack': TransferableTypedData.fromList([packBytes]),
      'rgba': TransferableTypedData.fromList([srcRgba]),
      'width': width,
      'height': height,
      'tileSize': tileSize,
      'nativeGen': _hooks.currentGeneration(),
    });
    return completer.future;
  }

  @override
  Future<ReaderRestoreFileOutput> processRawFile({
    required int modelId,
    required Uint8List packBytes,
    required String rawInPath,
    required String rawOutPath,
    required int width,
    required int height,
    required int requestGeneration,
    int tileSize = 384,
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
        _unavailableReason ?? 'Vulkan 修复不可用',
      );
    }

    final jobId = _nextJobId++;
    final completer = Completer<ReaderRestoreFileOutput>();
    _pendingFile[jobId] = completer;
    _jobModelIds[jobId] = modelId;
    port.send(<String, Object?>{
      'type': 'runFile',
      'jobId': jobId,
      'modelId': modelId,
      if (!_uploadedModelLru.contains(modelId))
        'pack': TransferableTypedData.fromList([packBytes]),
      'rawInPath': rawInPath,
      'rawOutPath': rawOutPath,
      'deleteRawInAfter': deleteRawInAfter,
      'width': width,
      'height': height,
      'tileSize': tileSize,
      'nativeGen': _hooks.currentGeneration(),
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
        _uploadedModelLru.clear();
        _jobModelIds.clear();
        _pending.clear();
        _pendingFile.clear();
      },
    );
  }

  @override
  Future<void> releaseGpuResources() =>
      _worker.lifecycleQueue.enqueue<void>(_shutdownWorkerLocked);

  @override
  Future<void> dispose() async {
    _disposed = true;
    await releaseGpuResources();
  }
}

void _vulkanWorkerEntry(Map<String, Object?> args) {
  final replyPort = args['replyPort'] as SendPort;
  final libPath = args['libraryPath'] as String;
  final allowSoftware = args['allowSoftware'] as bool;
  final cacheDir = args['cacheDir'] as String? ?? '';

  ffi.DynamicLibrary lib;
  try {
    lib = ffi.DynamicLibrary.open(libPath);
  } catch (e) {
    replyPort.send(<String, Object?>{
      'type': 'ready',
      'ok': false,
      'error': '无法加载原生修复库 ($libPath): $e',
    });
    return;
  }

  final alloc = lib.lookupFunction<NativeAllocNative, NativeAllocDart>(
    'kira_restore_alloc',
  );
  final free = lib.lookupFunction<NativeFreeNative, NativeFreeDart>(
    'kira_restore_free',
  );
  final create = lib.lookupFunction<_CreateNative, _CreateDart>(
    'kira_restore_create',
  );
  final destroy = lib.lookupFunction<NativeDestroyNative, NativeDestroyDart>(
    'kira_restore_destroy',
  );
  final loadModel = lib.lookupFunction<_LoadModelNative, _LoadModelDart>(
    'kira_restore_load_model',
  );
  NativeCStrQueryDart? deviceNameFn;
  _SetCacheDirDart? setCacheDirFn;
  NativeGenOpDart? currentGenFn;
  _GetModelScaleDart? getModelScale;
  _RunDart? runImageFn;
  try {
    deviceNameFn = lib
        .lookupFunction<NativeCStrQueryNative, NativeCStrQueryDart>(
          'kira_restore_device_name',
        );
  } catch (_) {}
  try {
    setCacheDirFn = lib.lookupFunction<_SetCacheDirNative, _SetCacheDirDart>(
      'kira_restore_set_cache_dir',
    );
  } catch (_) {}
  try {
    currentGenFn = lib.lookupFunction<NativeGenOpNative, NativeGenOpDart>(
      'kira_restore_current_generation',
    );
  } catch (_) {}
  try {
    getModelScale = lib
        .lookupFunction<_GetModelScaleNative, _GetModelScaleDart>(
          'kira_restore_get_model_scale',
        );
  } catch (_) {}
  try {
    runImageFn = lib.lookupFunction<_RunNative, _RunDart>(
      'kira_restore_run_image',
    );
  } catch (_) {}
  final runTile = lib.lookupFunction<_RunNative, _RunDart>(
    'kira_restore_run_tile',
  );

  const errCap = 512;
  final errPtr = alloc(errCap).cast<ffi.Uint8>();
  final engine = create(allowSoftware ? 1 : 0, errPtr, errCap);
  if (engine == ffi.nullptr) {
    final msg = readNativeCString(errPtr, errCap);
    free(errPtr.cast());
    replyPort.send(<String, Object?>{
      'type': 'ready',
      'ok': false,
      'error': msg.isEmpty ? '设备不支持 Vulkan 修复' : msg,
    });
    return;
  }

  if (cacheDir.isNotEmpty && setCacheDirFn != null) {
    final dirPtr = allocNativeCString(alloc, cacheDir);
    setCacheDirFn(engine, dirPtr);
    free(dirPtr.cast());
  }

  final deviceName = deviceNameFn != null
      ? readNativeCString(deviceNameFn(engine), 128)
      : '';
  final loadedModelsLru = <int>[];
  final srcScratch = NativeScratchBuffer(alloc, free);
  final dstScratch = NativeScratchBuffer(alloc, free);
  final cmdPort = ReceivePort();

  replyPort.send(<String, Object?>{
    'type': 'ready',
    'ok': true,
    'port': cmdPort.sendPort,
    'device': deviceName,
  });

  cmdPort.listen((dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type'] as String?;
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

    final modelId = raw['modelId'] as int;
    final tileSize = (raw['tileSize'] as num?)?.toInt() ?? 384;
    final packTtd = raw['pack'] as TransferableTypedData?;

    handleNativeImageWorkerJob(
      raw: raw,
      replyPort: replyPort,
      srcScratch: srcScratch,
      dstScratch: dstScratch,
      oomError: '内存不足，无法分配画质增强缓冲区',
      currentGenFn: currentGenFn,
      ensureModelAndScale: () {
        if (!loadedModelsLru.contains(modelId)) {
          if (packTtd == null) {
            return (scale: 1, error: '缺少修复模型权重包，请重试');
          }
          final packBytes = packTtd.materialize().asUint8List();
          final packPtr = alloc(packBytes.length).cast<ffi.Uint8>();
          packPtr.asTypedList(packBytes.length).setAll(0, packBytes);
          final rc = loadModel(
            engine,
            modelId,
            packPtr,
            packBytes.length,
            errPtr,
            errCap,
          );
          free(packPtr.cast());
          if (rc != 0) {
            return (scale: 1, error: readNativeCString(errPtr, errCap));
          }
          loadedModelsLru.add(modelId);
          while (loadedModelsLru.length > 2) {
            loadedModelsLru.removeAt(0);
          }
        } else {
          loadedModelsLru.remove(modelId);
          loadedModelsLru.add(modelId);
        }
        final modelScale = getModelScale?.call(engine, modelId) ?? 1;
        return (scale: modelScale >= 2 ? 2 : 1, error: null);
      },
      runPixels:
          (srcPtr, dstPtr, width, height, expectedNativeGen, isSuperseded) {
            if (runImageFn != null) {
              final rc = runImageFn(
                engine,
                modelId,
                srcPtr,
                width,
                height,
                dstPtr,
                tileSize,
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
            } else {
              const legacyTile = 256;
              for (var y = 0; y < height; y += legacyTile) {
                for (var x = 0; x < width; x += legacyTile) {
                  if (isSuperseded()) {
                    return (
                      status: 'cancelled',
                      error: null,
                      fileExtra: const {},
                      memExtra: const {},
                    );
                  }
                  final rc = runTile(
                    engine,
                    modelId,
                    srcPtr,
                    width,
                    height,
                    dstPtr,
                    x,
                    y,
                    errPtr,
                    errCap,
                  );
                  if (rc != 0) {
                    return (
                      status: 'error',
                      error: readNativeCString(errPtr, errCap),
                      fileExtra: const {},
                      memExtra: const {},
                    );
                  }
                }
              }
            }
            return (
              status: 'ok',
              error: null,
              fileExtra: {'device': deviceName},
              memExtra: const {},
            );
          },
    );
  });
}

/// 协调模型资源加载、内存 LRU、持久化磁盘缓存、会话代次取消、预热与 GPU 资源回收。
class ReaderRestoreController {
  final ReaderRestoreBackend _backend;
  final Future<Uint8List> Function(String assetPath) _packLoader;
  late final ReaderImageProcessCoordinator _coordinator;

  ReaderRestoreController({
    ReaderRestoreBackend? backend,
    Future<Uint8List> Function(String assetPath)? packLoader,
  }) : _backend = backend ?? VulkanRestoreBackend(),
       _packLoader = packLoader ?? _defaultAssetPackLoader {
    _coordinator = ReaderImageProcessCoordinator(
      maxOutputs: kReaderRestoreMaxCachedOutputs,
      maxBytes: kReaderRestoreMaxCacheBytes,
      onGenerationChanged: _backend.notifyGenerationChanged,
    );
  }

  final Map<String, Uint8List> _packCache = {};

  static Future<Uint8List> _defaultAssetPackLoader(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  String? get unavailableReason => _backend.unavailableReason;

  String _cacheKey(
    String sourceKey,
    int width,
    int height,
    ReaderRestoreSelection selection,
  ) => '$sourceKey|$width|$height|${selection.cacheVariantKey}';

  /// 命中结果缓存时直接返回一个独立 `ui.Image.clone()` 句柄（调用方负责 dispose）。
  ReaderRestoreOutput? peekCached({
    required String sourceKey,
    required int width,
    required int height,
    required ReaderRestoreSelection selection,
  }) {
    final entry = _coordinator.touchCached(
      _cacheKey(sourceKey, width, height, selection),
    );
    if (entry == null) return null;
    return ReaderRestoreOutput(
      image: entry.image.clone(),
      elapsedMs: 0,
      cacheHit: true,
    );
  }

  /// 供图片查看器按 sourceKey 取回最近一次命中的离线增强结果（调用方负责 dispose）。
  ui.Image? peekCachedForViewer(String sourceKey) =>
      _coordinator.peekCachedForViewer(sourceKey);

  /// 递增会话代次，立即中断在途的旧分块任务。
  int bumpGeneration() => _coordinator.bumpGeneration();

  Future<({Uint8List rgba, int width, int height, String backendName})>
  _runRestore(
    Uint8List srcRgba,
    int width,
    int height,
    ReaderRestoreSelection selection,
    int reqGen,
  ) async {
    final packBytes = _packCache[selection.assetPath] ??= await _packLoader(
      selection.assetPath,
    );
    final restoredRgba = await _backend.processRgba(
      modelId: selection.modelId,
      packBytes: packBytes,
      srcRgba: srcRgba,
      width: width,
      height: height,
      requestGeneration: reqGen,
    );
    final scale = selection.scale;
    return (
      rgba: restoredRgba,
      width: width * scale,
      height: height * scale,
      backendName: '',
    );
  }

  Future<ReaderRestoreOutput> restoreImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required ReaderRestoreSelection selection,
    bool onlyLowRes = false,
  }) async {
    if (!selection.isActive) {
      throw const ReaderRestoreCancelledException();
    }
    final width = sourceImage.width;
    final height = sourceImage.height;
    if (!isRestoreImageSizeAllowed(width, height, scale: selection.scale)) {
      throw const ReaderRestoreUnavailableException('too_large');
    }
    if (onlyLowRes &&
        selection.isUpscale2x &&
        !isLowResForUpscale(width, height)) {
      throw const ReaderRestoreUnavailableException('skipped_high_res');
    }
    final result = await _coordinator.processImage(
      key: _cacheKey(sourceKey, width, height, selection),
      sourceKey: sourceKey,
      sourceImage: sourceImage,
      unavailableReason: unavailableReason,
      runBackend: (srcRgba, reqGen) =>
          _runRestore(srcRgba, width, height, selection, reqGen),
    );
    return ReaderRestoreOutput(
      image: result.image,
      elapsedMs: result.elapsedMs,
      cacheHit: result.cacheHit,
    );
  }

  /// 后台预热（支持多页与「预热本话」），仅在空闲且未命中内存/磁盘缓存时运行。
  Future<void> prefetchImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required ReaderRestoreSelection selection,
    bool onlyLowRes = false,
    bool forceDiskWarmup = false,
  }) {
    if (!selection.isActive) return Future<void>.value();
    final width = sourceImage.width;
    final height = sourceImage.height;
    if (!isRestoreImageSizeAllowed(width, height, scale: selection.scale)) {
      return Future<void>.value();
    }
    if (onlyLowRes &&
        selection.isUpscale2x &&
        !isLowResForUpscale(width, height)) {
      return Future<void>.value();
    }
    return _coordinator.prefetchImage(
      key: _cacheKey(sourceKey, width, height, selection),
      sourceKey: sourceKey,
      sourceImage: sourceImage,
      unavailableReason: unavailableReason,
      forceDiskWarmup: forceDiskWarmup,
      runBackend: (srcRgba, reqGen) =>
          _runRestore(srcRgba, width, height, selection, reqGen),
    );
  }

  /// 清空修复结果缓存并释放 Vulkan GPU 资源与后台线程（不销毁控制器本身，可随时恢复）。
  Future<void> releaseResources() async {
    bumpGeneration();
    clearCache();
    await _backend.releaseGpuResources();
  }

  void clearCache() => _coordinator.clearCache();

  Future<void> dispose() async {
    bumpGeneration();
    clearCache();
    _packCache.clear();
    await _backend.dispose();
  }
}
