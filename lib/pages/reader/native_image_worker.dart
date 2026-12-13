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

import '../../utils/serial_async_queue.dart';
import 'reader_restore_engine.dart'
    show ReaderRestoreCancelledException, ReaderRestoreUnavailableException;
import 'reader_sr_disk_cache.dart';

typedef NativeAllocNative = ffi.Pointer<ffi.Void> Function(ffi.Size);
typedef NativeAllocDart = ffi.Pointer<ffi.Void> Function(int);
typedef NativeFreeNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef NativeFreeDart = void Function(ffi.Pointer<ffi.Void>);
typedef NativeDestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef NativeDestroyDart = void Function(ffi.Pointer<ffi.Void>);
typedef NativeCStrQueryNative =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef NativeCStrQueryDart =
    ffi.Pointer<ffi.Uint8> Function(ffi.Pointer<ffi.Void>);
typedef NativeGenOpNative = ffi.Int32 Function();
typedef NativeGenOpDart = int Function();
typedef NativeUiBusyOpNative = ffi.Void Function(ffi.Int32);
typedef NativeUiBusyOpDart = void Function(int);

String readNativeCString(ffi.Pointer<ffi.Uint8> ptr, int maxLen) {
  if (ptr == ffi.nullptr) return '';
  final bytes = <int>[];
  for (var i = 0; i < maxLen; i++) {
    final b = ptr[i];
    if (b == 0) break;
    bytes.add(b);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

ffi.Pointer<ffi.Uint8> allocNativeCString(NativeAllocDart alloc, String text) {
  final encoded = utf8.encode(text);
  final ptr = alloc(encoded.length + 1).cast<ffi.Uint8>();
  final list = ptr.asTypedList(encoded.length + 1);
  list.setAll(0, encoded);
  list[encoded.length] = 0;
  return ptr;
}

/// 可复用原生像素缓冲区，避免逐页 48~62 MiB malloc/free 引发的 mmap 与缺页风暴。
/// 空闲修剪或销毁时通过 [release] 彻底归还系统内存。
class NativeScratchBuffer {
  NativeScratchBuffer(this._alloc, this._free);

  final NativeAllocDart _alloc;
  final NativeFreeDart _free;
  ffi.Pointer<ffi.Uint8> _ptr = ffi.nullptr;
  int _capacity = 0;

  ffi.Pointer<ffi.Uint8> ensure(int byteLen) {
    if (_ptr != ffi.nullptr && _capacity >= byteLen) {
      return _ptr;
    }
    release();
    final ptr = _alloc(byteLen).cast<ffi.Uint8>();
    if (ptr != ffi.nullptr) {
      _ptr = ptr;
      _capacity = byteLen;
    }
    return ptr;
  }

  void release() {
    if (_ptr != ffi.nullptr) {
      _free(_ptr.cast());
      _ptr = ffi.nullptr;
      _capacity = 0;
    }
  }
}

void tryDeleteFileSync(String path) {
  try {
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  } catch (_) {}
}

Future<void> tryDeleteFileAsync(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

/// 将原始 RGBA 文件直接读入原生指针缓冲区；返回 null 表示成功，否则返回错误文案。
String? readRawFileIntoNativePtr(
  String rawInPath,
  ffi.Pointer<ffi.Uint8> dstPtr,
  int expectedBytes, {
  bool deleteAfter = true,
}) {
  final inFile = File(rawInPath);
  if (!inFile.existsSync() || inFile.lengthSync() != expectedBytes) {
    if (deleteAfter) tryDeleteFileSync(rawInPath);
    return '输入原始像素文件缺失或大小不匹配';
  }
  final raf = inFile.openSync();
  try {
    final dstView = dstPtr.asTypedList(expectedBytes);
    var offset = 0;
    while (offset < expectedBytes) {
      final read = raf.readIntoSync(dstView, offset, expectedBytes);
      if (read <= 0) break;
      offset += read;
    }
    if (offset != expectedBytes) {
      return '读取输入原始像素文件不完整';
    }
    return null;
  } finally {
    raf.closeSync();
    if (deleteAfter) tryDeleteFileSync(rawInPath);
  }
}

/// 分块（1 MiB）原子落盘原生像素字节，降低大块 I/O 瞬时内存尖峰。
void writeNativeBytesAtomicallySync(String path, Uint8List bytes) {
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
    tryDeleteFileSync(tmp.path);
    rethrow;
  }
}

/// 漫画超分 / 画质修复 Worker Isolate 共用的 `run` / `runFile` 单任务处理骨架：
/// 统一处理代次取消、模型加载校验、复用的原生像素缓冲分配、输入读取与输出写回。
void handleNativeImageWorkerJob({
  required Map<dynamic, dynamic> raw,
  required SendPort replyPort,
  required NativeScratchBuffer srcScratch,
  required NativeScratchBuffer dstScratch,
  required String oomError,
  NativeGenOpDart? currentGenFn,
  required ({int scale, String? error}) Function() ensureModelAndScale,
  required ({
    String status,
    String? error,
    Map<String, Object?> fileExtra,
    Map<String, Object?> memExtra,
  })
  Function(
    ffi.Pointer<ffi.Uint8> srcPtr,
    ffi.Pointer<ffi.Uint8> dstPtr,
    int width,
    int height,
    int expectedNativeGen,
    bool Function() isSuperseded,
  )
  runPixels,
}) {
  final isFileMode = raw['type'] == 'runFile';
  final resultType = isFileMode ? 'fileResult' : 'result';
  final jobId = raw['jobId'] as int;
  final width = raw['width'] as int;
  final height = raw['height'] as int;
  final expectedNativeGen = (raw['nativeGen'] as num?)?.toInt() ?? 0;
  final rawInPath = raw['rawInPath'] as String?;
  final rawOutPath = raw['rawOutPath'] as String?;
  final deleteRawInAfter = raw['deleteRawInAfter'] as bool? ?? true;

  void sendResult(String status, [Map<String, Object?> extra = const {}]) =>
      replyPort.send(<String, Object?>{
        'type': resultType,
        'jobId': jobId,
        'status': status,
        ...extra,
      });

  void cleanupRawIn() {
    if (isFileMode && deleteRawInAfter && rawInPath != null) {
      tryDeleteFileSync(rawInPath);
    }
  }

  bool isSuperseded() =>
      expectedNativeGen > 0 &&
      currentGenFn != null &&
      currentGenFn() != expectedNativeGen;

  if (isSuperseded()) {
    cleanupRawIn();
    sendResult('cancelled');
    return;
  }

  final model = ensureModelAndScale();
  if (model.error != null) {
    cleanupRawIn();
    sendResult('error', {'error': model.error});
    return;
  }

  final scale = model.scale;
  final outW = width * scale;
  final outH = height * scale;
  final srcByteLen = width * height * 4;
  final dstByteLen = outW * outH * 4;
  final srcPtr = srcScratch.ensure(srcByteLen);
  final dstPtr = dstScratch.ensure(dstByteLen);
  if (srcPtr == ffi.nullptr || dstPtr == ffi.nullptr) {
    srcScratch.release();
    dstScratch.release();
    cleanupRawIn();
    sendResult('error', {'error': oomError});
    return;
  }

  try {
    if (isFileMode) {
      final readErr = readRawFileIntoNativePtr(
        rawInPath!,
        srcPtr,
        srcByteLen,
        deleteAfter: deleteRawInAfter,
      );
      if (readErr != null) {
        sendResult('error', {'error': readErr});
        return;
      }
    } else {
      final rgbaTtd = raw['rgba'] as TransferableTypedData;
      srcPtr
          .asTypedList(srcByteLen)
          .setAll(0, rgbaTtd.materialize().asUint8List());
    }

    final outcome = runPixels(
      srcPtr,
      dstPtr,
      width,
      height,
      expectedNativeGen,
      isSuperseded,
    );
    if (outcome.status == 'cancelled') {
      sendResult('cancelled');
      return;
    }
    if (outcome.status != 'ok') {
      sendResult('error', {'error': outcome.error ?? 'native error'});
      return;
    }
    if (isSuperseded()) {
      sendResult('cancelled');
      return;
    }

    if (isFileMode) {
      writeNativeBytesAtomicallySync(
        rawOutPath!,
        dstPtr.asTypedList(dstByteLen),
      );
      sendResult('ok', {'width': outW, 'height': outH, ...outcome.fileExtra});
    } else {
      final outCopy = Uint8List.fromList(dstPtr.asTypedList(dstByteLen));
      sendResult('ok', {
        ...outcome.memExtra,
        'rgba': TransferableTypedData.fromList([outCopy]),
      });
    }
  } catch (e) {
    sendResult('error', {'error': '$e'});
  }
}

Future<String> resolveNativePipelineCacheDir(String subDir) async {
  try {
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, subDir));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  } catch (_) {
    return '';
  }
}

/// 绑定主 Isolate 侧原子取消世代与 UI 交互让路 FFI 钩子。
class NativeControlHooks {
  NativeControlHooks({
    required this.libraryPath,
    required this.bumpSymbol,
    required this.currentSymbol,
    required this.uiBusySymbol,
  });

  final String libraryPath;
  final String bumpSymbol;
  final String currentSymbol;
  final String uiBusySymbol;

  bool _resolved = false;
  NativeGenOpDart? _bumpGen;
  NativeGenOpDart? _currentGen;
  NativeUiBusyOpDart? _setUiBusy;
  bool? _lastUiBusy;

  void ensureResolved({required bool available}) {
    if (_resolved) return;
    _resolved = true;
    if (!available) return;
    try {
      final lib = ffi.DynamicLibrary.open(libraryPath);
      _bumpGen = lib.lookupFunction<NativeGenOpNative, NativeGenOpDart>(
        bumpSymbol,
      );
      _currentGen = lib.lookupFunction<NativeGenOpNative, NativeGenOpDart>(
        currentSymbol,
      );
      try {
        _setUiBusy = lib
            .lookupFunction<NativeUiBusyOpNative, NativeUiBusyOpDart>(
              uiBusySymbol,
            );
      } catch (_) {
        _setUiBusy = null;
      }
    } catch (_) {
      _bumpGen = null;
      _currentGen = null;
      _setUiBusy = null;
    }
  }

  void bumpGeneration({required bool available}) {
    ensureResolved(available: available);
    try {
      _bumpGen?.call();
    } catch (_) {}
  }

  int currentGeneration() => _currentGen?.call() ?? 0;

  void setUiBusy(bool busy, {required bool available}) {
    if (_lastUiBusy == busy) return;
    _lastUiBusy = busy;
    ensureResolved(available: available);
    try {
      _setUiBusy?.call(busy ? 1 : 0);
    } catch (_) {}
  }
}

/// 公共串行原生 Worker Isolate 生命周期与取消管理。
class NativeWorkerHost {
  final SerialAsyncQueue lifecycleQueue = SerialAsyncQueue();
  SendPort? workerPort;
  ReceivePort? _mainPort;
  StreamSubscription<dynamic>? _portSub;

  Future<Map<String, Object?>> spawn({
    required void Function(Map<String, Object?>) entryPoint,
    required Map<String, Object?> initArgs,
    required String debugName,
    required void Function(Map<dynamic, dynamic> message) onMessage,
  }) async {
    final mainPort = ReceivePort();
    _mainPort = mainPort;
    final readyCompleter = Completer<Map<String, Object?>>();

    _portSub = mainPort.listen((dynamic message) {
      if (message is! Map) return;
      if (message['type'] == 'ready') {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message.cast<String, Object?>());
        }
        return;
      }
      onMessage(message);
    });

    await Isolate.spawn(entryPoint, <String, Object?>{
      ...initArgs,
      'replyPort': mainPort.sendPort,
    }, debugName: debugName);

    final ready = await readyCompleter.future;
    if (ready['ok'] == true) {
      workerPort = ready['port'] as SendPort?;
    }
    return ready;
  }

  Future<void> shutdown({
    required void Function() beforeShutdown,
    required Iterable<Completer<dynamic>> pendingCompleters,
    void Function()? onCleared,
  }) async {
    beforeShutdown();
    final port = workerPort;
    if (port != null) {
      final ack = ReceivePort();
      port.send(<String, Object?>{'type': 'shutdown', 'ack': ack.sendPort});
      await ack.first.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
      ack.close();
    }
    workerPort = null;
    await _portSub?.cancel();
    _portSub = null;
    _mainPort?.close();
    _mainPort = null;

    for (final job in pendingCompleters) {
      if (!job.isCompleted) {
        job.completeError(const ReaderRestoreCancelledException());
      }
    }
    onCleared?.call();
  }
}

// ── 共享 ui.Image LRU 缓存与像素编解码工具 ──────────────────────────────────

class CachedReaderImageEntry {
  final String sourceKey;
  final ui.Image image;
  final int byteSize;
  final String backendName;

  const CachedReaderImageEntry({
    required this.sourceKey,
    required this.image,
    required this.byteSize,
    this.backendName = '',
  });
}

void disposeUiImageSafely(ui.Image image) {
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

Future<ui.Image> decodeRgbaUiImage(Uint8List rgba, int width, int height) {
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

class ReaderImageLruCache {
  ReaderImageLruCache({required this.maxOutputs, required this.maxBytes});

  final int maxOutputs;
  final int maxBytes;
  final LinkedHashMap<String, CachedReaderImageEntry> _entries =
      LinkedHashMap();
  int _cachedBytes = 0;

  bool containsKey(String key) => _entries.containsKey(key);

  CachedReaderImageEntry? touch(String key) {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _entries[key] = entry;
    return entry;
  }

  ui.Image? peekCloneBySourceKey(String sourceKey) {
    CachedReaderImageEntry? match;
    for (final entry in _entries.values) {
      if (entry.sourceKey == sourceKey) {
        match = entry;
      }
    }
    return match?.image.clone();
  }

  void put(
    String key, {
    required String sourceKey,
    required ui.Image image,
    required int byteSize,
    String backendName = '',
  }) {
    final old = _entries.remove(key);
    if (old != null) {
      _cachedBytes -= old.byteSize;
      disposeUiImageSafely(old.image);
    }
    _entries[key] = CachedReaderImageEntry(
      sourceKey: sourceKey,
      image: image,
      byteSize: byteSize,
      backendName: backendName,
    );
    _cachedBytes += byteSize;

    while (_entries.length > maxOutputs ||
        (_cachedBytes > maxBytes && _entries.length > 1)) {
      final evicted = _entries.remove(_entries.keys.first)!;
      _cachedBytes -= evicted.byteSize;
      disposeUiImageSafely(evicted.image);
    }
  }

  void clear() {
    for (final entry in _entries.values) {
      disposeUiImageSafely(entry.image);
    }
    _entries.clear();
    _cachedBytes = 0;
  }
}

/// 漫画阅读器 AI 超分 / 离线画质修复共用的推理协调器：
/// 统一维护内存 LRU、磁盘缓存命中/回填、会话代次取消与后台预热。
class ReaderImageProcessCoordinator {
  ReaderImageProcessCoordinator({
    required int maxOutputs,
    required int maxBytes,
    required this.onGenerationChanged,
  }) : _cache = ReaderImageLruCache(maxOutputs: maxOutputs, maxBytes: maxBytes);

  final void Function(int generation) onGenerationChanged;
  final ReaderImageLruCache _cache;
  int _generation = 0;
  bool _activeBusy = false;

  int bumpGeneration() {
    _generation++;
    onGenerationChanged(_generation);
    return _generation;
  }

  CachedReaderImageEntry? touchCached(String key) => _cache.touch(key);

  ui.Image? peekCachedForViewer(String sourceKey) =>
      _cache.peekCloneBySourceKey(sourceKey);

  void clearCache() => _cache.clear();

  Future<({ui.Image image, String backendName})?> _computeDecoded({
    required ui.Image ownedSrc,
    required int reqGen,
    required bool throwOnCancel,
    required Future<
      ({Uint8List rgba, int width, int height, String backendName})
    >
    Function(Uint8List srcRgba, int reqGen)
    runBackend,
  }) async {
    final byteData = await ownedSrc.toByteData();
    if (reqGen != _generation) {
      if (throwOnCancel) throw const ReaderRestoreCancelledException();
      return null;
    }
    if (byteData == null) {
      if (throwOnCancel) throw StateError('无法读取源图像素数据');
      return null;
    }
    final srcRgba = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    final raw = await runBackend(srcRgba, reqGen);
    if (reqGen != _generation) {
      if (throwOnCancel) throw const ReaderRestoreCancelledException();
      return null;
    }
    final decoded = await decodeRgbaUiImage(raw.rgba, raw.width, raw.height);
    if (reqGen != _generation) {
      decoded.dispose();
      if (throwOnCancel) throw const ReaderRestoreCancelledException();
      return null;
    }
    return (image: decoded, backendName: raw.backendName);
  }

  Future<({ui.Image image, int elapsedMs, bool cacheHit, String backendName})>
  processImage({
    required String key,
    required String sourceKey,
    required ui.Image sourceImage,
    required String? unavailableReason,
    String Function()? diskBackendName,
    required Future<
      ({Uint8List rgba, int width, int height, String backendName})
    >
    Function(Uint8List srcRgba, int reqGen)
    runBackend,
  }) async {
    final hit = _cache.touch(key);
    if (hit != null) {
      return (
        image: hit.image.clone(),
        elapsedMs: 0,
        cacheHit: true,
        backendName: hit.backendName,
      );
    }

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
        final backend = diskBackendName?.call() ?? '';
        _cache.put(
          key,
          sourceKey: sourceKey,
          image: diskImg,
          byteSize: diskImg.width * diskImg.height * 4,
          backendName: backend,
        );
        return (
          image: diskImg.clone(),
          elapsedMs: sw.elapsedMilliseconds,
          cacheHit: true,
          backendName: backend,
        );
      }

      if (unavailableReason != null) {
        throw ReaderRestoreUnavailableException(unavailableReason);
      }

      final computed = (await _computeDecoded(
        ownedSrc: ownedSrc,
        reqGen: reqGen,
        throwOnCancel: true,
        runBackend: runBackend,
      ))!;

      sw.stop();
      _cache.put(
        key,
        sourceKey: sourceKey,
        image: computed.image,
        byteSize: computed.image.width * computed.image.height * 4,
        backendName: computed.backendName,
      );
      unawaited(ReaderSrDiskCache.instance.writeImage(key, computed.image));

      return (
        image: computed.image.clone(),
        elapsedMs: sw.elapsedMilliseconds,
        cacheHit: false,
        backendName: computed.backendName,
      );
    } finally {
      ownedSrc.dispose();
      if (reqGen == _generation) _activeBusy = false;
    }
  }

  Future<void> prefetchImage({
    required String key,
    required String sourceKey,
    required ui.Image sourceImage,
    required String? unavailableReason,
    bool forceDiskWarmup = false,
    String Function()? diskBackendName,
    required Future<
      ({Uint8List rgba, int width, int height, String backendName})
    >
    Function(Uint8List srcRgba, int reqGen)
    runBackend,
  }) async {
    if ((!forceDiskWarmup && _activeBusy) || unavailableReason != null) return;
    if (_cache.containsKey(key)) return;
    if (await ReaderSrDiskCache.instance.contains(key)) {
      if (!forceDiskWarmup) {
        final diskImg = await ReaderSrDiskCache.instance.readImage(key);
        if (diskImg != null) {
          _cache.put(
            key,
            sourceKey: sourceKey,
            image: diskImg,
            byteSize: diskImg.width * diskImg.height * 4,
            backendName: diskBackendName?.call() ?? '',
          );
        }
      }
      return;
    }

    final reqGen = _generation;
    onGenerationChanged(reqGen);
    final ownedSrc = sourceImage.clone();
    try {
      final computed = await _computeDecoded(
        ownedSrc: ownedSrc,
        reqGen: reqGen,
        throwOnCancel: false,
        runBackend: runBackend,
      );
      if (computed == null) return;
      await ReaderSrDiskCache.instance.writeImage(key, computed.image);
      if (forceDiskWarmup) {
        computed.image.dispose();
      } else {
        _cache.put(
          key,
          sourceKey: sourceKey,
          image: computed.image,
          byteSize: computed.image.width * computed.image.height * 4,
          backendName: computed.backendName,
        );
      }
    } on ReaderRestoreCancelledException {
      // 用户翻页或切档导致预热中止，静默忽略。
    } catch (_) {
      // 预热失败不影响前台阅读。
    } finally {
      ownedSrc.dispose();
    }
  }
}
