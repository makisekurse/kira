import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/comic.dart' as m;
import 'package:kira/models/general_settings.dart';
import 'package:kira/utils/comic_content_filter.dart';
import 'package:kira/utils/comic_theme_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

m.Comic _comic(
  String name, {
  String? pathWord,
  List<m.Theme> themes = const [],
}) =>
    m.Comic(name: name, pathWord: pathWord ?? name, cover: '', themes: themes);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GeneralSettings settings;
  late ComicThemeIndex index;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = GeneralSettings()..resetPrefsCache();
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    index = ComicThemeIndex.instance..resetForTest();
  });

  tearDown(() {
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

  test('本地标签索引缓存跨重载恢复，补齐首页/搜索无 theme 字段的屏蔽盲区', () async {
    await settings.addComicBlockedTheme('danmei');

    // 先在发现/详情页见过完整题材并落盘
    index.recordComic(
      _comic(
        '无标签列表测试漫',
        pathWord: 'cached-bl',
        themes: [m.Theme(name: '耽美', pathWord: 'danmei')],
      ),
    );
    await index.flush();

    // 模拟冷启动重建内存索引
    index.resetForTest();
    await index.ensureLoaded();

    // 首页/搜索返回无 themes 字段的精简 Comic 对象
    final bareComic = _comic('无标签列表测试漫', pathWord: 'cached-bl');
    final match = ComicContentFilter.matchComic(
      bareComic,
      settings: settings,
      themeIndex: index,
    );
    expect(match, isNotNull);
    expect(match!.matchedThemePathWords, ['danmei']);
    expect(match.describeReasons(themeIndex: index), ['耽美']);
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
