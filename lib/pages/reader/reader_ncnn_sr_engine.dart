import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'reader_restore_engine.dart';
import 'reader_sr_disk_cache.dart';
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

  const ReaderSuperResFileOutput({
    required this.width,
    required this.height,
    required this.backendName,
    this.tileSize = 0,
    this.heapBudgetMb = 0,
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

typedef _NcnnAllocNative = ffi.Pointer<ffi.Void> Function(ffi.Size);
typedef _NcnnAllocDart = ffi.Pointer<ffi.Void> Function(int);
typedef _NcnnFreeNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _NcnnFreeDart = void Function(ffi.Pointer<ffi.Void>);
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
typedef _NcnnDestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _NcnnDestroyDart = void Function(ffi.Pointer<ffi.Void>);
typedef _NcnnBackendNameNative =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef _NcnnBackendNameDart =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef _NcnnIntQueryNative = ffi.Int32 Function(ffi.Pointer<ffi.Void>);
typedef _NcnnIntQueryDart = int Function(ffi.Pointer<ffi.Void>);
typedef _NcnnGenOpNative = ffi.Int32 Function();
typedef _NcnnGenOpDart = int Function();
typedef _NcnnSetUiBusyNative = ffi.Void Function(ffi.Int32);
typedef _NcnnSetUiBusyDart = void Function(int);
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

String _readCString(ffi.Pointer<ffi.Uint8> ptr, int maxLen) {
  if (ptr == ffi.nullptr) return '';
  final bytes = <int>[];
  for (var i = 0; i < maxLen; i++) {
    final b = ptr[i];
    if (b == 0) break;
    bytes.add(b);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

ffi.Pointer<ffi.Uint8> _allocCString(_NcnnAllocDart alloc, String text) {
  final encoded = utf8.encode(text);
  final ptr = alloc(encoded.length + 1).cast<ffi.Uint8>();
  final list = ptr.asTypedList(encoded.length + 1);
  list.setAll(0, encoded);
  list[encoded.length] = 0;
  return ptr;
}

/// 专职串行后台 Isolate：托管 `libkira_ncnn_sr.so`（Vulkan FP16 存储 + 池化显存分配器 + 原子取消 + CPU 回退）。
class NcnnSuperResBackend implements ReaderSuperResFileBackend {
  final String? libraryPath;
  final int useGpuMode;

  NcnnSuperResBackend({this.libraryPath, this.useGpuMode = 1});

  String? _unavailableReason;
  String? _activeBackendName;
  int _heapBudgetMb = 0;
  int _lastTileSize = 0;
  SendPort? _workerPort;
  ReceivePort? _mainPort;
  StreamSubscription<dynamic>? _portSub;
  Future<void> _lifecycleTail = Future<void>.value();
  int _currentGeneration = 0;
  bool _disposed = false;

  // 主 Isolate 侧只读访问 C++ 静态原子世代槽与 UI 交互让路标志（零裸指针跨 Isolate 释放风险）。
  bool _nativeGenResolved = false;
  _NcnnGenOpDart? _nativeBumpGen;
  _NcnnGenOpDart? _nativeCurrentGen;
  _NcnnSetUiBusyDart? _nativeSetUiBusy;
  bool _lastUiBusy = false;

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

  void _ensureNativeGenHooks() {
    if (_nativeGenResolved) return;
    _nativeGenResolved = true;
    if (unavailableReason != null) return;
    try {
      final lib = ffi.DynamicLibrary.open(libraryPath ?? 'libkira_ncnn_sr.so');
      _nativeBumpGen = lib.lookupFunction<_NcnnGenOpNative, _NcnnGenOpDart>(
        'kira_ncnn_bump_generation',
      );
      _nativeCurrentGen = lib.lookupFunction<_NcnnGenOpNative, _NcnnGenOpDart>(
        'kira_ncnn_current_generation',
      );
      try {
        _nativeSetUiBusy = lib
            .lookupFunction<_NcnnSetUiBusyNative, _NcnnSetUiBusyDart>(
              'kira_ncnn_set_ui_busy',
            );
      } catch (_) {
        _nativeSetUiBusy = null;
      }
    } catch (_) {
      _nativeBumpGen = null;
      _nativeCurrentGen = null;
      _nativeSetUiBusy = null;
    }
  }

  @override
  void notifyGenerationChanged(int generation) {
    _currentGeneration = generation;
    _ensureNativeGenHooks();
    try {
      _nativeBumpGen?.call();
    } catch (_) {}
  }

  @override
  void setUiBusy(bool busy) {
    if (_lastUiBusy == busy) return;
    _lastUiBusy = busy;
    _ensureNativeGenHooks();
    try {
      _nativeSetUiBusy?.call(busy ? 1 : 0);
    } catch (_) {}
  }

  Future<T> _serializeLifecycle<T>(Future<T> Function() action) {
    final prev = _lifecycleTail;
    final completer = Completer<T>();
    _lifecycleTail = prev.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// 提前预热后台 Worker 与 Vulkan 设备（可在章节数据加载同时并发调用）。
  Future<void> warmUp() async {
    if (_disposed || unavailableReason != null) return;
    try {
      await _ensureWorker();
    } catch (_) {}
  }

  /// 修剪临时 GPU 显存池，保留已加载模型与管线温热状态。
  void trimMemory() {
    _workerPort?.send(const <String, Object?>{'type': 'trim'});
  }

  Future<String> _resolvePipelineCacheDir() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'kira_ncnn_cache'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir.path;
    } catch (_) {
      return '';
    }
  }

  Future<void> _ensureWorker() {
    if (_workerPort != null && !_disposed) {
      return Future<void>.value();
    }
    return _serializeLifecycle<void>(() async {
      if (_disposed) {
        throw const ReaderRestoreUnavailableException('AI 超分引擎已释放');
      }
      if (unavailableReason != null) {
        throw ReaderRestoreUnavailableException(unavailableReason!);
      }
      if (_workerPort != null) return;

      _ensureNativeGenHooks();
      final cacheDir = await _resolvePipelineCacheDir();
      final mainPort = ReceivePort();
      _mainPort = mainPort;
      final readyCompleter = Completer<Map<String, Object?>>();

      _portSub = mainPort.listen((dynamic message) {
        if (message is! Map) return;
        final type = message['type'] as String?;
        if (type == 'ready') {
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(message.cast<String, Object?>());
          }
          return;
        }
        if (type == 'result') {
          final jobId = message['jobId'] as int;
          final job = _pending.remove(jobId);
          if (job == null || job.isCompleted) return;
          final status = message['status'] as String;
          if (status == 'ok') {
            final ttd = message['rgba'] as TransferableTypedData;
            final backend = message['backend'] as String? ?? '';
            if (backend.isNotEmpty) _activeBackendName = backend;
            final tile = (message['tileSize'] as num?)?.toInt() ?? 0;
            if (tile > 0) _lastTileSize = tile;
            job.complete(
              ReaderSuperResRawOutput(
                rgba: ttd.materialize().asUint8List(),
                width: message['width'] as int,
                height: message['height'] as int,
                backendName: backend,
              ),
            );
          } else if (status == 'cancelled') {
            job.completeError(const ReaderRestoreCancelledException());
          } else if (status == 'unavailable') {
            final reason = message['error'] as String? ?? 'ncnn 超分引擎不可用';
            _unavailableReason = reason;
            job.completeError(ReaderRestoreUnavailableException(reason));
          } else {
            job.completeError(
              StateError(message['error'] as String? ?? 'ncnn 推理失败'),
            );
          }
          return;
        }
        if (type == 'fileResult') {
          final jobId = message['jobId'] as int;
          final job = _pendingFile.remove(jobId);
          if (job == null || job.isCompleted) return;
          final status = message['status'] as String;
          if (status == 'ok') {
            final backend = message['backend'] as String? ?? '';
            if (backend.isNotEmpty) _activeBackendName = backend;
            final tile = (message['tileSize'] as num?)?.toInt() ?? 0;
            final budget = (message['heapBudgetMb'] as num?)?.toInt() ?? 0;
            if (tile > 0) _lastTileSize = tile;
            if (budget > 0) _heapBudgetMb = budget;
            job.complete(
              ReaderSuperResFileOutput(
                width: message['width'] as int,
                height: message['height'] as int,
                backendName: backend,
                tileSize: tile,
                heapBudgetMb: budget,
              ),
            );
          } else if (status == 'cancelled') {
            job.completeError(const ReaderRestoreCancelledException());
          } else if (status == 'unavailable') {
            final reason = message['error'] as String? ?? 'ncnn 超分引擎不可用';
            _unavailableReason = reason;
            job.completeError(ReaderRestoreUnavailableException(reason));
          } else {
            job.completeError(
              StateError(message['error'] as String? ?? 'ncnn 推理失败'),
            );
          }
        }
      });

      final libPath = libraryPath ?? 'libkira_ncnn_sr.so';
      await Isolate.spawn(_ncnnWorkerEntry, <String, Object?>{
        'replyPort': mainPort.sendPort,
        'libraryPath': libPath,
        'useGpuMode': useGpuMode,
        'cacheDir': cacheDir,
      }, debugName: 'kira-ncnn-sr');

      final ready = await readyCompleter.future;
      final ok = ready['ok'] as bool? ?? false;
      if (!ok) {
        final reason = ready['error'] as String? ?? '无法初始化 ncnn 超分引擎';
        _unavailableReason = reason;
        await _shutdownWorkerLocked();
        throw ReaderRestoreUnavailableException(reason);
      }

      _workerPort = ready['port'] as SendPort;
      _activeBackendName = ready['backend'] as String?;
      _heapBudgetMb = (ready['heapBudgetMb'] as num?)?.toInt() ?? 0;
    });
  }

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
    final port = _workerPort;
    if (port == null) {
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'ncnn 超分引擎不可用',
      );
    }

    final nativeGen = _nativeCurrentGen?.call() ?? 0;
    final jobId = _nextJobId++;
    final completer = Completer<ReaderSuperResRawOutput>();
    _pending[jobId] = completer;

    port.send(<String, Object?>{
      'type': 'run',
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
      'rgba': TransferableTypedData.fromList([srcRgba]),
      'width': width,
      'height': height,
      'nativeGen': nativeGen,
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
      if (deleteRawInAfter) unawaited(_tryDeleteFileAsync(rawInPath));
      throw const ReaderRestoreCancelledException();
    }
    final port = _workerPort;
    if (port == null) {
      if (deleteRawInAfter) unawaited(_tryDeleteFileAsync(rawInPath));
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'ncnn 超分引擎不可用',
      );
    }

    final nativeGen = _nativeCurrentGen?.call() ?? 0;
    final jobId = _nextJobId++;
    final completer = Completer<ReaderSuperResFileOutput>();
    _pendingFile[jobId] = completer;

    port.send(<String, Object?>{
      'type': 'runFile',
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
      'rawInPath': rawInPath,
      'rawOutPath': rawOutPath,
      'deleteRawInAfter': deleteRawInAfter,
      'width': width,
      'height': height,
      'nativeGen': nativeGen,
    });

    return completer.future;
  }

  Future<void> _shutdownWorkerLocked() async {
    setUiBusy(false);
    // 先递增原子取消代次，让正在执行的 tile 立刻安全跳出。
    try {
      _nativeBumpGen?.call();
    } catch (_) {}
    final port = _workerPort;
    if (port != null) {
      final ack = ReceivePort();
      port.send(<String, Object?>{'type': 'shutdown', 'ack': ack.sendPort});
      await ack.first.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      ack.close();
    }
    _workerPort = null;
    await _portSub?.cancel();
    _portSub = null;
    _mainPort?.close();
    _mainPort = null;

    for (final job in _pending.values) {
      if (!job.isCompleted) {
        job.completeError(const ReaderRestoreCancelledException());
      }
    }
    _pending.clear();
    for (final job in _pendingFile.values) {
      if (!job.isCompleted) {
        job.completeError(const ReaderRestoreCancelledException());
      }
    }
    _pendingFile.clear();
  }

  @override
  Future<void> releaseResources() {
    return _serializeLifecycle<void>(_shutdownWorkerLocked);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await releaseResources();
  }
}

void _tryDeleteFileSync(String path) {
  try {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}

Future<void> _tryDeleteFileAsync(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

void _writeBytesAtomicallySync(String path, Uint8List bytes) {
  const chunkSize = 1 << 20; // 1 MiB 分块落盘，降低大块 I/O 瞬时内存尖峰。
  final target = File(path);
  target.parent.createSync(recursive: true);
  final tmp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    final raf = tmp.openSync(mode: FileMode.writeOnly);
    try {
      for (var offset = 0; offset < bytes.length; offset += chunkSize) {
        final end = offset + chunkSize < bytes.length
            ? offset + chunkSize
            : bytes.length;
        raf.writeFromSync(bytes, offset, end);
      }
    } finally {
      raf.closeSync();
    }
    try {
      tmp.renameSync(target.path);
    } catch (_) {
      if (target.existsSync()) target.deleteSync();
      tmp.renameSync(target.path);
    }
  } catch (_) {
    _tryDeleteFileSync(tmp.path);
    rethrow;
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

  final alloc = lib.lookupFunction<_NcnnAllocNative, _NcnnAllocDart>(
    'kira_ncnn_alloc',
  );
  final free = lib.lookupFunction<_NcnnFreeNative, _NcnnFreeDart>(
    'kira_ncnn_free',
  );
  final create = lib.lookupFunction<_NcnnCreateNative, _NcnnCreateDart>(
    'kira_ncnn_create',
  );
  final destroy = lib.lookupFunction<_NcnnDestroyNative, _NcnnDestroyDart>(
    'kira_ncnn_destroy',
  );
  final backendNameFn = lib
      .lookupFunction<_NcnnBackendNameNative, _NcnnBackendNameDart>(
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
  _NcnnGenOpDart? currentGenFn;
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
    currentGenFn = lib.lookupFunction<_NcnnGenOpNative, _NcnnGenOpDart>(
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
  final cacheDirPtr = _allocCString(alloc, cacheDir);
  final engine = create(useGpuMode, cacheDirPtr, errPtr, errCap);
  free(cacheDirPtr.cast());

  if (engine == ffi.nullptr) {
    final msg = _readCString(errPtr, errCap);
    free(errPtr.cast());
    replyPort.send(<String, Object?>{
      'type': 'ready',
      'ok': false,
      'error': msg.isEmpty ? '无法初始化 ncnn 超分引擎' : msg,
    });
    return;
  }

  String? loadedModelKey;
  final cmdPort = ReceivePort();

  replyPort.send(<String, Object?>{
    'type': 'ready',
    'ok': true,
    'port': cmdPort.sendPort,
    'backend': _readCString(backendNameFn(engine), 128),
    'heapBudgetMb': heapBudgetFn?.call(engine) ?? 0,
  });

  cmdPort.listen((dynamic raw) {
    if (raw is! Map) return;
    final type = raw['type'] as String?;
    if (type == 'trim') {
      trimMemFn?.call(engine);
      return;
    }
    if (type == 'shutdown') {
      final ack = raw['ack'] as SendPort?;
      destroy(engine);
      free(errPtr.cast());
      cmdPort.close();
      ack?.send(true);
      return;
    }
    if (type != 'run' && type != 'runFile') return;

    final isFileMode = type == 'runFile';
    final resultType = isFileMode ? 'fileResult' : 'result';
    final jobId = raw['jobId'] as int;
    final modelId = raw['modelId'] as String;
    final paramPath = raw['paramPath'] as String;
    final binPath = raw['binPath'] as String;
    final inputBlob = raw['inputBlob'] as String;
    final outputBlob = raw['outputBlob'] as String;
    final scale = raw['scale'] as int;
    final prepadding = raw['prepadding'] as int;
    final syncGap = raw['syncGap'] as int;
    final tileSize = (raw['tileSize'] as num?)?.toInt() ?? 0;
    final width = raw['width'] as int;
    final height = raw['height'] as int;
    final expectedNativeGen = (raw['nativeGen'] as num?)?.toInt() ?? 0;
    final rawInPath = raw['rawInPath'] as String?;
    final rawOutPath = raw['rawOutPath'] as String?;
    final deleteRawInAfter = raw['deleteRawInAfter'] as bool? ?? true;

    void cleanupRawIn() {
      if (isFileMode && deleteRawInAfter && rawInPath != null) {
        _tryDeleteFileSync(rawInPath);
      }
    }

    bool isSuperseded() =>
        expectedNativeGen > 0 &&
        currentGenFn != null &&
        currentGenFn() != expectedNativeGen;

    if (isSuperseded()) {
      cleanupRawIn();
      replyPort.send(<String, Object?>{
        'type': resultType,
        'jobId': jobId,
        'status': 'cancelled',
      });
      return;
    }

    final modelKey = '$modelId|$paramPath|$binPath|$scale|$prepadding|$syncGap';
    if (loadedModelKey != modelKey) {
      final paramPtr = _allocCString(alloc, paramPath);
      final binPtr = _allocCString(alloc, binPath);
      final inPtr = _allocCString(alloc, inputBlob);
      final outPtr = _allocCString(alloc, outputBlob);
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
        cleanupRawIn();
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'error',
          'error': _readCString(errPtr, errCap),
        });
        return;
      }
      loadedModelKey = modelKey;
    }

    final srcByteLen = width * height * 4;
    final outW = width * scale;
    final outH = height * scale;
    final dstByteLen = outW * outH * 4;
    final srcPtr = alloc(srcByteLen).cast<ffi.Uint8>();
    final dstPtr = alloc(dstByteLen).cast<ffi.Uint8>();
    if (srcPtr == ffi.nullptr || dstPtr == ffi.nullptr) {
      if (srcPtr != ffi.nullptr) free(srcPtr.cast());
      if (dstPtr != ffi.nullptr) free(dstPtr.cast());
      cleanupRawIn();
      replyPort.send(<String, Object?>{
        'type': resultType,
        'jobId': jobId,
        'status': 'error',
        'error': '内存不足，无法分配超分缓冲区',
      });
      return;
    }

    var srcFreed = false;
    void releaseSrcEarly() {
      if (!srcFreed) {
        free(srcPtr.cast());
        srcFreed = true;
      }
    }

    try {
      if (isFileMode) {
        final inFile = File(rawInPath!);
        if (!inFile.existsSync() || inFile.lengthSync() != srcByteLen) {
          cleanupRawIn();
          replyPort.send(<String, Object?>{
            'type': resultType,
            'jobId': jobId,
            'status': 'error',
            'error': '输入原始像素文件缺失或大小不匹配',
          });
          return;
        }
        final raf = inFile.openSync();
        try {
          final dstView = srcPtr.asTypedList(srcByteLen);
          var offset = 0;
          while (offset < srcByteLen) {
            final read = raf.readIntoSync(dstView, offset, srcByteLen);
            if (read <= 0) break;
            offset += read;
          }
          if (offset != srcByteLen) {
            replyPort.send(<String, Object?>{
              'type': resultType,
              'jobId': jobId,
              'status': 'error',
              'error': '读取输入原始像素文件不完整',
            });
            return;
          }
        } finally {
          raf.closeSync();
          cleanupRawIn();
        }
      } else {
        final rgbaTtd = raw['rgba'] as TransferableTypedData;
        final srcBytes = rgbaTtd.materialize().asUint8List();
        srcPtr.asTypedList(srcByteLen).setAll(0, srcBytes);
      }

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
      // 推理完成后立即释放源 RGBA 原生缓冲（~14 MiB），降低写盘/拷贝期间峰值 RSS。
      releaseSrcEarly();

      if (rc == 1) {
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'cancelled',
        });
        return;
      }
      if (rc != 0) {
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'error',
          'error': _readCString(errPtr, errCap),
        });
        return;
      }
      if (isSuperseded()) {
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'cancelled',
        });
        return;
      }

      final backendName = _readCString(backendNameFn(engine), 128);
      final actualTile = lastTileFn?.call(engine) ?? tileSize;
      final budgetMb = heapBudgetFn?.call(engine) ?? 0;
      if (isFileMode) {
        _writeBytesAtomicallySync(rawOutPath!, dstPtr.asTypedList(dstByteLen));
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'ok',
          'width': outW,
          'height': outH,
          'backend': backendName,
          'tileSize': actualTile,
          'heapBudgetMb': budgetMb,
        });
      } else {
        final outCopy = Uint8List.fromList(dstPtr.asTypedList(dstByteLen));
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'ok',
          'width': outW,
          'height': outH,
          'backend': backendName,
          'tileSize': actualTile,
          'rgba': TransferableTypedData.fromList([outCopy]),
        });
      }
    } catch (e) {
      replyPort.send(<String, Object?>{
        'type': resultType,
        'jobId': jobId,
        'status': 'error',
        'error': '$e',
      });
    } finally {
      releaseSrcEarly();
      free(dstPtr.cast());
    }
  });
}

class _CachedSrEntry {
  final String sourceKey;
  final ui.Image image;
  final int byteSize;
  final String backendName;

  const _CachedSrEntry({
    required this.sourceKey,
    required this.image,
    required this.byteSize,
    required this.backendName,
  });
}

/// 协调 ncnn AI 2× 超分推理、128 MiB / 6 张内存 LRU、持久化磁盘缓存、低清过滤与多页预热。
class ReaderSuperResController {
  final ReaderSuperResBackend _backend;

  ReaderSuperResController({ReaderSuperResBackend? backend})
    : _backend = backend ?? NcnnSuperResBackend();

  final LinkedHashMap<String, _CachedSrEntry> _cache = LinkedHashMap();
  int _cachedBytes = 0;
  int _generation = 0;
  bool _activeBusy = false;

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
    final key = _cacheKey(sourceKey, width, height, modelId);
    final entry = _cache.remove(key);
    if (entry == null) return null;
    _cache[key] = entry;
    return ReaderSuperResOutput(
      image: entry.image.clone(),
      elapsedMs: 0,
      cacheHit: true,
      backendName: entry.backendName,
    );
  }

  /// 供图片查看器按 sourceKey 取回已缓存的 AI 超分图（调用方负责 dispose）。
  ui.Image? peekCachedForViewer(String sourceKey) {
    _CachedSrEntry? match;
    for (final entry in _cache.values) {
      if (entry.sourceKey == sourceKey) {
        match = entry;
      }
    }
    return match?.image.clone();
  }

  int bumpGeneration() {
    _generation++;
    _backend.notifyGenerationChanged(_generation);
    return _generation;
  }

  Future<ReaderSuperResOutput> upscaleImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required InstalledSrModel model,
    required bool onlyLowRes,
  }) async {
    final width = sourceImage.width;
    final height = sourceImage.height;
    final scale = model.spec.scale;
    if (!isUpscaleImageSizeAllowed(width, height, scale: scale)) {
      throw const ReaderRestoreUnavailableException('too_large');
    }
    if (onlyLowRes && !isLowResForUpscale(width, height)) {
      throw const ReaderRestoreUnavailableException('skipped_high_res');
    }

    final cached = peekCached(
      sourceKey: sourceKey,
      width: width,
      height: height,
      modelId: model.spec.id,
    );
    if (cached != null) return cached;

    final key = _cacheKey(sourceKey, width, height, model.spec.id);
    final reqGen = bumpGeneration();
    _activeBusy = true;
    final sw = Stopwatch()..start();
    final ownedSrc = sourceImage.clone();

    try {
      // 先查持久化磁盘缓存（预热本话或历史已算结果可直接秒出）
      final diskImg = await ReaderSrDiskCache.instance.readImage(key);
      if (diskImg != null) {
        if (reqGen != _generation) {
          diskImg.dispose();
          throw const ReaderRestoreCancelledException();
        }
        sw.stop();
        final byteSize = diskImg.width * diskImg.height * 4;
        final backend = _backend.activeBackendName ?? 'AI 2×';
        _putCache(key, sourceKey, diskImg, byteSize, backend);
        return ReaderSuperResOutput(
          image: diskImg.clone(),
          elapsedMs: sw.elapsedMilliseconds,
          cacheHit: true,
          backendName: backend,
        );
      }

      if (unavailableReason != null) {
        throw ReaderRestoreUnavailableException(unavailableReason!);
      }

      final byteData = await ownedSrc.toByteData();
      if (reqGen != _generation) throw const ReaderRestoreCancelledException();
      if (byteData == null) {
        throw StateError('无法读取源图像素数据');
      }
      final srcRgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );

      final raw = await _backend.upscaleRgba(
        model: model,
        srcRgba: srcRgba,
        width: width,
        height: height,
        requestGeneration: reqGen,
      );
      if (reqGen != _generation) throw const ReaderRestoreCancelledException();

      final decoded = await _decodeRgbaImage(raw.rgba, raw.width, raw.height);
      if (reqGen != _generation) {
        decoded.dispose();
        throw const ReaderRestoreCancelledException();
      }

      sw.stop();
      final byteSize = raw.width * raw.height * 4;
      _putCache(key, sourceKey, decoded, byteSize, raw.backendName);
      unawaited(ReaderSrDiskCache.instance.writeImage(key, decoded));

      return ReaderSuperResOutput(
        image: decoded.clone(),
        elapsedMs: sw.elapsedMilliseconds,
        cacheHit: false,
        backendName: raw.backendName,
      );
    } finally {
      ownedSrc.dispose();
      if (reqGen == _generation) {
        _activeBusy = false;
      }
    }
  }

  /// 后台预热（支持多页与「预热本话」）：仅在空闲且未命中内存/磁盘缓存时运行。
  Future<void> prefetchImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required InstalledSrModel model,
    required bool onlyLowRes,
    bool forceDiskWarmup = false,
  }) async {
    if ((!forceDiskWarmup && _activeBusy) || unavailableReason != null) return;
    final width = sourceImage.width;
    final height = sourceImage.height;
    final scale = model.spec.scale;
    if (!isUpscaleImageSizeAllowed(width, height, scale: scale)) return;
    if (onlyLowRes && !isLowResForUpscale(width, height)) return;

    final key = _cacheKey(sourceKey, width, height, model.spec.id);
    if (_cache.containsKey(key)) return;
    if (await ReaderSrDiskCache.instance.contains(key)) {
      if (!forceDiskWarmup) {
        final diskImg = await ReaderSrDiskCache.instance.readImage(key);
        if (diskImg != null) {
          _putCache(
            key,
            sourceKey,
            diskImg,
            diskImg.width * diskImg.height * 4,
            _backend.activeBackendName ?? 'AI 2×',
          );
        }
      }
      return;
    }

    final reqGen = _generation;
    _backend.notifyGenerationChanged(reqGen);
    final ownedSrc = sourceImage.clone();
    try {
      final byteData = await ownedSrc.toByteData();
      if (reqGen != _generation || byteData == null) return;
      final srcRgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final raw = await _backend.upscaleRgba(
        model: model,
        srcRgba: srcRgba,
        width: width,
        height: height,
        requestGeneration: reqGen,
      );
      if (reqGen != _generation) return;
      final decoded = await _decodeRgbaImage(raw.rgba, raw.width, raw.height);
      if (reqGen != _generation) {
        decoded.dispose();
        return;
      }
      await ReaderSrDiskCache.instance.writeImage(key, decoded);
      if (forceDiskWarmup) {
        decoded.dispose();
      } else {
        _putCache(
          key,
          sourceKey,
          decoded,
          raw.width * raw.height * 4,
          raw.backendName,
        );
      }
    } on ReaderRestoreCancelledException {
      // 用户翻页或切模型导致预热中止，静默忽略。
    } catch (_) {
      // 预热失败不影响前台阅读。
    } finally {
      ownedSrc.dispose();
    }
  }

  void _disposeImageSafely(ui.Image image) {
    try {
      final binding = SchedulerBinding.instance;
      if (binding.schedulerPhase != SchedulerPhase.idle ||
          binding.hasScheduledFrame) {
        binding.addPostFrameCallback((_) => image.dispose());
        return;
      }
    } catch (_) {}
    image.dispose();
  }

  void _putCache(
    String key,
    String sourceKey,
    ui.Image image,
    int byteSize,
    String backendName,
  ) {
    final old = _cache.remove(key);
    if (old != null) {
      _cachedBytes -= old.byteSize;
      _disposeImageSafely(old.image);
    }
    _cache[key] = _CachedSrEntry(
      sourceKey: sourceKey,
      image: image,
      byteSize: byteSize,
      backendName: backendName,
    );
    _cachedBytes += byteSize;

    while (_cache.length > kReaderSrMaxCachedOutputs ||
        (_cachedBytes > kReaderSrMaxCacheBytes && _cache.length > 1)) {
      final evictKey = _cache.keys.first;
      final evicted = _cache.remove(evictKey)!;
      _cachedBytes -= evicted.byteSize;
      _disposeImageSafely(evicted.image);
    }
  }

  Future<ui.Image> _decodeRgbaImage(Uint8List rgba, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  Future<void> releaseResources() async {
    bumpGeneration();
    clearCache();
    await _backend.releaseResources();
  }

  void clearCache() {
    for (final entry in _cache.values) {
      _disposeImageSafely(entry.image);
    }
    _cache.clear();
    _cachedBytes = 0;
  }

  Future<void> dispose() async {
    bumpGeneration();
    clearCache();
    await _backend.dispose();
  }
}
