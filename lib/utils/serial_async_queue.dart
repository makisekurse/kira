import 'dart:async';
import 'dart:io';

/// 通用串行异步队列：保证同一资源的异步读写/落盘按入队顺序执行，
/// 且前一个任务失败不会阻塞后续任务。
class SerialAsyncQueue {
  static final Future<void> _done = Future<void>.value();

  Future<void>? _tail;

  /// 当前是否无排队任务。
  bool get isIdle => _tail == null;

  /// 将 [action] 排到队尾串行执行，并返回其独立结果 Future。
  /// 可选 [onError] 用于在队尾统一记录失败日志而不阻断后续任务。
  Future<T> enqueue<T>(
    FutureOr<T> Function() action, {
    void Function(Object error, StackTrace stack)? onError,
  }) {
    final previous = _tail;
    final operation = previous == null
        ? Future<T>.sync(action)
        : previous.then((_) => action());
    late final Future<void> tail;
    void releaseIfIdle() {
      if (identical(_tail, tail)) _tail = null;
    }

    tail = operation.then<void>(
      (_) => releaseIfIdle(),
      onError: (Object error, StackTrace stack) {
        releaseIfIdle();
        onError?.call(error, stack);
      },
    );
    _tail = tail;
    return operation;
  }

  /// 等待当前所有已入队操作完成（忽略前序失败，避免阻塞 flush/shutdown）。
  Future<void> drain() => _tail ?? _done;
}

int _atomicWriteSeq = 0;

Future<void> _atomicWrite(
  File target,
  Future<void> Function(File tmp) writer, {
  String? tempSuffix,
  bool createParent = true,
  Future<void> Function(String path)? beforeWrite,
}) async {
  if (beforeWrite != null) {
    await beforeWrite(target.path);
  }
  if (createParent) {
    final parent = target.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
  }
  final suffix =
      tempSuffix ??
      '${DateTime.now().microsecondsSinceEpoch}.${++_atomicWriteSeq}.tmp';
  final tmp = File('${target.path}.$suffix');
  var moved = false;
  try {
    await writer(tmp);
    try {
      await tmp.rename(target.path);
      moved = true;
    } on FileSystemException {
      if (await target.exists()) {
        try {
          await target.delete();
        } catch (_) {}
      }
      try {
        await tmp.rename(target.path);
        moved = true;
      } on FileSystemException {
        await tmp.copy(target.path);
        moved = true;
        try {
          await tmp.delete();
        } catch (_) {}
      }
    }
  } finally {
    if (!moved) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }
}

/// 原子写入字节到目标文件：先写入 `.tmp`（默认 `flush: true`），再 rename 覆盖。
/// 兼容 Windows 上 `rename` 无法直接覆盖已存在文件的行为。
Future<void> atomicWriteBytes(
  File target,
  List<int> bytes, {
  String? tempSuffix,
  bool createParent = true,
  bool flush = true,
  Future<void> Function(String path)? beforeWrite,
}) => _atomicWrite(
  target,
  (tmp) => tmp.writeAsBytes(bytes, flush: flush),
  tempSuffix: tempSuffix,
  createParent: createParent,
  beforeWrite: beforeWrite,
);

/// 原子写入 UTF-8 字符串到目标文件。
Future<void> atomicWriteString(
  File target,
  String content, {
  String? tempSuffix,
  bool createParent = true,
  bool flush = true,
  Future<void> Function(String path)? beforeWrite,
}) => _atomicWrite(
  target,
  (tmp) => tmp.writeAsString(content, flush: flush),
  tempSuffix: tempSuffix,
  createParent: createParent,
  beforeWrite: beforeWrite,
);
