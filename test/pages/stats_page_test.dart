import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/novel_reading_progress.dart';
import 'package:kira/models/pica_settings.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/stats_page.dart';
import 'package:kira/utils/novel_reading_store.dart';
import 'package:kira/utils/reading_stats.dart';
import 'package:kira/widgets/app_sheet.dart';
import 'package:kira/widgets/heatmap_grid.dart';
import 'package:kira/widgets/stats_clock_chart.dart';
import 'package:kira/widgets/stats_radar_chart.dart';
import 'package:kira/widgets/stats_trend_chart.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.rootPath);

  final String rootPath;

  @override
  Future<String?> getTemporaryPath() async => '$rootPath/tmp';

  @override
  Future<String?> getApplicationSupportPath() async => '$rootPath/support';

  @override
  Future<String?> getApplicationDocumentsPath() async => '$rootPath/docs';
}

late Directory _testTempRoot;
PathProviderPlatform? _origPathProvider;

Widget _buildTestApp(Widget child) =>
    ProviderScope(child: wrapWithApp(child, wrapInScaffold: false));

String _dayKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

Future<void> _resetStores(Map<String, Object> initialPrefs) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  ReadingStats.reloadFromPrefs();
  ReaderSettings().resetPrefsCache();
  PicaSettings().resetPrefsCache();
  await UserManager().init();
}

Future<void> _seedRichStats({
  bool includePica = false,
  bool hidePicaEntry = false,
  int novelWords = 12345,
}) async {
  final now = DateTime.now();
  final today = _dayKey(now);
  final yesterday = _dayKey(now.subtract(const Duration(days: 1)));

  final comicMeta = <String, dynamic>{
    'comic-a': {
      'name': '恋爱喜剧A',
      'tags': ['恋爱', '校园', '喜剧'],
      'authors': ['作者甲'],
      'source': 'online',
      'dur': 3600,
      'lastAt': today,
      'chapterImages': {'ch-1': 18, 'ch-2': 22},
    },
    'comic-b': {
      'name': '奇幻冒险B',
      'tags': ['奇幻', '冒险'],
      'authors': ['作者甲'],
      'source': 'local',
      'dur': 1800,
      'lastAt': yesterday,
      'chapterImages': {'ch-1': 24},
    },
    if (includePica)
      'pica:secret-1': {
        'name': '秘密本子X',
        'tags': ['敏感标签Z'],
        'authors': ['秘密作者'],
        'source': 'pica',
        'dur': 2400,
        'lastAt': today,
        'chapterImages': {'ep-1': 30},
      },
  };

  final dailyWorks = <String, dynamic>{
    today: {
      'c': {
        'comic-a': [40, 1800, 2],
        if (includePica) 'pica:secret-1': [30, 1200, 1],
      },
      'n': {
        'novel-a': [6789, 1200, 2],
      },
    },
    yesterday: {
      'c': {
        'comic-b': [24, 1800, 1],
      },
      'n': {
        'novel-a': [5556, 900, 1],
      },
    },
  };

  final comicHourly = List<int>.filled(24, 0)..[23] = 3600;
  final novelHourly = List<int>.filled(24, 0)..[22] = 2100;
  final comicWeekday = List<int>.filled(7, 0)..[5] = 3600;
  final novelWeekday = List<int>.filled(7, 0)..[6] = 2100;

  await _resetStores({
    'reader_reading_stats_enabled': true,
    if (hidePicaEntry) 'pica_hide_entry': true,
    'reading_stats_v1': jsonEncode({
      'schemaVersion': 2,
      'comicMeta': comicMeta,
      'daily': {today: 40, yesterday: 24},
      'since': '2026-08-03',
      'comicTotalDurationSeconds': 5400,
      'comicDurationDaily': {today: 1800, yesterday: 1800},
      'comicHourlySec': comicHourly,
      'comicWeekdaySec': comicWeekday,
      if (includePica) 'picaDaily': {today: 30},
      if (includePica) 'picaDurationDaily': {today: 1200},
      if (includePica) 'picaTotalDurationSeconds': 2400,
      if (includePica) 'picaSplitSince': today,
      'novelMeta': {
        'novel-a': {
          'name': '异世界轻小说A',
          'tags': ['奇幻', '日常', '冒险'],
          'authors': ['小说作者乙'],
          'source': 'online',
          'dur': 2100,
          'lastAt': today,
          'totalWords': novelWords,
          'chapters': {
            'volume-a': {'0': today, '1': yesterday},
            'volume-b': {'0': today},
          },
        },
      },
      'novelDaily': {today: 6789, yesterday: 5556},
      'novelSince': '2026-09-04',
      'novelTotalDurationSeconds': 2100,
      'novelDurationDaily': {today: 1200, yesterday: 900},
      'novelHourlySec': novelHourly,
      'novelWeekdaySec': novelWeekday,
      'dailyWorks': dailyWorks,
      'novelHistoryInitialized': true,
      'comicHistoryInitialized': true,
    }),
  });
}

Future<void> _showPageItem(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find
        .descendant(
          of: find.byKey(const PageStorageKey('reading-stats')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    await tester.tap(finder);
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pumpAndSettle();
}

Finder _heatmapPaintFinder(Finder heatmapFinder) => find.descendant(
  of: heatmapFinder,
  matching: find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is HeatmapCellsPainter,
  ),
);

HeatmapCellsPainter _heatmapPainter(WidgetTester tester, Finder heatmapFinder) {
  final customPaint = _heatmapPaintFinder(heatmapFinder);
  expect(customPaint, findsOneWidget);
  return tester.widget<CustomPaint>(customPaint).painter!
      as HeatmapCellsPainter;
}

Future<void> _pumpStatsPage(WidgetTester tester) async {
  await tester.pumpWidget(_buildTestApp(const StatsPage()));
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

Future<void> _jumpToTop(WidgetTester tester) async {
  final scrollable = tester.state<ScrollableState>(
    find
        .descendant(
          of: find.byKey(const PageStorageKey('reading-stats')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  scrollable.position.jumpTo(0);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _origPathProvider = PathProviderPlatform.instance;
    _testTempRoot = await Directory.systemTemp.createTemp('kira_stats_test_');
    Directory('${_testTempRoot.path}/tmp').createSync(recursive: true);
    Directory('${_testTempRoot.path}/support').createSync(recursive: true);
    Directory('${_testTempRoot.path}/docs').createSync(recursive: true);
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      _testTempRoot.path,
    );
  });

  tearDownAll(() async {
    if (_origPathProvider != null) {
      PathProviderPlatform.instance = _origPathProvider!;
      _origPathProvider = null;
    }
    if (_testTempRoot.existsSync()) {
      try {
        _testTempRoot.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  var testCounter = 0;

  setUp(() async {
    setupSecureCredentialStoreForTest();
    final sub = '${_testTempRoot.path}/case_${testCounter++}';
    Directory('$sub/tmp').createSync(recursive: true);
    Directory('$sub/support').createSync(recursive: true);
    Directory('$sub/docs').createSync(recursive: true);
    PathProviderPlatform.instance = _FakePathProviderPlatform(sub);
    await _resetStores({});
  });

  tearDown(teardownSecureCredentialStoreForTest);

  testWidgets(
    'disabled state shows sample preview, privacy note, and enables stats',
    (tester) async {
      await NovelReadingStore().saveProgress(
        NovelReadingProgress(
          pathWord: 'old-book',
          name: '旧小说',
          cover: '',
          volumeId: 'v2',
          volumeName: '第二卷',
          chapterName: '读到的章节',
          entryIndex: 8,
          updatedAt: DateTime(2026, 8, 3),
          readVolumeIds: const {'v1'},
        ),
      );

      await _pumpStatsPage(tester);

      expect(
        find.byKey(const ValueKey('stats-onboarding-preview')),
        findsOneWidget,
      );
      expect(find.text('示例效果'), findsOneWidget);
      expect(find.textContaining('数据仅保存在本地'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-enable-button')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      expect(ReaderSettings().readingStatsEnabled, isTrue);
      expect((await ReadingStats.load()).novelHistoryInitialized, isTrue);
      expect(find.byKey(const ValueKey('stats-hero-card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('enabled empty state shows warm CTA card and accuracy hint', (
    tester,
  ) async {
    await _resetStores({'reader_reading_stats_enabled': true});

    await _pumpStatsPage(tester);

    expect(find.byKey(const ValueKey('stats-empty-cta-card')), findsOneWidget);
    expect(find.text('开始记录你的第一页故事'), findsOneWidget);
    expect(find.text('去首页逛逛'), findsOneWidget);
    expect(find.byKey(const ValueKey('stats-accuracy-hint')), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'renders unified hero, domain/range switching, top works, tags radar, and rhythm',
    (tester) async {
      await _seedRichStats();
      await _pumpStatsPage(tester);

      // AppBar 操作栏存在且无 FAB
      expect(find.byKey(const ValueKey('stats-share-action')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('stats-safe-mode-action')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('stats-settings-action')),
        findsOneWidget,
      );
      expect(find.byType(FloatingActionButton), findsNothing);

      // Hero 卡与目标环、护盾徽章
      expect(find.byKey(const ValueKey('stats-hero-duration')), findsOneWidget);
      expect(find.byKey(const ValueKey('stats-goal-ring')), findsOneWidget);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-shield-badge')),
      );
      expect(find.text('富坚休刊护盾'), findsOneWidget);
      await _tapVisible(tester, find.text('关闭'));

      // 时间范围切换（近 7 天 / 全部）
      await _jumpToTop(tester);
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-range-days7')),
      );
      await _tapVisible(tester, find.byKey(const ValueKey('stats-range-all')));

      // 默认展示趋势图
      expect(find.byType(StatsTrendChart), findsOneWidget);

      // 域切换：切到漫画后可切指标为页数
      await _jumpToTop(tester);
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('stats-domain-selector')),
          matching: find.text('漫画'),
        ),
      );
      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-activity-card')),
      );
      expect(
        find.byKey(const ValueKey('stats-metric-primary')),
        findsOneWidget,
      );

      // 常读作品与最爱作者
      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-top-works-card')),
      );
      expect(find.text('恋爱喜剧A'), findsOneWidget);
      expect(find.textContaining('作者甲'), findsOneWidget);

      // 题材列表切换到雷达图
      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-tags-card')),
      );
      expect(find.text('恋爱'), findsOneWidget);
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('stats-tag-view-toggle')),
          matching: find.text('雷达'),
        ),
      );
      expect(find.byType(StatsRadarChart), findsOneWidget);

      // 作息钟与里程碑
      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-rhythm-card')),
      );
      expect(find.text('累计习惯'), findsOneWidget);
      expect(find.byType(StatsClockChart), findsOneWidget);

      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-milestones-card')),
      );
      expect(find.text('阅读里程碑'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('heatmap cell tap expands daily reading bill with works', (
    tester,
  ) async {
    await _seedRichStats();
    final today = _dayKey(DateTime.now());

    await tester.pumpWidget(_buildTestApp(const StatsPage()));
    await tester.pumpAndSettle();

    await _showPageItem(
      tester,
      find.byKey(const ValueKey('stats-activity-card')),
    );
    await _tapVisible(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('stats-activity-view-toggle')),
        matching: find.text('热力日历'),
      ),
    );

    final heatmapFinder = find.byType(HeatmapGrid);
    expect(heatmapFinder, findsOneWidget);
    final paintFinder = _heatmapPaintFinder(heatmapFinder);
    final painter = _heatmapPainter(tester, heatmapFinder);
    final todayCell = painter.cells.firstWhere((c) => c.dateKey == today);
    final stride = painter.cellSize + painter.cellGap;
    final topLeft = tester.getTopLeft(paintFinder);

    await tester.tapAt(
      topLeft +
          Offset(
            todayCell.week * stride + painter.cellSize / 2,
            todayCell.row * stride + painter.cellSize / 2,
          ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(ValueKey('stats-day-bill-$today')), findsOneWidget);
    expect(find.text('恋爱喜剧A'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'safe mode and Pica hideEntry hide pica works and sensitive tags',
    (tester) async {
      await _seedRichStats(includePica: true);
      await tester.pumpWidget(_buildTestApp(const StatsPage()));
      await tester.pumpAndSettle();

      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-top-works-card')),
      );
      expect(find.text('秘密本子X'), findsOneWidget);

      // 开启安全展示模式后立刻隐匿哔咔作品与敏感标签
      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-safe-mode-action')),
      );
      expect(find.text('秘密本子X'), findsNothing);
      expect(find.text('敏感标签Z'), findsNothing);
      await _jumpToTop(tester);
      expect(
        find.byKey(const ValueKey('stats-safe-mode-banner')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings sheet updates goal mode and clears pica only without touching others',
    (tester) async {
      await _seedRichStats(includePica: true);
      await tester.pumpWidget(_buildTestApp(const StatsPage()));
      await tester.pumpAndSettle();

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-settings-action')),
      );
      expect(find.byType(AppSheet), findsOneWidget);
      expect(find.text('阅读统计设置'), findsOneWidget);

      // 切换阅读目标模式到每周天数并持久化
      await _tapVisible(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('stats-goal-mode-selector')),
          matching: find.text('每周天数'),
        ),
      );
      expect((await ReadingStats.load()).config.goalMode, 'weekly');

      // 仅清除哔咔统计，确认保留表站漫画与轻小说
      final clearPica = find.byKey(const ValueKey('stats-pica-clear'));
      await _tapVisible(tester, clearPica);
      expect(find.text('清除哔咔阅读统计？'), findsOneWidget);
      await _tapVisible(tester, find.widgetWithText(FilledButton, '清除'));

      final after = await ReadingStats.load();
      expect(after.comicMeta.containsKey('pica:secret-1'), isFalse);
      expect(after.comicMeta.containsKey('comic-a'), isTrue);
      expect(after.novelMeta.containsKey('novel-a'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'share sheet enforces pica exclusion and copies sanitized prompt',
    (tester) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await _seedRichStats(includePica: true);
      await tester.pumpWidget(_buildTestApp(const StatsPage()));
      await tester.pumpAndSettle();

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-share-action')),
      );
      expect(find.text('生成阅读报告卡片'), findsOneWidget);
      final excludeSwitch = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('stats-share-exclude-pica')),
      );
      expect(excludeSwitch.value, isTrue);

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('stats-share-copy-prompt')),
      );
      expect(copiedText, isNotNull);
      expect(copiedText, contains('恋爱喜剧A'));
      expect(copiedText, isNot(contains('秘密本子X')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'handles narrow 320dp 2x text scale and wide 1200dp layout cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await _seedRichStats(novelWords: 123456789);
      await tester.pumpWidget(_buildTestApp(const StatsPage()));
      await tester.pumpAndSettle();

      await _showPageItem(
        tester,
        find.byKey(const ValueKey('stats-accuracy-hint')),
      );
      expect(tester.takeException(), isNull);

      // 切到宽屏双栏
      tester.view.physicalSize = const Size(1200, 900);
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await tester.pumpAndSettle();
      await _jumpToTop(tester);
      expect(find.byKey(const ValueKey('stats-hero-card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
