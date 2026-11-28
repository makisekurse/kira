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
import 'package:kira/pages/reader/reader_image_viewer.dart';
import 'package:kira/pages/reader/reader_quality_panel.dart';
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
  }) async => chapters[chapterUuid]!;
}

Future<ui.Image> _solidImage(int w, int h) {
  final rgba = Uint8List(w * h * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 180;
    rgba[i + 1] = 200;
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
  return completer.future;
}

Future<String> _writePng(Directory dir, String name, int w, int h) async {
  final img = await _solidImage(w, h);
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
  late List<String> files;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kira-viewer-trigger-');
    files = [
      await _writePng(tempDir, 'p0', 80, 120),
      await _writePng(tempDir, 'p1', 80, 120),
      await _writePng(tempDir, 'p2', 80, 120),
    ];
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

  Future<void> pumpReader(
    WidgetTester tester, {
    ReaderPageLayout layout = ReaderPageLayout.single,
    Size viewport = const Size(420, 800),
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
            contents: files,
            isDownloaded: true,
          ),
        }),
      ),
    );

    final user = UserManager();
    await user.setReaderMode(1);
    await user.setReaderScrollDirection(0);
    await user.reader.setPageLayout(layout);
    await user.reader.setFirstPageSingle(false);

    await tester.pumpWidget(
      wrapWithApp(
        const ReaderPage(
          pathWord: 'viewer-trigger',
          comicName: '查看器测试',
          group: 'default',
          chapterUuid: 'ch1',
          chapterName: '第 1 话',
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

  Future<void> tapCenterToToggleToolbar(
    WidgetTester tester,
    Offset center,
  ) async {
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets(
    'double-tap is disabled by default and top bar button opens ReaderImageViewer explicitly',
    (tester) async {
      await pumpReader(tester);
      expect(UserManager().reader.doubleTapImageViewer, isFalse);

      // Rapid double-tap on center toggles toolbar ON then OFF, and must NOT open ReaderImageViewer.
      await tester.tapAt(const Offset(210, 400));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(const Offset(210, 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderImageViewer), findsNothing);

      // Single tap opens toolbar cleanly; then tap explicit top bar Image Viewer button.
      await tapCenterToToggleToolbar(tester, const Offset(210, 400));
      final viewerBtn = find.byKey(
        const ValueKey('reader-open-image-viewer-btn'),
      );
      await tester.tap(viewerBtn);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderImageViewer), findsOneWidget);
    },
  );

  testWidgets(
    'enabling double-tap opens viewer normally but remains blocked while quality panel is open',
    (tester) async {
      await pumpReader(tester);
      await UserManager().reader.setDoubleTapImageViewer(true);
      await tester.pump(const Duration(milliseconds: 100));

      // Open toolbar -> settings -> quality panel
      await tapCenterToToggleToolbar(tester, const Offset(210, 400));
      await tester.tap(find.byTooltip('阅读设置'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      final qualityTile = find.byKey(
        const ValueKey('reader-quality-entry-tile'),
      );
      await tester.ensureVisible(qualityTile);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(qualityTile);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderQualityPanel), findsOneWidget);

      // Double-tap on visible manga area above quality panel MUST NOT open viewer!
      await tester.tapAt(const Offset(210, 140));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(const Offset(210, 140));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ReaderImageViewer), findsNothing);
      expect(find.byType(ReaderQualityPanel), findsOneWidget);

      // Close quality panel -> now double-tap opens viewer as opted in.
      await tester.tap(find.byKey(const ValueKey('reader-quality-back-btn')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderQualityPanel), findsNothing);

      await tester.tapAt(const Offset(210, 400));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(const Offset(210, 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderImageViewer), findsOneWidget);
    },
  );

  testWidgets(
    'spread mode top bar viewer button presents left/right page picker sheet',
    (tester) async {
      await pumpReader(
        tester,
        layout: ReaderPageLayout.doublePage,
        viewport: const Size(900, 600),
      );
      await tapCenterToToggleToolbar(tester, const Offset(450, 300));

      await tester.tap(
        find.byKey(const ValueKey('reader-open-image-viewer-btn')),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('reader-viewer-pick-left')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('reader-viewer-pick-right')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('reader-viewer-pick-right')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReaderImageViewer), findsOneWidget);
    },
  );

  testWidgets('ReaderImageViewer toggles between Enhanced and Original view', (
    tester,
  ) async {
    final enhanced = await tester.runAsync(() => _solidImage(160, 240));
    await tester.pumpWidget(
      wrapWithApp(
        ReaderImageViewer(
          imageSource: files.first,
          isDownloaded: true,
          pageNumber: 1,
          pageCount: 3,
          enhancedImage: enhanced,
          enhancedLabel: 'AI 2×',
        ),
        wrapInScaffold: false,
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final toggle = find.byKey(const ValueKey('reader-viewer-enhanced-toggle'));
    expect(toggle, findsOneWidget);
    expect(find.text('AI 2×'), findsOneWidget);

    await tester.tap(toggle);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('原图'), findsOneWidget);
  });
}
