import 'zh_search_normalizer.dart';

/// 哔咔（PicACG）统一内部命名空间与标题清洗助手。
///
/// 通过透明前缀将哔咔作品/章节/分类/标签映射到 Kira 既有 `pathWord` / `uuid`
/// 键空间中，既实现阅读器、历史、书签、下载、超分缓存与图片画廊的无缝复用，
/// 又确保拷贝/热辣原有本地数据 100% 零迁移兼容且永不冲突。
abstract final class PicaId {
  static const String prefix = 'pica:';
  static const String _epMarker = ':ep:';
  static const String categoryThemePrefix = 'pica_cat:';
  static const String tagThemePrefix = 'pica_tag:';

  static bool isPica(String? value) =>
      value != null && value.startsWith(prefix) && value.length > prefix.length;

  static String comicPathWord(String comicId) {
    final trimmed = comicId.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith(prefix) ? trimmed : '$prefix$trimmed';
  }

  static String? extractComicId(String? pathWord) {
    if (!isPica(pathWord)) return null;
    final rest = pathWord!.substring(prefix.length);
    final epIdx = rest.indexOf(_epMarker);
    final id = (epIdx >= 0 ? rest.substring(0, epIdx) : rest).trim();
    return id.isEmpty ? null : id;
  }

  static String chapterUuid(String comicId, int order) {
    final cleanId = extractComicId(comicId) ?? comicId.trim();
    return '$prefix$cleanId$_epMarker$order';
  }

  static ({String comicId, int order})? parseChapterUuid(String? uuid) {
    if (!isPica(uuid)) return null;
    final rest = uuid!.substring(prefix.length);
    final epIdx = rest.indexOf(_epMarker);
    if (epIdx <= 0) return null;
    final comicId = rest.substring(0, epIdx).trim();
    final order = int.tryParse(rest.substring(epIdx + _epMarker.length).trim());
    if (comicId.isEmpty || order == null || order <= 0) return null;
    return (comicId: comicId, order: order);
  }

  static bool isPicaThemePathWord(String? pathWord) =>
      pathWord != null &&
      (pathWord.startsWith(categoryThemePrefix) ||
          pathWord.startsWith(tagThemePrefix));

  static String categoryThemePathWord(String category) =>
      '$categoryThemePrefix${category.trim()}';

  static String tagThemePathWord(String tag) => '$tagThemePrefix${tag.trim()}';

  static ({bool isCategory, String label})? parseThemePathWord(
    String? pathWord,
  ) {
    if (pathWord == null) return null;
    if (pathWord.startsWith(categoryThemePrefix)) {
      final label = pathWord.substring(categoryThemePrefix.length).trim();
      return label.isEmpty ? null : (isCategory: true, label: label);
    }
    if (pathWord.startsWith(tagThemePrefix)) {
      final label = pathWord.substring(tagThemePrefix.length).trim();
      return label.isEmpty ? null : (isCategory: false, label: label);
    }
    return null;
  }

  // 清洗同人/本子标题中常见的展会、作者、汉化组、版本括号前后缀，提高跨源搜同名命中率。
  static final RegExp _leadingBracketPattern = RegExp(
    r'^\s*(?:[\[\(（【][^\]\)）】]{1,40}[\]\)）】]\s*)+',
  );
  static final RegExp _trailingBracketPattern = RegExp(
    r'(?:\s*[\[\(（【][^\]\)）】]{1,40}[\]\)）】])+\s*$',
  );
  static final RegExp _multiSpacePattern = RegExp(r'\s+');

  /// 将拷贝/热辣标题清洗为更适合在哔咔搜索同名本子的主关键词。
  /// 若清洗后过短（< 2 字），自动回退原始标题。
  static String cleanTitleForSearch(String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return '';
    var cleaned = trimmed
        .replaceFirst(_leadingBracketPattern, '')
        .replaceFirst(_trailingBracketPattern, '')
        .replaceAll(_multiSpacePattern, ' ')
        .trim();
    if (cleaned.runes.length < 2) {
      cleaned = trimmed;
    }
    return cleaned;
  }

  /// 标准化标签/分类比较键（走简繁归一化，确保简繁写法一致匹配）。
  static String normalizeLabel(String raw) => ZhSearchNormalizer.normalize(raw);
}
