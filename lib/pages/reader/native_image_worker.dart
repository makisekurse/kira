import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../utils/serial_async_queue.dart';
import 'reader_restore_engine.dart' show ReaderRestoreCancelledException;

typedef NativeAllocNative = ffi.Pointer<ffi.Void> Function(ffi.Size);
typedef NativeAllocDart = ffi.Pointer<ffi.Void> Function(int);
typedef NativeFreeNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef NativeFreeDart = void Function(ffi.Pointer<ffi.Void>);
typedef NativeDestroyNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef NativeDestroyDart = void Function(ffi.Pointer<ffi.Void>);
typedef NativeCStrQueryNative = ffi.Pointer<ffi.Uint8> Function(
  ffi.Pointer<ffi.Void>,
);
typedef NativeCStrQueryDart = ffi.Pointer<ffi.Uint8> Function(
  ffi.Pointer<ffi.Void>,
);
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
