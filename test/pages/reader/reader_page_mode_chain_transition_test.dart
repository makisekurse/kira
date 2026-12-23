import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/api/api_client.dart';
import 'package:kira/api/manga/manga_api.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/comic.dart' as m;
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/reader_page.dart';
import 'package:kira/repositories/comic_detail_repository.dart';
import 'package:kira/utils/app_storage.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/reading_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

class _FakeApi extends Fake implements ApiClient {
  _FakeApi(this.manga);

  @override
  final MangaApi manga;
}

class _ControllableMangaApi extends Fake implements MangaApi {
  _ControllableMangaApi(this.chapters, {this.remoteChapterList = const []});

  final Map<String, ChapterDetail> chapters;
  final List<Chapter> remoteChapterList;
  final Set<String> failingUuids = {};
  final Set<String> notFoundUuids = {};
  final Map<String, Completer<ChapterDetail>> pendingCompleters = {};
  final List<String> requestedUuids = [];

  DioException _throttledError(String chapterUuid) {
    final opts = RequestOptions(
      path: '/api/v3/comic/test/chapter/$chapterUuid',
    );
    final body = <String, dynamic>{
      'code': 210,
      'message': 'Request was throttled. Expected available in 8 seconds.',
      'results': null,
    };
    return DioException(
      requestOptions: opts,
      response: Response<dynamic>(
        requestOptions: opts,
        statusCode: 210,
        data: body,
      ),
      message:
          '{"code":210,"message":"Request was throttled. Expected available in 8 seconds.","results":null}',
      type: DioExceptionType.badResponse,
    );
  }

  DioException _notFoundError(String chapterUuid) {
    final opts = RequestOptions(
      path: '/api/v3/comic/test/chapter/$chapterUuid',
    );
    return DioException(
      requestOptions: opts,
      response: Response<dynamic>(
        requestOptions: opts,
        statusCode: 404,
        data: const {'code': 404, 'message': 'Not found'},
      ),
      message: 'Not found',
      type: DioExceptionType.badResponse,
    );
  }

  @override
  Future<({List<Chapter> list, int total})> getChapterList(
    String pathWord, {
    String group = 'default',
    int limit = 100,
    int offset = 0,
  }) async {
    final slice = offset >= remoteChapterList.length
        ? const <Chapter>[]
        : remoteChapterList.skip(offset).take(limit).toList();
    return (list: slice, total: remoteChapterList.length);
  }

  @override
  Future<ChapterDetail> getChapterDetail(
    String pathWord,
    String chapterUuid, {
    bool forceRefresh = false,
  }) async {
    requestedUuids.add(chapterUuid);
    final completer = pendingCompleters[chapterUuid];
    if (completer != null) {
      return completer.future;
    }
    if (notFoundUuids.contains(chapterUuid)) {
      throw _notFoundError(chapterUuid);
    }
    if (failingUuids.contains(chapterUuid)) {
      throw _throttledError(chapterUuid);
    }
    return chapters[chapterUuid]!;
  }
}

Future<String> _writePng(Directory dir, String name, int w, int h) async {
  final rgba = Uint8List(w * h * 4);
  for (var i = 0; i < rgba.length; i += 4) {
    rgba[i] = 180;
    rgba[i + 1] = 190;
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

Future<void> _tapRightEdge(WidgetTester tester, {bool settle = true}) async {
  await tester.tapAt(const Offset(360, 400));
  await tester.pump(const Duration(milliseconds: 50));
  if (settle) {
    await tester.pumpAndSettle();
  }
}

Future<void> _pumpUntilPageViewReady(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (find.byType(PageView).evaluate().isNotEmpty) break;
  }
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiClient originalApi;
  late Directory tempDir;
  late List<String> files;
  late List<String> fourFiles;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kira-chain-transition-');
    final p0 = await _writePng(tempDir, 'p0', 80, 120);
    final p1 = await _writePng(tempDir, 'p1', 80, 120);
    final p2 = await _writePng(tempDir, 'p2', 80, 120);
    final p3 = await _writePng(tempDir, 'p3', 80, 120);
    files = [p0, p1];
    fourFiles = [p0, p1, p2, p3];
  });

  tearDownAll(() async {
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    await ReadingHistory.flush();
    SharedPreferences.setMockInitialValues({});
    AppStorage.cache.setForcePrefsOnlyForTest(true);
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
    AppStorage.cache.setForcePrefsOnlyForTest(false);
    await ReadingHistory.flush();
    BookmarkStore().debugReset();
    ApiClient.setTestInstance(originalApi);
    teardownSecureCredentialStoreForTest();
  });

  testWidgets(
    'crossing from chapter 2 last page to chapter 3 first page prunes chapter 1 in-place without recreating PageView or remounting the first page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final api = _ControllableMangaApi({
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
          next: 'ch3',
          isDownloaded: true,
        ),
        'ch3': ChapterDetail(
          uuid: 'ch3',
          index: 2,
          name: '第 3 话',
          contents: files,
          prev: 'ch2',
          isDownloaded: true,
        ),
      });
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setChapterEndAction(ReaderChapterEndAction.nextChapter);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'chain-transition-test',
            comicName: '跨章无闪测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
            initialPage: 2,
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      // 当前停在 ch1 第 2 页（末页），先点右侧进入 ch2 第 1 页，再进入 ch2 第 2 页。
      // 进入 ch2 后后台自动将 ch3 拼入链尾，此时链为 [ch1, ch2, ch3]（共 6 页）。
      await _tapRightEdge(tester);
      expect(find.byKey(const ValueKey('reader-image-ch2-0')), findsOneWidget);

      await _tapRightEdge(tester);
      expect(find.byKey(const ValueKey('reader-image-ch2-1')), findsOneWidget);
      expect(api.requestedUuids, contains('ch3'));

      // allowImplicitScrolling 会提前挂好下一页（ch3 第 1 页）。
      final pageViewElementBefore = tester.element(find.byType(PageView));
      final controllerBefore = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      expect(controllerBefore.page?.round(), 3);
      final ch3FirstElementBefore = tester.element(
        find.byKey(const ValueKey('reader-image-ch3-0'), skipOffstage: false),
      );

      // 从 ch2 最后一页翻入 ch3 第一页：动画结束后会触发链首裁剪 ch1。
      await _tapRightEdge(tester);

      // ch3 第一页可见，且 PageView、PageController 与 ch3 第一页 Element 均原位复用不闪烁。
      expect(find.byKey(const ValueKey('reader-image-ch3-0')), findsOneWidget);
      expect(
        identical(tester.element(find.byType(PageView)), pageViewElementBefore),
        isTrue,
      );
      expect(
        identical(
          tester.widget<PageView>(find.byType(PageView)).controller,
          controllerBefore,
        ),
        isTrue,
      );
      expect(
        identical(
          tester.element(find.byKey(const ValueKey('reader-image-ch3-0'))),
          ch3FirstElementBefore,
        ),
        isTrue,
      );
      // ch1（2 页）被裁剪后，当前页下标由 4 原位收敛为 2（链内仅剩 ch2 + ch3）。
      expect(controllerBefore.page?.round(), 2);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'throttled background prefetch stays silent, failed tap stays on last page, and retry succeeds once throttle clears',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final api = _ControllableMangaApi({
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
      })..failingUuids.add('ch2');
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setChapterEndAction(ReaderChapterEndAction.nextChapter);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'throttle-retry-test',
            comicName: '限流重试测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      // 翻到第 2 页（末页）：后台预取 ch2 触发 210 限流，应静默不弹红框报错。
      await _tapRightEdge(tester);
      expect(find.byKey(const ValueKey('reader-image-ch1-1')), findsOneWidget);
      expect(api.requestedUuids.where((u) => u == 'ch2').length, 1);
      expect(find.textContaining('加载相邻章节失败'), findsNothing);

      // 在末页主动点右侧翻下一章（仍在限流中）：弹出明确错误提示，且停留在末页不回跳第 1 页。
      await _tapRightEdge(tester, settle: false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.requestedUuids.where((u) => u == 'ch2').length, 2);
      expect(find.textContaining('加载相邻章节失败'), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-image-ch1-1')), findsOneWidget);
      expect(
        tester
            .widget<PageView>(find.byType(PageView))
            .controller!
            .page
            ?.round(),
        1,
      );

      // 限流恢复后再次主动点击下一章：不受后台预取退避阻挡，立即成功拉取并进入 ch2 第 1 页。
      api.failingUuids.remove('ch2');
      await _tapRightEdge(tester);
      expect(api.requestedUuids.where((u) => u == 'ch2').length, 3);
      expect(find.byKey(const ValueKey('reader-image-ch2-0')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'end-page next chapter button and trailing overscroll retry cleanly after failure',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final api = _ControllableMangaApi({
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
      })..failingUuids.add('ch2');
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setChapterEndAction(ReaderChapterEndAction.endPage);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'end-page-retry-test',
            comicName: '章末页重试测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
            initialPage: 2,
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      // 滑入章末过渡页：后台预取失败保持静默。
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-page-end-ch1')), findsOneWidget);
      expect(find.textContaining('加载相邻章节失败'), findsNothing);

      // 点击「下一话」按钮仍失败：弹错误提示，并稳定停留在章末过渡页不跳走。
      await tester.tap(find.text('下一话'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('加载相邻章节失败'), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-page-end-ch1')), findsOneWidget);

      // 限流解除后，在章末过渡页继续向左越界滑动即可重试并直接进入 ch2 第 1 页。
      api.failingUuids.remove('ch2');
      await tester.drag(find.byType(PageView), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-image-ch2-0')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'edge page-turn tap responds immediately without 300ms double-tap delay, and rapid 80ms taps turn two pages without triggering zoom',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final api = _ControllableMangaApi({
        'ch1': ChapterDetail(
          uuid: 'ch1',
          index: 0,
          name: '第 1 话',
          contents: fourFiles,
          isDownloaded: true,
        ),
      });
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setDoubleTapImageViewer(false);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'instant-edge-tap-test',
            comicName: '零延迟翻页测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      final controller = tester
          .widget<PageView>(find.byType(PageView))
          .controller!;
      expect(controller.page?.round(), 0);

      // 单击右侧翻页热区：抬手后无需等待 300ms 双击超时，230ms 内已完整翻到第 2 页。
      await tester.tapAt(const Offset(360, 400));
      await tester.pump(const Duration(milliseconds: 20));
      expect(controller.position.isScrollingNotifier.value, isTrue);
      await tester.pump(const Duration(milliseconds: 220));
      expect(controller.page?.round(), 1);
      expect(find.byKey(const ValueKey('reader-image-ch1-1')), findsOneWidget);

      // 80ms 间隔快速连点两次右侧热区：连翻 2 页直达第 4 页，且不会误触发 1.75x 放大锁死 PageView。
      await tester.tapAt(const Offset(360, 400));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(const Offset(360, 400));
      await tester.pumpAndSettle();

      expect(controller.page?.round(), 3);
      expect(find.byKey(const ValueKey('reader-image-ch1-3')), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).physics,
        isNot(isA<NeverScrollableScrollPhysics>()),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'inlineComments chapter-end next button and catalog-hydrated missing next link switch reliably to next chapter',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      const pathWord = 'catalog-fallback-next-test';
      await AppStorage.cache.remove('comic_detail_$pathWord');
      await ComicDetailRepository(pathWord).saveToCache(
        ComicDetailData(
          comic: m.Comic(name: '目录兜底测试', pathWord: pathWord, cover: ''),
          chapters: [
            Chapter(uuid: 'ch1', index: 0, name: '第 1 话'),
            Chapter(uuid: 'ch2', index: 1, name: '第 2 话'),
          ],
          selectedGroup: 'default',
          chapterPage: 0,
          chapterTotal: 2,
          isCollected: false,
        ),
      );

      final api = _ControllableMangaApi({
        // 模拟旧缓存/离线下载当时作为最新话导致 next 为空字符串。
        'ch1': ChapterDetail.fromDownloadedJson({
          'uuid': 'ch1',
          'index': 0,
          'name': '第 1 话',
          'contents': files,
          'next': '',
        }),
        'ch2': ChapterDetail(
          uuid: 'ch2',
          index: 1,
          name: '第 2 话',
          contents: files,
          prev: 'ch1',
          isDownloaded: true,
        ),
        'ch3': ChapterDetail(
          uuid: 'ch3',
          index: 2,
          name: '第 3 话',
          contents: files,
          prev: 'ch2',
          isDownloaded: true,
        ),
      });
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setChapterEndAction(
        ReaderChapterEndAction.inlineComments,
      );

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: pathWord,
            comicName: '目录兜底测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
            initialPage: 2,
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      // 滑入默认 inlineComments 章末评论页：next 已从详情目录缓存补全为 ch2，点击「下一话」可靠切入 ch2。
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.text('下一话'), findsOneWidget);

      await tester.tap(find.text('下一话'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-image-ch2-0')), findsOneWidget);

      await AppStorage.cache.remove('comic_detail_$pathWord');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'repeated taps on next-chapter button reuse in-flight request without self-cancelling or duplicating API calls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final ch2Completer = Completer<ChapterDetail>();
      final ch2Detail = ChapterDetail(
        uuid: 'ch2',
        index: 1,
        name: '第 2 话',
        contents: files,
        prev: 'ch1',
        isDownloaded: true,
      );
      final api = _ControllableMangaApi({
        'ch1': ChapterDetail(
          uuid: 'ch1',
          index: 0,
          name: '第 1 话',
          contents: files,
          next: 'ch2',
          isDownloaded: true,
        ),
        'ch2': ch2Detail,
      })..pendingCompleters['ch2'] = ch2Completer;
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setChapterEndAction(ReaderChapterEndAction.endPage);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'rapid-next-tap-dedup-test',
            comicName: '连点下一话防自取消测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
            initialPage: 2,
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      // 滑到章末页：后台预取已发起 1 次 ch2 请求且仍在途。
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-page-end-ch1')), findsOneWidget);
      expect(api.requestedUuids.where((u) => u == 'ch2').length, 1);

      // 连续点击 3 次「下一话」按钮：必须复用在途预取 Future，绝不重复发请求或取消自己。
      await tester.tap(find.text('下一话'));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.text('下一话'));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.text('下一话'));
      await tester.pump(const Duration(milliseconds: 40));
      expect(api.requestedUuids.where((u) => u == 'ch2').length, 1);

      // 唯一在途请求返回后，平滑进入 ch2 第 1 页。
      ch2Completer.complete(ch2Detail);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-image-ch2-0')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'stale next UUID returning 404 automatically resolves replacement UUID from remote catalog and loads next chapter',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final api = _ControllableMangaApi(
        {
          'ch1': ChapterDetail(
            uuid: 'ch1',
            index: 0,
            name: '第 1 话',
            contents: files,
            next: 'ch2-stale',
            isDownloaded: true,
          ),
          'ch2-fresh': ChapterDetail(
            uuid: 'ch2-fresh',
            index: 1,
            name: '第 2 话（新版）',
            contents: files,
            prev: 'ch1',
            isDownloaded: true,
          ),
        },
        remoteChapterList: [
          Chapter(uuid: 'ch1', index: 0, name: '第 1 话'),
          Chapter(uuid: 'ch2-fresh', index: 1, name: '第 2 话（新版）'),
        ],
      )..notFoundUuids.add('ch2-stale');
      ApiClient.setTestInstance(_FakeApi(api));

      final user = UserManager();
      await user.setReaderMode(1);
      await user.setReaderScrollDirection(0);
      await user.reader.setPageLayout(ReaderPageLayout.single);
      await user.reader.setInstantPageTurn(false);
      await user.reader.setChapterEndAction(ReaderChapterEndAction.endPage);

      await tester.pumpWidget(
        wrapWithApp(
          const ReaderPage(
            pathWord: 'stale-next-uuid-fallback-test',
            comicName: '陈旧下一话兜底测试',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第 1 话',
            initialPage: 2,
          ),
          wrapInScaffold: false,
        ),
      );
      await _pumpUntilPageViewReady(tester);

      // 滑入章末页后点击「下一话」：ch2-stale 返回 404，自动反查目录拿 ch2-fresh 并加载成功。
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一话'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        if (find
            .byKey(const ValueKey('reader-image-ch2-fresh-0'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('reader-image-ch2-fresh-0')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
