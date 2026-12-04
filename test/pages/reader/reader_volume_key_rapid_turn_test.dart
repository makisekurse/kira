import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/api/api_client.dart';
import 'package:kira/api/manga/manga_api.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/novel.dart';
import 'package:kira/models/novel_reader_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/novel_reader/novel_reader_document.dart';
import 'package:kira/pages/novel_reader/novel_reader_page_view.dart';
import 'package:kira/pages/novel_reader/novel_visible_text_range.dart';
import 'package:kira/pages/reader_page.dart';
import 'package:kira/theme/novel_reader_theme.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/reading_history.dart';
import 'package:kira/utils/sr_queue_manager.dart';
import 'package:kira/widgets/novel_page_curl.dart';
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
    rgba[i] = 200;
    rgba[i + 1] = 200;
    rgba[i + 2] = 200;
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

Future<void> _sendVolumeEvent(
  WidgetTester tester,
  String method, [
  Object? arguments,
]) async {
  const codec = StandardMethodCodec();
  final encoded = codec.encodeMethodCall(MethodCall(method, arguments));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'io.github.caolib.kira/volume',
    encoded,
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiClient originalApi;
  late Directory tempDir;
  late List<String> files;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kira-vol-rapid-');
    files = [
      for (var i = 0; i < 6; i++) await _writePng(tempDir, 'p$i', 80, 120),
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
    'manga reader volume long-press repeat snaps pages smoothly, keeps GPU interaction active, and settles on volumeKeyUp',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setVolumeKey(true);

      ApiClient.setTestInstance(
        _FakeApi(
          _FakeMangaApi({
            'ch-1': ChapterDetail(
              index: 0,
              uuid: 'ch-1',
              name: '第1话',
              contents: files,
              isDownloaded: true,
            ),
          }),
        ),
      );

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'comic-vol',
            comicName: '测试漫画',
            group: 'default',
            chapterUuid: 'ch-1',
            chapterName: '第1话',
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
      await tester.pump(const Duration(milliseconds: 200));

      final pageViewFinder = find.byType(PageView);
      expect(pageViewFinder, findsOneWidget);
      PageController controller() =>
          tester.widget<PageView>(pageViewFinder).controller!;

      expect(controller().page?.round(), 0);

      // 首次短按（repeat: false）后立即进入长按连发（repeat: true）
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pump(const Duration(milliseconds: 40));

      // 连发第 1 次：自动中断动画改直跳，拉起 GPU 交互让路
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 1,
      });
      // 同一帧内重复到达的第 2 条连发事件应被帧背压合并，不导致单帧跳两页
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 2,
      });
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller().page?.round(), 2);
      expect(SrQueueManager.instance.uiInteractionActive.value, isTrue);

      // 下一帧再次连发：顺畅前进到第 4 页（index 3），且全程保持 GPU 让路不中断
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 3,
      });
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller().page?.round(), 3);
      expect(SrQueueManager.instance.uiInteractionActive.value, isTrue);

      // 松开音量键：立即解除 GPU 让路门控
      await _sendVolumeEvent(tester, 'volumeKeyUp');
      await tester.pump(const Duration(milliseconds: 16));
      expect(SrQueueManager.instance.uiInteractionActive.value, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'novel reader instant rapid volume turns skip curl animation and sample visible text once settled',
    (tester) async {
      final key = GlobalKey<NovelReaderPageViewState>();
      final document = NovelReaderDocument([
        NovelReaderEntry(
          entryIndex: 0,
          entry: const NovelContentEntry(name: '第一章', contentType: 1),
          paragraphs: List.generate(260, (i) => '这是用于测试长按音量键快速翻页流畅度的正文段落 $i。'),
        ),
      ]);
      final sampledBatches = <List<NovelVisibleTextRange>>[];
      final positions = <NovelReaderLocation>[];

      await tester.pumpWidget(
        wrapWithApp(
          SizedBox(
            width: 360,
            height: 640,
            child: NovelReaderPageView(
              key: key,
              document: document,
              settings: const NovelReaderSettings(mode: NovelReaderMode.paged),
              palette: NovelReaderPalette.resolve(
                const NovelReaderSettings(mode: NovelReaderMode.paged),
                Brightness.light,
              ),
              target: const NovelReaderAnchor(entryIndex: 0),
              jumpRevision: 0,
              emptyChapterText: 'empty',
              contentPadding: const EdgeInsets.all(24),
              onPosition: positions.add,
              onVisibleText: sampledBatches.add,
              toolbarVisible: false,
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      for (
        var frame = 0;
        key.currentState?.currentLocation == null && frame < 100;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(key.currentState?.currentLocation, isNotNull);

      final initialSampleCount = sampledBatches.length;
      final initialProgress = key.currentState!.currentLocation!.progress;

      // 连续触发 3 次长按极速翻页（instant: true）：不挂载仿真卷页组件，也不做中间页文本采样
      for (var i = 0; i < 3; i++) {
        key.currentState!.nextPage(instant: true);
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byType(NovelPageCurl), findsNothing);
      }
      expect(
        key.currentState!.currentLocation!.progress,
        greaterThan(initialProgress),
      );
      expect(sampledBatches.length, initialSampleCount);

      // 松手结算后补采当前停留页阅读统计
      key.currentState!.settleRapidTurn();
      await tester.pump();
      expect(sampledBatches.length, initialSampleCount + 1);
    },
  );
}
