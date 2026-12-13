import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/sr_profile.dart';
import 'package:kira/models/sr_queue_models.dart';
import 'package:kira/pages/reader/reader_ncnn_sr_engine.dart';
import 'package:kira/pages/reader/reader_restore_engine.dart';
import 'package:kira/pages/reader/reader_sr_model_manager.dart';
import 'package:kira/pages/reader/reader_sr_models.dart';
import 'package:kira/utils/sr_disk_cache.dart';
import 'package:kira/utils/sr_image_codec.dart';
import 'package:kira/utils/sr_queue_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCodec implements SrImageCodec {
  final Map<String, ({int width, int height})> dimensionsByPath;

  _FakeCodec(this.dimensionsByPath);

  @override
  Future<SrDecodeResult> decodeToRawFile({
    required String inputPath,
    required String rawOutPath,
    required int scale,
    required bool onlyLowRes,
    int lowResThreshold = 1200,
    int? maxInputPixels,
    int? maxOutputPixels,
    int maxDimension = 16384,
  }) async {
    final file = File(inputPath);
    if (!await file.exists()) {
      return const SrDecodeResult(
        status: SrDecodeStatus.error,
        error: 'missing',
      );
    }
    final dims = dimensionsByPath[inputPath] ?? (width: 400, height: 600);
    if (dims.width < 16 || dims.height < 16) {
      return SrDecodeResult(
        status: SrDecodeStatus.tooSmall,
        width: dims.width,
        height: dims.height,
      );
    }
    final shortEdge = dims.width < dims.height ? dims.width : dims.height;
    if (onlyLowRes && scale > 1 && shortEdge >= lowResThreshold) {
      return SrDecodeResult(
        status: SrDecodeStatus.skippedHighRes,
        width: dims.width,
        height: dims.height,
      );
    }
    final outFile = File(rawOutPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(Uint8List(dims.width * dims.height * 4));
    return SrDecodeResult(
      status: SrDecodeStatus.ok,
      width: dims.width,
      height: dims.height,
    );
  }

  @override
  Future<SrEncodeResult> encodeRawFile({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    String format = 'jpeg',
    int quality = 92,
    bool deleteRawAfter = true,
    bool? knownOpaque,
  }) async {
    final outFile = File(outputPath);
    await outFile.parent.create(recursive: true);
    final payload = Uint8List.fromList([
      82,
      73,
      70,
      70,
      width & 0xff,
      height & 0xff,
    ]);
    await outFile.writeAsBytes(payload);
    if (deleteRawAfter) {
      final raw = File(rawInPath);
      if (await raw.exists()) await raw.delete();
    }
    return SrEncodeResult(
      ok: true,
      bytes: payload.length,
      format: format,
      outputPath: outputPath,
    );
  }

  @override
  Future<SrEncodeResult> encodeRawFileToWebp({
    required String rawInPath,
    required String outputPath,
    required int width,
    required int height,
    int quality = 91,
    bool deleteRawAfter = true,
    bool? knownOpaque,
  }) => encodeRawFile(
    rawInPath: rawInPath,
    outputPath: outputPath,
    width: width,
    height: height,
    format: 'webp',
    quality: quality,
    deleteRawAfter: deleteRawAfter,
    knownOpaque: knownOpaque,
  );
}

class _FakeRestoreBackend implements ReaderRestoreFileBackend {
  int callCount = 0;
  int lastTileSize = 0;
  int currentGen = 0;
  Completer<void>? gate;
  void Function()? onCallStarted;

  @override
  String? get unavailableReason => null;

  @override
  void notifyGenerationChanged(int generation) {
    currentGen = generation;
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
    callCount++;
    lastTileSize = tileSize;
    onCallStarted?.call();
    final activeGate = gate;
    if (activeGate != null && !activeGate.isCompleted) {
      await activeGate.future;
    }
    if (requestGeneration != currentGen) {
      throw const ReaderRestoreCancelledException();
    }
    final outW = width * 2;
    final outH = height * 2;
    await File(rawOutPath).writeAsBytes(Uint8List(4));
    if (deleteRawInAfter) {
      final f = File(rawInPath);
      if (await f.exists()) await f.delete();
    }
    return ReaderRestoreFileOutput(width: outW, height: outH);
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
    throw UnimplementedError();
  }

  @override
  Future<void> releaseGpuResources() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory cacheDir;
  late Directory workDir;
  late Directory srcDir;
  late SrDiskCache diskCache;
  late ReaderSettings settings;

  final profile2x = SrProfile.fromFastUpscale(ReaderFastUpscaleMode.artcnnDn);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = ReaderSettings();
    await settings.initFromPrefs(prefs);
    await settings.setSrBgChargingOnly(false);
    await settings.setSrBgPauseLowBattery(true);
    await settings.setSrCacheLimitMb(0);

    tempRoot = await Directory.systemTemp.createTemp('kira_sr_queue_test');
    cacheDir = Directory('${tempRoot.path}/sr_cache')..createSync();
    workDir = Directory('${tempRoot.path}/work')..createSync();
    srcDir = Directory('${tempRoot.path}/src')..createSync();
    diskCache = SrDiskCache.forTesting(cacheDir);
    await diskCache.ensureInitialized();
  });

  tearDown(() async {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  File createSourceFile(String name) {
    final f = File('${srcDir.path}/$name');
    f.writeAsBytesSync([1, 2, 3, 4]);
    return f;
  }

  test('在途复用：P1 正在推理同页时收到 P0 请求，不取消不重复计算并共享结果', () async {
    final img0 = createSourceFile('p0.jpg');
    final backend = _FakeRestoreBackend();
    final started = Completer<void>();
    backend.gate = Completer<void>();
    backend.onCallStarted = () {
      if (!started.isCompleted) started.complete();
    };

    final manager = SrQueueManager.forTesting(
      diskCache: diskCache,
      codec: _FakeCodec({img0.path: (width: 400, height: 600)}),
      restoreBackend: backend,
      packLoader: (_) async => Uint8List.fromList([1, 2, 3]),
      sourceFileResolver: (spec) async => File(spec.imageSource),
      batteryReader: () async => (level: 80, charging: true),
      readerSettings: settings,
      workDir: workDir,
    );
    addTearDown(manager.dispose);

    final spec = SrPageSpec(
      comicPathWord: 'comic-1',
      comicName: 'Comic 1',
      chapterUuid: 'ch-1',
      chapterName: '第 1 话',
      pageIndex: 0,
      totalPages: 2,
      imageSource: img0.path,
      isDownloaded: true,
      profile: profile2x,
      onlyLowRes: true,
    );

    await manager.init();
    manager.setPrefetchPages([spec]);
    await started.future;

    // 同一页提升为 P0：必须复用在途任务，不能触发第二次后端调用。
    final p0Future = manager.requestForegroundPage(spec);
    backend.gate!.complete();

    final result = await p0Future;
    expect(result.isReady, isTrue);
    expect(backend.callCount, 1);
    // 默认关闭 Vulkan 持久落盘：不写入 sr_cache，仅保留于临时会话缓存，退页即删。
    expect(
      diskCache.peekCachedFileSync('comic-1', 'ch-1', profile2x.id, 0),
      isNull,
    );
    final ephemeralFile = manager.peekCachedPageSync(
      'comic-1',
      'ch-1',
      profile2x.id,
      0,
    );
    expect(ephemeralFile, isNotNull);
    expect(ephemeralFile!.existsSync(), isTrue);
    manager.clearForegroundQueue();
    expect(
      manager.peekCachedPageSync('comic-1', 'ch-1', profile2x.id, 0),
      isNull,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(await ephemeralFile.exists(), isFalse);

    // 开启「Vulkan 离线增强写入持久缓存」后写入持久化 SrDiskCache。
    await settings.setSrPersistVulkanCache(true);
    final persisted = await manager.requestForegroundPage(spec);
    expect(persisted.isReady, isTrue);
    expect(
      diskCache.peekCachedFileSync('comic-1', 'ch-1', profile2x.id, 0),
      isNotNull,
    );
  });

  test('P2 真实分类计数：区分缓存命中、新算落盘、高清跳过与失败页', () async {
    final img0 = createSourceFile('c0.jpg'); // 预先落盘 -> cacheHit
    final img1 = createSourceFile('c1.jpg'); // 低清图 -> computed
    final img2 = createSourceFile('c2.jpg'); // 高清图 -> skippedHighRes
    final missingPath = '${srcDir.path}/missing.jpg'; // 不存在 -> failed

    final preCachedPath = await diskCache.resolvePageFilePath(
      'comic-mix',
      'ch-mix',
      profile2x.id,
      0,
    );
    final preCachedFile = File(preCachedPath!);
    await preCachedFile.parent.create(recursive: true);
    await preCachedFile.writeAsBytes([10, 20, 30]);
    await diskCache.markPageCached(
      comicPathWord: 'comic-mix',
      comicName: 'Mixed',
      chapterUuid: 'ch-mix',
      chapterName: '第 1 话',
      totalPages: 4,
      profile: profile2x,
      pageIndex: 0,
      limitMb: 0,
    );

    final backend = _FakeRestoreBackend();
    final manager = SrQueueManager.forTesting(
      diskCache: diskCache,
      codec: _FakeCodec({
        img0.path: (width: 400, height: 600),
        img1.path: (width: 500, height: 700),
        img2.path: (width: 1400, height: 2000),
      }),
      restoreBackend: backend,
      packLoader: (_) async => Uint8List.fromList([1]),
      sourceFileResolver: (spec) async {
        final f = File(spec.imageSource);
        return await f.exists() ? f : null;
      },
      chapterDetailResolver: (comic, ch) async => ChapterDetail(
        uuid: ch,
        index: 0,
        name: '第 1 话',
        contents: [img0.path, img1.path, img2.path, missingPath],
        size: 4,
        isDownloaded: true,
      ),
      batteryReader: () async => (level: 85, charging: true),
      readerSettings: settings,
      workDir: workDir,
    );
    addTearDown(manager.dispose);

    await manager.enqueueChapters(
      targets: const [
        SrChapterTarget(
          comicPathWord: 'comic-mix',
          comicName: 'Mixed',
          chapterUuid: 'ch-mix',
          chapterName: '第 1 话',
        ),
      ],
      profile: profile2x,
      onlyLowRes: true,
    );

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      final task = manager.batchTasks.single;
      if (task.isFinished) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    final task = manager.batchTasks.single;
    expect(task.status, SrChapterTaskStatus.completed);
    expect(task.totalPages, 4);
    expect(task.cacheHitPages, 1);
    expect(task.computedPages, 1);
    expect(task.skippedHighResPages, 1);
    expect(task.failedPages, 1);
    expect(task.processedPages, 4);
    expect(backend.callCount, 1);
  });

  test('低电量保护仅暂停 P2 批量队列，绝不阻塞 P0 前台观看页', () async {
    final img0 = createSourceFile('low_bat_0.jpg');
    final imgP0 = createSourceFile('low_bat_p0.jpg');
    await settings.setSrBgPauseLowBattery(true);

    final backend = _FakeRestoreBackend();
    final manager = SrQueueManager.forTesting(
      diskCache: diskCache,
      codec: _FakeCodec({
        img0.path: (width: 400, height: 600),
        imgP0.path: (width: 400, height: 600),
      }),
      restoreBackend: backend,
      packLoader: (_) async => Uint8List.fromList([1]),
      sourceFileResolver: (spec) async => File(spec.imageSource),
      chapterDetailResolver: (comic, ch) async => ChapterDetail(
        uuid: ch,
        index: 0,
        name: '第 1 话',
        contents: [img0.path],
        size: 1,
        isDownloaded: true,
      ),
      batteryReader: () async => (level: 12, charging: false),
      readerSettings: settings,
      workDir: workDir,
    );
    addTearDown(manager.dispose);

    await manager.enqueueChapters(
      targets: const [
        SrChapterTarget(
          comicPathWord: 'comic-bat',
          comicName: 'Bat',
          chapterUuid: 'ch-bat',
          chapterName: '第 1 话',
        ),
      ],
      profile: profile2x,
      onlyLowRes: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(manager.guardPauseReason, SrGuardPauseReason.lowBattery);
    expect(manager.batchTasks.single.processedPages, 0);

    // P0 前台阅读页仍可立即超分直出。
    final p0Result = await manager.requestForegroundPage(
      SrPageSpec(
        comicPathWord: 'comic-fg',
        comicName: 'FG',
        chapterUuid: 'ch-fg',
        chapterName: '第 1 话',
        pageIndex: 0,
        totalPages: 1,
        imageSource: imgP0.path,
        isDownloaded: true,
        profile: profile2x,
        onlyLowRes: true,
      ),
    );
    expect(p0Result.isReady, isTrue);
    expect(backend.callCount, 1);
  });

  test('runWithCacheLock 在清理期间暂停调度并安全执行删除', () async {
    final img0 = createSourceFile('lock_0.jpg');
    final backend = _FakeRestoreBackend();
    final manager = SrQueueManager.forTesting(
      diskCache: diskCache,
      codec: _FakeCodec({img0.path: (width: 400, height: 600)}),
      restoreBackend: backend,
      packLoader: (_) async => Uint8List.fromList([1]),
      sourceFileResolver: (spec) async => File(spec.imageSource),
      batteryReader: () async => (level: 90, charging: true),
      readerSettings: settings,
      workDir: workDir,
    );
    addTearDown(manager.dispose);

    final spec = SrPageSpec(
      comicPathWord: 'comic-lock',
      comicName: 'Lock',
      chapterUuid: 'ch-lock',
      chapterName: '第 1 话',
      pageIndex: 0,
      totalPages: 1,
      imageSource: img0.path,
      isDownloaded: true,
      profile: profile2x,
      onlyLowRes: true,
    );
    final res = await manager.requestForegroundPage(spec);
    expect(res.isReady, isTrue);

    await manager.runWithCacheLock(() => diskCache.clearAll());
    expect(
      diskCache.peekCachedFileSync('comic-lock', 'ch-lock', profile2x.id, 0),
      isNull,
    );
  });

  test('高速 JPEG 落盘与极小图 (<16px) 安全跳过不触发原生推理', () async {
    final normalImg = createSourceFile('normal_jpeg.jpg');
    final tinyImg = createSourceFile('tiny_icon.jpg');
    await settings.setSrCacheFormat(SrCacheFormat.autoJpeg);
    await settings.setSrPerformanceMode(SrPerformanceMode.ultra);

    final backend = _FakeRestoreBackend();
    final manager = SrQueueManager.forTesting(
      diskCache: diskCache,
      codec: _FakeCodec({
        normalImg.path: (width: 400, height: 600),
        tinyImg.path: (width: 8, height: 8),
      }),
      restoreBackend: backend,
      packLoader: (_) async => Uint8List.fromList([1]),
      sourceFileResolver: (spec) async => File(spec.imageSource),
      batteryReader: () async => (level: 95, charging: true),
      readerSettings: settings,
      workDir: workDir,
    );
    addTearDown(manager.dispose);

    final tinyRes = await manager.requestForegroundPage(
      SrPageSpec(
        comicPathWord: 'comic-fmt',
        comicName: 'Fmt',
        chapterUuid: 'ch-1',
        chapterName: '第 1 话',
        pageIndex: 0,
        totalPages: 2,
        imageSource: tinyImg.path,
        isDownloaded: true,
        profile: profile2x,
        onlyLowRes: true,
      ),
    );
    expect(tinyRes.status, SrPageOutcomeStatus.skippedHighRes);
    expect(backend.callCount, 0);

    final okRes = await manager.requestForegroundPage(
      SrPageSpec(
        comicPathWord: 'comic-fmt',
        comicName: 'Fmt',
        chapterUuid: 'ch-1',
        chapterName: '第 1 话',
        pageIndex: 1,
        totalPages: 2,
        imageSource: normalImg.path,
        isDownloaded: true,
        profile: profile2x,
        onlyLowRes: true,
      ),
    );
    expect(okRes.isReady, isTrue);
    expect(okRes.file, isNotNull);
    expect(okRes.file!.path.endsWith('1.jpg'), isTrue);
    expect(backend.lastTileSize, SrPerformanceMode.ultra.maxRestoreTileSize);
  });

  test('交互期软暂停透传至原生 ncnn 引擎，且阅读器前台 P1/P2 收紧交互 Tile 上限', () async {
    await settings.setSrPerformanceMode(SrPerformanceMode.performance);
    final img0 = createSourceFile('ai_0.jpg');
    final img1 = createSourceFile('ai_1.jpg');
    final ncnnBackend = _FakeNcnnFileBackend();
    final aiModel = InstalledSrModel(
      spec: kBuiltInSrModels.first,
      paramPath: '/tmp/model.param',
      binPath: '/tmp/model.bin',
      sizeBytes: 1024,
    );
    final aiProfile = SrProfile.fromAiModel(aiModel.spec);

    final manager = SrQueueManager.forTesting(
      diskCache: diskCache,
      codec: _FakeCodec({
        img0.path: (width: 400, height: 600),
        img1.path: (width: 400, height: 600),
      }),
      superResBackend: ncnnBackend,
      modelResolver: (_) async => aiModel,
      sourceFileResolver: (spec) async => File(spec.imageSource),
      batteryReader: () async => (level: 90, charging: true),
      readerSettings: settings,
      workDir: workDir,
    );
    addTearDown(manager.dispose);

    manager.setActiveReadingChapters([
      SrDiskCache.chapterScopeKey('comic-ai', 'ch-1'),
    ]);

    // 交互翻页期间：透传 setUiBusy(true)，且不拉起新任务。
    manager.setUiInteractionActive(true);
    expect(ncnnBackend.uiBusyHistory, [true]);
    final p0Future = manager.requestForegroundPage(
      SrPageSpec(
        comicPathWord: 'comic-ai',
        comicName: 'AI',
        chapterUuid: 'ch-1',
        chapterName: '第 1 话',
        pageIndex: 0,
        totalPages: 2,
        imageSource: img0.path,
        isDownloaded: true,
        profile: aiProfile,
        onlyLowRes: true,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(ncnnBackend.callCount, 0);

    // 翻页停稳后立即恢复执行，P0 沿用性能档完整 Tile(256)。
    manager.setUiInteractionActive(false);
    expect(ncnnBackend.uiBusyHistory, [true, false]);
    final p0Res = await p0Future;
    expect(p0Res.isReady, isTrue);
    expect(
      ncnnBackend.tileSizes.last,
      SrPerformanceMode.performance.maxNcnnTileSize,
    );

    // 阅读器前台打开时 P1 预热自动收紧至低延迟分块 160，压低触屏首帧尾延迟。
    final p1Done = Completer<void>();
    ncnnBackend.onCallDone = () {
      if (!p1Done.isCompleted) p1Done.complete();
    };
    manager.setPrefetchPages([
      SrPageSpec(
        comicPathWord: 'comic-ai',
        comicName: 'AI',
        chapterUuid: 'ch-1',
        chapterName: '第 1 话',
        pageIndex: 1,
        totalPages: 2,
        imageSource: img1.path,
        isDownloaded: true,
        profile: aiProfile,
        onlyLowRes: true,
      ),
    ]);
    await p1Done.future.timeout(const Duration(seconds: 3));
    expect(ncnnBackend.tileSizes.last, 160);
  });
}

class _FakeNcnnFileBackend implements ReaderSuperResFileBackend {
  int callCount = 0;
  final List<int> tileSizes = [];
  final List<bool> uiBusyHistory = [];
  void Function()? onCallDone;

  @override
  String? get unavailableReason => null;

  @override
  String? get activeBackendName => 'Vulkan (TestAdreno)';

  @override
  void notifyGenerationChanged(int generation) {}

  @override
  void setUiBusy(bool busy) {
    uiBusyHistory.add(busy);
  }

  @override
  Future<ReaderSuperResRawOutput> upscaleRgba({
    required InstalledSrModel model,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
  }) async {
    throw UnimplementedError();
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
    callCount++;
    tileSizes.add(tileSize);
    await File(rawOutPath).writeAsBytes(Uint8List(4));
    if (deleteRawInAfter) {
      final f = File(rawInPath);
      if (await f.exists()) await f.delete();
    }
    onCallDone?.call();
    return ReaderSuperResFileOutput(
      width: width * model.spec.scale,
      height: height * model.spec.scale,
      backendName: activeBackendName!,
      tileSize: tileSize,
    );
  }

  @override
  Future<void> releaseResources() async {}

  @override
  Future<void> dispose() async {}
}
