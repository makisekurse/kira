import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/reader_settings.dart';
import 'reader_ncnn_sr_engine.dart';
import 'reader_sr_disk_cache.dart';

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

typedef _AllocNative = ffi.Pointer<ffi.Void> Function(ffi.Size);
typedef _AllocDart = ffi.Pointer<ffi.Void> Function(int);
typedef _FreeNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Void>);
typedef _CreateNative =
    ffi.Pointer<ffi.Void> Function(ffi.Int32, ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _CreateDart =
    ffi.Pointer<ffi.Void> Function(int, ffi.Pointer<ffi.Uint8>, int);
typedef _DestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _DestroyDart = void Function(ffi.Pointer<ffi.Void>);
typedef _DeviceNameNative =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef _DeviceNameDart =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef _SetCacheDirNative =
    ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Uint8>);
typedef _SetCacheDirDart =
    int Function(ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Uint8>);
typedef _GenOpNative = ffi.Int32 Function();
typedef _GenOpDart = int Function();
typedef _UiBusyOpNative = ffi.Void Function(ffi.Int32);
typedef _UiBusyOpDart = void Function(int);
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
typedef _RunTileNative =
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
typedef _RunTileDart =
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
typedef _RunImageNative =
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
typedef _RunImageDart =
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

ffi.Pointer<ffi.Uint8> _allocRestoreCString(_AllocDart alloc, String text) {
  final encoded = utf8.encode(text);
  final ptr = alloc(encoded.length + 1).cast<ffi.Uint8>();
  final list = ptr.asTypedList(encoded.length + 1);
  list.setAll(0, encoded);
  list[encoded.length] = 0;
  return ptr;
}

/// 专职串行后台 Isolate：持有单个 Vulkan 设备/管线缓存与 2 组模型，整图单 FFI + 原子取消。
class VulkanRestoreBackend implements ReaderRestoreFileBackend {
  final String? libraryPath;
  final bool allowSoftware;

  VulkanRestoreBackend({this.libraryPath, this.allowSoftware = false});

  String? _unavailableReason;
  String? _activeDeviceName;
  SendPort? _workerPort;
  ReceivePort? _mainPort;
  StreamSubscription<dynamic>? _portSub;
  Future<void> _lifecycleTail = Future<void>.value();
  int _currentGeneration = 0;
  bool _disposed = false;

  bool _nativeGenResolved = false;
  _GenOpDart? _nativeBumpGen;
  _GenOpDart? _nativeCurrentGen;
  _UiBusyOpDart? _nativeSetUiBusy;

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

  void _ensureNativeGenHooks() {
    if (_nativeGenResolved) return;
    _nativeGenResolved = true;
    if (unavailableReason != null) return;
    try {
      final lib = ffi.DynamicLibrary.open(libraryPath ?? 'libkira_restore.so');
      _nativeBumpGen = lib.lookupFunction<_GenOpNative, _GenOpDart>(
        'kira_restore_bump_generation',
      );
      _nativeCurrentGen = lib.lookupFunction<_GenOpNative, _GenOpDart>(
        'kira_restore_current_generation',
      );
      try {
        _nativeSetUiBusy = lib.lookupFunction<_UiBusyOpNative, _UiBusyOpDart>(
          'kira_restore_set_ui_busy',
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

  void setUiBusy(bool busy) {
    _ensureNativeGenHooks();
    try {
      _nativeSetUiBusy?.call(busy ? 1 : 0);
    } catch (_) {}
  }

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
    _ensureNativeGenHooks();
    try {
      _nativeBumpGen?.call();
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

  Future<void> warmUp() async {
    if (_disposed || unavailableReason != null) return;
    try {
      await _ensureWorker();
    } catch (_) {}
  }

  Future<String> _resolvePipelineCacheDir() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'kira_restore_cache'));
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
        throw const ReaderRestoreUnavailableException('修复引擎已释放');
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
          final jobModelId = _jobModelIds.remove(jobId);
          final job = _pending.remove(jobId);
          if (job == null || job.isCompleted) return;
          final status = message['status'] as String;
          if (status == 'ok') {
            if (jobModelId != null) _recordUploadedModel(jobModelId);
            final ttd = message['rgba'] as TransferableTypedData;
            job.complete(ttd.materialize().asUint8List());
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
          return;
        }
        if (type == 'fileResult') {
          final jobId = message['jobId'] as int;
          final jobModelId = _jobModelIds.remove(jobId);
          final job = _pendingFile.remove(jobId);
          if (job == null || job.isCompleted) return;
          final status = message['status'] as String;
          if (status == 'ok') {
            if (jobModelId != null) _recordUploadedModel(jobModelId);
            final dev = message['device'] as String? ?? _activeDeviceName ?? '';
            if (dev.isNotEmpty) _activeDeviceName = dev;
            job.complete(
              ReaderRestoreFileOutput(
                width: message['width'] as int,
                height: message['height'] as int,
                backendName: dev.isEmpty ? 'Vulkan' : 'Vulkan ($dev)',
              ),
            );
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
      });

      final libPath = libraryPath ?? 'libkira_restore.so';
      await Isolate.spawn(_vulkanWorkerEntry, <String, Object?>{
        'replyPort': mainPort.sendPort,
        'libraryPath': libPath,
        'allowSoftware': allowSoftware,
        'cacheDir': cacheDir,
      }, debugName: 'kira-vulkan-restore');

      final ready = await readyCompleter.future;
      final ok = ready['ok'] as bool? ?? false;
      if (!ok) {
        final reason = ready['error'] as String? ?? '设备不支持 Vulkan 修复';
        _unavailableReason = reason;
        await _shutdownWorkerLocked();
        throw ReaderRestoreUnavailableException(reason);
      }

      _workerPort = ready['port'] as SendPort;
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
    final port = _workerPort;
    if (port == null) {
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'Vulkan 修复不可用',
      );
    }

    final nativeGen = _nativeCurrentGen?.call() ?? 0;
    final jobId = _nextJobId++;
    final completer = Completer<Uint8List>();
    _pending[jobId] = completer;
    _jobModelIds[jobId] = modelId;
    final needPack = !_uploadedModelLru.contains(modelId);

    port.send(<String, Object?>{
      'type': 'run',
      'jobId': jobId,
      'modelId': modelId,
      if (needPack) 'pack': TransferableTypedData.fromList([packBytes]),
      'rgba': TransferableTypedData.fromList([srcRgba]),
      'width': width,
      'height': height,
      'tileSize': tileSize,
      'nativeGen': nativeGen,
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
      if (deleteRawInAfter) unawaited(_tryDeleteRestoreFileAsync(rawInPath));
      throw const ReaderRestoreCancelledException();
    }
    final port = _workerPort;
    if (port == null) {
      if (deleteRawInAfter) unawaited(_tryDeleteRestoreFileAsync(rawInPath));
      throw ReaderRestoreUnavailableException(
        _unavailableReason ?? 'Vulkan 修复不可用',
      );
    }

    final nativeGen = _nativeCurrentGen?.call() ?? 0;
    final jobId = _nextJobId++;
    final completer = Completer<ReaderRestoreFileOutput>();
    _pendingFile[jobId] = completer;
    _jobModelIds[jobId] = modelId;
    final needPack = !_uploadedModelLru.contains(modelId);

    port.send(<String, Object?>{
      'type': 'runFile',
      'jobId': jobId,
      'modelId': modelId,
      if (needPack) 'pack': TransferableTypedData.fromList([packBytes]),
      'rawInPath': rawInPath,
      'rawOutPath': rawOutPath,
      'deleteRawInAfter': deleteRawInAfter,
      'width': width,
      'height': height,
      'tileSize': tileSize,
      'nativeGen': nativeGen,
    });

    return completer.future;
  }

  Future<void> _shutdownWorkerLocked() async {
    setUiBusy(false);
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
    _uploadedModelLru.clear();
    _jobModelIds.clear();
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
  Future<void> releaseGpuResources() {
    return _serializeLifecycle<void>(_shutdownWorkerLocked);
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    await releaseGpuResources();
  }
}

void _tryDeleteRestoreFileSync(String path) {
  try {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}

Future<void> _tryDeleteRestoreFileAsync(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

void _writeRestoreBytesAtomicallySync(String path, Uint8List bytes) {
  const chunkSize = 1 << 20;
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
    _tryDeleteRestoreFileSync(tmp.path);
    rethrow;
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

  final alloc = lib.lookupFunction<_AllocNative, _AllocDart>(
    'kira_restore_alloc',
  );
  final free = lib.lookupFunction<_FreeNative, _FreeDart>('kira_restore_free');
  final create = lib.lookupFunction<_CreateNative, _CreateDart>(
    'kira_restore_create',
  );
  final destroy = lib.lookupFunction<_DestroyNative, _DestroyDart>(
    'kira_restore_destroy',
  );
  final loadModel = lib.lookupFunction<_LoadModelNative, _LoadModelDart>(
    'kira_restore_load_model',
  );
  _DeviceNameDart? deviceNameFn;
  _SetCacheDirDart? setCacheDirFn;
  _GenOpDart? currentGenFn;
  _GetModelScaleDart? getModelScale;
  _RunImageDart? runImageFn;
  try {
    deviceNameFn = lib.lookupFunction<_DeviceNameNative, _DeviceNameDart>(
      'kira_restore_device_name',
    );
  } catch (_) {}
  try {
    setCacheDirFn = lib.lookupFunction<_SetCacheDirNative, _SetCacheDirDart>(
      'kira_restore_set_cache_dir',
    );
  } catch (_) {}
  try {
    currentGenFn = lib.lookupFunction<_GenOpNative, _GenOpDart>(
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
    runImageFn = lib.lookupFunction<_RunImageNative, _RunImageDart>(
      'kira_restore_run_image',
    );
  } catch (_) {}
  final runTile = lib.lookupFunction<_RunTileNative, _RunTileDart>(
    'kira_restore_run_tile',
  );

  const errCap = 512;
  final errPtr = alloc(errCap).cast<ffi.Uint8>();
  final engine = create(allowSoftware ? 1 : 0, errPtr, errCap);
  if (engine == ffi.nullptr) {
    final msg = _readCString(errPtr, errCap);
    free(errPtr.cast());
    replyPort.send(<String, Object?>{
      'type': 'ready',
      'ok': false,
      'error': msg.isEmpty ? '设备不支持 Vulkan 修复' : msg,
    });
    return;
  }

  if (cacheDir.isNotEmpty && setCacheDirFn != null) {
    final dirPtr = _allocRestoreCString(alloc, cacheDir);
    setCacheDirFn(engine, dirPtr);
    free(dirPtr.cast());
  }

  final deviceName = deviceNameFn != null
      ? _readCString(deviceNameFn(engine), 128)
      : '';
  // 与原生层 kMaxCachedModels = 2 保持一致的 LRU 列表。
  final loadedModelsLru = <int>[];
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
    final modelId = raw['modelId'] as int;
    final width = raw['width'] as int;
    final height = raw['height'] as int;
    final tileSize = (raw['tileSize'] as num?)?.toInt() ?? 384;
    final expectedNativeGen = (raw['nativeGen'] as num?)?.toInt() ?? 0;
    final packTtd = raw['pack'] as TransferableTypedData?;
    final rawInPath = raw['rawInPath'] as String?;
    final rawOutPath = raw['rawOutPath'] as String?;
    final deleteRawInAfter = raw['deleteRawInAfter'] as bool? ?? true;

    void cleanupRawIn() {
      if (isFileMode && deleteRawInAfter && rawInPath != null) {
        _tryDeleteRestoreFileSync(rawInPath);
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

    if (!loadedModelsLru.contains(modelId)) {
      if (packTtd == null) {
        cleanupRawIn();
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'error',
          'error': '缺少修复模型权重包，请重试',
        });
        return;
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
        cleanupRawIn();
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'error',
          'error': _readCString(errPtr, errCap),
        });
        return;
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
    final safeScale = modelScale >= 2 ? 2 : 1;
    final outW = width * safeScale;
    final outH = height * safeScale;
    final srcByteLen = width * height * 4;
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
        'error': '内存不足，无法分配画质增强缓冲区',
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
      } else {
        const legacyTile = 256;
        for (var y = 0; y < height; y += legacyTile) {
          for (var x = 0; x < width; x += legacyTile) {
            if (isSuperseded()) {
              replyPort.send(<String, Object?>{
                'type': resultType,
                'jobId': jobId,
                'status': 'cancelled',
              });
              return;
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
              replyPort.send(<String, Object?>{
                'type': resultType,
                'jobId': jobId,
                'status': 'error',
                'error': _readCString(errPtr, errCap),
              });
              return;
            }
          }
        }
        releaseSrcEarly();
      }

      if (isSuperseded()) {
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'cancelled',
        });
        return;
      }

      if (isFileMode) {
        _writeRestoreBytesAtomicallySync(
          rawOutPath!,
          dstPtr.asTypedList(dstByteLen),
        );
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'ok',
          'width': outW,
          'height': outH,
          'device': deviceName,
        });
      } else {
        final outCopy = Uint8List.fromList(dstPtr.asTypedList(dstByteLen));
        replyPort.send(<String, Object?>{
          'type': resultType,
          'jobId': jobId,
          'status': 'ok',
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

class _CachedRestoreEntry {
  final String sourceKey;
  final ui.Image image;
  final int byteSize;
  const _CachedRestoreEntry(this.sourceKey, this.image, this.byteSize);
}

/// 协调模型资源加载、128 MiB/6 张内存 LRU、持久化磁盘缓存、会话代次取消、预热与 GPU 资源回收。
class ReaderRestoreController {
  final ReaderRestoreBackend _backend;
  final Future<Uint8List> Function(String assetPath) _packLoader;

  ReaderRestoreController({
    ReaderRestoreBackend? backend,
    Future<Uint8List> Function(String assetPath)? packLoader,
  }) : _backend = backend ?? VulkanRestoreBackend(),
       _packLoader = packLoader ?? _defaultAssetPackLoader;

  final LinkedHashMap<String, _CachedRestoreEntry> _cache = LinkedHashMap();
  final Map<String, Uint8List> _packCache = {};
  int _cachedBytes = 0;
  int _generation = 0;
  bool _activeBusy = false;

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
    final key = _cacheKey(sourceKey, width, height, selection);
    final entry = _cache.remove(key);
    if (entry == null) return null;
    _cache[key] = entry;
    return ReaderRestoreOutput(
      image: entry.image.clone(),
      elapsedMs: 0,
      cacheHit: true,
    );
  }

  /// 供图片查看器按 sourceKey 取回最近一次命中的离线增强结果（调用方负责 dispose）。
  ui.Image? peekCachedForViewer(String sourceKey) {
    _CachedRestoreEntry? match;
    for (final entry in _cache.values) {
      if (entry.sourceKey == sourceKey) {
        match = entry;
      }
    }
    return match?.image.clone();
  }

  /// 递增会话代次，立即中断在途的旧分块任务。
  int bumpGeneration() {
    _generation++;
    _backend.notifyGenerationChanged(_generation);
    return _generation;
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
    final scale = selection.scale;
    if (!isRestoreImageSizeAllowed(width, height, scale: scale)) {
      throw const ReaderRestoreUnavailableException('too_large');
    }
    if (onlyLowRes &&
        selection.isUpscale2x &&
        !isLowResForUpscale(width, height)) {
      throw const ReaderRestoreUnavailableException('skipped_high_res');
    }

    final cached = peekCached(
      sourceKey: sourceKey,
      width: width,
      height: height,
      selection: selection,
    );
    if (cached != null) return cached;

    final key = _cacheKey(sourceKey, width, height, selection);
    final reqGen = bumpGeneration();
    _activeBusy = true;
    final sw = Stopwatch()..start();
    final ownedSrc = sourceImage.clone();

    try {
      final diskImg = await ReaderSrDiskCache.instance.readImage(key);
      if (diskImg != null) {
        if (reqGen != _generation) {
          diskImg.dispose();
          throw const ReaderRestoreCancelledException();
        }
        sw.stop();
        _putCache(key, sourceKey, diskImg, diskImg.width * diskImg.height * 4);
        return ReaderRestoreOutput(
          image: diskImg.clone(),
          elapsedMs: sw.elapsedMilliseconds,
          cacheHit: true,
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

      final packBytes = _packCache[selection.assetPath] ??= await _packLoader(
        selection.assetPath,
      );
      if (reqGen != _generation) throw const ReaderRestoreCancelledException();

      final restoredRgba = await _backend.processRgba(
        modelId: selection.modelId,
        packBytes: packBytes,
        srcRgba: srcRgba,
        width: width,
        height: height,
        requestGeneration: reqGen,
      );
      if (reqGen != _generation) throw const ReaderRestoreCancelledException();

      final outWidth = width * scale;
      final outHeight = height * scale;
      final decoded = await _decodeRgbaImage(restoredRgba, outWidth, outHeight);
      if (reqGen != _generation) {
        decoded.dispose();
        throw const ReaderRestoreCancelledException();
      }

      sw.stop();
      final byteSize = outWidth * outHeight * 4;
      _putCache(key, sourceKey, decoded, byteSize);
      unawaited(ReaderSrDiskCache.instance.writeImage(key, decoded));

      return ReaderRestoreOutput(
        image: decoded.clone(),
        elapsedMs: sw.elapsedMilliseconds,
        cacheHit: false,
      );
    } finally {
      ownedSrc.dispose();
      if (reqGen == _generation) {
        _activeBusy = false;
      }
    }
  }

  /// 后台预热（支持多页与「预热本话」），仅在空闲且未命中内存/磁盘缓存时运行。
  Future<void> prefetchImage({
    required String sourceKey,
    required ui.Image sourceImage,
    required ReaderRestoreSelection selection,
    bool onlyLowRes = false,
    bool forceDiskWarmup = false,
  }) async {
    if ((!forceDiskWarmup && _activeBusy) ||
        !selection.isActive ||
        unavailableReason != null) {
      return;
    }
    final width = sourceImage.width;
    final height = sourceImage.height;
    final scale = selection.scale;
    if (!isRestoreImageSizeAllowed(width, height, scale: scale)) return;
    if (onlyLowRes &&
        selection.isUpscale2x &&
        !isLowResForUpscale(width, height)) {
      return;
    }

    final key = _cacheKey(sourceKey, width, height, selection);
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
      final packBytes = _packCache[selection.assetPath] ??= await _packLoader(
        selection.assetPath,
      );
      if (reqGen != _generation) return;
      final restoredRgba = await _backend.processRgba(
        modelId: selection.modelId,
        packBytes: packBytes,
        srcRgba: srcRgba,
        width: width,
        height: height,
        requestGeneration: reqGen,
      );
      if (reqGen != _generation) return;
      final outWidth = width * scale;
      final outHeight = height * scale;
      final decoded = await _decodeRgbaImage(restoredRgba, outWidth, outHeight);
      if (reqGen != _generation) {
        decoded.dispose();
        return;
      }
      await ReaderSrDiskCache.instance.writeImage(key, decoded);
      if (forceDiskWarmup) {
        decoded.dispose();
      } else {
        _putCache(key, sourceKey, decoded, outWidth * outHeight * 4);
      }
    } on ReaderRestoreCancelledException {
      // 用户翻页或切档导致预热中止，静默忽略。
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

  void _putCache(String key, String sourceKey, ui.Image image, int byteSize) {
    final old = _cache.remove(key);
    if (old != null) {
      _cachedBytes -= old.byteSize;
      _disposeImageSafely(old.image);
    }
    _cache[key] = _CachedRestoreEntry(sourceKey, image, byteSize);
    _cachedBytes += byteSize;

    while (_cache.length > kReaderRestoreMaxCachedOutputs ||
        (_cachedBytes > kReaderRestoreMaxCacheBytes && _cache.length > 1)) {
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

  /// 清空修复结果缓存并释放 Vulkan GPU 资源与后台线程（不销毁控制器本身，可随时恢复）。
  Future<void> releaseResources() async {
    bumpGeneration();
    clearCache();
    await _backend.releaseGpuResources();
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
    _packCache.clear();
    await _backend.dispose();
  }
}
