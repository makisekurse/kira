import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kira/api/api_client.dart';
import 'package:kira/api/manga/manga_api.dart';
import 'package:kira/api/novel/novel_api.dart';
import 'package:kira/models/api_ordering.dart';
import 'package:kira/models/comic.dart' hide Theme;
import 'package:kira/models/novel.dart';
import 'package:kira/models/pica_settings.dart';
import 'package:kira/pages/bookshelf_page.dart';
import 'package:kira/providers/app_providers.dart';
import 'package:kira/providers/novel_providers.dart';
import 'package:kira/providers/repository_providers.dart';
import 'package:kira/repositories/bookshelf_repository.dart';
import 'package:kira/repositories/novel_bookshelf_repository.dart';
import 'package:kira/routing/app_router.dart';
import 'package:kira/utils/bookshelf_update_store.dart';
import 'package:kira/utils/reading_history.dart';
import 'package:kira/utils/zh_search_normalizer.dart';
import 'package:kira/widgets/update_badge.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../novel_api_test.dart' show NovelTestUser;
import '../test_helpers.dart';
import 'search_page_test_support.dart' show installSearchImageCache;

class _User extends NovelTestUser {
  @override
  bool get isLoggedIn => isCopyLoggedIn;

  @override
  bool get isCopyLoggedIn => copyToken?.isNotEmpty == true;

  @override
  String get bookshelfOrdering => ApiOrdering.datetimeUpdated;
}

class _MangaApi extends Fake implements MangaApi {
  int total = 42;
  int calls = 0;
  final requestedLimits = <int>[];
  final pages = <int, List<BookshelfItem>>{};
  Object? Function(int offset)? errorAtOffset;

  @override
  Future<({List<BookshelfItem> list, int total})> getBookshelf({
    int limit = MangaApi.bookshelfPageSize,
    int offset = 0,
    String ordering = ApiOrdering.datetimeUpdated,
  }) async {
    calls++;
    requestedLimits.add(limit);
    final err = errorAtOffset?.call(offset);
    if (err != null) throw err;
    if (pages.containsKey(offset)) {
      return (list: pages[offset]!, total: total);
    }
    if (total == 0 || offset > 0) {
      return (list: <BookshelfItem>[], total: total);
    }
    return (
      list: <BookshelfItem>[
        BookshelfItem(
          comic: Comic(name: '漫画$offset', pathWord: 'comic$offset', cover: ''),
        ),
      ],
      total: total,
    );
  }
}

class _Client extends Fake implements ApiClient {
  _Client(this.manga);

  @override
  final MangaApi manga;
}

class _ComicRepo extends ComicBookshelfRepository {
  ComicBookshelfData? cached;

  @override
  Future<ComicBookshelfData?> loadFromCache() async => cached;

  @override
  Future<void> saveToCache(ComicBookshelfData data) async => cached = data;
}

class _NovelApi extends Fake implements NovelApi {
  _NovelApi(this.user);
  final _User user;

  @override
  String get cacheScope => user.copyToken ?? 'guest';
}

class _NovelRepo extends NovelBookshelfRepository {
  _NovelRepo(NovelApi api) : super(api: api);

  int total = 73;
  int calls = 0;

  @override
  Future<NovelShelfCache> load({String? ordering}) async {
    calls++;
    return NovelShelfCache(
      items: total == 0
          ? []
          : [
              const NovelShelfEntry(
                uuid: 1,
                book: NovelBook(uuid: 'novel', pathWord: 'novel', name: '小说'),
              ),
            ],
      total: total,
      scope: 'account',
      cacheTime: DateTime.now(),
    );
  }

  @override
  Future<NovelShelfCache> forceRefreshApi({String? ordering}) =>
      load(ordering: ordering);

  @override
  Future<NovelPage<NovelShelfEntry>> loadPage({
    required int offset,
    int limit = 18,
    String? ordering,
  }) async =>
      NovelPage(list: const [], total: total, limit: limit, offset: offset);
}

class _Harness {
  final user = _User()..copyToken = 'account';
  final manga = _MangaApi();
  final comicRepo = _ComicRepo();
  late final novelApi = _NovelApi(user);
  late final novelRepo = _NovelRepo(novelApi);

  Future<void> pump(
    WidgetTester tester, {
    bool dark = false,
    bool withRouter = false,
  }) async {
    final router = withRouter
        ? GoRouter(
            routes: [
              GoRoute(path: '/', builder: (_, _) => const BookshelfPage()),
              GoRoute(
                path: '/detail/:pathWord',
                name: AppRoutes.comicDetail,
                builder: (_, _) => const Scaffold(body: Text('详情目标')),
              ),
            ],
          )
        : null;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      router?.dispose();
      novelRepo.dispose();
      user.dispose();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          userManagerProvider.overrideWithValue(user),
          apiClientProvider.overrideWithValue(_Client(manga)),
          comicBookshelfRepoProvider.overrideWithValue(comicRepo),
          novelApiProvider.overrideWithValue(novelApi),
          novelShelfRepoProvider.overrideWithValue(novelRepo),
        ],
        child: wrapWithApp(
          Theme(
            data: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            child: router == null
                ? const BookshelfPage()
                : Router.withConfig(config: router),
          ),
          wrapInScaffold: false,
        ),
      ),
    );
    await settle(tester);
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> refresh(WidgetTester tester) async {
  final pending = tester
      .widget<RefreshIndicator>(find.byType(RefreshIndicator))
      .onRefresh();
  await settle(tester);
  await pending;
  await settle(tester);
}

BookshelfItem _item(
  String name, {
  String? pathWord,
  String latest = 'new',
  String? latestName,
  String? browse = 'old',
  String? browseName,
  List<Author> authors = const [],
}) => BookshelfItem(
  comic: Comic(
    name: name,
    pathWord: pathWord ?? name,
    cover: '',
    lastChapterId: latest,
    lastChapterName: latestName,
    authors: authors,
  ),
  lastBrowseId: browse,
  lastBrowseName: browseName,
);

Future<void> _readChapter(
  WidgetTester tester,
  String name,
  String chapter, {
  String? chapterName,
  String group = ReadingHistory.defaultGroup,
}) async {
  await tester.runAsync(() async {
    await ReadingHistory.save(
      pathWord: name,
      group: group,
      chapterUuid: chapter,
      chapterName: chapterName ?? chapter,
    );
    await ReadingHistory.flush();
  });
  await settle(tester);
}

void main() {
  setUpAll(installSearchImageCache);
  setUp(() async {
    BookshelfPage.syncPageDelay = Duration.zero;
    ComicBookshelfRepository.collectionChanges.value = null;
    await ReadingHistory.flush();
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
  });
  tearDown(() async {
    BookshelfPage.syncPageDelay = const Duration(milliseconds: 60);
    ComicBookshelfRepository.collectionChanges.value = null;
    await ReadingHistory.flush();
    teardownSecureCredentialStoreForTest();
  });

  test('繁简归一化支持简体关键词匹配繁体书名与多词查询', () {
    final normalized = ZhSearchNormalizer.normalize('異世界好色無雙錄 總之就是非常可愛');
    expect(normalized, contains('异世界'));
    expect(normalized, contains('无双录'));
    expect(normalized, contains('总之'));
    expect(
      ZhSearchNormalizer.matchesNormalized(
        normalized,
        ZhSearchNormalizer.normalize('异世界 非常可爱'),
      ),
      isTrue,
    );
  });

  testWidgets('首次同步静默建基准不误标，仅相对基准真正新增最新章时才显示更新', (tester) async {
    await _readChapter(tester, '已读最新', 'new');
    await _readChapter(tester, '已读最新', 'old', group: 'extra');
    await tester.runAsync(() async {
      await BookshelfUpdateStore.comics.markSeen('已读最新', 'old');
      await BookshelfUpdateStore.comics.markSeen('未读最新', 'old');
      await BookshelfUpdateStore.comics.markSeen('远端已读', 'old');
    });
    final h = _Harness();
    h.comicRepo.cached = ComicBookshelfData(
      items: [
        _item('已读最新'),
        _item('未读最新'),
        _item('远端已读', browse: 'new'),
        _item('首次见到未读完'),
      ],
      total: 4,
      cacheTime: DateTime.now(),
      ordering: ApiOrdering.datetimeUpdated,
    );
    await h.pump(tester);
    expect(find.byType(UpdateBadge), findsOneWidget);
    expect(h.manga.calls, 0);
    expect(find.text('有更新 (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bookshelf-filter-updated')));
    await settle(tester);
    expect(find.text('未读最新'), findsOneWidget);
    expect(find.text('已读最新'), findsNothing);
    expect(find.text('远端已读'), findsNothing);
    expect(find.text('首次见到未读完'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('后台全量自动补齐多页并写入完整缓存，跨页更新一步筛出不再空翻，且不弹出同步横幅', (tester) async {
    await tester.runAsync(() async {
      await BookshelfUpdateStore.comics.markSeen('第一页无更新', 'same');
      await BookshelfUpdateStore.comics.markSeen('第二页真更新', 'old');
    });
    final h = _Harness();
    h.manga.total = 2;
    h.manga.pages[0] = [_item('第一页无更新', latest: 'same', browse: 'same')];
    h.manga.pages[1] = [_item('第二页真更新')];
    await h.pump(tester);

    // 同步期间及完成后均不显示「正在同步书架」横幅
    expect(find.textContaining('正在同步书架'), findsNothing);
    // 后台已自动同步完两页并把全量结果落入缓存
    expect(h.comicRepo.cached?.items.length, 2);
    expect(find.text('有更新 (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bookshelf-filter-updated')));
    await settle(tester);
    expect(find.text('第二页真更新'), findsOneWidget);
    expect(find.text('第一页无更新'), findsNothing);
    expect(find.text('没有漫画更新'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部已看需二次确认防误触，确认后消标且清除本地历史不复活红标', (tester) async {
    await tester.runAsync(
      () => BookshelfUpdateStore.comics.markSeen('漫画', 'old'),
    );
    final h = _Harness();
    h.manga.total = 1;
    h.manga.pages[0] = [_item('漫画')];
    await h.pump(tester);
    expect(find.byType(UpdateBadge), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bookshelf-mark-all-seen')));
    await settle(tester);
    expect(find.text('确认全部已看'), findsOneWidget);
    // 点取消保留红标
    await tester.tap(find.text('取消'));
    await settle(tester);
    expect(find.byType(UpdateBadge), findsOneWidget);

    // 点确认才消标
    await tester.tap(find.byKey(const ValueKey('bookshelf-mark-all-seen')));
    await settle(tester);
    await tester.tap(find.text('确认'));
    await settle(tester);
    expect(find.byType(UpdateBadge), findsNothing);

    // 清除本地阅读记录不复活红标
    await tester.runAsync(() => ReadingHistory.removeProgress('漫画'));
    await settle(tester);
    expect(find.byType(UpdateBadge), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('书架内简繁搜索、视图切换与有更新优先置顶协同工作', (tester) async {
    await tester.runAsync(() async {
      await BookshelfUpdateStore.comics.markSeen('c2', 'old');
    });
    final h = _Harness();
    h.comicRepo.cached = ComicBookshelfData(
      items: [
        _item(
          '異世界好色無雙錄',
          pathWord: 'c1',
          latest: 'ch1',
          latestName: '第10话',
          browseName: '第5话',
        ),
        _item(
          '總之就是非常可愛',
          pathWord: 'c2',
          latestName: '第200话',
          browseName: '第199话',
        ),
      ],
      total: 2,
      cacheTime: DateTime.now(),
      ordering: ApiOrdering.datetimeUpdated,
    );
    await h.pump(tester);

    // 简体关键词检索繁体标题
    await tester.enterText(
      find.byKey(const ValueKey('bookshelf-search-field')),
      '异世界',
    );
    await settle(tester);
    expect(find.text('異世界好色無雙錄'), findsOneWidget);
    expect(find.text('總之就是非常可愛'), findsNothing);

    // 清空搜索
    await tester.tap(find.byKey(const ValueKey('bookshelf-search-clear')));
    await settle(tester);
    expect(find.text('總之就是非常可愛'), findsOneWidget);

    // 打开排序面板依次切换至 4 列与详细列表，并启用「有更新优先置顶」
    await tester.tap(find.byKey(const ValueKey('bookshelf-sort-btn')));
    await settle(tester);
    await tester.tap(find.text('紧凑网格（4列）'));
    await settle(tester);
    await tester.tap(find.text('详细列表'));
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('bookshelf-pin-updates-switch')),
    );
    await settle(tester);
    Navigator.of(tester.element(find.text('排序方式'))).pop();
    await settle(tester);
    expect(find.text('最新 第200话'), findsOneWidget);
    final c2Y = tester.getTopLeft(find.text('總之就是非常可愛')).dy;
    final c1Y = tester.getTopLeft(find.text('異世界好色無雙錄')).dy;
    expect(c2Y, lessThan(c1Y));
    expect(tester.takeException(), isNull);
  });

  testWidgets('筛选行不含哔咔收藏，顶部切换收藏夹按钮可在表站与哔咔收藏间切换并响应 hideEntry', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final pica = PicaSettings()..resetPrefsCache();
    await pica.initFromPrefs(prefs);
    addTearDown(() async {
      await pica.setHideEntry(false);
    });

    final h = _Harness();
    h.comicRepo.cached = ComicBookshelfData(
      items: [_item('表站缓存漫', pathWord: 'default-c1')],
      total: 1,
      cacheTime: DateTime.now(),
      ordering: ApiOrdering.datetimeUpdated,
    );
    await h.pump(tester);

    // 筛选行已移除独立的「哔咔收藏」胶囊，顶部保留「切换收藏夹」按钮。
    expect(find.byKey(const ValueKey('bookshelf-source-pica')), findsNothing);
    expect(find.byKey(const ValueKey('bookshelf-view-mode-btn')), findsNothing);
    expect(
      find.byKey(const ValueKey('bookshelf-switch-shelf-btn')),
      findsOneWidget,
    );

    // 点击「切换收藏夹」切到哔咔收藏（未登录时仍保留顶栏切换按钮与登录引导）。
    await tester.tap(find.byKey(const ValueKey('bookshelf-switch-shelf-btn')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('bookshelf-shelf-option-pica')));
    await settle(tester);
    expect(find.text('请先登录哔咔账号'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('bookshelf-switch-shelf-btn')),
      findsOneWidget,
    );

    // 切回表站书架。
    await tester.tap(find.byKey(const ValueKey('bookshelf-switch-shelf-btn')));
    await settle(tester);
    await tester.tap(
      find.byKey(const ValueKey('bookshelf-shelf-option-default')),
    );
    await settle(tester);
    expect(find.text('表站缓存漫'), findsOneWidget);

    // 开启隐藏哔咔入口后，切换收藏夹按钮隐藏。
    await tester.runAsync(() => pica.setHideEntry(true));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('bookshelf-switch-shelf-btn')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情返回不触发高风险全量重拉，且取消收藏立即从书架与缓存移除', (tester) async {
    final h = _Harness();
    h.manga.total = 2;
    h.manga.pages[0] = [
      _item('漫画A', pathWord: 'comic-a', browse: 'server-old'),
      _item('漫画B', pathWord: 'comic-b', browse: 'server-old'),
    ];
    await h.pump(tester, withRouter: true);
    final callsBeforeOpen = h.manga.calls;

    await tester.tap(find.text('漫画A'));
    await settle(tester);
    expect(find.text('详情目标'), findsOneWidget);
    await _readChapter(tester, 'comic-a', 'new', chapterName: '第99话');
    ComicBookshelfRepository.notifyCollectionChanged(
      'comic-b',
      collected: false,
    );
    GoRouter.of(tester.element(find.text('详情目标'))).pop();
    await settle(tester);

    // 返回书架未重新发起大 limit 网络请求，且 comic-b 已局部移除
    expect(h.manga.calls, callsBeforeOpen);
    expect(find.text('漫画A'), findsOneWidget);
    expect(find.text('看到 第99话'), findsOneWidget);
    expect(find.text('漫画B'), findsNothing);
    expect(h.comicRepo.cached?.items.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏深色与横屏工具栏不溢出，退出登录清空列表', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final h = _Harness();
    h.comicRepo.cached = ComicBookshelfData(
      items: [_item('缓存漫画', pathWord: 'cached')],
      total: 1,
      cacheTime: DateTime.now(),
      ordering: ApiOrdering.datetimeUpdated,
    );
    await h.pump(tester, dark: true);
    expect(find.text('漫画 (1)'), findsOneWidget);

    tester.view.physicalSize = const Size(800, 360);
    await settle(tester);
    expect(tester.takeException(), isNull);

    h.user.copyToken = null;
    await settle(tester);
    expect(find.text('漫画'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
