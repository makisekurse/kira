import 'package:flutter_test/flutter_test.dart';
import 'package:kira/api/api_client.dart';
import 'package:kira/api/manga/manga_api.dart';
import 'package:kira/models/api_ordering.dart';
import 'package:kira/models/comic.dart' as m;
import 'package:kira/models/general_settings.dart';
import 'package:kira/utils/app_storage.dart';
import 'package:kira/utils/comic_blocked_theme_syncer.dart';
import 'package:kira/utils/comic_content_filter.dart';
import 'package:kira/utils/comic_theme_enricher.dart';
import 'package:kira/utils/comic_theme_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

m.Comic _comic(
  String name, {
  String? pathWord,
  List<m.Theme> themes = const [],
}) =>
    m.Comic(name: name, pathWord: pathWord ?? name, cover: '', themes: themes);

class _FakeFilterMangaApi extends Fake implements MangaApi {
  final List<m.Comic> hotDanmei;
  final List<m.Comic> copyDanmei;
  final Map<String, m.Comic> details;
  int detailCalls = 0;

  _FakeFilterMangaApi({
    this.hotDanmei = const [],
    this.copyDanmei = const [],
    this.details = const {},
  });

  @override
  Future<({List<m.Comic> list, int total})> getComicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? author,
  }) async {
    if (theme != 'danmei') return (list: const <m.Comic>[], total: 0);
    final slice = hotDanmei.skip(offset).take(limit).toList();
    return (list: slice, total: hotDanmei.length);
  }

  @override
  Future<({List<m.Comic> list, int total})> getCopyComicList({
    String ordering = ApiOrdering.popular,
    int limit = 21,
    int offset = 0,
    String? theme,
    String? top,
  }) async {
    if (theme != 'danmei') return (list: const <m.Comic>[], total: 0);
    final slice = copyDanmei.skip(offset).take(limit).toList();
    return (list: slice, total: copyDanmei.length);
  }

  @override
  Future<m.Comic> getComicDetail(String pathWord) async {
    detailCalls++;
    return details[pathWord] ?? _comic(pathWord, pathWord: pathWord);
  }
}

class _FakeFilterApiClient extends Fake implements ApiClient {
  _FakeFilterApiClient(this.manga);

  @override
  final _FakeFilterMangaApi manga;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GeneralSettings settings;
  late ComicThemeIndex index;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = GeneralSettings()..resetPrefsCache();
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    index = ComicThemeIndex.instance..resetForTest();
    ComicBlockedThemeSyncer.autoSyncEnabled = true;
    ComicBlockedThemeSyncer.pageDelay = Duration.zero;
    ComicBlockedThemeSyncer.instance.resetForTest();
    ComicThemeEnricher.enabled = true;
    ComicThemeEnricher.pacingDelay = Duration.zero;
    ComicThemeEnricher.instance.resetForTest();
  });

  tearDown(() {
    ComicBlockedThemeSyncer.pageDelay = const Duration(milliseconds: 280);
    ComicBlockedThemeSyncer.instance.resetForTest();
    ComicThemeEnricher.pacingDelay = const Duration(milliseconds: 120);
    ComicThemeEnricher.instance.resetForTest();
    index.resetForTest();
  });

  test('按官方题材 pathWord 精准屏蔽，且支持当前显式专题标签临时豁免', () async {
    await settings.addComicBlockedTheme('danmei');

    final blComic = _comic(
      '某部耽美作品',
      pathWord: 'bl-1',
      themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
    );
    final actionComic = _comic(
      '某部热血作品',
      pathWord: 'act-1',
      themes: [m.Theme(name: '熱血', pathWord: 'rexue')],
    );

    final filtered = ComicContentFilter.filterComics(
      [blComic, actionComic],
      settings: settings,
      themeIndex: index,
    );
    expect(filtered.hiddenCount, 1);
    expect(filtered.visible.map((c) => c.pathWord), ['act-1']);

    // 显式浏览 danmei 专题时临时放行
    final exempted = ComicContentFilter.filterComics(
      [blComic, actionComic],
      settings: settings,
      themeIndex: index,
      exemptThemePathWords: const {'danmei'},
    );
    expect(exempted.hiddenCount, 0);
    expect(exempted.visible.length, 2);
  });

  test('本地标签索引缓存跨重载恢复，大小写不敏感且冷启动并发落盘不覆盖旧盘', () async {
    await settings.addComicBlockedTheme('danmei');

    // 先在详情页见过大写 pathWord 漫画并落盘
    index.recordComic(
      _comic(
        '海邊之夜',
        pathWord: 'HAIBIANZHIYE',
        themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
      ),
      allowEmpty: true,
    );
    await index.flush();

    // 模拟冷启动：未等 ensureLoaded 完成就先调用 recordKnownThemes 触发 flush
    index.resetForTest();
    index.recordKnownThemes([m.Theme(name: '熱血', pathWord: 'rexue')]);
    await index.flush();

    // 再次冷启动确认旧盘里的 HAIBIANZHIYE 完好无损，且小写/大写都能命中
    index.resetForTest();
    await index.ensureLoaded();

    final bareLower = _comic('海邊之夜', pathWord: 'haibianzhiye');
    final bareUpper = _comic('海邊之夜', pathWord: 'HAIBIANZHIYE');
    expect(
      ComicContentFilter.matchComic(
        bareLower,
        settings: settings,
        themeIndex: index,
      )?.matchedThemePathWords,
      ['danmei'],
    );
    expect(
      ComicContentFilter.matchComic(
        bareUpper,
        settings: settings,
        themeIndex: index,
      )?.matchedThemePathWords,
      ['danmei'],
    );
  });

  test('Layer 1 反向题材索引同步 HOT+COPY 并持久化，空 theme 列表直接命中且取消屏蔽自动清理', () async {
    await settings.addComicBlockedTheme('danmei');
    final api = _FakeFilterApiClient(
      _FakeFilterMangaApi(
        hotDanmei: [_comic('五號公寓', pathWord: 'wuhaogongyu')],
        copyDanmei: [_comic('海邊之夜', pathWord: 'HAIBIANZHIYE')],
      ),
    );

    await ComicBlockedThemeSyncer.instance.syncBlockedThemes(
      settings.comicBlockedThemes,
      api: api,
      settings: settings,
      themeIndex: index,
    );
    // 等待同步微任务与持久化完成
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await index.flush();

    expect(index.areBlockedThemesFullyCovered(['danmei']), isTrue);
    expect(
      ComicContentFilter.matchComic(
        _comic('海邊之夜', pathWord: 'haibianzhiye'),
        settings: settings,
        themeIndex: index,
      )?.matchedThemePathWords,
      ['danmei'],
    );
    expect(
      ComicContentFilter.matchComic(
        _comic('五號公寓', pathWord: 'wuhaogongyu'),
        settings: settings,
        themeIndex: index,
      )?.matchedThemePathWords,
      ['danmei'],
    );

    // 模拟冷启动恢复反向索引
    index.resetForTest();
    await index.ensureLoaded(blockedThemes: const ['danmei']);
    expect(
      ComicContentFilter.matchComic(
        _comic('海邊之夜', pathWord: 'HAIBIANZHIYE'),
        settings: settings,
        themeIndex: index,
      ),
      isNotNull,
    );

    // 取消屏蔽后自动清理反向索引缓存
    await settings.removeComicBlockedTheme('danmei');
    await ComicBlockedThemeSyncer.instance.syncBlockedThemes(
      settings.comicBlockedThemes,
      api: api,
      settings: settings,
      themeIndex: index,
    );
    expect(index.bucketFor('danmei'), isNull);
    expect(
      await AppStorage.cache.get(
        ComicThemeIndex.blockedThemeCacheKey('danmei'),
      ),
      isNull,
    );
  });

  test('Layer 2 后台补查优先命中本地详情缓存，未缓存的搜索空标签 BL 漫自动隐藏且不重复请求', () async {
    await settings.addComicBlockedTheme('danmei');
    // 预置一部已在本地详情缓存里的漫画
    await AppStorage.cache.put('comic_detail_cached_ok', {
      'comic': _comic(
        '普通校园漫',
        pathWord: 'cached_ok',
        themes: [m.Theme(name: '校园', pathWord: 'xiaoyuan')],
      ).toJson(),
    });
    final fakeManga = _FakeFilterMangaApi(
      details: {
        'xymmny': _comic(
          '校園秘密女友♡',
          pathWord: 'xymmny',
          themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
        ),
        'no_theme_comic': _comic('无标签漫', pathWord: 'no_theme_comic'),
      },
    );
    final api = _FakeFilterApiClient(fakeManga);

    final searchItems = [
      _comic('普通校园漫', pathWord: 'cached_ok'),
      _comic('校園秘密女友♡', pathWord: 'xymmny'),
      _comic('无标签漫', pathWord: 'no_theme_comic'),
    ];
    ComicThemeEnricher.instance.enqueue(
      searchItems,
      scope: 'search',
      alwaysEnrich: true,
      api: api,
      settings: settings,
      themeIndex: index,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // cached_ok 走本地缓存 0 网络请求，其余 2 本各查一次详情
    expect(fakeManga.detailCalls, 2);
    expect(
      ComicContentFilter.matchComic(
        searchItems[1],
        settings: settings,
        themeIndex: index,
      )?.matchedThemePathWords,
      ['danmei'],
    );
    expect(index.hasComic('no_theme_comic'), isTrue);

    // 再次入队（模拟刷新/重搜）不再发出任何详情请求
    ComicThemeEnricher.instance.enqueue(
      searchItems,
      scope: 'search',
      alwaysEnrich: true,
      api: api,
      settings: settings,
      themeIndex: index,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(fakeManga.detailCalls, 2);
  });

  test('自定义关键词支持简繁归一与纯英文单词边界防误伤', () async {
    await settings.setComicBlockedKeywords(['BL', '耽美']);

    // 应命中：英文词边界与中文繁简
    expect(
      ComicContentFilter.matchComic(
        _comic('校园 BL 日常'),
        settings: settings,
        themeIndex: index,
      ),
      isNotNull,
    );
    expect(
      ComicContentFilter.matchComic(
        _comic('[BL] 纯爱物语'),
        settings: settings,
        themeIndex: index,
      ),
      isNotNull,
    );
    expect(
      ComicContentFilter.matchComic(
        _comic('某部bl向短篇'),
        settings: settings,
        themeIndex: index,
      ),
      isNotNull,
    );
    expect(
      ComicContentFilter.matchComic(
        _comic(
          '普通名字',
          themes: [m.Theme(name: '耽美', pathWord: 'x')],
        ),
        settings: settings,
        themeIndex: index,
      ),
      isNotNull,
    );

    // 不应误伤英文单词前缀/子串
    expect(
      ComicContentFilter.matchComic(
        _comic('Blue Lock 蓝色监狱'),
        settings: settings,
        themeIndex: index,
      ),
      isNull,
    );
    expect(
      ComicContentFilter.matchComic(
        _comic('Black Clover 黑色五叶草'),
        settings: settings,
        themeIndex: index,
      ),
      isNull,
    );
  });

  test('总开关关闭后立即停用过滤且保留已存规则', () async {
    await settings.addComicBlockedTheme('danmei');
    await settings.setComicFilterEnabled(false);

    final comic = _comic(
      '作品A',
      themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
    );
    expect(
      ComicContentFilter.matchComic(
        comic,
        settings: settings,
        themeIndex: index,
      ),
      isNull,
    );
    expect(settings.comicBlockedThemes, ['danmei']);
  });

  test('标签搜索支持简繁、pathWord 与 bl/gl 同义联想', () {
    final danmei = m.Theme(name: '耽美', pathWord: 'danmei');
    final baihe = m.Theme(name: '百合', pathWord: 'baihe');
    final love = m.Theme(name: '愛情', pathWord: 'aiqing');

    expect(ComicContentFilter.matchesTagSearch(danmei, 'bl'), isTrue);
    expect(ComicContentFilter.matchesTagSearch(baihe, 'gl'), isTrue);
    expect(ComicContentFilter.matchesTagSearch(love, '爱情'), isTrue);
    expect(ComicContentFilter.matchesTagSearch(love, 'bl'), isFalse);
  });
}
