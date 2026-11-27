import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/pages/reader/reader_restore_engine.dart';

Future<ui.Image> _solidImage(int width, int height, int r, int g, int b) {
  final rgba = Uint8List(width * height * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = r;
    rgba[i + 1] = g;
    rgba[i + 2] = b;
    rgba[i + 3] = 255;
  }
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

class _FakeRestoreBackend implements ReaderRestoreBackend {
  int callCount = 0;
  int releaseCount = 0;
  int disposeCount = 0;
  int latestGeneration = 0;
  Completer<void>? gate;
  String? reason;

  @override
  String? get unavailableReason => reason;

  @override
  void notifyGenerationChanged(int generation) {
    latestGeneration = generation;
  }

  @override
  Future<Uint8List> processRgba({
    required int modelId,
    required Uint8List packBytes,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
  }) async {
    callCount++;
    if (gate != null) {
      await gate!.future;
    }
    if (latestGeneration != requestGeneration) {
      throw const ReaderRestoreCancelledException();
    }
    final out = Uint8List.fromList(srcRgba);
    for (var i = 0; i < out.length; i += 4) {
      out[i] = (out[i] + 10).clamp(0, 255);
    }
    return out;
  }

  @override
  Future<void> releaseGpuResources() async {
    releaseCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('size limits enforce restore 4MP and sharpen 8MP bounds', () {
    expect(isRestoreImageSizeAllowed(2048, 2048), isTrue);
    expect(isRestoreImageSizeAllowed(2049, 2048), isFalse);
    expect(isRestoreImageSizeAllowed(16384, 256), isTrue);
    expect(isRestoreImageSizeAllowed(16385, 1), isFalse);
    expect(isRestoreImageSizeAllowed(0, 100), isFalse);

    expect(isSharpenImageSizeAllowed(4096, 2048), isTrue);
    expect(isSharpenImageSizeAllowed(4096, 2049), isFalse);
    expect(isSharpenImageSizeAllowed(4097, 100), isFalse);
  });

  test('ReaderRestoreController caches outputs and clones safely', () async {
    final backend = _FakeRestoreBackend();
    final controller = ReaderRestoreController(
      backend: backend,
      packLoader: (_) async => Uint8List.fromList([1, 2, 3, 4]),
    );
    addTearDown(controller.dispose);

    final src = await _solidImage(16, 16, 100, 120, 140);
    addTearDown(src.dispose);

    const selection = ReaderRestoreSelection(
      mode: ReaderRestoreMode.restore,
      level: ReaderRestoreLevel.m,
    );

    final first = await controller.restoreImage(
      sourceKey: 'page-1',
      sourceImage: src,
      selection: selection,
    );
    expect(first.cacheHit, isFalse);
    expect(backend.callCount, 1);

    final bytes = await first.image.toByteData();
    expect(bytes!.getUint8(0), 110);
    first.image.dispose();

    final second = await controller.restoreImage(
      sourceKey: 'page-1',
      sourceImage: src,
      selection: selection,
    );
    expect(second.cacheHit, isTrue);
    expect(backend.callCount, 1);
    second.image.dispose();

    await controller.releaseResources();
    expect(backend.releaseCount, 1);
    expect(
      controller.peekCached(
        sourceKey: 'page-1',
        width: 16,
        height: 16,
        selection: selection,
      ),
      isNull,
    );
  });

  test('ReaderRestoreController cancels stale in-flight requests', () async {
    final backend = _FakeRestoreBackend()..gate = Completer<void>();
    final controller = ReaderRestoreController(
      backend: backend,
      packLoader: (_) async => Uint8List.fromList([1, 2, 3, 4]),
    );
    addTearDown(controller.dispose);

    final src = await _solidImage(8, 8, 50, 50, 50);
    addTearDown(src.dispose);

    final future = controller.restoreImage(
      sourceKey: 'page-stale',
      sourceImage: src,
      selection: const ReaderRestoreSelection(
        mode: ReaderRestoreMode.soft,
        level: ReaderRestoreLevel.l,
      ),
    );
    // Yield to let processRgba start and await gate.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    controller.bumpGeneration();
    backend.gate!.complete();

    await expectLater(future, throwsA(isA<ReaderRestoreCancelledException>()));
  });

  test('ReaderRestoreController evicts beyond 2 cached entries', () async {
    final backend = _FakeRestoreBackend();
    final controller = ReaderRestoreController(
      backend: backend,
      packLoader: (_) async => Uint8List.fromList([1, 2, 3, 4]),
    );
    addTearDown(controller.dispose);

    final src = await _solidImage(8, 8, 40, 40, 40);
    addTearDown(src.dispose);
    const sel = ReaderRestoreSelection(
      mode: ReaderRestoreMode.restore,
      level: ReaderRestoreLevel.s,
    );

    final o1 = await controller.restoreImage(
      sourceKey: 'p1',
      sourceImage: src,
      selection: sel,
    );
    final o2 = await controller.restoreImage(
      sourceKey: 'p2',
      sourceImage: src,
      selection: sel,
    );
    final o3 = await controller.restoreImage(
      sourceKey: 'p3',
      sourceImage: src,
      selection: sel,
    );
    // Caller's clone of p1 remains valid even after cache eviction!
    expect(o1.image.width, 8);
    expect(
      controller.peekCached(
        sourceKey: 'p1',
        width: 8,
        height: 8,
        selection: sel,
      ),
      isNull,
    );
    final hit3 = controller.peekCached(
      sourceKey: 'p3',
      width: 8,
      height: 8,
      selection: sel,
    );
    expect(hit3, isNotNull);

    hit3!.image.dispose();
    o1.image.dispose();
    o2.image.dispose();
    o3.image.dispose();
  });
}
