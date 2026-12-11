import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/comic.dart' as m;
import 'package:kira/models/general_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/comic_filter_page.dart';
import 'package:kira/utils/comic_blocked_theme_syncer.dart';
import 'package:kira/utils/comic_content_filter.dart';
import 'package:kira/utils/comic_theme_enricher.dart';
import 'package:kira/utils/comic_theme_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';
import 'search_page_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(installSearchImageCache);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
    ComicContentFilter.autoFillDelay = Duration.zero;
    ComicBlockedThemeSyncer.autoSyncEnabled = false;
    ComicBlockedThemeSyncer.pageDelay = Duration.zero;
    ComicBlockedThemeSyncer.instance.resetForTest();
    ComicThemeEnricher.enabled = false;
    ComicThemeEnricher.pacingDelay = Duration.zero;
    ComicThemeEnricher.instance.resetForTest();
    ComicThemeIndex.instance.resetForTest();
    final user = UserManager();
    user.general.resetPrefsCache();
    await user.init();
  });

  tearDown(() {
    ComicContentFilter.autoFillDelay = const Duration(milliseconds: 200);
    ComicBlockedThemeSyncer.autoSyncEnabled = true;
    ComicBlockedThemeSyncer.pageDelay = const Duration(milliseconds: 280);
    ComicBlockedThemeSyncer.instance.resetForTest();
    ComicThemeEnricher.enabled = true;
    ComicThemeEnricher.pacingDelay = const Duration(milliseconds: 120);
    ComicThemeEnricher.instance.resetForTest();
    ComicThemeIndex.instance.resetForTest();
    teardownSecureCredentialStoreForTest();
  });

  testWidgets('屏蔽管理页支持搜 bl 定位耽美标签、点击切换屏蔽、添加关键词与清空', (tester) async {
    final tags = [
      m.Theme(name: '耽美', pathWord: 'danmei', count: 12000),
      m.Theme(name: '熱血', pathWord: 'rexue', count: 35000),
      m.Theme(name: '百合', pathWord: 'baihe', count: 8000),
    ];

    await tester.pumpWidget(
      wrapWithApp(ComicFilterPage(initialTags: tags), wrapInScaffold: false),
    );
    await tester.pumpAndSettle();

    // 输入 bl 可同义定位到「耽美」并筛掉「熱血」
    await tester.enterText(
      find.byKey(const ValueKey('comic-filter-tag-search')),
      'bl',
    );
    await tester.pumpAndSettle();
    final danmeiChip = find.descendant(
      of: find.byType(FilterChip),
      matching: find.textContaining('耽美'),
    );
    final rexueChip = find.descendant(
      of: find.byType(FilterChip),
      matching: find.textContaining('熱血'),
    );
    expect(danmeiChip, findsOneWidget);
    expect(rexueChip, findsNothing);

    // 点击标签加入屏蔽
    await tester.tap(danmeiChip);
    await tester.pumpAndSettle();
    expect(GeneralSettings().comicBlockedThemes, ['danmei']);

    // 添加自定义关键词
    await tester.enterText(
      find.byKey(const ValueKey('comic-filter-keyword-input')),
      'ABO',
    );
    await tester.tap(
      find.byKey(const ValueKey('comic-filter-keyword-add-btn')),
    );
    await tester.pumpAndSettle();
    expect(GeneralSettings().comicBlockedKeywords, ['ABO']);
    expect(find.text('词：ABO'), findsOneWidget);

    // 点击清空并确认
    await tester.tap(find.byKey(const ValueKey('comic-filter-clear-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(GeneralSettings().hasComicFilterRules, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页按屏蔽标签实时隐藏漫画且不挂提示条或快捷入口，从总入口关闭后零请求立刻恢复', (tester) async {
    await GeneralSettings().addComicBlockedTheme('danmei');

    final rig = SearchTestRig();
    await UserManager().setSearchTabIndex(1);

    await tester.pumpWidget(searchTestApp(rig.page));
    await pumpSearchFrames(tester);

    expect(rig.manga.listings.length, 1);
    rig.manga.listings.single.response.complete((
      list: [
        m.Comic(
          name: '正常冒险漫',
          pathWord: 'normal-1',
          cover: '',
          themes: [m.Theme(name: '冒险', pathWord: 'adventure')],
        ),
        m.Comic(
          name: '某部耽美漫',
          pathWord: 'bl-1',
          cover: '',
          themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
        ),
      ],
      total: 2,
    ));
    await pumpSearchFrames(tester);

    expect(find.text('正常冒险漫'), findsOneWidget);
    expect(find.text('某部耽美漫'), findsNothing);
    expect(find.byKey(const ValueKey('comic-hidden-notice-bar')), findsNothing);
    expect(find.byKey(const ValueKey('comic-filter-entry-chip')), findsNothing);
    expect(find.textContaining('已屏蔽'), findsNothing);

    // 通过总入口（通用设置 → 漫画屏蔽）关闭总开关：不重新请求网络，隐藏漫画立即恢复展示
    final callsBeforePause = rig.manga.listings.length;
    await GeneralSettings().setComicFilterEnabled(false);
    await pumpSearchFrames(tester);
    expect(rig.manga.listings.length, callsBeforePause);
    expect(find.text('某部耽美漫'), findsOneWidget);
    expect(find.byKey(const ValueKey('comic-hidden-notice-bar')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏发现页含重置按钮时热度和更新排序均完整展示不折叠', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final rig = SearchTestRig();
    await UserManager().setDiscoverSource('copy');
    await UserManager().setSearchTabIndex(1);

    await tester.pumpWidget(searchTestApp(rig.page));
    await pumpSearchFrames(tester);
    rig.manga.listings.single.succeed(['初始漫画']);
    await pumpSearchFrames(tester);

    // 选中地区筛选让「重置」按钮出现，验证「热度」「更新」均未被折叠裁剪
    await tester.tap(find.widgetWithText(FilterChip, '韩漫'));
    await pumpSearchFrames(tester);
    rig.manga.listings.last.succeed(['韩漫结果']);
    await pumpSearchFrames(tester);

    final popularChip = find.widgetWithText(FilterChip, '热度');
    final updateChip = find.widgetWithText(FilterChip, '更新');
    expect(popularChip, findsOneWidget);
    expect(updateChip, findsOneWidget);
    expect(find.text('重置'), findsOneWidget);
    expect(find.byKey(const ValueKey('comic-filter-entry-chip')), findsNothing);

    final popularRect = tester.getRect(popularChip);
    final updateRect = tester.getRect(updateChip);
    expect(popularRect.left, greaterThanOrEqualTo(0));
    expect(popularRect.right, lessThanOrEqualTo(360));
    expect(updateRect.left, greaterThanOrEqualTo(popularRect.right));
    expect(updateRect.right, lessThanOrEqualTo(360));

    // 无需任何横向滑动即可直接点击「更新」排序
    await tester.tap(updateChip);
    await pumpSearchFrames(tester);
    expect(rig.manga.listings.last.ordering, '-datetime_updated');
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页全页被屏蔽时自动补页不超过上限，并展示全屏蔽兜底视图且不提示部数', (tester) async {
    await GeneralSettings().addComicBlockedTheme('danmei');

    final rig = SearchTestRig();
    await UserManager().setSearchTabIndex(1);

    await tester.pumpWidget(searchTestApp(rig.page));
    await pumpSearchFrames(tester);

    // 首屏 + 最多 2 次自动补页，共 3 次请求后停止，不无限刷接口
    for (var i = 0; i < 3; i++) {
      expect(rig.manga.listings.length, i + 1);
      rig.manga.listings[i].response.complete((
        list: [
          m.Comic(
            name: '被屏蔽$i',
            pathWord: 'blocked-$i',
            cover: '',
            themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
          ),
        ],
        total: 100,
      ));
      await pumpSearchFrames(tester);
    }
    expect(rig.manga.listings.length, 1 + ComicContentFilter.maxAutoFillPages);
    expect(find.text('当前内容均已被屏蔽规则隐藏'), findsOneWidget);
    expect(find.textContaining('已屏蔽'), findsNothing);
    expect(find.text('继续加载更多'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('真实上游列表返回空 theme 时，反向索引自动在发现页隐藏并在刷新后持续保持隐藏', (tester) async {
    await GeneralSettings().addComicBlockedTheme('danmei');
    ComicBlockedThemeSyncer.autoSyncEnabled = true;

    final rig = SearchTestRig();
    await UserManager().setSearchTabIndex(1);

    await tester.pumpWidget(searchTestApp(rig.page));
    await pumpSearchFrames(tester);

    // 发现页首屏 + 反向索引对 danmei 的同步请求均返回空 theme（与真实上游一致）
    for (var round = 0; round < 6; round++) {
      var progressed = false;
      for (final req in rig.manga.listings) {
        if (req.response.isCompleted) continue;
        progressed = true;
        if (req.theme == 'danmei') {
          req.response.complete((
            list: [m.Comic(name: '海邊之夜', pathWord: 'HAIBIANZHIYE', cover: '')],
            total: 1,
          ));
        } else {
          req.response.complete((
            list: [
              m.Comic(name: '魔都精兵的奴隸', pathWord: 'modu', cover: ''),
              m.Comic(name: '海邊之夜', pathWord: 'haibianzhiye', cover: ''),
            ],
            total: 2,
          ));
        }
      }
      if (!progressed) break;
      await pumpSearchFrames(tester);
    }

    // 无需点进详情页，发现页已自动隐藏「海邊之夜」，且不挂提示条
    expect(find.text('魔都精兵的奴隸'), findsOneWidget);
    expect(find.text('海邊之夜'), findsNothing);
    expect(find.byKey(const ValueKey('comic-hidden-notice-bar')), findsNothing);
    expect(find.textContaining('已屏蔽'), findsNothing);

    // 下拉刷新发现页，列表再次返回空 theme，「海邊之夜」仍保持隐藏不会回显
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 400),
      800,
    );
    await pumpSearchFrames(tester);
    for (final req in rig.manga.listings) {
      if (req.response.isCompleted) continue;
      req.response.complete((
        list: [
          m.Comic(name: '魔都精兵的奴隸', pathWord: 'modu', cover: ''),
          m.Comic(name: '海邊之夜', pathWord: 'haibianzhiye', cover: ''),
        ],
        total: 2,
      ));
    }
    await pumpSearchFrames(tester);

    expect(find.text('魔都精兵的奴隸'), findsOneWidget);
    expect(find.text('海邊之夜'), findsNothing);
    expect(find.byKey(const ValueKey('comic-hidden-notice-bar')), findsNothing);
    expect(find.textContaining('已屏蔽'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索页空 theme 且标题无 BL 词时，后台补查详情自动隐藏且刷新不回显不重查', (tester) async {
    await GeneralSettings().addComicBlockedTheme('danmei');
    ComicThemeEnricher.enabled = true;

    final rig = SearchTestRig();
    rig.manga.detailLoader = (pw) async => pw == 'xymmny'
        ? m.Comic(
            name: '校園秘密女友♡',
            pathWord: 'xymmny',
            cover: '',
            themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
          )
        : m.Comic(
            name: '校園時光',
            pathWord: 'xysg',
            cover: '',
            themes: [m.Theme(name: '校园', pathWord: 'xiaoyuan')],
          );
    await UserManager().setSearchTabIndex(0);

    await tester.pumpWidget(searchTestApp(rig.page));
    await pumpSearchFrames(tester);

    await tester.enterText(find.byType(SearchBar), '校园');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpSearchFrames(tester);

    rig.manga.searches.single.response.complete((
      list: [
        m.Comic(name: '校園時光', pathWord: 'xysg', cover: ''),
        m.Comic(name: '校園秘密女友♡', pathWord: 'xymmny', cover: ''),
      ],
      total: 2,
    ));
    await pumpSearchFrames(tester);
    await tester.pump(const Duration(milliseconds: 50));
    await pumpSearchFrames(tester);

    expect(find.text('校園時光'), findsOneWidget);
    expect(find.text('校園秘密女友♡'), findsNothing);
    expect(find.byKey(const ValueKey('comic-hidden-notice-bar')), findsNothing);
    expect(find.byKey(const ValueKey('search-comic-filter-btn')), findsNothing);
    expect(find.textContaining('已屏蔽'), findsNothing);
    final detailCallsBeforeRefresh = rig.manga.detailCalls.length;
    expect(detailCallsBeforeRefresh, 2);

    // 下拉刷新搜索结果：零详情重查且「校園秘密女友♡」不回显
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 400),
      800,
    );
    await pumpSearchFrames(tester);
    rig.manga.searches.last.response.complete((
      list: [
        m.Comic(name: '校園時光', pathWord: 'xysg', cover: ''),
        m.Comic(name: '校園秘密女友♡', pathWord: 'xymmny', cover: ''),
      ],
      total: 2,
    ));
    await pumpSearchFrames(tester);

    expect(rig.manga.detailCalls.length, detailCallsBeforeRefresh);
    expect(find.text('校園時光'), findsOneWidget);
    expect(find.text('校園秘密女友♡'), findsNothing);
    expect(find.byKey(const ValueKey('comic-hidden-notice-bar')), findsNothing);
    expect(find.textContaining('已屏蔽'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
