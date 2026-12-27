import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/utils/reading_stats.dart';
import 'package:kira/utils/reading_stats_analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 阅读统计存储的单元测试。
///
/// 覆盖：开关闸门、图片加载埋点计数（漫画/章节/图片数、daily 累加）、
/// 聚合助手（漫画数/章节数/页数/标签排序）、清除。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ReadingStats.reloadFromPrefs();
    // 注入"已开启"桩，绝大多数测试需要统计在开启态运行。
    ReadingStats.setEnabledGate(() => true);
  });

  tearDown(() async {
    // 还原默认开关判定，避免污染其它测试套件。
    SharedPreferences.setMockInitialValues({});
    ReadingStats.reloadFromPrefs();
    ReadingStats.setEnabledGate(() => false);
  });

  group('开关闸门', () {
    test('未开启时 recordImageLoad 不写任何键', () async {
      ReadingStats.setEnabledGate(() => false);
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'ch-1',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('reading_stats_v1'), isNull);
    });
  });

  group('埋点', () {
    test('recordImageLoad 记录漫画/章节/图片数', () async {
      // 一次图片网络加载完成 = 漫画/章节/当日图片数各 +1
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'ch-1',
        comicName: '漫画A',
        tags: const ['恋爱', '校园'],
      );
      final snap = await ReadingStats.load();

      expect(comicsReadCount(snap), 1);
      expect(chaptersReadCount(snap), 1);
      expect(pagesReadCount(snap), 1);
      expect(snap.daily[_todayKey()], 1);
      expect(snap.comicMeta['comic-a']!.name, '漫画A');
      expect(snap.comicMeta['comic-a']!.tags, ['恋爱', '校园']);
    });

    test('同一章节多次加载累加图片数；章节数去重', () async {
      // 同一章图片重读/重试都算多少次请求，章节数只计一次
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'ch-1',
      );
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'ch-1',
      );
      final snap = await ReadingStats.load();

      expect(chaptersReadCount(snap), 1);
      expect(pagesReadCount(snap), 2);
      expect(snap.daily[_todayKey()], 2);
    });

    test('多本漫画多章节累计漫画数/章节数/图片数', () async {
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'a-1',
      );
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'a-2',
      );
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-b',
        chapterUuid: 'b-1',
      );
      final snap = await ReadingStats.load();

      expect(comicsReadCount(snap), 2);
      expect(chaptersReadCount(snap), 3);
      expect(pagesReadCount(snap), 3);
      expect(snap.daily[_todayKey()], 3);
    });

    test('comicName/tags 懒填充：已有非空时不被空值覆盖', () async {
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'ch-1',
        comicName: '漫画A',
        tags: const ['恋爱'],
      );
      // 第二次埋点不带 name/tags，不应清空已有数据
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'ch-2',
      );
      final snap = await ReadingStats.load();

      expect(snap.comicMeta['comic-a']!.name, '漫画A');
      expect(snap.comicMeta['comic-a']!.tags, ['恋爱']);
    });

    test('空 pathWord 或 chapterUuid 被忽略', () async {
      await ReadingStats.recordImageLoad(pathWord: '', chapterUuid: 'ch-1');
      await ReadingStats.recordImageLoad(pathWord: 'comic-a', chapterUuid: '');
      final snap = await ReadingStats.load();

      expect(snap.isEmpty, isTrue);
    });
  });

  group('聚合助手', () {
    test('topTags 按已读章节数加权、同名标签在一本内只计一次', () async {
      // c1: 2 章 → 恋爱/校园 各 +2；同名「恋爱」在一本内只计一次
      await ReadingStats.recordImageLoad(
        pathWord: 'c1',
        chapterUuid: 'c1-1',
        tags: const ['恋爱', '校园', '恋爱'],
      );
      await ReadingStats.recordImageLoad(pathWord: 'c1', chapterUuid: 'c1-2');
      // c2: 1 章 → 恋爱 +1
      await ReadingStats.recordImageLoad(
        pathWord: 'c2',
        chapterUuid: 'c2-1',
        tags: const ['恋爱'],
      );
      // c3: 3 章 → 校园/日常 各 +3
      await ReadingStats.recordImageLoad(
        pathWord: 'c3',
        chapterUuid: 'c3-1',
        tags: const ['校园', '日常'],
      );
      await ReadingStats.recordImageLoad(pathWord: 'c3', chapterUuid: 'c3-2');
      await ReadingStats.recordImageLoad(pathWord: 'c3', chapterUuid: 'c3-3');
      final snap = await ReadingStats.load();
      final tags = topTags(snap);

      // 恋爱: 2+1=3, 校园: 2+3=5, 日常: 3
      expect(tags.length, 3);
      final byName = {for (final t in tags) t.name: t.count};
      expect(byName['校园'], 5);
      expect(byName['恋爱'], 3);
      expect(byName['日常'], 3);
      // 校园最高；恋爱与日常同分时按 name 字典序：恋 < 日
      expect(tags.map((t) => t.name).toList(), ['校园', '恋爱', '日常']);
    });

    test('topTags 长篇章节远多于短读时正确拉开差距', () async {
      // A 只读 2 章（tag1/tag2），B 读 5 章（tag3/tag4）→ 后者应明显靠前
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'a-1',
        tags: const ['tag1', 'tag2'],
      );
      await ReadingStats.recordImageLoad(
        pathWord: 'comic-a',
        chapterUuid: 'a-2',
      );
      for (var i = 1; i <= 5; i++) {
        await ReadingStats.recordImageLoad(
          pathWord: 'comic-b',
          chapterUuid: 'b-$i',
          tags: const ['tag3', 'tag4'],
        );
      }
      final snap = await ReadingStats.load();
      final tags = topTags(snap);
      final byName = {for (final t in tags) t.name: t.count};

      expect(byName['tag1'], 2);
      expect(byName['tag2'], 2);
      expect(byName['tag3'], 5);
      expect(byName['tag4'], 5);
      expect(tags.first.count, 5);
    });

    test('topTags 遵守 limit', () async {
      for (var i = 0; i < 5; i++) {
        await ReadingStats.recordImageLoad(
          pathWord: 'c$i',
          chapterUuid: 'x-$i',
          tags: ['标签$i'],
        );
      }
      final snap = await ReadingStats.load();
      expect(topTags(snap, limit: 3).length, 3);
    });
  });

  group('清除', () {
    test('clear 删除全部统计数据', () async {
      // 预置一份已有数据
      SharedPreferences.setMockInitialValues({
        'reading_stats_v1': _encodeStats(
          comicMeta: {
            'c1': {
              'name': 'C1',
              'tags': const <String>[],
              'chapterImages': {'x': 5},
            },
          },
          daily: {_todayKey(): 5},
        ),
      });
      ReadingStats.reloadFromPrefs();

      await ReadingStats.clear();
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString('reading_stats_v1')!),
        isNot(contains('novelHistoryInitialized')),
      );
      expect((await ReadingStats.load()).novelHistoryInitialized, isFalse);
      expect((await ReadingStats.load()).isEmpty, isTrue);
    });

    test('按域 clear 只清本域阅读时长，不影响另一域', () async {
      final day = DateTime(2026, 10, 4, 21);
      await ReadingStats.recordReadingDuration(
        seconds: 420,
        isNovel: false,
        recordedAt: day,
      );
      await ReadingStats.recordReadingDuration(
        seconds: 900,
        isNovel: true,
        recordedAt: day,
      );

      await ReadingStats.clear(novel: false);
      var snap = await ReadingStats.load();
      expect(comicDurationSeconds(snap), 0);
      expect(snap.comicDurationDaily, isEmpty);
      expect(novelDurationSeconds(snap), 900);
      expect(snap.novelDurationDaily['2026-10-04'], 900);

      await ReadingStats.clear(novel: true);
      snap = await ReadingStats.load();
      expect(novelDurationSeconds(snap), 0);
      expect(snap.novelDurationDaily, isEmpty);
      expect(snap.isEmpty, isTrue);
    });
  });

  group('阅读时长统计', () {
    test('漫画与小说分别累加总时长与按日时长，单次写入上限 3600 秒', () async {
      final day1 = DateTime(2026, 10, 4, 20);
      final day2 = DateTime(2026, 10, 5, 8);
      await ReadingStats.recordReadingDuration(
        seconds: 120,
        isNovel: false,
        recordedAt: day1,
      );
      await ReadingStats.recordReadingDuration(
        seconds: 99999,
        isNovel: false,
        recordedAt: day2,
      );
      await ReadingStats.recordReadingDuration(
        seconds: 185,
        isNovel: true,
        recordedAt: day2,
      );
      await ReadingStats.recordReadingDuration(
        seconds: 0,
        isNovel: true,
        recordedAt: day2,
      );

      final snap = await ReadingStats.load();
      expect(comicDurationSeconds(snap), 3720);
      expect(snap.comicDurationDaily, {'2026-10-04': 120, '2026-10-05': 3600});
      expect(todayDurationSeconds(snap.comicDurationDaily, now: day2), 3600);
      expect(snap.since, DateTime(2026, 10, 4));

      expect(novelDurationSeconds(snap), 185);
      expect(snap.novelDurationDaily, {'2026-10-05': 185});
      expect(todayDurationSeconds(snap.novelDurationDaily, now: day2), 185);
      expect(snap.novelSince, DateTime(2026, 10, 5));
    });

    test('仅存在每日时长而缺少总时长字段时回退为每日之和', () async {
      SharedPreferences.setMockInitialValues({
        'reading_stats_v1': jsonEncode({
          'comicMeta': const <String, dynamic>{},
          'daily': const <String, int>{},
          'comicDurationDaily': {'2026-10-03': 300, '2026-10-04': 180},
        }),
      });
      ReadingStats.reloadFromPrefs();
      final snap = await ReadingStats.load();
      expect(snap.isEmpty, isFalse);
      expect(comicDurationSeconds(snap), 480);
    });

    test('未开启统计开关时忽略 recordReadingDuration', () async {
      ReadingStats.setEnabledGate(() => false);
      await ReadingStats.recordReadingDuration(seconds: 60, isNovel: false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('reading_stats_v1'), isNull);
    });
  });

  group('ReadingDurationTracker', () {
    test('支持高频交互亚秒结转、无操作 5 分钟封顶与恢复计时', () async {
      var now = DateTime(2026, 10, 4, 12);
      final recorded = <int>[];
      final tracker = ReadingDurationTracker(
        isNovel: false,
        flushInterval: const Duration(hours: 1),
        clock: () => now,
        onRecord: (seconds, _) async => recorded.add(seconds),
      );

      tracker.setActive(true);
      // 连续 4 次 400ms 翻页 = 1600ms，应结转 1 秒且保留 600ms
      for (var i = 0; i < 4; i++) {
        now = now.add(const Duration(milliseconds: 400));
        tracker.markActivity();
      }
      await tracker.flush();
      expect(recorded, [1]);

      // 无交互挂机 12 分钟，最多计 5 分钟（300 秒 + 之前结转的 600ms 仍为 300 秒）
      now = now.add(const Duration(minutes: 12));
      await tracker.flush();
      expect(recorded, [1, 300]);

      // 用户重新翻页后恢复计时，再看 45 秒 + 400ms（凑足剩余 600ms → 46 秒）
      tracker.markActivity();
      now = now.add(const Duration(seconds: 45, milliseconds: 400));
      await tracker.dispose();
      expect(recorded, [1, 300, 46]);
    });

    test('跨零点与休眠截断按真实区间归账，不误记到唤醒时刻', () async {
      var now = DateTime(2026, 10, 4, 23, 58);
      final intervals = <({int sec, DateTime start, DateTime end})>[];
      final tracker = ReadingDurationTracker(
        isNovel: false,
        idleTimeout: const Duration(minutes: 3),
        flushInterval: const Duration(hours: 1),
        clock: () => now,
        onRecordInterval: (sec, start, end) async =>
            intervals.add((sec: sec, start: start, end: end)),
      );
      tracker.setActive(true);
      // 模拟次日早 8 点唤醒：应截断在 00:01（跨昨日 23:58..00:00 与今日 00:00..00:01）
      now = DateTime(2026, 10, 5, 8);
      await tracker.flush();
      expect(intervals, hasLength(1));
      expect(intervals.single.sec, 180);
      expect(intervals.single.start, DateTime(2026, 10, 4, 23, 58));
      expect(intervals.single.end, DateTime(2026, 10, 5, 0, 1));
      expect(tracker.isIdle, isTrue);

      await ReadingStats.recordReadingDuration(
        seconds: intervals.single.sec,
        isNovel: false,
        startedAt: intervals.single.start,
        recordedAt: intervals.single.end,
        pathWord: 'comic-midnight',
      );
      final snap = await ReadingStats.load();
      expect(snap.comicDurationDaily['2026-10-04'], 120);
      expect(snap.comicDurationDaily['2026-10-05'], 60);
      expect(snap.comicHourlySec[23], 120);
      expect(snap.comicHourlySec[0], 60);
      expect(
        snap
            .dailyWorks['2026-10-04']!
            .comics['comic-midnight']!
            .durationSeconds,
        120,
      );
      expect(
        snap
            .dailyWorks['2026-10-05']!
            .comics['comic-midnight']!
            .durationSeconds,
        60,
      );
    });
  });

  group('Schema v2 可见页去重、哔咔分桶、配置与分析引擎', () {
    test('recordComicPageVisible 同日去重、隔天重计且完整覆盖离线/哔咔独立分桶', () async {
      final day1 = DateTime(2026, 10, 10, 22);
      final day2 = DateTime(2026, 10, 11, 9);
      await ReadingStats.recordComicPageVisible(
        pathWord: 'local-comic',
        chapterUuid: 'ch-1',
        pageIndex: 0,
        comicName: '离线漫画',
        tags: const ['冒险'],
        authors: const ['作者甲'],
        source: 'local',
        readAt: day1,
      );
      // 同日同页重复停留不累加
      await ReadingStats.recordComicPageVisible(
        pathWord: 'local-comic',
        chapterUuid: 'ch-1',
        pageIndex: 0,
        readAt: day1,
      );
      // 隔天同页重新计入
      await ReadingStats.recordComicPageVisible(
        pathWord: 'local-comic',
        chapterUuid: 'ch-1',
        pageIndex: 0,
        readAt: day2,
      );
      // 哔咔漫画走独立 pica* 分桶，绝不混入表站 daily
      await ReadingStats.recordComicPageVisible(
        pathWord: 'pica:abc123',
        chapterUuid: 'pica:abc123:ep:1',
        pageIndex: 0,
        comicName: '隐私漫画',
        tags: const ['私密标签'],
        readAt: day1,
      );
      await ReadingStats.recordReadingDuration(
        seconds: 600,
        isNovel: false,
        startedAt: DateTime(2026, 10, 10, 22),
        recordedAt: DateTime(2026, 10, 10, 22, 10),
        pathWord: 'pica:abc123',
      );

      final snap = await ReadingStats.load();
      expect(snap.daily['2026-10-10'], 1);
      expect(snap.daily['2026-10-11'], 1);
      expect(snap.picaDaily['2026-10-10'], 1);
      expect(snap.picaTotalDurationSeconds, 600);
      expect(snap.comicTotalDurationSeconds, 0);
      expect(snap.comicMeta['local-comic']!.source, 'local');
      expect(snap.comicMeta['local-comic']!.authors, ['作者甲']);
      expect(snap.comicMeta['pica:abc123']!.source, 'pica');

      // 独立清空哔咔不影响表站/本地漫画
      await ReadingStats.clear(picaOnly: true);
      final afterPicaClear = await ReadingStats.load();
      expect(afterPicaClear.comicMeta.containsKey('pica:abc123'), isFalse);
      expect(afterPicaClear.picaDaily, isEmpty);
      expect(afterPicaClear.picaTotalDurationSeconds, 0);
      expect(afterPicaClear.comicMeta.containsKey('local-comic'), isTrue);
    });

    test('dailyWorks 单日超 30 部自动归并 _other 且 updateConfig 持久化', () async {
      final day = DateTime(2026, 10, 12, 20);
      for (var i = 0; i < 35; i++) {
        await ReadingStats.recordComicPageVisible(
          pathWord: 'c-$i',
          chapterUuid: 'ch-$i',
          pageIndex: 0,
          readAt: day,
        );
      }
      await ReadingStats.updateConfig(
        goalMode: ReadingStatsConfig.goalModeWeekly,
        dailyGoalMinutes: 45,
        weeklyGoalDays: 5,
        picaPrivacyMode: ReadingStatsConfig.picaPrivacyDurationOnly,
      );
      final snap = await ReadingStats.load();
      final dayWorks = snap.dailyWorks['2026-10-12']!;
      expect(dayWorks.comics.length, lessThanOrEqualTo(30));
      expect(dayWorks.comics.containsKey(DailyWorksDay.otherBucketKey), isTrue);
      expect(snap.config.goalMode, ReadingStatsConfig.goalModeWeekly);
      expect(snap.config.dailyGoalMinutes, 45);
      expect(snap.config.weeklyGoalDays, 5);
      expect(
        snap.config.picaPrivacyMode,
        ReadingStatsConfig.picaPrivacyDurationOnly,
      );
    });

    test('StatsViewData 正确处理哔咔隐身、休刊护盾与脱敏 Prompt', () async {
      final base = DateTime(2026, 10, 1, 23);
      // 连续 7 天（10/1..10/7）攒 1 张休刊护盾，漏 10/8 一天，10/9 回归保住连击
      for (var d = 0; d < 7; d++) {
        final t = base.add(Duration(days: d));
        await ReadingStats.recordComicPageVisible(
          pathWord: 'safe-comic',
          chapterUuid: 'ch-$d',
          pageIndex: 0,
          comicName: '表站神作',
          tags: const ['奇幻'],
          authors: const ['老师A'],
          readAt: t,
        );
        await ReadingStats.recordReadingDuration(
          seconds: 900,
          isNovel: false,
          startedAt: t,
          recordedAt: t.add(const Duration(minutes: 15)),
          pathWord: 'safe-comic',
        );
      }
      final day9 = DateTime(2026, 10, 9, 23);
      await ReadingStats.recordComicPageVisible(
        pathWord: 'safe-comic',
        chapterUuid: 'ch-9',
        pageIndex: 0,
        readAt: day9,
      );
      await ReadingStats.recordComicPageVisible(
        pathWord: 'pica:secret',
        chapterUuid: 'pica:secret:ep:1',
        pageIndex: 0,
        comicName: '绝密本子',
        tags: const ['里番标签'],
        readAt: day9,
      );
      await ReadingStats.recordReadingDuration(
        seconds: 1200,
        isNovel: false,
        startedAt: day9,
        recordedAt: day9.add(const Duration(minutes: 20)),
        pathWord: 'pica:secret',
      );

      final snap = await ReadingStats.load();
      final hiddenView = StatsViewData.compute(
        snapshot: snap,
        domain: StatsDomain.all,
        range: StatsRange.days30,
        privacy: const StatsPrivacyContext(hidePicaEntry: true),
        now: day9,
      );
      expect(hiddenView.totalDurationSeconds, 7 * 900);
      expect(
        hiddenView.topWorks.any((w) => w.pathWord == 'pica:secret'),
        isFalse,
      );
      expect(hiddenView.topTagsByDuration.map((t) => t.name), ['奇幻']);
      expect(hiddenView.currentStreakDays, 8);
      expect(hiddenView.autoShieldDates, ['2026-10-08']);
      expect(hiddenView.topAuthors.single.name, '老师A');

      final prompt = buildSanitizedAiPrompt(viewData: hiddenView);
      expect(prompt, contains('表站神作'));
      expect(prompt, isNot(contains('绝密本子')));
    });
  });
}

// ── 测试辅助：构造持久化统计数据 ────────────────────────────────────

/// 编码 `_StatsData.toJson()` 的形状，用于预置持久化统计数据。
String _encodeStats({
  required Map<String, Map<String, dynamic>> comicMeta,
  required Map<String, int> daily,
  String? since,
}) {
  final result = <String, dynamic>{'comicMeta': comicMeta, 'daily': daily};
  if (since != null) result['since'] = since;
  return jsonEncode(result);
}

String _todayKey() {
  final t = DateTime.now();
  return '${t.year.toString().padLeft(4, '0')}'
      '-${t.month.toString().padLeft(2, '0')}'
      '-${t.day.toString().padLeft(2, '0')}';
}
