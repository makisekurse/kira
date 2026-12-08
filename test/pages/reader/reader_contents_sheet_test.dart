import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kira/api/api_client.dart';
import 'package:kira/api/manga/manga_api.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/chapter_comment.dart';
import 'package:kira/models/comic.dart' hide Theme;
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/reader/reader_contents_sheet.dart';
import 'package:kira/pages/reader_page.dart';
import 'package:kira/routing/app_router.dart';
import 'package:kira/utils/bookmark_store.dart';
import 'package:kira/utils/download_manager.dart';
import 'package:kira/utils/reading_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

class _TestApi extends Fake implements ApiClient {
  _TestApi(this.manga);

  @override
  final MangaApi manga;
}

class _TestMangaApi extends Fake implements MangaApi {
  _TestMangaApi({
    required this.comic,
    required this.chaptersByGroup,
    required this.details,
  });

  final Comic comic;
  final Map<String, List<Chapter>> chaptersByGroup;
  final Map<String, ChapterDetail> details;
  bool failChapterList = false;

  final List<({String group, int offset, int limit})> chapterListCalls = [];
  final List<String> detailCalls = [];

  @override
  Future<Comic> getComicDetail(String pathWord) async => comic;

  @override
  Future<({List<Chapter> list, int total})> getChapterList(
    String pathWord, {
    String group = 'default',
    int limit = 100,
    int offset = 0,
  }) async {
    chapterListCalls.add((group: group, offset: offset, limit: limit));
    if (failChapterList) {
      throw StateError('network offline');
    }
    final all = chaptersByGroup[group] ?? const <Chapter>[];
    final slice = all.skip(offset).take(limit).toList(growable: false);
    return (list: slice, total: all.length);
  }

  @override
  Future<ChapterDetail> getChapterDetail(
    String pathWord,
    String chapterUuid, {
    bool forceRefresh = false,
  }) async {
    detailCalls.add(chapterUuid);
    return details[chapterUuid]!;
  }

  @override
  Future<({List<ChapterComment> list, int total})> getChapterComments(
    String chapterId, {
    int limit = 30,
    int offset = 0,
  }) async => (list: const <ChapterComment>[], total: 0);

  @override
  Future<({List<ChapterComment> list, int total})> getChapterCommentsPages(
    String chapterId, {
    int? pages,
  }) async => (list: const <ChapterComment>[], total: 0);
}

ChapterDetail _chapterDetail(
  String uuid,
  String name, {
  int index = 0,
  String? prev,
  String? next,
  int pages = 3,
}) {
  final imagePath = File('assets/ic_launcher.png').absolute.path;
  return ChapterDetail(
    uuid: uuid,
    index: index,
    name: name,
    size: pages,
    prev: prev,
    next: next,
    contents: List.filled(pages, imagePath),
    isDownloaded: true,
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const volumeChannel = MethodChannel('io.github.caolib.kira/volume');
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tempDir;
  late ApiClient originalApi;

  setUp(() async {
    setupSecureCredentialStoreForTest();
    SharedPreferences.setMockInitialValues({});
    await ReadingHistory.flush();
    BookmarkStore().debugReset();
    originalApi = ApiClient();
    UserManager().reader.resetPrefsCache();
    await UserManager().init();
    tempDir = await Directory.systemTemp.createTemp('kira-reader-toc-test-');
    messenger.setMockMethodCallHandler(pathChannel, (_) async => tempDir.path);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async {
      return null;
    });
    messenger.setMockMethodCallHandler(volumeChannel, (_) async => null);
  });

  tearDown(() async {
    await ReadingHistory.flush();
    BookmarkStore().debugReset();
    ApiClient.setTestInstance(originalApi);
    messenger.setMockMethodCallHandler(pathChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(volumeChannel, null);
    await tempDir.delete(recursive: true);
    teardownSecureCredentialStoreForTest();
  });

  testWidgets('点击阅读器底栏目录在当前画面弹出目录弹层，选章直接切换不退出阅读页', (tester) async {
    final manga = _TestMangaApi(
      comic: Comic(
        name: '测试漫画',
        pathWord: 'toc-comic',
        cover: '',
        groups: {
          'default': ComicGroup(pathWord: 'default', count: 3, name: '默认'),
        },
      ),
      chaptersByGroup: {
        'default': [
          Chapter(uuid: 'ch1', index: 0, name: '第1话', size: 3),
          Chapter(uuid: 'ch2', index: 1, name: '第2话', size: 4),
          Chapter(uuid: 'ch3', index: 2, name: '第3话', size: 5),
        ],
      },
      details: {
        'ch1': _chapterDetail('ch1', '第1话', next: 'ch2'),
        'ch2': _chapterDetail(
          'ch2',
          '第2话',
          index: 1,
          prev: 'ch1',
          next: 'ch3',
          pages: 4,
        ),
        'ch3': _chapterDetail('ch3', '第3话', index: 2, prev: 'ch2', pages: 5),
      },
    );
    ApiClient.setTestInstance(_TestApi(manga));

    final router = GoRouter(
      initialLocation: '/read',
      routes: [
        GoRoute(
          path: '/read',
          builder: (_, _) => const ReaderPage(
            pathWord: 'toc-comic',
            comicName: '测试漫画',
            group: 'default',
            chapterUuid: 'ch1',
            chapterName: '第1话',
            noCatalogBelow: true,
          ),
        ),
        GoRoute(
          path: '/detail/:pathWord',
          name: AppRoutes.comicDetail,
          builder: (_, _) => const Scaffold(body: Text('漫画详情页目标')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      wrapWithApp(Router.withConfig(config: router), wrapInScaffold: false),
    );
    await _settle(tester);

    // 点底栏目录：弹出阅读内目录弹层，不跳转到漫画详情页。
    final catalogBtn = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-bottom-contents')),
    );
    catalogBtn.onPressed!();
    await _settle(tester);

    expect(find.byType(ReaderContentsSheet), findsOneWidget);
    expect(find.byType(ReaderPage), findsOneWidget);
    expect(find.text('漫画详情页目标'), findsNothing);
    expect(
      find.byKey(const ValueKey('reader-toc-chapter-ch1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('reader-toc-chapter-ch3')),
      findsOneWidget,
    );

    // 选第3话：关闭弹层并原地切换到第3话。
    await tester.tap(find.byKey(const ValueKey('reader-toc-chapter-ch3')));
    await _settle(tester);

    expect(find.byType(ReaderContentsSheet), findsNothing);
    expect(find.byType(ReaderPage), findsOneWidget);
    expect(manga.detailCalls, contains('ch3'));
    expect(find.text('第3话'), findsOneWidget);

    // 再次打开目录：复用会话缓存，不重复请求章节列表接口。
    final callsBeforeReopen = manga.chapterListCalls.length;
    tester
        .widget<IconButton>(
          find.byKey(const ValueKey('reader-bottom-contents')),
        )
        .onPressed!();
    await _settle(tester);
    expect(manga.chapterListCalls.length, callsBeforeReopen);

    // 点弹层底部「漫画详情」：退出阅读并跳转到漫画详情页。
    await tester.tap(find.byKey(const ValueKey('reader-toc-catalog')));
    await _settle(tester);
    expect(find.text('漫画详情页目标'), findsOneWidget);
    expect(find.byType(ReaderPage), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });

  testWidgets('目录弹层支持多分组切换、超过100话分页切换、正逆序翻转与离线降级', (tester) async {
    final defaultChapters = List.generate(
      125,
      (i) => Chapter(uuid: 'd-$i', index: i, name: '默认第${i + 1}话', size: 10),
    );
    final extraChapters = [
      Chapter(uuid: 'e-0', index: 0, name: '番外1', size: 8),
      Chapter(uuid: 'e-1', index: 1, name: '番外2', size: 12),
    ];
    final manga = _TestMangaApi(
      comic: Comic(
        name: '长篇漫画',
        pathWord: 'long-comic',
        cover: '',
        groups: {
          'default': ComicGroup(pathWord: 'default', count: 125, name: '默认'),
          'extra': ComicGroup(pathWord: 'extra', count: 2, name: '番外'),
        },
      ),
      chaptersByGroup: {'default': defaultChapters, 'extra': extraChapters},
      details: const {},
    );
    ApiClient.setTestInstance(_TestApi(manga));

    final sessionCache = ReaderContentsSessionCache();
    await tester.pumpWidget(
      wrapWithApp(
        SizedBox(
          height: 600,
          child: ReaderContentsSheet(
            pathWord: 'long-comic',
            comicName: '长篇漫画',
            currentChapterUuid: 'd-0',
            initialGroup: 'default',
            sessionCache: sessionCache,
          ),
        ),
      ),
    );
    await _settle(tester);

    // 超过 100 话应展示分页条：1–100 / 101–125。
    expect(find.byKey(const ValueKey('reader-toc-page-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-toc-page-1')), findsOneWidget);
    expect(find.text('1–100'), findsOneWidget);
    expect(find.text('101–125'), findsOneWidget);

    // 切到第二页。
    await tester.tap(find.byKey(const ValueKey('reader-toc-page-1')));
    await _settle(tester);
    expect(find.text('默认第101话'), findsOneWidget);

    // 切换逆序：第 125 话排到最前。
    await tester.tap(find.byKey(const ValueKey('reader-toc-sort')));
    await _settle(tester);
    expect(find.text('默认第125话'), findsOneWidget);

    // 切换分组到「番外」。
    await tester.tap(find.byKey(const ValueKey('reader-toc-group-default')));
    await _settle(tester);
    await tester.tap(find.text('番外 (2)').last);
    await _settle(tester);
    expect(find.text('番外1'), findsOneWidget);
    expect(find.text('番外2'), findsOneWidget);

    // 离线降级：在线章节列表失败时自动展示已下载本地章节与提示条。
    manga.failChapterList = true;
    await tester.pumpWidget(
      wrapWithApp(
        SizedBox(
          height: 600,
          child: ReaderContentsSheet(
            key: const ValueKey('offline-sheet'),
            pathWord: 'offline-comic',
            comicName: '离线漫画',
            currentChapterUuid: 'offline-1',
            initialGroup: 'default',
            downloadedChapters: [
              DownloadedChapterSummary(
                chapterUuid: 'offline-1',
                chapterName: '本地离线话1',
                chapterOrder: 1,
                pageCount: 15,
                savedAt: DateTime(2026),
              ),
            ],
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(
      find.byKey(const ValueKey('reader-toc-offline-banner')),
      findsOneWidget,
    );
    expect(find.text('本地离线话1'), findsOneWidget);
  });

  testWidgets('翻页模式跨章链下切换章末接续方式保持当前页不跳页', (tester) async {
    final user = UserManager();
    await user.setReaderMode(1);
    await user.setReaderScrollDirection(0);
    await user.setReaderContinuousReading(true);
    await user.reader.setChapterEndAction(ReaderChapterEndAction.endPage);

    final manga = _TestMangaApi(
      comic: Comic(name: '翻页测试', pathWord: 'jump-comic', cover: ''),
      chaptersByGroup: const {},
      details: {
        'ch1': _chapterDetail('ch1', '第1话', next: 'ch2'),
        'ch2': _chapterDetail(
          'ch2',
          '第2话',
          index: 1,
          prev: 'ch1',
          next: 'ch3',
          pages: 5,
        ),
        'ch3': _chapterDetail('ch3', '第3话', index: 2, prev: 'ch2'),
      },
    );
    ApiClient.setTestInstance(_TestApi(manga));

    await tester.pumpWidget(
      wrapWithApp(
        const ReaderPage(
          pathWord: 'jump-comic',
          comicName: '翻页测试',
          group: 'default',
          chapterUuid: 'ch1',
          chapterName: '第1话',
        ),
        wrapInScaffold: false,
      ),
    );
    await _settle(tester);

    // 连续翻到 ch2 第2页，使链中同时包含 [ch1, ch2]（ch1 后带有章末过渡页）。
    // 条目顺序：ch1(0,1,2) -> ch1_end(3) -> ch2(4,5,6,7,8) -> ch2_end(9)。
    PageView currentPageView() =>
        tester.widget<PageView>(find.byType(PageView));
    currentPageView().controller!.jumpToPage(2);
    await _settle(tester);
    expect(manga.detailCalls, contains('ch2'));

    currentPageView().controller!.jumpToPage(5);
    await _settle(tester);

    Slider currentSlider() => tester.widget<Slider>(find.byType(Slider).first);
    expect(find.text('第2话'), findsOneWidget);
    expect(currentSlider().value, 2.0);
    expect(currentPageView().controller!.page?.round(), 5);

    // 打开阅读设置面板。
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.settings))
        .onPressed!();
    await _settle(tester);

    // 切换到「直接下一话」（移除 ch1_end）：ch2 第2页由索引 5 变为索引 4，
    // 必须停在第2页不往后跳到第3页。
    await tester.tap(find.text('直接下一话'));
    await _settle(tester);
    expect(currentSlider().value, 2.0);
    expect(currentPageView().controller!.page?.round(), 4);

    // 切回「接上评论区」（重新插入 ch1_end）：ch2 第2页回到索引 5，不往前跳页。
    await tester.tap(find.text('接上评论区'));
    await _settle(tester);
    expect(currentSlider().value, 2.0);
    expect(currentPageView().controller!.page?.round(), 5);

    // 切到「章末过渡页」：依旧停留在第2页索引 5。
    await tester.tap(find.text('章末过渡页'));
    await _settle(tester);
    expect(currentSlider().value, 2.0);
    expect(currentPageView().controller!.page?.round(), 5);

    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
  });
}
