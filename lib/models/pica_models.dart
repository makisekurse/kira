import '../utils/json_helpers.dart';
import '../utils/pica_id.dart';
import 'comic.dart' as comic_model;

/// 哔咔官方 / 中转 / 自定义反代线路。
enum PicaApiRoute {
  picacomic('picacomic', 'https://picaapi.picacomic.com/'),
  go2778('go2778', 'https://picaapi.go2778.com/'),
  custom('custom', '');

  final String storageValue;
  final String defaultBaseUrl;

  const PicaApiRoute(this.storageValue, this.defaultBaseUrl);

  static PicaApiRoute fromStorage(String? value) => switch (value) {
    'picacomic' => PicaApiRoute.picacomic,
    'custom' => PicaApiRoute.custom,
    _ => PicaApiRoute.go2778,
  };
}

/// 哔咔 4 档图片画质请求头（可与本地 Vulkan AI 超分组合使用）。
enum PicaImageQuality {
  original('original'),
  high('high'),
  medium('medium'),
  low('low');

  final String headerValue;

  const PicaImageQuality(this.headerValue);

  static PicaImageQuality fromStorage(String? value) => switch (value) {
    'high' => PicaImageQuality.high,
    'medium' => PicaImageQuality.medium,
    'low' => PicaImageQuality.low,
    _ => PicaImageQuality.original,
  };
}

/// 哔咔漫画列表/搜索排序。
enum PicaSortType {
  dd('dd'),
  da('da'),
  ld('ld'),
  vd('vd');

  final String apiValue;

  const PicaSortType(this.apiValue);

  static PicaSortType fromStorage(String? value) => switch (value) {
    'da' => PicaSortType.da,
    'ld' => PicaSortType.ld,
    'vd' => PicaSortType.vd,
    _ => PicaSortType.dd,
  };
}

/// 哔咔排行榜周期。
enum PicaLeaderboardPeriod {
  h24('H24'),
  d7('D7'),
  d30('D30');

  final String apiValue;

  const PicaLeaderboardPeriod(this.apiValue);
}

/// 哔咔内置全量分区列表（用于分区黑名单、广场可见分类与高级搜索限定分类）。
const List<String> kPicaBuiltInCategories = [
  '嗶咔漢化',
  '全彩',
  '長篇',
  '同人',
  '短篇',
  '圓神領域',
  '碧藍幻想',
  'CG雜圖',
  '英語 ENG',
  '生肉',
  '純愛',
  '百合花園',
  '後宮閃光',
  '扶他樂園',
  '耽美花園',
  '偽娘哲學',
  '單行本',
  '姐姐系',
  '妹妹系',
  '性轉換',
  'SM',
  '足の恋',
  '人妻',
  'NTR',
  '強暴',
  '非人類',
  '艦隊收藏',
  'Love Live',
  'SAO 刀劍神域',
  'Fate',
  '東方',
  'WEBTOON',
  '禁書目錄',
  '歐美',
  'Cosplay',
  '重口地帶',
];

class PicaImageRef {
  final String fileServer;
  final String path;
  final String originalName;

  const PicaImageRef({
    required this.fileServer,
    required this.path,
    this.originalName = '',
  });

  factory PicaImageRef.fromJson(Map<String, dynamic>? json) => PicaImageRef(
    fileServer: jsonString(json, 'fileServer').trim(),
    path: jsonString(json, 'path').trim(),
    originalName: jsonString(json, 'originalName').trim(),
  );

  Map<String, dynamic> toJson() => {
    'fileServer': fileServer,
    'path': path,
    'originalName': originalName,
  };

  bool get isValid => fileServer.isNotEmpty && path.isNotEmpty;

  String resolveUrl(PicaApiRoute route) {
    if (!isValid) return '';
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final hasStatic =
        fileServer.contains('static') || cleanPath.startsWith('static/');
    final raw = hasStatic
        ? '$fileServer/$cleanPath'
        : '$fileServer/static/$cleanPath';
    final uri = Uri.tryParse(raw);
    final normalized = uri == null
        ? raw
        : uri.replace(path: uri.path.replaceAll(RegExp(r'/+'), '/')).toString();
    if (route == PicaApiRoute.go2778) {
      return normalized.replaceFirst('picacomic', 'go2778');
    }
    return normalized;
  }
}

class PicaCategory {
  final String id;
  final String title;
  final String description;
  final PicaImageRef thumb;
  final bool isWeb;
  final bool active;

  const PicaCategory({
    required this.id,
    required this.title,
    this.description = '',
    required this.thumb,
    this.isWeb = false,
    this.active = true,
  });

  factory PicaCategory.fromJson(Map<String, dynamic> json) => PicaCategory(
    id: jsonString(json, '_id'),
    title: jsonString(json, 'title'),
    description: jsonString(json, 'description'),
    thumb: PicaImageRef.fromJson(jsonMap(json, 'thumb')),
    isWeb: jsonBool(json, 'isWeb'),
    active: json['active'] == null ? true : jsonBool(json, 'active'),
  );
}

class PicaComicSummary {
  final String id;
  final String title;
  final String author;
  final int pagesCount;
  final int epsCount;
  final bool finished;
  final List<String> categories;
  final List<String> tags;
  final PicaImageRef thumb;
  final int totalViews;
  final int totalLikes;
  final int likesCount;
  final String chineseTeam;
  final String description;
  final String updatedAt;

  const PicaComicSummary({
    required this.id,
    required this.title,
    this.author = '',
    this.pagesCount = 0,
    this.epsCount = 0,
    this.finished = false,
    this.categories = const [],
    this.tags = const [],
    required this.thumb,
    this.totalViews = 0,
    this.totalLikes = 0,
    this.likesCount = 0,
    this.chineseTeam = '',
    this.description = '',
    this.updatedAt = '',
  });

  factory PicaComicSummary.fromJson(Map<String, dynamic> json) =>
      PicaComicSummary(
        id: jsonString(json, '_id').isNotEmpty
            ? jsonString(json, '_id')
            : jsonString(json, 'id'),
        title: jsonString(json, 'title'),
        author: jsonString(json, 'author'),
        pagesCount: jsonInt(json, 'pagesCount'),
        epsCount: jsonInt(json, 'epsCount'),
        finished: jsonBool(json, 'finished'),
        categories: _stringList(json['categories']),
        tags: _stringList(json['tags']),
        thumb: PicaImageRef.fromJson(jsonMap(json, 'thumb')),
        totalViews: jsonInt(json, 'totalViews'),
        totalLikes: jsonInt(json, 'totalLikes'),
        likesCount: jsonInt(json, 'likesCount'),
        chineseTeam: jsonString(json, 'chineseTeam'),
        description: jsonString(json, 'description'),
        updatedAt: jsonString(json, 'updated_at'),
      );

  int get displayLikes => totalLikes > 0 ? totalLikes : likesCount;

  comic_model.Comic toKiraComic(PicaApiRoute route) {
    final seen = <String>{};
    final themes = <comic_model.Theme>[];
    for (final cat in categories) {
      final trimmed = cat.trim();
      if (trimmed.isEmpty || !seen.add(trimmed.toLowerCase())) continue;
      themes.add(
        comic_model.Theme(
          name: trimmed,
          pathWord: PicaId.categoryThemePathWord(trimmed),
        ),
      );
    }
    for (final tag in tags) {
      final trimmed = tag.trim();
      if (trimmed.isEmpty || !seen.add(trimmed.toLowerCase())) continue;
      themes.add(
        comic_model.Theme(
          name: trimmed,
          pathWord: PicaId.tagThemePathWord(trimmed),
        ),
      );
    }
    return comic_model.Comic(
      uuid: id,
      name: title,
      pathWord: PicaId.comicPathWord(id),
      cover: thumb.resolveUrl(route),
      popular: totalViews > 0 ? totalViews : displayLikes,
      authors: author.trim().isEmpty
          ? const []
          : [comic_model.Author(name: author.trim(), pathWord: '')],
      themes: themes,
      datetimeUpdated: updatedAt.isEmpty ? null : updatedAt,
      brief: description.isEmpty ? null : description,
      status: {'value': finished ? 1 : 0, 'display': finished ? '已完结' : '连载中'},
      lastChapterName: epsCount > 0 ? '$epsCount 话 · $pagesCount 页' : null,
      groups: {
        'default': comic_model.ComicGroup(
          pathWord: 'default',
          count: epsCount,
          name: '默认',
        ),
      },
    );
  }
}

class PicaComicDetail extends PicaComicSummary {
  final int commentsCount;
  final bool isLiked;
  final bool isFavourite;
  final String creatorName;
  final String creatorAvatarUrl;
  final String createdAt;

  const PicaComicDetail({
    required super.id,
    required super.title,
    super.author,
    super.pagesCount,
    super.epsCount,
    super.finished,
    super.categories,
    super.tags,
    required super.thumb,
    super.totalViews,
    super.totalLikes,
    super.likesCount,
    super.chineseTeam,
    super.description,
    super.updatedAt,
    this.commentsCount = 0,
    this.isLiked = false,
    this.isFavourite = false,
    this.creatorName = '',
    this.creatorAvatarUrl = '',
    this.createdAt = '',
  });

  factory PicaComicDetail.fromJson(
    Map<String, dynamic> json,
    PicaApiRoute route,
  ) {
    final base = PicaComicSummary.fromJson(json);
    final creator = jsonMap(json, '_creator');
    final avatar = PicaImageRef.fromJson(jsonMap(creator, 'avatar'));
    return PicaComicDetail(
      id: base.id,
      title: base.title,
      author: base.author,
      pagesCount: base.pagesCount,
      epsCount: base.epsCount,
      finished: base.finished,
      categories: base.categories,
      tags: base.tags,
      thumb: base.thumb,
      totalViews: base.totalViews,
      totalLikes: base.totalLikes,
      likesCount: base.likesCount,
      chineseTeam: base.chineseTeam,
      description: base.description,
      updatedAt: base.updatedAt,
      commentsCount: jsonInt(json, 'commentsCount') > 0
          ? jsonInt(json, 'commentsCount')
          : jsonInt(json, 'totalComments'),
      isLiked: jsonBool(json, 'isLiked'),
      isFavourite: jsonBool(json, 'isFavourite'),
      creatorName: jsonString(creator, 'name'),
      creatorAvatarUrl: avatar.resolveUrl(route),
      createdAt: jsonString(json, 'created_at'),
    );
  }

  PicaComicDetail copyWith({
    int? totalLikes,
    int? likesCount,
    int? commentsCount,
    bool? isLiked,
    bool? isFavourite,
  }) => PicaComicDetail(
    id: id,
    title: title,
    author: author,
    pagesCount: pagesCount,
    epsCount: epsCount,
    finished: finished,
    categories: categories,
    tags: tags,
    thumb: thumb,
    totalViews: totalViews,
    totalLikes: totalLikes ?? this.totalLikes,
    likesCount: likesCount ?? this.likesCount,
    chineseTeam: chineseTeam,
    description: description,
    updatedAt: updatedAt,
    commentsCount: commentsCount ?? this.commentsCount,
    isLiked: isLiked ?? this.isLiked,
    isFavourite: isFavourite ?? this.isFavourite,
    creatorName: creatorName,
    creatorAvatarUrl: creatorAvatarUrl,
    createdAt: createdAt,
  );
}

class PicaEpisode {
  final String id;
  final String title;
  final int order;
  final String updatedAt;

  const PicaEpisode({
    required this.id,
    required this.title,
    required this.order,
    this.updatedAt = '',
  });

  factory PicaEpisode.fromJson(Map<String, dynamic> json) => PicaEpisode(
    id: jsonString(json, '_id').isNotEmpty
        ? jsonString(json, '_id')
        : jsonString(json, 'id'),
    title: jsonString(json, 'title'),
    order: jsonInt(json, 'order'),
    updatedAt: jsonString(json, 'updated_at'),
  );
}

class PicaComment {
  final String id;
  final String content;
  final String userId;
  final String userName;
  final String userAvatarUrl;
  final String createdAt;
  final int likesCount;
  final int commentsCount;
  final bool isLiked;
  final bool isTop;

  const PicaComment({
    required this.id,
    required this.content,
    required this.userId,
    required this.userName,
    this.userAvatarUrl = '',
    this.createdAt = '',
    this.likesCount = 0,
    this.commentsCount = 0,
    this.isLiked = false,
    this.isTop = false,
  });

  factory PicaComment.fromJson(Map<String, dynamic> json, PicaApiRoute route) {
    final user = jsonMap(json, '_user');
    final avatar = PicaImageRef.fromJson(jsonMap(user, 'avatar'));
    return PicaComment(
      id: jsonString(json, '_id').isNotEmpty
          ? jsonString(json, '_id')
          : jsonString(json, 'id'),
      content: jsonString(json, 'content'),
      userId: jsonString(user, '_id'),
      userName: jsonString(user, 'name').isEmpty
          ? '骑士'
          : jsonString(user, 'name'),
      userAvatarUrl: avatar.resolveUrl(route),
      createdAt: jsonString(json, 'created_at'),
      likesCount: jsonInt(json, 'likesCount'),
      commentsCount: jsonInt(json, 'commentsCount') > 0
          ? jsonInt(json, 'commentsCount')
          : jsonInt(json, 'totalComments'),
      isLiked: jsonBool(json, 'isLiked'),
      isTop: jsonBool(json, 'isTop'),
    );
  }
}

class PicaUserProfile {
  final String id;
  final String email;
  final String name;
  final String title;
  final int level;
  final int exp;
  final String slogan;
  final String avatarUrl;
  final bool isPunched;

  const PicaUserProfile({
    this.id = '',
    this.email = '',
    this.name = '',
    this.title = '',
    this.level = 0,
    this.exp = 0,
    this.slogan = '',
    this.avatarUrl = '',
    this.isPunched = false,
  });

  factory PicaUserProfile.fromJson(
    Map<String, dynamic> json,
    PicaApiRoute route,
  ) {
    final avatar = PicaImageRef.fromJson(jsonMap(json, 'avatar'));
    return PicaUserProfile(
      id: jsonString(json, '_id'),
      email: jsonString(json, 'email'),
      name: jsonString(json, 'name'),
      title: jsonString(json, 'title'),
      level: jsonInt(json, 'level'),
      exp: jsonInt(json, 'exp'),
      slogan: jsonString(json, 'slogan'),
      avatarUrl: avatar.isValid
          ? avatar.resolveUrl(route)
          : jsonString(json, 'avatarUrl'),
      isPunched: jsonBool(json, 'isPunched'),
    );
  }

  Map<String, dynamic> toJson() => {
    '_id': id,
    'email': email,
    'name': name,
    'title': title,
    'level': level,
    'exp': exp,
    'slogan': slogan,
    'avatarUrl': avatarUrl,
    'isPunched': isPunched,
  };
}

class PicaPagedResult<T> {
  final List<T> items;
  final int page;
  final int totalPages;
  final int total;

  const PicaPagedResult({
    required this.items,
    required this.page,
    required this.totalPages,
    required this.total,
  });

  bool get hasMore => page < totalPages;
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const [];
  return [
    for (final item in raw)
      if (item != null && item.toString().trim().isNotEmpty)
        item.toString().trim(),
  ];
}
