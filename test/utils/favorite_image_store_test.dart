import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/favorite_image.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/favorite_image_bookmark_importer.dart';
import 'package:kira/utils/favorite_image_stitcher.dart';
import 'package:kira/utils/favorite_image_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

Future<Uint8List> _createSolidPng(int width, int height, int argb) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = ui.Color(argb),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BookmarkStore().debugReset();
    tempDir = await Directory.systemTemp.createTemp('kira_fav_img_test_');
  });

  tearDown(() async {
    BookmarkStore().debugReset();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FavoriteImageStore', () {
    test('保存原图与超分图、探测宽高并跨实例冷启动恢复', () async {
      final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
      final origBytes = await _createSolidPng(40, 60, 0xFF336699);
      final srBytes = await _createSolidPng(80, 120, 0xFFCC4422);

      const baseCtx = FavoriteImageContext(
        sourceKind: FavoriteImageSourceKind.comic,
        workPathWord: 'chainsaw',
        workName: '电锯人',
        chapterOrVolumeId: 'chap-1',
        chapterOrVolumeName: '第 1 话',
        pageNumber: 7,
      );

      final savedOrig = await store.addImage(
        bytes: origBytes,
        context: baseCtx,
      );
      expect(savedOrig.width, 40);
      expect(savedOrig.height, 60);
      expect(savedOrig.isEnhanced, isFalse);
      expect(savedOrig.fileName.endsWith('.png'), isTrue);
      expect(store.resolveFile(savedOrig)!.existsSync(), isTrue);

      // 同一页同画质去重返回原记录
      final dup = await store.addImage(bytes: origBytes, context: baseCtx);
      expect(dup.id, savedOrig.id);
      expect(store.imageCount, 1);

      // 同一页超分图使用独立 sourceKey，可与原图区分且优先查出超分版
      final savedSr = await store.addImage(
        bytes: srBytes,
        context: baseCtx.copyWith(isEnhanced: true, enhancedLabel: 'AI 2×'),
      );
      expect(savedSr.isEnhanced, isTrue);
      expect(savedSr.width, 80);
      expect(savedSr.height, 120);
      expect(store.imageCount, 2);
      expect(store.findComicPage('chap-1', 7)?.id, savedSr.id);

      // 重建新实例验证冷启动持久化恢复
      final reloaded = FavoriteImageStore.forTesting(rootDirectory: tempDir);
      await reloaded.ensureLoaded();
      expect(reloaded.imageCount, 2);
      expect(reloaded.totalBytes, origBytes.length + srBytes.length);
      expect(reloaded.findById(savedSr.id)?.enhancedLabel, 'AI 2×');
    });

    test('画册增删改、多画册绑定、备注编辑与删画册不删图', () async {
      final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
      final bytes = await _createSolidPng(32, 32, 0xFF11AA55);
      final img = await store.addImage(
        bytes: bytes,
        context: const FavoriteImageContext(
          sourceKind: FavoriteImageSourceKind.comic,
          workPathWord: 'frieren',
          workName: '葬送的芙莉莲',
          chapterOrVolumeId: 'chap-10',
          chapterOrVolumeName: '第 10 话',
          pageNumber: 3,
        ),
      );

      final a1 = await store.createAlbum('神分镜');
      final a2 = await store.createAlbum('彩页壁纸');
      expect(() => store.createAlbum('神分镜'), throwsStateError);

      await store.setImageAlbums(img.id, [a1.id, a2.id]);
      expect(store.findById(img.id)!.albumIds, containsAll([a1.id, a2.id]));
      expect(store.countInAlbum(a1.id), 1);

      await store.renameAlbum(a1.id, '构图参考');
      expect(store.albums.first.name, '构图参考');

      await store.updateNote(img.id, '光影极具张力');
      expect(store.findById(img.id)!.note, '光影极具张力');

      // 删除画册只解绑，不删除图片本体与磁盘文件
      await store.deleteAlbum(a1.id);
      expect(store.albums.length, 1);
      expect(store.imageCount, 1);
      expect(store.findById(img.id)!.albumIds, [a2.id]);
      expect(store.resolveFile(img)!.existsSync(), isTrue);

      // 删除图片清理磁盘文件
      final removed = await store.removeById(img.id);
      expect(removed, isTrue);
      expect(store.imageCount, 0);
      expect(store.resolveFile(img)!.existsSync(), isFalse);
    });

    test('损坏的 manifest_v1.json 不会被写入覆盖', () async {
      final manifestFile = File(p.join(tempDir.path, 'manifest_v1.json'));
      await manifestFile.writeAsString('{broken json');

      final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
      await store.ensureLoaded();
      expect(store.manifestError, isNotNull);
      expect(() => store.createAlbum('测试'), throwsStateError);
      expect(await manifestFile.readAsString(), '{broken json');
    });
  });

  group('FavoriteImageStitcher', () {
    test('等高与不等高跨页无缝拼接输出正确尺寸且支持像素上限限幅', () async {
      final left = await _createSolidPng(40, 60, 0xFFFF0000);
      final right = await _createSolidPng(50, 60, 0xFF0000FF);
      final stitched = await FavoriteImageStitcher.stitchSpreadImages(
        leftBytes: left,
        rightBytes: right,
      );
      final buf = await ui.ImmutableBuffer.fromUint8List(stitched);
      final desc = await ui.ImageDescriptor.encoded(buf);
      expect(desc.width, 90);
      expect(desc.height, 60);
      desc.dispose();
      buf.dispose();

      // 不等高时等比对齐到较大高度（40x50 放大至 80x100，加上 60x100 = 140x100）
      final shortLeft = await _createSolidPng(40, 50, 0xFFFF0000);
      final tallRight = await _createSolidPng(60, 100, 0xFF00FF00);
      final aligned = await FavoriteImageStitcher.stitchSpreadImages(
        leftBytes: shortLeft,
        rightBytes: tallRight,
      );
      final buf2 = await ui.ImmutableBuffer.fromUint8List(aligned);
      final desc2 = await ui.ImageDescriptor.encoded(buf2);
      expect(desc2.width, 140);
      expect(desc2.height, 100);
      desc2.dispose();
      buf2.dispose();

      // 超过总像素上限时自动等比限幅
      final capped = await FavoriteImageStitcher.stitchSpreadImages(
        leftBytes: shortLeft,
        rightBytes: tallRight,
        maxTotalPixels: 3500,
      );
      final buf3 = await ui.ImmutableBuffer.fromUint8List(capped);
      final desc3 = await ui.ImageDescriptor.encoded(buf3);
      expect(desc3.width * desc3.height, lessThanOrEqualTo(3600));
      desc3.dispose();
      buf3.dispose();
    });
  });

  group('FavoriteImageBookmarkImporter', () {
    test('按章节缓存复用、自动跳过已收藏并可选移除原书签', () async {
      final favStore = FavoriteImageStore.forTesting(rootDirectory: tempDir);
      final bmStore = BookmarkStore();
      final pngA = await _createSolidPng(30, 40, 0xFF123456);
      final pngB = await _createSolidPng(60, 80, 0xFF654321);

      await bmStore.toggle(
        pathWord: 'dandadan',
        comicName: '胆大党',
        chapterUuid: 'ch-1',
        chapterName: '第 1 话',
        page: 1,
      );
      await bmStore.toggle(
        pathWord: 'dandadan',
        comicName: '胆大党',
        chapterUuid: 'ch-1',
        chapterName: '第 1 话',
        page: 2,
      );

      // 预先收藏第 1 页，导入时应自动跳过
      await favStore.addImage(
        bytes: pngA,
        context: const FavoriteImageContext(
          sourceKind: FavoriteImageSourceKind.comic,
          workPathWord: 'dandadan',
          workName: '胆大党',
          chapterOrVolumeId: 'ch-1',
          chapterOrVolumeName: '第 1 话',
          pageNumber: 1,
        ),
      );

      var chapterFetchCount = 0;
      final importer = FavoriteImageBookmarkImporter(
        favoriteStore: favStore,
        bookmarkStore: bmStore,
        chapterResolver: (pathWord, uuid) async {
          chapterFetchCount++;
          return ChapterDetail(
            uuid: uuid,
            index: 0,
            name: '第 1 话',
            contents: const ['https://img/1.jpg', 'https://img/2.jpg'],
          );
        },
        imageResolver: (bookmark, chapter, pageIndex) async =>
            (bytes: pngB, isEnhanced: true, enhancedLabel: 'AI 2×'),
      );

      final pending = await importer.pendingBookmarks();
      expect(pending.length, 1);
      expect(pending.first.page, 2);

      final album = await favStore.createAlbum('旧书签迁移');
      final result = await importer.importBookmarks(
        pending,
        removeImportedBookmarks: true,
        albumIds: [album.id],
      );

      expect(chapterFetchCount, 1);
      expect(result.imported, 1);
      expect(result.enhanced, 1);
      expect(result.failed, 0);
      expect(favStore.imageCount, 2);
      expect(favStore.findComicPage('ch-1', 2)?.albumIds, [album.id]);
      // 仅移除刚成功导入的第 2 页书签，保留原有第 1 页书签
      expect(bmStore.bookmarks.length, 1);
      expect(bmStore.bookmarks.first.page, 1);
    });
  });
}
