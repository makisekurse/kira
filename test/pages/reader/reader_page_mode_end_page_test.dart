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

Future<String> _writePng(Directory dir, String name, int w, int h) async {
  final rgba = Uint8List(w * h * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 210;
    rgba[i + 1] = 210;
    rgba[i + 2] = 210;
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
  late List<String> files;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kira-end-page-');
    files = [
      await _writePng(tempDir, 'p0', 80, 120),
      await _writePng(tempDir, 'p1', 80, 120),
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

  testWidgets(
    'page mode keeps last image full-screen without squeezing and shows standalone chapter end page next',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      ApiClient.setTestInstance(
        _FakeApi(
          _FakeMangaApi({
            'ch1': ChapterDetail(
              uuid: 'ch1',
              index: 0,
              name: '第 1 话',
              contents: files,
              next: 'ch2',
              isDownloaded: true,
            ),
            'ch2': ChapterDetail(
              uuid: 'ch2',
              index: 1,
              name: '第 2 话',
              contents: files,
              prev: 'ch1',
              isDownloaded: true,
            ),
          }),
        ),
      );

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0); // LTR horizontal page mode
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setChapterEndAction(ReaderChapterEndAction.endPage);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'end-page-test',
            comicName: '章末页测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
            initialPage: 2,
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
      await tester.pump(const Duration(milliseconds: 300));

      // On the last image (page 2), chapter end buttons MUST NOT share the screen or squeeze the image!
      expect(find.byKey(const ValueKey('reader-page-end-ch1')), findsNothing);
      final lastImgBox = tester.getRect(
        find.byKey(const ValueKey('reader-image-ch1-1')),
      );
      expect(lastImgBox.height, 800);

      // Turn one page forward -> standalone chapter end page renders cleanly centered.
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('reader-page-end-ch1')), findsOneWidget);
      expect(find.text('本话已读完'), findsOneWidget);
      expect(find.text('目录'), findsOneWidget);
      expect(find.text('下一话'), findsOneWidget);
    },
  );
}
