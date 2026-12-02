import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/pages/reader/reader_image_enhancer.dart';
import 'package:kira/pages/reader/reader_ncnn_sr_engine.dart';
import 'package:kira/pages/reader/reader_restore_engine.dart';
import 'package:kira/pages/reader/reader_sr_model_manager.dart';
import 'package:kira/pages/reader/reader_sr_models.dart';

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

class _FakeSuperResBackend implements ReaderSuperResBackend {
  int callCount = 0;
  int releaseCount = 0;
  int disposeCount = 0;
  int latestGeneration = 0;
  Completer<void>? gate;
  String? reason;

  @override
  String? get unavailableReason => reason;

  @override
  String? get activeBackendName => 'Vulkan (TestGPU)';

  @override
  void notifyGenerationChanged(int generation) {
    latestGeneration = generation;
  }

  @override
  void setUiBusy(bool busy) {}

  @override
  Future<ReaderSuperResRawOutput> upscaleRgba({
    required InstalledSrModel model,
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
    final scale = model.spec.scale;
    final outW = width * scale;
    final outH = height * scale;
    final out = Uint8List(outW * outH * 4);
    for (var i = 0; i < out.length; i += 4) {
      out[i] = 200;
      out[i + 1] = 150;
      out[i + 2] = 100;
      out[i + 3] = 255;
    }
    return ReaderSuperResRawOutput(
      rgba: out,
      width: outW,
      height: outH,
      backendName: activeBackendName!,
    );
  }

  @override
  Future<void> releaseResources() async {
    releaseCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final testModel = InstalledSrModel(
    spec: kBuiltInSrModels.first,
    paramPath: '/tmp/model.param',
    binPath: '/tmp/model.bin',
    sizeBytes: 1024,
  );

  test(
    'size limits enforce 3.5MP input, 12MP output, and 1200px low-res gate',
    () {
      expect(isUpscaleImageSizeAllowed(1200, 1800), isTrue);
      expect(
        isUpscaleImageSizeAllowed(1800, 1800),
        isFalse,
      ); // 3.24MP in -> 12.96MP out > 12MP
      expect(
        isUpscaleImageSizeAllowed(2000, 1800),
        isFalse,
      ); // 3.6MP in > 3.5MP
      expect(isUpscaleImageSizeAllowed(0, 100), isFalse);
      expect(isUpscaleImageSizeAllowed(15, 100), isFalse);
      expect(isUpscaleImageSizeAllowed(100, 12), isFalse);
      expect(isUpscaleImageSizeAllowed(16, 16), isTrue);

      expect(isLowResForUpscale(1199, 2000), isTrue);
      expect(isLowResForUpscale(2000, 1199), isTrue);
      expect(isLowResForUpscale(1200, 1600), isFalse);
    },
  );

  test('ReaderSuperResController caches 2x outputs, skips high-res, prefetches, and evicts LRU', () async {
    final backend = _FakeSuperResBackend();
    final controller = ReaderSuperResController(backend: backend);
    addTearDown(controller.dispose);

    final lowRes = await _solidImage(20, 16, 40, 50, 60);
    addTearDown(lowRes.dispose);

    final first = await controller.upscaleImage(
      sourceKey: 'sr-1',
      sourceImage: lowRes,
      model: testModel,
      onlyLowRes: true,
    );
    expect(first.cacheHit, isFalse);
    expect(first.image.width, 40);
    expect(first.image.height, 32);
    expect(first.backendName, 'Vulkan (TestGPU)');
    expect(backend.callCount, 1);

    final hit = await controller.upscaleImage(
      sourceKey: 'sr-1',
      sourceImage: lowRes,
      model: testModel,
      onlyLowRes: true,
    );
    expect(hit.cacheHit, isTrue);
    expect(backend.callCount, 1);

    final viewerClone = controller.peekCachedForViewer('sr-1');
    expect(viewerClone, isNotNull);
    expect(viewerClone!.width, 40);
    viewerClone.dispose();

    // Prefetch next page warms cache without disturbing existing entry.
    await controller.prefetchImage(
      sourceKey: 'sr-2',
      sourceImage: lowRes,
      model: testModel,
      onlyLowRes: true,
    );
    expect(backend.callCount, 2);
    final prefetched = controller.peekCached(
      sourceKey: 'sr-2',
      width: 20,
      height: 16,
      modelId: testModel.spec.id,
    );
    expect(prefetched, isNotNull);
    prefetched!.image.dispose();

    // High-res image skipped when onlyLowRes is enabled.
    final hiRes = await _solidImage(1200, 1400, 10, 20, 30);
    addTearDown(hiRes.dispose);
    await expectLater(
      controller.upscaleImage(
        sourceKey: 'sr-hi',
        sourceImage: hiRes,
        model: testModel,
        onlyLowRes: true,
      ),
      throwsA(
        isA<ReaderRestoreUnavailableException>().having(
          (e) => e.message,
          'message',
          'skipped_high_res',
        ),
      ),
    );

    // LRU evicts beyond 3 entries.
    final o3 = await controller.upscaleImage(
      sourceKey: 'sr-3',
      sourceImage: lowRes,
      model: testModel,
      onlyLowRes: false,
    );
    final o4 = await controller.upscaleImage(
      sourceKey: 'sr-4',
      sourceImage: lowRes,
      model: testModel,
      onlyLowRes: false,
    );
    expect(
      controller.peekCached(
        sourceKey: 'sr-1',
        width: 20,
        height: 16,
        modelId: testModel.spec.id,
      ),
      isNull,
    );

    first.image.dispose();
    hit.image.dispose();
    o3.image.dispose();
    o4.image.dispose();

    await controller.releaseResources();
    expect(backend.releaseCount, 1);
  });

  test(
    'ReaderSuperResController cancels stale in-flight upscale requests',
    () async {
      final backend = _FakeSuperResBackend()..gate = Completer<void>();
      final controller = ReaderSuperResController(backend: backend);
      addTearDown(controller.dispose);

      final src = await _solidImage(16, 16, 30, 30, 30);
      addTearDown(src.dispose);

      final future = controller.upscaleImage(
        sourceKey: 'stale-sr',
        sourceImage: src,
        model: testModel,
        onlyLowRes: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.bumpGeneration();
      backend.gate!.complete();

      await expectLater(
        future,
        throwsA(isA<ReaderRestoreCancelledException>()),
      );
    },
  );

  test('computeSrDecodeBounds caps both axes in page mode and preserves scroll axis', () {
    // 8 Elite 平板横屏（2880x1800 物理像素）：翻页模式双轴 1.25× 封顶，避免竖漫解码到 47 MiB
    final tabletPage = computeSrDecodeBounds(
      screenSize: const Size(1152, 720),
      devicePixelRatio: 2.5,
      isPageMode: true,
      isHorizontalScrollMode: false,
    );
    expect(tabletPage.policy, ResizeImagePolicy.fit);
    expect(tabletPage.width, 2600);
    expect(tabletPage.height, 2250);

    // 8 Gen 3 竖屏手机（1220x2712 物理像素）
    final phonePage = computeSrDecodeBounds(
      screenSize: const Size(406.67, 904),
      devicePixelRatio: 3.0,
      isPageMode: true,
      isHorizontalScrollMode: false,
    );
    expect(phonePage.width, 1525);
    expect(phonePage.height, 2600);

    // 竖向滚动模式不限高度，保护长条漫清晰度
    final verticalScroll = computeSrDecodeBounds(
      screenSize: const Size(406.67, 904),
      devicePixelRatio: 3.0,
      isPageMode: false,
      isHorizontalScrollMode: false,
    );
    expect(verticalScroll.width, 1525);
    expect(verticalScroll.height, isNull);
  });
}
