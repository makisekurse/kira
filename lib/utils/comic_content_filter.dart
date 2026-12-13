import '../models/comic.dart' as comic_model;
import '../models/general_settings.dart';
import '../models/pica_models.dart';
import '../models/pica_settings.dart';
import 'comic_theme_index.dart';
import 'pica_id.dart';
import 'zh_search_normalizer.dart';

/// 单部漫画命中的屏蔽原因（供详情页提示或调试诊断使用）。
class ComicFilterMatch {
  final List<String> matchedThemePathWords;
  final String? matchedKeyword;

  const ComicFilterMatch({
    this.matchedThemePathWords = const [],
    this.matchedKeyword,
  });

  /// 供 UI 展示的人类可读命中标签/关键词列表。
  List<String> describeReasons({
    ComicThemeIndex? themeIndex,
    List<comic_model.Theme> comicThemes = const [],
  }) {
    final index = themeIndex ?? ComicThemeIndex.instance;
    final themeNameLookup = <String, String>{
      for (final t in comicThemes)
        if (t.pathWord.trim().isNotEmpty && t.name.trim().isNotEmpty)
          GeneralSettings.normalizeThemePathWord(t.pathWord): t.name.trim(),
    };
    final labels = <String>[];
    final seen = <String>{};
    for (final pw in matchedThemePathWords) {
      final picaParsed = PicaId.parseThemePathWord(pw);
      final label =
          picaParsed?.label ??
          themeNameLookup[pw] ??
          index.displayNameForTheme(pw) ??
          pw;
      if (seen.add(label)) labels.add(label);
    }
    final keyword = matchedKeyword?.trim();
    if (keyword != null && keyword.isNotEmpty && seen.add(keyword)) {
      labels.add(keyword);
    }
    return labels;
  }
}

/// 漫画找漫场景的内容屏蔽匹配引擎（官方题材标签 + 本地标签索引 + 自定义关键词 + 哔咔分区/标签）。
///
/// 性能约定：
/// - 标签匹配通过 `Set<String>` 在 O(1) 内完成；
/// - 纯 ASCII 关键词（如 `bl`、`ntr`）按字母数字边界匹配，避免误伤 `Blue Lock` 等英文书名；
/// - 中文/混合关键词走 [ZhSearchNormalizer] 繁简归一化子串匹配。
abstract final class ComicContentFilter {
  /// 单次首屏/翻页因屏蔽导致可见条数不足时，最多自动向后补拉的分页次数（防风控）。
  static const int maxAutoFillPages = 2;

  /// 首屏开启屏蔽后触发自动补页的最低可见条数阈值。
  static const int minInitialVisibleCount = 9;

  /// 自动补页请求间的温和节流间隔；测试可置为 [Duration.zero]。
  static Duration autoFillDelay = const Duration(milliseconds: 200);

  static final RegExp _pureAsciiWord = RegExp(r'^[a-z0-9]+$');

  /// 常见题材搜索同义联想，仅用于标签选择器的搜索定位，不改变实际屏蔽匹配规则。
  static const Map<String, List<String>> _tagSearchSynonyms = {
    'bl': ['danmei', '耽美', '男同', '腐', 'yaoi', 'boyslove'],
    '耽美': ['bl', 'danmei', '男同', '腐'],
    'gl': ['baihe', '百合', 'yuri'],
    '百合': ['gl', 'baihe'],
    '韩漫': ['korea', 'hanman', '韩国'],
    '日漫': ['japan', 'riman'],
    '美漫': ['west', 'meiman'],
    '性转': ['xingzhuan', 'ts', '性转换', '伪娘'],
    '伪娘': ['weiniang', 'xingzhuan', '女装'],
    '后宫': ['hougong', 'harem'],
    '纯爱': ['chunai', 'aiqing', '恋爱', '爱情'],
    'ntr': ['ntr', '绿帽', '牛头人'],
  };

  static final Map<String, List<String>> _normalizedTagSearchSynonyms = {
    for (final entry in _tagSearchSynonyms.entries)
      entry.key: [
        for (final alias in entry.value) ZhSearchNormalizer.normalize(alias),
      ],
  };

  /// 判断单个题材 `pathWord`（支持表站题材与 `pica_cat:` / `pica_tag:`）是否已加入屏蔽列表。
  static bool isThemeInBlocklist(
    String pathWord, {
    GeneralSettings? settings,
    PicaSettings? picaSettings,
  }) {
    final picaParsed = PicaId.parseThemePathWord(pathWord);
    if (picaParsed != null) {
      final pica = picaSettings ?? PicaSettings();
      return picaParsed.isCategory
          ? pica.isCategoryBlocked(picaParsed.label)
          : pica.isTagBlocked(picaParsed.label);
    }
    final normalized = GeneralSettings.normalizeThemePathWord(pathWord);
    if (normalized.isEmpty) return false;
    final store = settings ?? GeneralSettings();
    return store.comicBlockedThemeSet.contains(normalized);
  }

  static List<({String kw, bool isAscii, String display})> _compileKeywords(
    GeneralSettings store,
  ) {
    final normalizedKeywords = store.comicBlockedNormalizedKeywords;
    if (normalizedKeywords.isEmpty) return const [];
    final rawKeywords = store.comicBlockedKeywords;
    return [
      for (var i = 0; i < normalizedKeywords.length; i++)
        if (normalizedKeywords[i].isNotEmpty)
          (
            kw: normalizedKeywords[i],
            isAscii: _pureAsciiWord.hasMatch(normalizedKeywords[i]),
            display: i < rawKeywords.length
                ? rawKeywords[i]
                : normalizedKeywords[i],
          ),
    ];
  }

  static Set<String> _normalizeExempt(Set<String> exemptThemePathWords) {
    if (exemptThemePathWords.isEmpty) return const <String>{};
    return {
      for (final raw in exemptThemePathWords)
        if (GeneralSettings.normalizeThemePathWord(raw).isNotEmpty)
          GeneralSettings.normalizeThemePathWord(raw),
    };
  }

  static Set<String> _normalizePicaLabels(Set<String> labels) {
    if (labels.isEmpty) return const <String>{};
    return {
      for (final raw in labels)
        if (PicaId.normalizeLabel(raw).isNotEmpty) PicaId.normalizeLabel(raw),
    };
  }

  /// 判断单部哔咔漫画是否命中屏蔽规则（哔咔分区黑名单 + 哔咔标签屏蔽 + 跨源关键词）。
  static ComicFilterMatch? matchPicaComic(
    PicaComicSummary comic, {
    GeneralSettings? settings,
    PicaSettings? picaSettings,
    Set<String> exemptCategories = const {},
    Set<String> exemptTags = const {},
  }) {
    final store = settings ?? GeneralSettings();
    if (!store.comicFilterEnabled) return null;
    final pica = picaSettings ?? PicaSettings();
    final compiledKeywords = _compileKeywords(store);
    if (!pica.hasBlockedRules && compiledKeywords.isEmpty) return null;
    return _matchPicaPrepared(
      comic,
      blockedCategories: pica.blockedCategoryNormSet,
      blockedTags: pica.blockedTagNormSet,
      compiledKeywords: compiledKeywords,
      exemptCategories: _normalizePicaLabels(exemptCategories),
      exemptTags: _normalizePicaLabels(exemptTags),
    );
  }

  static ComicFilterMatch? _matchPicaPrepared(
    PicaComicSummary comic, {
    required Set<String> blockedCategories,
    required Set<String> blockedTags,
    required List<({String kw, bool isAscii, String display})> compiledKeywords,
    required Set<String> exemptCategories,
    required Set<String> exemptTags,
  }) {
    List<String>? matched;
    if (blockedCategories.isNotEmpty) {
      for (final cat in comic.categories) {
        final norm = PicaId.normalizeLabel(cat);
        if (norm.isNotEmpty &&
            blockedCategories.contains(norm) &&
            !exemptCategories.contains(norm)) {
          (matched ??= <String>[]).add(PicaId.categoryThemePathWord(cat));
        }
      }
    }
    if (blockedTags.isNotEmpty) {
      for (final tag in comic.tags) {
        final norm = PicaId.normalizeLabel(tag);
        if (norm.isNotEmpty &&
            blockedTags.contains(norm) &&
            !exemptTags.contains(norm)) {
          (matched ??= <String>[]).add(PicaId.tagThemePathWord(tag));
        }
      }
    }
    if (matched != null) {
      return ComicFilterMatch(matchedThemePathWords: matched);
    }

    if (compiledKeywords.isEmpty) return null;
    final haystackBuf = StringBuffer();
    void appendPart(String part) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) return;
      if (haystackBuf.isNotEmpty) haystackBuf.write(' ');
      haystackBuf.write(trimmed);
    }

    appendPart(comic.title);
    appendPart(comic.author);
    for (final cat in comic.categories) {
      appendPart(cat);
    }
    for (final tag in comic.tags) {
      appendPart(tag);
    }
    if (haystackBuf.isEmpty) return null;
    final normalizedHaystack = ZhSearchNormalizer.normalize(
      haystackBuf.toString(),
    );
    if (normalizedHaystack.isEmpty) return null;
    for (final entry in compiledKeywords) {
      final hit = entry.isAscii
          ? _containsAsciiBounded(normalizedHaystack, entry.kw)
          : normalizedHaystack.contains(entry.kw);
      if (hit) {
        return ComicFilterMatch(matchedKeyword: entry.display);
      }
    }
    return null;
  }

  /// 过滤哔咔漫画列表并返回可见条目与屏蔽数量。
  static ({List<PicaComicSummary> visible, int hiddenCount}) filterPicaComics(
    List<PicaComicSummary> comics, {
    GeneralSettings? settings,
    PicaSettings? picaSettings,
    Set<String> exemptCategories = const {},
    Set<String> exemptTags = const {},
  }) {
    final store = settings ?? GeneralSettings();
    final pica = picaSettings ?? PicaSettings();
    final compiledKeywords = _compileKeywords(store);
    if (!store.comicFilterEnabled ||
        comics.isEmpty ||
        (!pica.hasBlockedRules && compiledKeywords.isEmpty)) {
      return (visible: comics, hiddenCount: 0);
    }
    final normExemptCats = _normalizePicaLabels(exemptCategories);
    final normExemptTags = _normalizePicaLabels(exemptTags);
    final visible = <PicaComicSummary>[];
    var hiddenCount = 0;
    for (final comic in comics) {
      if (_matchPicaPrepared(
            comic,
            blockedCategories: pica.blockedCategoryNormSet,
            blockedTags: pica.blockedTagNormSet,
            compiledKeywords: compiledKeywords,
            exemptCategories: normExemptCats,
            exemptTags: normExemptTags,
          ) !=
          null) {
        hiddenCount++;
      } else {
        visible.add(comic);
      }
    }
    if (hiddenCount == 0) {
      return (visible: comics, hiddenCount: 0);
    }
    return (visible: visible, hiddenCount: hiddenCount);
  }

  /// 判断单部漫画是否命中当前启用中的屏蔽规则；未命中返回 `null`。
  ///
  /// [exemptThemePathWords] 用于用户主动点选了某个已屏蔽题材查看专题页时，
  /// 对该显式指定的题材做临时豁免（其余被屏蔽标签和关键词仍生效）。
  static ComicFilterMatch? matchComic(
    comic_model.Comic comic, {
    GeneralSettings? settings,
    PicaSettings? picaSettings,
    ComicThemeIndex? themeIndex,
    Set<String> exemptThemePathWords = const {},
  }) {
    final store = settings ?? GeneralSettings();
    if (!store.comicFilterEnabled) return null;
    if (PicaId.isPica(comic.pathWord)) {
      final pica = picaSettings ?? PicaSettings();
      final categories = <String>[];
      final tags = <String>[];
      for (final t in comic.themes) {
        final parsed = PicaId.parseThemePathWord(t.pathWord);
        if (parsed != null) {
          if (parsed.isCategory) {
            categories.add(parsed.label);
          } else {
            tags.add(parsed.label);
          }
        }
      }
      final exemptCats = <String>{};
      final exemptTags = <String>{};
      for (final raw in exemptThemePathWords) {
        final parsed = PicaId.parseThemePathWord(raw);
        if (parsed != null) {
          if (parsed.isCategory) {
            exemptCats.add(parsed.label);
          } else {
            exemptTags.add(parsed.label);
          }
        }
      }
      return matchPicaComic(
        PicaComicSummary(
          id: PicaId.extractComicId(comic.pathWord) ?? comic.uuid ?? '',
          title: comic.name,
          author: comic.authors.map((a) => a.name).join(' '),
          categories: categories,
          tags: tags,
          thumb: const PicaImageRef(fileServer: '', path: ''),
        ),
        settings: store,
        picaSettings: pica,
        exemptCategories: exemptCats,
        exemptTags: exemptTags,
      );
    }
    if (!store.isComicFilterActive) return null;
    return _matchComicPrepared(
      comic,
      blockedThemes: store.comicBlockedThemeSet,
      compiledKeywords: _compileKeywords(store),
      index: themeIndex ?? ComicThemeIndex.instance,
      normalizedExempt: _normalizeExempt(exemptThemePathWords),
    );
  }

  static ComicFilterMatch? _matchComicPrepared(
    comic_model.Comic comic, {
    required Set<String> blockedThemes,
    required List<({String kw, bool isAscii, String display})> compiledKeywords,
    required ComicThemeIndex index,
    required Set<String> normalizedExempt,
  }) {
    // 1. 收集漫画题材 pathWord（接口自带 + 单本标签缓存 + 已屏蔽题材反向索引合并）。
    final comicThemePathWords = <String>[];
    final seenPathWords = <String>{};
    for (final t in comic.themes) {
      final pw = GeneralSettings.normalizeThemePathWord(t.pathWord);
      if (pw.isNotEmpty && seenPathWords.add(pw)) {
        comicThemePathWords.add(pw);
      }
    }
    if (comic.pathWord.isNotEmpty) {
      for (final cachedPw in index.themesFor(comic.pathWord)) {
        if (cachedPw.isNotEmpty && seenPathWords.add(cachedPw)) {
          comicThemePathWords.add(cachedPw);
        }
      }
      if (blockedThemes.isNotEmpty) {
        for (final reversePw in index.blockedThemesContainingComic(
          comic.pathWord,
          blockedThemes,
        )) {
          if (reversePw.isNotEmpty && seenPathWords.add(reversePw)) {
            comicThemePathWords.add(reversePw);
          }
        }
      }
    }

    // 2. 官方题材标签匹配（O(1) 哈希查找）。
    if (blockedThemes.isNotEmpty && comicThemePathWords.isNotEmpty) {
      List<String>? matched;
      for (final pw in comicThemePathWords) {
        if (blockedThemes.contains(pw) && !normalizedExempt.contains(pw)) {
          (matched ??= <String>[]).add(pw);
        }
      }
      if (matched != null) {
        return ComicFilterMatch(matchedThemePathWords: matched);
      }
    }

    // 3. 自定义关键词匹配（标题 + 题材名）。
    if (compiledKeywords.isEmpty) return null;

    final haystackBuf = StringBuffer();
    if (comic.name.isNotEmpty) haystackBuf.write(comic.name);
    for (final t in comic.themes) {
      if (t.name.isNotEmpty) {
        if (haystackBuf.isNotEmpty) haystackBuf.write(' ');
        haystackBuf.write(t.name);
      }
    }
    for (final pw in comicThemePathWords) {
      final name = index.displayNameForTheme(pw);
      if (name != null && name.isNotEmpty) {
        if (haystackBuf.isNotEmpty) haystackBuf.write(' ');
        haystackBuf.write(name);
      }
    }
    if (haystackBuf.isEmpty) return null;
    final normalizedHaystack = ZhSearchNormalizer.normalize(
      haystackBuf.toString(),
    );
    if (normalizedHaystack.isEmpty) return null;

    for (final entry in compiledKeywords) {
      final hit = entry.isAscii
          ? _containsAsciiBounded(normalizedHaystack, entry.kw)
          : normalizedHaystack.contains(entry.kw);
      if (hit) {
        return ComicFilterMatch(matchedKeyword: entry.display);
      }
    }
    return null;
  }

  /// 过滤漫画列表并返回可见条目与屏蔽数量；未启用或无规则时零拷贝直接返回原列表。
  static ({List<comic_model.Comic> visible, int hiddenCount}) filterComics(
    List<comic_model.Comic> comics, {
    GeneralSettings? settings,
    ComicThemeIndex? themeIndex,
    Set<String> exemptThemePathWords = const {},
  }) {
    final store = settings ?? GeneralSettings();
    if (!store.isComicFilterActive || comics.isEmpty) {
      return (visible: comics, hiddenCount: 0);
    }
    final index = themeIndex ?? ComicThemeIndex.instance;
    final blockedThemes = store.comicBlockedThemeSet;
    final compiledKeywords = _compileKeywords(store);
    final normalizedExempt = _normalizeExempt(exemptThemePathWords);
    final visible = <comic_model.Comic>[];
    var hiddenCount = 0;
    for (final comic in comics) {
      if (_matchComicPrepared(
            comic,
            blockedThemes: blockedThemes,
            compiledKeywords: compiledKeywords,
            index: index,
            normalizedExempt: normalizedExempt,
          ) !=
          null) {
        hiddenCount++;
      } else {
        visible.add(comic);
      }
    }
    if (hiddenCount == 0) {
      return (visible: comics, hiddenCount: 0);
    }
    return (visible: visible, hiddenCount: hiddenCount);
  }

  /// 过滤首页 Banner（仅检查绑定了漫画对象的 Banner）。
  static ({List<comic_model.MangaBanner> visible, int hiddenCount})
  filterBanners(
    List<comic_model.MangaBanner> banners, {
    GeneralSettings? settings,
    ComicThemeIndex? themeIndex,
  }) {
    final store = settings ?? GeneralSettings();
    if (!store.isComicFilterActive || banners.isEmpty) {
      return (visible: banners, hiddenCount: 0);
    }
    final index = themeIndex ?? ComicThemeIndex.instance;
    final blockedThemes = store.comicBlockedThemeSet;
    final compiledKeywords = _compileKeywords(store);
    final visible = <comic_model.MangaBanner>[];
    var hiddenCount = 0;
    for (final banner in banners) {
      final comic = banner.comic;
      if (comic != null &&
          _matchComicPrepared(
                comic,
                blockedThemes: blockedThemes,
                compiledKeywords: compiledKeywords,
                index: index,
                normalizedExempt: const {},
              ) !=
              null) {
        hiddenCount++;
      } else {
        visible.add(banner);
      }
    }
    if (hiddenCount == 0) {
      return (visible: banners, hiddenCount: 0);
    }
    return (visible: visible, hiddenCount: hiddenCount);
  }

  /// 标签选择器内的搜索匹配（支持简体、繁体、pathWord 与常见同义词联想如 `bl` -> `耽美`）。
  static bool matchesTagSearch(comic_model.Theme theme, String rawQuery) {
    final normalizedQuery = ZhSearchNormalizer.normalize(rawQuery);
    if (normalizedQuery.isEmpty) return true;

    final normalizedName = ZhSearchNormalizer.normalize(theme.name);
    final normalizedPw = GeneralSettings.normalizeThemePathWord(theme.pathWord);
    if (normalizedName.contains(normalizedQuery) ||
        normalizedPw.contains(normalizedQuery)) {
      return true;
    }

    final synonyms = _normalizedTagSearchSynonyms[normalizedQuery];
    if (synonyms == null) return false;
    for (final normAlias in synonyms) {
      if (normalizedName.contains(normAlias) ||
          normalizedPw.contains(normAlias)) {
        return true;
      }
    }
    return false;
  }

  /// 在不使用动态正则分配的前提下，对纯 ASCII 关键词做字母数字边界匹配：
  /// `bl` 可命中 `bl漫`、`[bl]`、`纯爱 bl`，不会误伤 `blue lock` / `table`。
  static bool _containsAsciiBounded(String haystack, String needle) {
    final needleLen = needle.length;
    var start = 0;
    while (true) {
      final idx = haystack.indexOf(needle, start);
      if (idx == -1) return false;
      final beforeOk = idx == 0 || !_isAsciiAlnum(haystack.codeUnitAt(idx - 1));
      final afterIdx = idx + needleLen;
      final afterOk =
          afterIdx >= haystack.length ||
          !_isAsciiAlnum(haystack.codeUnitAt(afterIdx));
      if (beforeOk && afterOk) return true;
      start = idx + 1;
    }
  }

  static bool _isAsciiAlnum(int unit) =>
      (unit >= 0x30 && unit <= 0x39) || // 0-9
      (unit >= 0x61 && unit <= 0x7A) || // a-z
      (unit >= 0x41 && unit <= 0x5A); // A-Z
}
