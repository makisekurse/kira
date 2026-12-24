import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/api/api_client.dart';
import 'package:kira/api/manga/manga_api.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/reader/reader_quality_panel.dart';
import 'package:kira/pages/reader/reader_restore_engine.dart';
import 'package:kira/pages/reader_page.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/reading_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

class _FakeApi extends Fake implements ApiClient {
  _FakeApi(this.manga);

  @override
  final MangaApi manga;
}

class _FakeMangaApi extends Fake implements MangaApi {
  _FakeMangaApi(this.chapters);

  final Map<String, ChapterDetail> chapters;

  @override
  Future<ChapterDetail> getChapterDetail(
    String pathWord,
    String chapterUuid, {
    bool forceRefresh = false,
  }) async {
    return chapters[chapterUuid]!;
  }
}

class _MockRestoreBackend implements ReaderRestoreBackend {
  int invocations = 0;

  @override
  String? get unavailableReason => null;

  @override
  void notifyGenerationChanged(int generation) {}

  @override
  Future<Uint8List> processRgba({
    required int modelId,
    required Uint8List packBytes,
    required Uint8List srcRgba,
    required int width,
    required int height,
    required int requestGeneration,
  }) async {
    invocations++;
    return Uint8List.fromList(srcRgba);
  }

  @override
  Future<void> releaseGpuResources() async {}

  @override
  Future<void> dispose() async {}
}

Future<String> _writePng(Directory dir, String name, int w, int h) async {
  final rgba = Uint8List(w * h * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 200;
    rgba[i + 1] = 210;
    rgba[i + 2] = 220;
    rgba[i + 3] = 255;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    w,
    h,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final img = await completer.future;
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  final file = File('${dir.path}/$name.png');
  await file.writeAsBytes(data!.buffer.asUint8List());
  return file.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiClient originalApi;
  late Directory tempDir;
  late List<String> portraitFiles;
  late String wideFile;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kira-spread-ui-');
    portraitFiles = [
      await _writePng(tempDir, 'p0', 80, 120),
      await _writePng(tempDir, 'p1', 80, 120),
      await _writePng(tempDir, 'p2', 80, 120),
      await _writePng(tempDir, 'p3', 80, 120),
    ];
    wideFile = await _writePng(tempDir, 'wide', 160, 100);
  });

  tearDownAll(() async {
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await ReadingHistory.flush();
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
    BookmarkStore().debugReset();
    originalApi = ApiClient();
    UserManager().reader.resetPrefsCache();
    await UserManager().reader.initFromPrefs(
      await SharedPreferences.getInstance(),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await ReadingHistory.flush();
    BookmarkStore().debugReset();
    ApiClient.setTestInstance(originalApi);
    teardownSecureCredentialStoreForTest();
  });

  Future<void> pumpReaderPage(
    WidgetTester tester, {
    required List<String> contents,
    Size viewport = const Size(900, 600),
    ReaderRestoreBackend? restoreBackend,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.reset);

    ApiClient.setTestInstance(
      _FakeApi(
        _FakeMangaApi({
          'ch1': ChapterDetail(
            uuid: 'ch1',
            index: 0,
            name: '第 1 话',
            contents: contents,
            isDownloaded: true,
          ),
        }),
      ),
    );

    final user = UserManager();
    await user.setReaderMode(1);
    await user.setReaderScrollDirection(0);
    await user.reader.setPageLayout(ReaderPageLayout.doublePage);
    await user.reader.setFirstPageSingle(true);

    await tester.pumpWidget(
      wrapWithApp(
        ReaderPage(
          pathWord: 'spread-test',
          comicName: '双页测试漫画',
          group: 'default',
          chapterUuid: 'ch1',
          chapterName: '第 1 话',
          restoreBackend: restoreBackend,
        ),
        wrapInScaffold: false,
      ),
    );

    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      if (find.byType(PageView).evaluate().isNotEmpty) break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> flushAsyncDecode(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets(
    'custom spread sheet supports preview, left/right swap, apply to reading, non-adjacent stitch validation, and reset',
    (tester) async {
      await pumpReaderPage(tester, contents: portraitFiles);
      await flushAsyncDecode(tester);

      // Initially page 0 is single cover because firstPageSingle == true.
      expect(
        find.byKey(const ValueKey('reader-spread-ch1:0|ch1:1')),
        findsNothing,
      );

      // Show toolbar by tapping screen center, then open custom spread sheet.
      await tester.tapAt(const Offset(450, 300));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));

      final quickBtn = find.byKey(const ValueKey('reader-quick-pairing-btn'));
      expect(quickBtn, findsOneWidget);

      // 顶栏按钮位置验证：书签按钮在左，收藏红心按钮在最右侧热区；双页图标不再使用三栏 view_week。
      final bookmarkPos = tester.getCenter(
        find.byKey(const ValueKey('reader-bookmark-btn')),
      );
      final favoritePos = tester.getCenter(
        find.byKey(const ValueKey('reader-favorite-image-btn')),
      );
      expect(bookmarkPos.dx, lessThan(favoritePos.dx));
      expect(find.byIcon(Icons.view_week_outlined), findsNothing);

      await tester.tap(quickBtn);
      await tester.pumpAndSettle();

      // 打开自定义双页默认按从右到左（日漫）顺序：左=第 2 页、右=第 1 页。
      expect(find.text('左 · 第 2 页'), findsOneWidget);
      expect(find.text('右 · 第 1 页'), findsOneWidget);

      // 点击预览窗口可直接零延迟秒开全屏双页查看器，并在查看器内互换左右后同步回弹层。
      await tester.tap(find.byKey(const ValueKey('custom-spread-preview-tap')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reader-spread-viewer-page')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('spread-viewer-swap')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('spread-viewer-close')));
      await tester.pumpAndSettle();
      expect(find.text('左 · 第 1 页'), findsOneWidget);
      expect(find.text('右 · 第 2 页'), findsOneWidget);

      // Step right page to page 3 -> non-adjacent (1 & 3): apply-to-reading disabled,
      // while view-stitched & favorite-stitched remain enabled for arbitrary stitching.
      await tester.tap(find.byKey(const ValueKey('custom-spread-right-inc')));
      await tester.pump();
      expect(find.text('右 · 第 3 页'), findsOneWidget);
      final applyBtnDisabled = tester.widget<FilledButton>(
        find.byKey(const ValueKey('custom-spread-apply-reading-btn')),
      );
      expect(applyBtnDisabled.onPressed, isNull);
      final viewBtnEnabled = tester.widget<FilledButton>(
        find.byKey(const ValueKey('custom-spread-view-stitched-btn')),
      );
      expect(viewBtnEnabled.onPressed, isNotNull);

      // Step right back to page 2, swap left/right (back to 2|1), and apply to reading.
      await tester.tap(find.byKey(const ValueKey('custom-spread-right-dec')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('custom-spread-swap-btn')));
      await tester.pump();
      expect(find.text('左 · 第 2 页'), findsOneWidget);
      expect(find.text('右 · 第 1 页'), findsOneWidget);

      final applyBtn = find.byKey(
        const ValueKey('custom-spread-apply-reading-btn'),
      );
      await tester.ensureVisible(applyBtn);
      await tester.tap(applyBtn);
      await flushAsyncDecode(tester);

      // Cover 0 is now custom-paired with page 1 in swapped order and immediately anchored!
      expect(
        find.byKey(const ValueKey('reader-spread-ch1:0|ch1:1:rev')),
        findsOneWidget,
      );

      // Re-open custom spread sheet and reset chapter pairing back to default.
      await tester.tap(quickBtn);
      await tester.pumpAndSettle();
      final resetBtn = find.byKey(const ValueKey('custom-spread-reset-btn'));
      expect(resetBtn, findsOneWidget);
      await tester.tap(resetBtn);
      await flushAsyncDecode(tester);
      expect(
        find.byKey(const ValueKey('reader-spread-ch1:0|ch1:1:rev')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'rotating from portrait single-page to landscape double-page preserves current page without clamping to end page',
    (tester) async {
      await pumpReaderPage(
        tester,
        contents: portraitFiles,
        viewport: const Size(400, 800),
      );
      await flushAsyncDecode(tester);

      // Move to page 4 (index 3) in portrait single-page mode.
      await tester.tapAt(const Offset(360, 400));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(360, 400));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(360, 400));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-image-ch1-3')), findsOneWidget);

      // Rotate to landscape: spreadActive flips false -> true cleanly anchored at page 4 ([3]).
      tester.view.physicalSize = const Size(900, 600);
      await tester.pumpAndSettle();
      await flushAsyncDecode(tester);

      // Must stay anchored on page 4 rather than clamping to chapter-end / exiting to catalog.
      expect(find.byKey(const ValueKey('reader-image-ch1-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-page-end-ch1')), findsNothing);
    },
  );

  testWidgets(
    'wide image automatically renders single full-width page even when firstPageSingle is false',
    (tester) async {
      await pumpReaderPage(
        tester,
        contents: [wideFile, portraitFiles[0], portraitFiles[1]],
      );
      await flushAsyncDecode(tester);
      await UserManager().reader.setFirstPageSingle(false);
      await flushAsyncDecode(tester);

      // Page 0 is wide (160x100), so it must NOT pair with page 1.
      expect(
        find.byKey(const ValueKey('reader-spread-ch1:0|ch1:1')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'quality panel supports 1x Restore/RestoreSoft, 2x offline models, sharpening pause, and compare toggle',
    (tester) async {
      final backend = _MockRestoreBackend();
      await pumpReaderPage(
        tester,
        contents: portraitFiles,
        restoreBackend: backend,
      );
      await flushAsyncDecode(tester);

      // Open toolbar -> settings -> quality panel
      await tester.tapAt(const Offset(450, 300));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('阅读设置'));
      await tester.pump(const Duration(milliseconds: 400));

      final qualityTile = find.byKey(
        const ValueKey('reader-quality-entry-tile'),
      );
      await tester.ensureVisible(qualityTile);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(qualityTile);
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(ReaderQualityPanel), findsOneWidget);

      // Turn sharpening ON first while offline enhance is OFF.
      final sharpenSwitch = find.byKey(const ValueKey('reader-sharpen-switch'));
      await tester.ensureVisible(sharpenSwitch);
      await tester.tap(sharpenSwitch);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        UserManager().reader.sharpness,
        ReaderSettings.defaultSharpnessRestore,
      );

      // Select 1x offline restore -> sharpening switch becomes disabled, level slider active.
      final scale1x = find.text('1× 修复');
      await tester.ensureVisible(scale1x);
      await tester.tap(scale1x);
      await tester.pump(const Duration(milliseconds: 300));
      expect(UserManager().reader.restoreMode, ReaderRestoreMode.restore);
      expect(UserManager().reader.fastUpscaleMode, ReaderFastUpscaleMode.off);

      final levelSlider = find.byKey(
        const ValueKey('reader-restore-level-slider'),
      );
      expect(tester.widget<Slider>(levelSlider).onChanged, isNotNull);
      expect(tester.widget<Switch>(sharpenSwitch).onChanged, isNull);

      // Change Restore level to UL, then switch to RestoreSoft and verify independent default M.
      await UserManager().reader.setActiveRestoreLevel(ReaderRestoreLevel.ul);
      await tester.pump(const Duration(milliseconds: 200));
      expect(UserManager().reader.restoreLevel, ReaderRestoreLevel.ul);

      await tester.tap(find.text('RestoreSoft'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(UserManager().reader.restoreMode, ReaderRestoreMode.soft);
      expect(UserManager().reader.activeRestoreLevel, ReaderRestoreLevel.m);

      // Switch to 2x offline upscale -> ArtCNN DN selected by default, 1x cleared.
      final scale2x = find.text('2× 超分');
      await tester.ensureVisible(scale2x);
      await tester.tap(scale2x);
      await tester.pump(const Duration(milliseconds: 300));
      expect(UserManager().reader.restoreMode, ReaderRestoreMode.off);
      expect(
        UserManager().reader.fastUpscaleMode,
        ReaderFastUpscaleMode.artcnnDn,
      );

      // Pick Anime4K M 2x chip.
      final a4kChip = find.byKey(
        const ValueKey('reader-fast-upscale-anime4k_x2_m'),
      );
      await tester.ensureVisible(a4kChip);
      await tester.tap(a4kChip);
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        UserManager().reader.fastUpscaleMode,
        ReaderFastUpscaleMode.anime4kM,
      );

      // Toggle before/after comparison button.
      final compareBtn = find.byKey(
        const ValueKey('reader-quality-compare-btn'),
      );
      expect(compareBtn, findsOneWidget);
      await tester.tap(compareBtn);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('查看增强后'), findsOneWidget);

      // Close quality panel via Back button.
      await tester.tap(find.byKey(const ValueKey('reader-quality-back-btn')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderQualityPanel), findsNothing);
    },
  );
}
