import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kira/api/pica/pica_api.dart';
import 'package:kira/l10n/app_localizations.dart';
import 'package:kira/models/pica_models.dart';
import 'package:kira/models/pica_settings.dart';
import 'package:kira/pages/pica/pica_account_page.dart';
import 'package:kira/pages/pica/pica_bookshelf_view.dart';
import 'package:kira/pages/pica/pica_comic_list_page.dart';
import 'package:kira/pages/pica/pica_discover_view.dart';
import 'package:kira/pages/pica/pica_filter_section.dart';
import 'package:kira/pages/pica/pica_home_view.dart';
import 'package:kira/pages/pica/pica_search_filter_dialog.dart';
import 'package:kira/routing/app_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

class _FakeUiAdapter implements HttpClientAdapter {
  _FakeUiAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _uiJson(Map<String, dynamic> data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    setupSecureCredentialStoreForTest();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final pica = PicaSettings()..resetPrefsCache();
    await pica.initFromPrefs(prefs);
    PicaApi.favouriteChanges.value = null;
    PicaApi()
      ..clearCaches()
      ..configureForTest();
  });

  tearDown(() {
    PicaApi.favouriteChanges.value = null;
    PicaApi()
      ..clearCaches()
      ..configureForTest();
    teardownSecureCredentialStoreForTest();
  });

  testWidgets('PicaAccountPage 可切换线路、画质与隐藏入口开关', (tester) async {
    tester.view.physicalSize = const Size(480, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithApp(const PicaAccountPage(), wrapInScaffold: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('登录哔咔账号'), findsOneWidget);

    final listScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;

    await tester.scrollUntilVisible(
      find.text('官方直连线路（picacomic）'),
      200,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('官方直连线路（picacomic）'));
    await tester.pumpAndSettle();
    expect(PicaSettings().apiRoute, PicaApiRoute.picacomic);

    await tester.scrollUntilVisible(
      find.text('中'),
      200,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('中'));
    await tester.pumpAndSettle();
    expect(PicaSettings().imageQuality, PicaImageQuality.medium);

    await tester.scrollUntilVisible(
      find.text('隐藏哔咔入口'),
      200,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('隐藏哔咔入口'));
    await tester.pumpAndSettle();
    expect(PicaSettings().hideEntry, isTrue);
  });

  testWidgets('PicaFilterSection 支持分区黑名单与屏蔽标签管理，且搜索筛选弹窗自动隐藏黑名单分区', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithApp(
        const SingleChildScrollView(
          child: PicaFilterSection(initiallyExpanded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, '耽美花園'));
    await tester.pumpAndSettle();
    expect(PicaSettings().isCategoryBlocked('耽美花园'), isTrue);

    // 打开高级搜索筛选弹窗时，已被拉黑的「耽美花園」不应出现在可选分类中。
    PicaSearchFilterResult? picked;
    await tester.pumpWidget(
      wrapWithApp(
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () async {
                picked = await showPicaSearchFilterSheet(
                  context,
                  initialSort: PicaSortType.dd,
                  initialCategories: const [],
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilterChip, '耽美花園'), findsNothing);
    expect(find.widgetWithText(FilterChip, '純愛'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '純愛'));
    await tester.tap(find.widgetWithText(ChoiceChip, '最多喜欢'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    expect(picked!.sort, PicaSortType.ld);
    expect(picked!.categories, ['純愛']);
  });

  testWidgets('PicaHomeView 已移除顶部状态栏、随机接口 502 不拖垮榜单，并可进入完整排行榜页', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final pica = PicaSettings();
    await pica.saveSession(email: 'a@b.c', password: 'pw', token: 'tok');
    await pica.markPunchedToday('2099-01-01');
    await pica.updateProfile(
      const PicaUserProfile(name: '测试骑士', level: 8, isPunched: true),
    );

    final dio = Dio(
      BaseOptions(validateStatus: (status) => status != null && status < 600),
    );
    dio.httpClientAdapter = _FakeUiAdapter((options) async {
      if (options.path.contains('comics/random')) {
        return _uiJson({'error': 'bad gateway'}, statusCode: 502);
      }
      if (options.path.contains('comics/leaderboard')) {
        return _uiJson({
          'code': 200,
          'data': {
            'comics': [
              {
                '_id': 'lb-1',
                'title': '榜单第一作品',
                'totalViews': 8800,
                'thumb': {'fileServer': '', 'path': ''},
              },
            ],
          },
        });
      }
      if (options.path.contains('categories')) {
        return _uiJson({
          'code': 200,
          'data': {
            'categories': [
              {
                '_id': 'cat-1',
                'title': '純愛',
                'isWeb': false,
                'thumb': {'fileServer': '', 'path': ''},
              },
            ],
          },
        });
      }
      return _uiJson({'code': 200, 'data': {}});
    });
    PicaApi().configureForTest(dio: dio, retryDelays: const [Duration.zero]);

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: PicaHomeView()),
        ),
        GoRoute(
          path: '/pica-comics',
          name: AppRoutes.picaComicList,
          builder: (_, state) {
            final extra = state.extra as PicaComicListExtra?;
            return PicaComicListPage(
              mode: extra?.mode ?? PicaComicListMode.comics,
              title: extra?.title,
              category: extra?.category,
              initialPeriod: extra?.initialPeriod ?? PicaLeaderboardPeriod.h24,
            );
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();

    // 顶部出戏状态胶囊已移除。
    expect(find.textContaining('Lv.8'), findsNothing);
    expect(find.textContaining('go2778 ·'), findsNothing);

    // 随机接口 502 时，排行榜正常展示且随机板块局部报错带重试提示。
    expect(find.text('榜单第一作品'), findsOneWidget);
    expect(find.text('板块加载失败'), findsOneWidget);

    // 点击排行榜标题栏进入完整排行榜页。
    await tester.tap(
      find.byKey(const ValueKey('pica-home-leaderboard-header')),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('pica-leaderboard-period-bar')),
      findsOneWidget,
    );
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('榜单第一作品'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PicaDiscoverView 支持展开与收起全部标签网格面板', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await PicaSettings().saveSession(
      email: 'a@b.c',
      password: 'pw',
      token: 'tok',
    );
    final dio = Dio(
      BaseOptions(validateStatus: (status) => status != null && status < 600),
    );
    dio.httpClientAdapter = _FakeUiAdapter((options) async {
      if (options.path.contains('categories')) {
        return _uiJson({
          'code': 200,
          'data': {'categories': []},
        });
      }
      return _uiJson({
        'code': 200,
        'data': {
          'comics': {
            'page': 1,
            'pages': 1,
            'total': 1,
            'docs': [
              {
                '_id': 'disc-1',
                'title': '发现页测试漫',
                'thumb': {'fileServer': '', 'path': ''},
              },
            ],
          },
        },
      });
    });
    PicaApi().configureForTest(dio: dio, retryDelays: const [Duration.zero]);

    await tester.pumpWidget(
      wrapWithApp(
        PicaDiscoverView(
          sourceSwitcher: FilledButton.tonal(
            key: const ValueKey('test-pica-source-switcher'),
            onPressed: () {},
            child: const Text('哔咔'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 不再出现多余的漫画屏蔽图标，切源按钮与排序胶囊保持同一水平行不折行。
    expect(find.byIcon(Icons.filter_alt_outlined), findsNothing);
    final sortChipY = tester.getCenter(find.text('新到旧')).dy;
    final switcherY = tester
        .getCenter(find.byKey(const ValueKey('test-pica-source-switcher')))
        .dy;
    expect((sortChipY - switcherY).abs(), lessThan(8));

    expect(find.text('展开'), findsOneWidget);
    expect(find.text('全部标签'), findsNothing);

    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();

    expect(find.text('全部标签'), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();

    expect(find.text('全部标签'), findsNothing);
    expect(find.text('展开'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PicaBookshelfView 响应登录态变化自动拉取并实时同步详情页收藏增删', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dio = Dio(
      BaseOptions(validateStatus: (status) => status != null && status < 600),
    );
    dio.httpClientAdapter = _FakeUiAdapter((options) async {
      return _uiJson({
        'code': 200,
        'data': {
          'comics': {
            'page': 1,
            'pages': 1,
            'total': 1,
            'docs': [
              {
                '_id': 'fav-1',
                'title': '初始收藏作品',
                'thumb': {'fileServer': '', 'path': ''},
              },
            ],
          },
        },
      });
    });
    PicaApi().configureForTest(dio: dio, retryDelays: const [Duration.zero]);

    int? reportedTotal;
    await tester.pumpWidget(
      wrapWithApp(PicaBookshelfView(onTotalChanged: (t) => reportedTotal = t)),
    );
    await tester.pumpAndSettle();

    // 初始未登录显示引导页。
    expect(find.text('初始收藏作品'), findsNothing);

    // 模拟从「我的 -> 哔咔账号」登录后，书架自动拉取，不再停留在空态。
    await PicaSettings().saveSession(
      email: 'a@b.c',
      password: 'pw',
      token: 'tok-live',
    );
    await tester.pumpAndSettle();
    expect(find.text('初始收藏作品'), findsOneWidget);
    expect(reportedTotal, 1);

    // 详情页取消收藏后即时移除，再次收藏后即时插回。
    PicaApi.notifyFavouriteChanged('pica:fav-1', isFavourite: false);
    await tester.pumpAndSettle();
    expect(find.text('初始收藏作品'), findsNothing);
    expect(reportedTotal, 0);

    PicaApi.notifyFavouriteChanged(
      'pica:fav-1',
      isFavourite: true,
      comic: const PicaComicSummary(
        id: 'fav-1',
        title: '初始收藏作品',
        thumb: PicaImageRef(fileServer: '', path: ''),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('初始收藏作品'), findsOneWidget);
    expect(reportedTotal, 1);
    expect(tester.takeException(), isNull);
  });
}
