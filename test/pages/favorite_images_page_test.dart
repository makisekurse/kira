import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/favorite_image.dart';
import 'package:kira/pages/favorite_images_page.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/favorite_image_store.dart';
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

  testWidgets('支持瀑布流/网格切换、按作品分组、新建画册、简繁搜索与多选删除', (tester) async {
    final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
    late FavoriteImage img1;
    late FavoriteImage img2;
    await tester.runAsync(() async {
      await BookmarkStore().ensureLoaded();
      img1 = await store.addImage(
        bytes: _tinyPng1,
        context: const FavoriteImageContext(
          sourceKind: FavoriteImageSourceKind.comic,
          workPathWord: 'frieren',
          workName: '葬送的芙莉蓮',
          chapterOrVolumeId: 'c1',
          chapterOrVolumeName: '第 1 话',
          pageNumber: 5,
          isEnhanced: true,
          enhancedLabel: 'AI 2×',
        ),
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

    // 默认瀑布流视图，展示两张卡片
    expect(
      find.byKey(const ValueKey('favorite-images-masonry-view')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('favorite-image-card-${img1.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('favorite-image-card-${img2.id}')),
      findsOneWidget,
    );

    // 切换为整齐网格视图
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

    // 切换到「按作品」分组视图
    await tester.tap(find.byKey(const ValueKey('favorite-filter-by-work')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('favorite-work-groups-view')),
      findsOneWidget,
    );

    // 切回「全部」并新建画册
    await tester.tap(find.byKey(const ValueKey('favorite-filter-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorite-new-album-chip')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('favorite-album-name-field')),
      '名场面',
    );
    await tester.tap(find.byKey(const ValueKey('favorite-album-name-confirm')));
    await _flushRealIo(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(store.albums.length, 1);
    expect(store.albums.first.name, '名场面');

    // 进入多选模式并删除一张图片
    await tester.tap(
      find.byKey(const ValueKey('favorite-images-enter-selection')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('favorite-image-card-${img1.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorite-batch-delete-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await _flushRealIo(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(store.imageCount, 1);
    expect(store.findById(img1.id), isNull);
    expect(store.findById(img2.id), isNotNull);
  });
}

Future<void> _flushRealIo(WidgetTester tester, {bool Function()? until}) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (until != null && until()) break;
  }
}
