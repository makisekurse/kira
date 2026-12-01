import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/sr_profile.dart';
import 'package:kira/utils/sr_disk_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory cacheRoot;
  late Directory legacyDir;
  late SrDiskCache cache;

  final profileA = SrProfile.fromFastUpscale(ReaderFastUpscaleMode.artcnnDn);
  const profileB = SrProfile(
    kind: SrProfileKind.ncnnAi2x,
    id: 'ncnn_realesrgan_anime_2x',
    shortLabel: 'Real-ESRGAN Anime 2×',
    displayName: 'AI 2× · Real-ESRGAN Anime 2×',
    scale: 2,
    aiModelId: 'realesrgan_anime_2x',
  );

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('kira_sr_disk_cache_test');
    cacheRoot = Directory('${tempRoot.path}/sr_cache')..createSync();
    legacyDir = Directory('${tempRoot.path}/kira_sr_disk_cache')..createSync();
    cache = SrDiskCache.forTesting(cacheRoot, legacyTempDir: legacyDir);
    await cache.ensureInitialized();
  });

  tearDown(() async {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  Future<File> writeCachedPage({
    required String comic,
    required String comicName,
    required String chapter,
    required String chapterName,
    required SrProfile profile,
    required int pageIndex,
    required int sizeBytes,
  }) async {
    final path = await cache.resolvePageFilePath(
      comic,
      chapter,
      profile.id,
      pageIndex,
    );
    final file = File(path!);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(List<int>.filled(sizeBytes, 42));
    await cache.markPageCached(
      comicPathWord: comic,
      comicName: comicName,
      chapterUuid: chapter,
      chapterName: chapterName,
      totalPages: 10,
      profile: profile,
      pageIndex: pageIndex,
      limitMb: 0,
    );
    return file;
  }

  test('结构化路径布局、索引加载与 0ms 同步直出命中', () async {
    await writeCachedPage(
      comic: 'comic-a',
      comicName: '漫画 A',
      chapter: 'ch-1',
      chapterName: '第 1 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 1024,
    );

    // 重新构造一个无内存索引的新实例模拟冷启动后扫描章节目录。
    final coldCache = SrDiskCache.forTesting(
      cacheRoot,
      legacyTempDir: legacyDir,
    );
    await coldCache.ensureInitialized();
    expect(
      coldCache.peekCachedFileSync('comic-a', 'ch-1', profileA.id, 0),
      isNull,
    );

    final indexed = await coldCache.loadChapterIndex(
      'comic-a',
      'ch-1',
      profileA.id,
    );
    expect(indexed, {0});
    final hit = coldCache.peekCachedFileSync('comic-a', 'ch-1', profileA.id, 0);
    expect(hit, isNotNull);
    expect(hit!.existsSync(), isTrue);
    expect(hit.path.endsWith('0.webp'), isTrue);
  });

  test('inspectInventory 正确返回漫画 → 章节 → 模型三级树与排序', () async {
    await writeCachedPage(
      comic: 'comic-small',
      comicName: '小漫画',
      chapter: 'ch-1',
      chapterName: '第 1 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 512,
    );
    await writeCachedPage(
      comic: 'comic-big',
      comicName: '大漫画',
      chapter: 'ch-1',
      chapterName: '第 1 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 4096,
    );
    await writeCachedPage(
      comic: 'comic-big',
      comicName: '大漫画',
      chapter: 'ch-1',
      chapterName: '第 1 话',
      profile: profileB,
      pageIndex: 1,
      sizeBytes: 2048,
    );

    final inv = await cache.inspectInventory();
    expect(inv.comics.length, 2);
    expect(inv.comics.first.comicPathWord, 'comic-big');
    expect(inv.comics.first.comicName, '大漫画');
    expect(inv.comics.first.chapters.single.profiles.length, 2);
    expect(inv.totalPages, 3);

    final counts = await cache.scanComicChapterCounts('comic-big');
    expect(counts['ch-1'], 1);
  });

  test('按模型 / 按章节 / 按漫画 / 全部粒度清理后准确更新索引与目录', () async {
    await writeCachedPage(
      comic: 'c1',
      comicName: 'C1',
      chapter: 'ch1',
      chapterName: '第 1 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 1024,
    );
    await writeCachedPage(
      comic: 'c1',
      comicName: 'C1',
      chapter: 'ch1',
      chapterName: '第 1 话',
      profile: profileB,
      pageIndex: 0,
      sizeBytes: 1024,
    );
    await writeCachedPage(
      comic: 'c1',
      comicName: 'C1',
      chapter: 'ch2',
      chapterName: '第 2 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 1024,
    );

    await cache.deleteProfileCache(
      comicPathWord: 'c1',
      chapterUuid: 'ch1',
      profileId: profileA.id,
    );
    expect(cache.peekCachedFileSync('c1', 'ch1', profileA.id, 0), isNull);
    expect(cache.peekCachedFileSync('c1', 'ch1', profileB.id, 0), isNotNull);

    await cache.deleteChapterCache(comicPathWord: 'c1', chapterUuid: 'ch1');
    expect(cache.peekCachedFileSync('c1', 'ch1', profileB.id, 0), isNull);
    expect(cache.peekCachedFileSync('c1', 'ch2', profileA.id, 0), isNotNull);

    await cache.deleteComicCache(comicPathWord: 'c1');
    final inv = await cache.inspectInventory();
    expect(inv.comics, isEmpty);
    expect(inv.totalPages, 0);
  });

  test('章节级 LRU pruneIfNeeded 优先淘汰最久未读且跳过受保护章节', () async {
    // 写入 3 话，每话约 600 KiB（总计 ~1.8 MiB > 1 MiB 限额）。
    await writeCachedPage(
      comic: 'c1',
      comicName: 'C1',
      chapter: 'ch-old-protected',
      chapterName: '旧但受保护',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 600 * 1024,
    );
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await writeCachedPage(
      comic: 'c1',
      comicName: 'C1',
      chapter: 'ch-middle-evictable',
      chapterName: '可淘汰旧话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 600 * 1024,
    );
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await writeCachedPage(
      comic: 'c1',
      comicName: 'C1',
      chapter: 'ch-newest',
      chapterName: '最新一话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 600 * 1024,
    );

    final result = await cache.pruneIfNeeded(
      limitMb: 1,
      protectedChapterKeys: {
        SrDiskCache.chapterScopeKey('c1', 'ch-old-protected'),
      },
    );
    expect(result.deletedChapters, greaterThanOrEqualTo(1));

    final inv = await cache.inspectInventory();
    final remainingIds = inv.comics.single.chapters
        .map((c) => c.chapterUuid)
        .toSet();
    expect(remainingIds.contains('ch-old-protected'), isTrue);
    expect(remainingIds.contains('ch-middle-evictable'), isFalse);
  });

  test('旧版 <tmp>/kira_sr_disk_cache 统计与清理', () async {
    File(
      '${legacyDir.path}/legacy_1.png',
    ).writeAsBytesSync(List<int>.filled(2048, 1));
    final before = await cache.inspectLegacyTempCache();
    expect(before.fileCount, 1);
    expect(before.bytes, 2048);

    await cache.clearLegacyTempCache();
    final after = await cache.inspectLegacyTempCache();
    expect(after.fileCount, 0);
    expect(after.bytes, 0);
  });

  test('双格式 .jpg/.webp 兼容、同页切换格式自动清理旧扩展名与跨档位 0ms 复用', () async {
    // 1. 先落盘低档位 .webp，再同页以 .jpg 覆盖（应自动删除旧 .webp）
    final oldWebp = await writeCachedPage(
      comic: 'c-dual',
      comicName: '双格式',
      chapter: 'ch-1',
      chapterName: '第 1 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 512,
    );
    expect(oldWebp.existsSync(), isTrue);

    final newJpgPath = await cache.resolvePageFilePath(
      'c-dual',
      'ch-1',
      profileA.id,
      0,
      extension: 'jpg',
    );
    await File(newJpgPath!).writeAsBytes(List<int>.filled(700, 9));
    await cache.markPageCached(
      comicPathWord: 'c-dual',
      comicName: '双格式',
      chapterUuid: 'ch-1',
      chapterName: '第 1 话',
      totalPages: 5,
      profile: profileA,
      pageIndex: 0,
      actualFilePath: newJpgPath,
      limitMb: 0,
    );
    expect(oldWebp.existsSync(), isFalse);
    expect(File(newJpgPath).existsSync(), isTrue);

    // 2. 写入更高画质 profileB 的 .jpg，验证跨档位 0ms 命中优先选中更高画质模型
    final hiPath = await cache.resolvePageFilePath(
      'c-dual',
      'ch-1',
      profileB.id,
      2,
      extension: 'jpg',
    );
    await File(hiPath!).parent.create(recursive: true);
    await File(hiPath).writeAsBytes(List<int>.filled(900, 5));
    await cache.markPageCached(
      comicPathWord: 'c-dual',
      comicName: '双格式',
      chapterUuid: 'ch-1',
      chapterName: '第 1 话',
      totalPages: 5,
      profile: profileB,
      pageIndex: 2,
      actualFilePath: hiPath,
      limitMb: 0,
    );

    cache.invalidateAllIndices();
    expect(cache.peekBestCachedPageSync('c-dual', 'ch-1', 2), isNull);

    await cache.loadChapterAllProfiles('c-dual', 'ch-1');
    final best = cache.peekBestCachedPageSync(
      'c-dual',
      'ch-1',
      2,
      preferredProfileId: profileA.id,
    );
    expect(best, isNotNull);
    expect(best!.profileId, profileB.id);
    expect(best.file.path.endsWith('2.jpg'), isTrue);
  });

  test('章节完成星标判定：部分超分不标星，整话页数达标或 batchCompleted 才标星', () async {
    // 1. 仅缓存 2/5 页（在线浏览或半途中断）→ 不应判定完成
    for (var i = 0; i < 2; i++) {
      await writeCachedPage(
        comic: 'c-star',
        comicName: '星标测试',
        chapter: 'ch-partial',
        chapterName: '第 1 话',
        profile: profileA,
        pageIndex: i,
        sizeBytes: 512,
      );
    }
    // 2. 缓存全部 3/3 页 → 应判定完成
    for (var i = 0; i < 3; i++) {
      await writeCachedPage(
        comic: 'c-star',
        comicName: '星标测试',
        chapter: 'ch-full',
        chapterName: '第 2 话',
        profile: profileA,
        pageIndex: i,
        sizeBytes: 512,
      );
    }
    // 3. 缓存 2/5 页（其余页高清跳过）但 batchCompleted=true → 应判定完成
    for (var i = 0; i < 2; i++) {
      await writeCachedPage(
        comic: 'c-star',
        comicName: '星标测试',
        chapter: 'ch-batch',
        chapterName: '第 3 话',
        profile: profileA,
        pageIndex: i,
        sizeBytes: 512,
      );
    }
    await cache.markChapterBatchCompleted(
      comicPathWord: 'c-star',
      chapterUuid: 'ch-batch',
      chapterName: '第 3 话',
      totalPages: 5,
    );

    final infoMap = await cache.scanComicChapterCacheInfo('c-star');
    expect(infoMap['ch-partial']!.isCompleteFor(5), isFalse);
    expect(infoMap['ch-partial']!.isCompleteFor(0), isFalse);
    expect(infoMap['ch-full']!.isCompleteFor(3), isTrue);
    expect(infoMap['ch-batch']!.batchCompleted, isTrue);
    expect(infoMap['ch-batch']!.isCompleteFor(5), isTrue);
  });

  test('跨设备导入章节自动标记 imported=true，免于 LRU 淘汰与 clearRegenerable 误删', () async {
    // 1. 跨设备导入章节（未下载、未在 protectedChapterKeys）
    await writeCachedPage(
      comic: 'c-prot',
      comicName: '保护测试',
      chapter: 'ch-imported',
      chapterName: '平板导入第 1 话',
      profile: profileB,
      pageIndex: 0,
      sizeBytes: 700 * 1024,
    );
    await cache.markChapterImported(
      comicPathWord: 'c-prot',
      comicName: '保护测试',
      chapterUuid: 'ch-imported',
      chapterName: '平板导入第 1 话',
      totalPages: 10,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // 2. 本机已下载章节（在 protectedChapterKeys 中）
    await writeCachedPage(
      comic: 'c-prot',
      comicName: '保护测试',
      chapter: 'ch-downloaded',
      chapterName: '本机下载第 2 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 300 * 1024,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // 3. 纯在线浏览章节（应可被淘汰与清理）
    await writeCachedPage(
      comic: 'c-prot',
      comicName: '保护测试',
      chapter: 'ch-online',
      chapterName: '在线看第 3 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 600 * 1024,
    );

    final invBefore = await cache.inspectInventory();
    final importedEntry = invBefore.comics.single.chapters.firstWhere(
      (c) => c.chapterUuid == 'ch-imported',
    );
    final onlineEntry = invBefore.comics.single.chapters.firstWhere(
      (c) => c.chapterUuid == 'ch-online',
    );
    expect(importedEntry.imported, isTrue);
    expect(onlineEntry.imported, isFalse);

    // LRU 淘汰超限时，即使不把 ch-imported 放进 protectedChapterKeys，也绝不淘汰它
    final pruned = await cache.pruneIfNeeded(
      limitMb: 1,
      protectedChapterKeys: {
        SrDiskCache.chapterScopeKey('c-prot', 'ch-downloaded'),
      },
    );
    expect(pruned.deletedChapters, 1);
    final afterPrune = await cache.inspectInventory();
    final remainingAfterPrune = afterPrune.comics.single.chapters
        .map((c) => c.chapterUuid)
        .toSet();
    expect(remainingAfterPrune, containsAll(['ch-imported', 'ch-downloaded']));
    expect(remainingAfterPrune, isNot(contains('ch-online')));

    // 再写一个在线浏览章节，验证 clearRegenerable 只清在线章节、保留导入与已下载章节
    await writeCachedPage(
      comic: 'c-prot',
      comicName: '保护测试',
      chapter: 'ch-online-2',
      chapterName: '在线看第 4 话',
      profile: profileA,
      pageIndex: 0,
      sizeBytes: 1024,
    );
    final cleared = await cache.clearRegenerable(
      protectedChapterKeys: {
        SrDiskCache.chapterScopeKey('c-prot', 'ch-downloaded'),
      },
    );
    expect(cleared.deletedChapters, 1);
    expect(cleared.preservedChapters, 2);

    final afterClearRegen = await cache.inspectInventory();
    final remainingIds = afterClearRegen.comics.single.chapters
        .map((c) => c.chapterUuid)
        .toSet();
    expect(remainingIds, {'ch-imported', 'ch-downloaded'});

    // 显式调用 clearProtected 才清理受保护章节
    final clearedProt = await cache.clearProtected(
      protectedChapterKeys: {
        SrDiskCache.chapterScopeKey('c-prot', 'ch-downloaded'),
      },
    );
    expect(clearedProt.deletedChapters, 2);
    expect((await cache.inspectInventory()).comics, isEmpty);
  });
}
