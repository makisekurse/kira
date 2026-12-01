import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/comic.dart';
import 'package:kira/models/sr_profile.dart';
import 'package:kira/utils/download_manager.dart';
import 'package:kira/utils/offline_transfer/offline_pack_service.dart';
import 'package:kira/utils/offline_transfer/offline_transfer_models.dart';
import 'package:kira/utils/sr_disk_cache.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory tabletDlDir;
  late Directory tabletSrDir;
  late Directory phoneDlDir;
  late Directory phoneSrDir;
  late DownloadManager tabletDownloads;
  late SrDiskCache tabletSrCache;
  late DownloadManager phoneDownloads;
  late SrDiskCache phoneSrCache;

  const heavyAiProfile = SrProfile(
    kind: SrProfileKind.ncnnAi2x,
    id: 'ai:realcugan_pro_2x',
    shortLabel: 'Real-CUGAN Pro',
    displayName: 'AI 2× · Real-CUGAN Pro',
    scale: 2,
    aiModelId: 'realcugan_pro_2x',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempRoot = await Directory.systemTemp.createTemp('kira_offline_pack_test');
    tabletDlDir = Directory(p.join(tempRoot.path, 'tablet_dl'))..createSync();
    tabletSrDir = Directory(p.join(tempRoot.path, 'tablet_sr'))..createSync();
    phoneDlDir = Directory(p.join(tempRoot.path, 'phone_dl'))..createSync();
    phoneSrDir = Directory(p.join(tempRoot.path, 'phone_sr'))..createSync();

    tabletDownloads = DownloadManager.forTesting(rootDirectory: tabletDlDir);
    tabletSrCache = SrDiskCache.forTesting(tabletSrDir);
    phoneDownloads = DownloadManager.forTesting(rootDirectory: phoneDlDir);
    phoneSrCache = SrDiskCache.forTesting(phoneSrDir);

    await tabletDownloads.init();
    await tabletSrCache.ensureInitialized();
    await phoneDownloads.init();
    await phoneSrCache.ensureInitialized();
  });

  tearDown(() async {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  Future<void> seedTabletChapter({
    required String pathWord,
    required String comicName,
    required String chapterUuid,
    required String chapterName,
    required int pageCount,
    bool withSr = true,
    String srExt = 'jpg',
  }) async {
    final comicDir = tabletDownloads.comicDirectoryFor(pathWord);
    await comicDir.create(recursive: true);
    final coverFile = File(p.join(comicDir.path, 'cover.jpg'));
    await coverFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

    final chapterDir = tabletDownloads.chapterDirectoryFor(
      pathWord,
      chapterUuid,
    );
    await chapterDir.create(recursive: true);
    final contents = <String>[];
    for (var i = 0; i < pageCount; i++) {
      final pageFile = File(p.join(chapterDir.path, '$i.jpg'));
      await pageFile.writeAsBytes([0xFF, 0xD8, i, 0xFF, 0xD9]);
      contents.add(pageFile.path);
    }

    final detail = ChapterDetail(
      uuid: chapterUuid,
      index: 0,
      name: chapterName,
      size: pageCount,
      contents: contents,
      isDownloaded: true,
    );
    await File(
      p.join(chapterDir.path, 'chapter.json'),
    ).writeAsString(jsonEncode(detail.toDownloadJson()));

    await tabletDownloads.registerImportedComicAndChapters(
      pathWord: pathWord,
      comicInfo: LocalComicInfo(
        comic: Comic(
          name: comicName,
          pathWord: pathWord,
          cover: coverFile.path,
        ),
        coverPath: coverFile.path,
        updatedAt: DateTime(2026, 5),
      ),
      chapters: [
        DownloadedChapterSummary(
          chapterUuid: chapterUuid,
          chapterName: chapterName,
          pageCount: pageCount,
          savedAt: DateTime(2026, 5),
        ),
      ],
      overwriteExisting: true,
    );

    if (withSr) {
      for (var i = 0; i < pageCount; i++) {
        final srPath = await tabletSrCache.resolvePageFilePath(
          pathWord,
          chapterUuid,
          heavyAiProfile.id,
          i,
          extension: srExt,
        );
        final srFile = File(srPath!);
        await srFile.parent.create(recursive: true);
        await srFile.writeAsBytes([0xAA, 0xBB, i, 0xCC, 0xDD]);
        await tabletSrCache.markPageCached(
          comicPathWord: pathWord,
          comicName: comicName,
          chapterUuid: chapterUuid,
          chapterName: chapterName,
          totalPages: pageCount,
          profile: heavyAiProfile,
          pageIndex: i,
          actualFilePath: srPath,
          limitMb: 0,
        );
      }
    }
  }

  test('平板导出 .kirapack → 手机空白目录导入：原图路径重写、清单合并与跨档位 0ms 超分直出', () async {
    await seedTabletChapter(
      pathWord: 'chainsaw-man',
      comicName: '链锯人',
      chapterUuid: 'ch-001',
      chapterName: '第 1 话',
      pageCount: 3,
    );

    final tabletService = OfflinePackService(
      downloads: tabletDownloads,
      srCache: tabletSrCache,
    );
    final catalog = await tabletService.loadExportableCatalog();
    expect(catalog, hasLength(1));
    expect(catalog.single.comicPathWord, 'chainsaw-man');
    expect(catalog.single.chapters.single.hasOriginals, isTrue);
    expect(catalog.single.chapters.single.hasSrCache, isTrue);
    expect(catalog.single.chapters.single.srPageCount, 3);

    final packPath = p.join(tempRoot.path, 'tablet_to_phone.kirapack');
    final exported = await tabletService.exportPack(
      chapters: catalog.single.chapters,
      outputPath: packPath,
    );
    expect(File(packPath).existsSync(), isTrue);
    expect(exported.manifest.totalComics, 1);
    expect(exported.manifest.totalOriginalChapters, 1);
    expect(exported.manifest.totalSrChapters, 1);
    expect(exported.manifest.allSrProfiles, contains(heavyAiProfile.id));

    // 手机侧检视清单与流式导入。
    final phoneService = OfflinePackService(
      downloads: phoneDownloads,
      srCache: phoneSrCache,
    );
    final inspected = await phoneService.inspectPack(packPath);
    expect(inspected.totalComics, 1);
    expect(inspected.totalChapters, 1);
    expect(inspected.totalSrBytes, greaterThan(0));

    final imported = await phoneService.importPack(packPath: packPath);
    expect(imported.importedComics, 1);
    expect(imported.importedOriginalChapters, 1);
    expect(imported.importedSrChapters, 1);
    expect(imported.importedSrPages, 3);

    // 验证手机离线漫画可读，且路径均重写到手机目录（无平板路径残留）。
    expect(phoneDownloads.isDownloaded('chainsaw-man', 'ch-001'), isTrue);
    final phoneComicInfo = phoneDownloads.getLocalComicInfo('chainsaw-man');
    expect(phoneComicInfo, isNotNull);
    expect(phoneComicInfo!.coverPath, isNotNull);
    expect(p.isWithin(phoneDlDir.path, phoneComicInfo.coverPath!), isTrue);
    expect(File(phoneComicInfo.coverPath!).existsSync(), isTrue);

    final phoneDetail = await phoneDownloads.getDownloadedChapterDetail(
      'chainsaw-man',
      'ch-001',
    );
    expect(phoneDetail, isNotNull);
    expect(phoneDetail!.contents, hasLength(3));
    for (final pagePath in phoneDetail.contents) {
      expect(p.isWithin(phoneDlDir.path, pagePath), isTrue);
      expect(File(pagePath).existsSync(), isTrue);
    }

    // 验证手机端未安装 Real-CUGAN Pro 模型也能通过跨档位索引 0ms 命中平板算好的超分图。
    await phoneSrCache.loadChapterAllProfiles('chainsaw-man', 'ch-001');
    final bestHit = phoneSrCache.peekBestCachedPageSync(
      'chainsaw-man',
      'ch-001',
      1,
      preferredProfileId: 'fast:artcnn_dn',
    );
    expect(bestHit, isNotNull);
    expect(bestHit!.profileId, heavyAiProfile.id);
    expect(bestHit.file.path.endsWith('1.jpg'), isTrue);
    expect(bestHit.file.existsSync(), isTrue);
  });

  test('冲突策略：skipExisting 保留手机端已有文件，overwrite 覆盖并清理旧扩展名', () async {
    await seedTabletChapter(
      pathWord: 'spy-family',
      comicName: '间谍过家家',
      chapterUuid: 'ch-002',
      chapterName: '第 2 话',
      pageCount: 1,
    );

    final tabletService = OfflinePackService(
      downloads: tabletDownloads,
      srCache: tabletSrCache,
    );
    final catalog = await tabletService.loadExportableCatalog();
    final packPath = p.join(tempRoot.path, 'conflict.kirapack');
    await tabletService.exportPack(
      chapters: catalog.single.chapters,
      outputPath: packPath,
    );

    // 预置手机端旧的 .webp 超分缓存，验证跳过与覆盖。
    final oldPhoneWebp = File(
      (await phoneSrCache.resolvePageFilePath(
        'spy-family',
        'ch-002',
        heavyAiProfile.id,
        0,
      ))!,
    );
    await oldPhoneWebp.parent.create(recursive: true);
    await oldPhoneWebp.writeAsBytes([1, 2, 3]);

    final phoneService = OfflinePackService(
      downloads: phoneDownloads,
      srCache: phoneSrCache,
    );

    // 1. skipExisting 不覆盖旧 .webp
    final skipResult = await phoneService.importPack(
      packPath: packPath,
      importOriginals: false,
    );
    expect(skipResult.importedSrPages, 0);
    expect(skipResult.skippedSrChapters, 1);
    expect(oldPhoneWebp.existsSync(), isTrue);

    // 2. overwrite 覆盖为 .jpg 并删除旧 .webp 避免双文件冲突
    final overwriteResult = await phoneService.importPack(
      packPath: packPath,
      conflictPolicy: OfflinePackConflictPolicy.overwrite,
      importOriginals: false,
    );
    expect(overwriteResult.importedSrPages, 1);
    expect(oldPhoneWebp.existsSync(), isFalse);
    await phoneSrCache.loadChapterAllProfiles('spy-family', 'ch-002');
    final hit = phoneSrCache.peekBestCachedPageSync('spy-family', 'ch-002', 0);
    expect(hit, isNotNull);
    expect(hit!.file.path.endsWith('0.jpg'), isTrue);
  });

  test('导入的超分数据自动标记 imported=true，clearRegenerable 绝不误删', () async {
    await seedTabletChapter(
      pathWord: 'frieren',
      comicName: '葬送的芙莉莲',
      chapterUuid: 'ch-010',
      chapterName: '第 10 话',
      pageCount: 2,
    );
    final tabletService = OfflinePackService(
      downloads: tabletDownloads,
      srCache: tabletSrCache,
    );
    final catalog = await tabletService.loadExportableCatalog();
    final packPath = p.join(tempRoot.path, 'frieren.kirapack');
    await tabletService.exportPack(
      chapters: catalog.single.chapters,
      outputPath: packPath,
    );

    final phoneService = OfflinePackService(
      downloads: phoneDownloads,
      srCache: phoneSrCache,
    );
    await phoneService.importPack(packPath: packPath, importOriginals: false);

    final inv = await phoneSrCache.inspectInventory();
    expect(inv.comics, hasLength(1));
    expect(inv.comics.single.chapters.single.imported, isTrue);

    // 即使手机上没有下载原图，clearRegenerable 也必须保留从平板导入的超分成果。
    final cleared = await phoneSrCache.clearRegenerable();
    expect(cleared.deletedChapters, 0);
    expect(cleared.preservedChapters, 1);

    final after = await phoneSrCache.inspectInventory();
    expect(after.comics, hasLength(1));
    expect(after.totalPages, 2);
  });

  test('buildExportFileName 正确处理非 ASCII/超长/前导点漫画名并满足文件系统字节上限', () {
    final ts = DateTime(2026, 12, 1, 9, 5, 3);
    final cjk = OfflinePackService.buildExportFileName(
      suggestedBaseName: '廟不可言:第一卷/测试',
      now: ts,
    );
    expect(cjk, '廟不可言_第一卷_测试_20261201_090503.kirapack');

    final leadingDots = OfflinePackService.buildExportFileName(
      suggestedBaseName: '...hidden',
      now: ts,
    );
    expect(leadingDots.startsWith('.'), isFalse);
    expect(leadingDots, 'hidden_20261201_090503.kirapack');

    final longCjk = OfflinePackService.buildExportFileName(
      suggestedBaseName: '超' * 120,
      now: ts,
    );
    expect(utf8.encode(longCjk).length, lessThanOrEqualTo(200));
    expect(longCjk.endsWith('.kirapack'), isTrue);
  });

  test(
    'listExportedPacks / deleteExportedPack / clearExportedPacks 完整管理暂存资源包',
    () async {
      final prevPathProvider = PathProviderPlatform.instance;
      final fakeTmp = Directory(p.join(tempRoot.path, 'fake_tmp'))
        ..createSync();
      PathProviderPlatform.instance = _FakeTempPathProvider(fakeTmp.path);
      addTearDown(() => PathProviderPlatform.instance = prevPathProvider);

      final path1 = await OfflinePackService.defaultExportPath(
        suggestedBaseName: '漫画甲',
      );
      await File(path1).writeAsBytes([1, 2, 3, 4]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final path2 = await OfflinePackService.defaultExportPath(
        suggestedBaseName: '漫画乙',
      );
      await File(path2).writeAsBytes([5, 6, 7, 8, 9, 10]);

      final listed = await OfflinePackService.listExportedPacks();
      expect(listed, hasLength(2));
      expect(listed.map((f) => f.path).toSet(), {path1, path2});

      expect(await OfflinePackService.deleteExportedPack(path1), isTrue);
      expect(File(path1).existsSync(), isFalse);
      expect(await OfflinePackService.deleteExportedPack(path1), isFalse);

      final remaining = await OfflinePackService.listExportedPacks();
      expect(remaining, hasLength(1));
      expect(remaining.single.path, path2);

      final cleared = await OfflinePackService.clearExportedPacks();
      expect(cleared, 1);
      expect(await OfflinePackService.listExportedPacks(), isEmpty);
    },
  );
}

class _FakeTempPathProvider extends PathProviderPlatform {
  final String tmpPath;
  _FakeTempPathProvider(this.tmpPath);

  @override
  Future<String?> getTemporaryPath() async => tmpPath;
}
