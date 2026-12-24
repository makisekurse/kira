import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/favorite_image.dart';
import 'package:kira/pages/favorite_images_page.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/favorite_image_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

final _tinyPng1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);
final _tinyPng2 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BookmarkStore().debugReset();
    setupSecureCredentialStoreForTest();
    tempDir = await Directory.systemTemp.createTemp('kira_fav_page_test_');
  });

  tearDown(() async {
    BookmarkStore().debugReset();
    teardownSecureCredentialStoreForTest();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('空态显示引导文案，存在漫画书签时显示一键导入入口', (tester) async {
    final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
    await tester.runAsync(() async {
      await store.ensureLoaded();
      await BookmarkStore().toggle(
        pathWord: 'demo',
        comicName: '测试漫画',
        chapterUuid: 'c1',
        chapterName: '第 1 话',
        page: 4,
      );
    });

    await tester.pumpWidget(
      wrapWithApp(
        FavoriteImagesPage(store: store, bookmarkStore: BookmarkStore()),
        wrapInScaffold: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有收藏的图片'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('favorite-empty-import-bookmarks')),
      findsOneWidget,
    );
  });

  testWidgets('默认按作品查看并继承原封面，支持作品内显章节页码、返回层级、画册移出与多选删除', (tester) async {
    final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
    late FavoriteImage img1;
    late FavoriteImage img2;
    late FavoriteImageAlbum album;
    await tester.runAsync(() async {
      await BookmarkStore().ensureLoaded();
      final coverFile = File(p.join(tempDir.path, 'frieren_cover.png'));
      await coverFile.writeAsBytes(_tinyPng1);
      album = await store.createAlbum('神分镜');
      img1 = await store.addImage(
        bytes: _tinyPng1,
        context: FavoriteImageContext(
          sourceKind: FavoriteImageSourceKind.comic,
          workPathWord: 'frieren',
          workName: '葬送的芙莉蓮',
          workCover: coverFile.path,
          chapterOrVolumeId: 'c1',
          chapterOrVolumeName: '第 1 话',
          pageNumber: 5,
          isEnhanced: true,
          enhancedLabel: 'AI 2×',
        ),
        albumIds: [album.id],
        note: '星空分镜',
      );
      img2 = await store.addImage(
        bytes: _tinyPng2,
        context: const FavoriteImageContext(
          sourceKind: FavoriteImageSourceKind.comic,
          workPathWord: 'chainsaw',
          workName: '电锯人',
          chapterOrVolumeId: 'c2',
          chapterOrVolumeName: '第 9 话',
          pageNumber: 12,
          spreadEndPageNumber: 13,
        ),
      );
    });

    await tester.pumpWidget(
      wrapWithApp(
        FavoriteImagesPage(store: store, bookmarkStore: BookmarkStore()),
        wrapInScaffold: false,
      ),
    );
    await tester.pumpAndSettle();

    // 默认直接进入「按作品查看」封面网格，且作品卡使用原封面
    expect(
      find.byKey(const ValueKey('favorite-work-groups-view')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('favorite-work-group-comic:frieren')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('favorite-work-toggle-columns')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('favorite-work-sort-menu')),
      findsOneWidget,
    );

    // 点击进入「葬送的芙莉蓮」作品内视图：卡片底部改显章节与页码，顶部返回退回作品列表
    await tester.tap(
      find.byKey(const ValueKey('favorite-work-group-comic:frieren')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('favorite-image-card-${img1.id}')),
      findsOneWidget,
    );
    expect(find.text('第 1 话 · 第 5 页'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('favorite-work-appbar-back')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('favorite-work-appbar-back')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('favorite-work-groups-view')),
      findsOneWidget,
    );

    // 切换到「全部」视图，验证瀑布流/网格切换、简繁搜索与专项过滤
    await tester.tap(find.byKey(const ValueKey('favorite-filter-all')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('favorite-images-masonry-view')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('favorite-images-toggle-layout')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('favorite-images-grid-view')),
      findsOneWidget,
    );

    // 简繁归一化搜索（简体「芙莉莲」命中繁体「葬送的芙莉蓮」）
    await tester.enterText(
      find.byKey(const ValueKey('favorite-images-search-bar')),
      '芙莉莲',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('favorite-image-card-${img1.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('favorite-image-card-${img2.id}')),
      findsNothing,
    );
    await tester.enterText(
      find.byKey(const ValueKey('favorite-images-search-bar')),
      '',
    );
    await tester.pumpAndSettle();

    // 进入画册视图：显示显式画册工具栏，多选支持「仅移出本画册」不删图
    await tester.tap(find.byKey(ValueKey('favorite-album-chip-${album.id}')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('favorite-active-album-banner')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('favorite-images-enter-selection')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('favorite-image-card-${img1.id}')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('favorite-batch-remove-from-album-btn')),
    );
    await _flushRealIo(
      tester,
      until: () =>
          (store.findById(img1.id)?.albumIds.isEmpty ?? false) &&
          find
              .byKey(const ValueKey('favorite-images-enter-selection'))
              .evaluate()
              .isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(store.imageCount, 2);
    expect(store.findById(img1.id)!.albumIds, isEmpty);

    // 切回「全部」，多选彻底删除一张图片
    await tester.tap(find.byKey(const ValueKey('favorite-filter-all')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('favorite-images-enter-selection')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('favorite-image-card-${img1.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorite-batch-delete-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await _flushRealIo(
      tester,
      until: () =>
          store.imageCount == 1 &&
          store.findById(img1.id) == null &&
          find
              .byKey(const ValueKey('favorite-images-enter-selection'))
              .evaluate()
              .isNotEmpty,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(store.imageCount, 1);
    expect(store.findById(img1.id), isNull);
    expect(store.findById(img2.id), isNotNull);
  });
}

Future<void> _flushRealIo(WidgetTester tester, {bool Function()? until}) async {
  for (var i = 0; i < 60; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
    if (until != null && until()) break;
  }
}
