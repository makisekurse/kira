import '../utils/json_helpers.dart';
import 'chapter_comment.dart';

String? _normalizeChapterLink(Object? raw) {
  final value = raw?.toString().trim();
  if (value == null || value.isEmpty) return null;
  return value;
}

class Chapter {
  final String uuid;
  final int index;
  final String name;
  final int size;
  final String? datetimeCreated;
  final String? prev;
  final String? next;
  final int ordered;

  Chapter({
    required this.uuid,
    required this.index,
    required this.name,
    this.size = 0,
    this.datetimeCreated,
    String? prev,
    String? next,
    this.ordered = 0,
  }) : prev = _normalizeChapterLink(prev),
       next = _normalizeChapterLink(next);

  factory Chapter.fromJson(Map<String, dynamic> json) => Chapter(
    uuid: jsonString(json, 'uuid'),
    index: jsonInt(json, 'index'),
    name: jsonString(json, 'name'),
    size: jsonInt(json, 'size'),
    datetimeCreated: json['datetime_created']?.toString(),
    prev: _normalizeChapterLink(json['prev']),
    next: _normalizeChapterLink(json['next']),
    ordered: jsonInt(json, 'ordered'),
  );

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'index': index,
    'name': name,
    'size': size,
    'datetime_created': datetimeCreated,
    'prev': prev,
    'next': next,
    'ordered': ordered,
  };
}

class ChapterDetail extends Chapter {
  final List<String> contents;
  final bool isLong;
  final bool isDownloaded;
  final List<ChapterComment> comments;
  final int commentTotal;

  ChapterDetail({
    required super.uuid,
    required super.index,
    required super.name,
    super.size,
    super.datetimeCreated,
    super.prev,
    super.next,
    super.ordered,
    required this.contents,
    this.isLong = false,
    this.isDownloaded = false,
    this.comments = const [],
    this.commentTotal = 0,
  });

  factory ChapterDetail.fromJson(Map<String, dynamic> json) {
    final chapter = jsonMap(json, 'chapter') ?? const <String, dynamic>{};
    final images = <String>[
      for (final item in jsonList(chapter, 'contents'))
        if (item is Map && item['url'] != null)
          item['url'].toString()
        else if (item is String && item.isNotEmpty)
          item,
    ];
    return ChapterDetail(
      uuid: jsonString(chapter, 'uuid'),
      index: jsonInt(chapter, 'index'),
      name: jsonString(chapter, 'name'),
      size: jsonInt(chapter, 'size'),
      datetimeCreated: chapter['datetime_created']?.toString(),
      prev: _normalizeChapterLink(chapter['prev']),
      next: _normalizeChapterLink(chapter['next']),
      ordered: jsonInt(chapter, 'ordered'),
      contents: images,
      isLong: jsonBool(chapter, 'is_long'),
    );
  }

  factory ChapterDetail.fromDownloadedJson(Map<String, dynamic> json) =>
      ChapterDetail(
        uuid: jsonString(json, 'uuid'),
        index: jsonInt(json, 'index'),
        name: jsonString(json, 'name'),
        size: jsonInt(json, 'size'),
        datetimeCreated: json['datetime_created']?.toString(),
        prev: _normalizeChapterLink(json['prev']),
        next: _normalizeChapterLink(json['next']),
        ordered: jsonInt(json, 'ordered'),
        contents:
            (json['contents'] as List?)
                ?.map((item) => item.toString())
                .toList() ??
            const [],
        isLong: json['is_long'] == true,
        isDownloaded: true,
        comments:
            (json['comments'] as List?)
                ?.whereType<Map>()
                .map(
                  (item) =>
                      ChapterComment.fromJson(Map<String, dynamic>.from(item)),
                )
                .toList() ??
            const [],
        commentTotal: jsonInt(json, 'comment_total'),
      );

  ChapterDetail copyWith({
    String? uuid,
    int? index,
    String? name,
    int? size,
    String? datetimeCreated,
    String? prev,
    String? next,
    int? ordered,
    List<String>? contents,
    bool? isLong,
    bool? isDownloaded,
    List<ChapterComment>? comments,
    int? commentTotal,
  }) {
    return ChapterDetail(
      uuid: uuid ?? this.uuid,
      index: index ?? this.index,
      name: name ?? this.name,
      size: size ?? this.size,
      datetimeCreated: datetimeCreated ?? this.datetimeCreated,
      prev: prev ?? this.prev,
      next: next ?? this.next,
      ordered: ordered ?? this.ordered,
      contents: contents ?? this.contents,
      isLong: isLong ?? this.isLong,
      isDownloaded: isDownloaded ?? this.isDownloaded,
      comments: comments ?? this.comments,
      commentTotal: commentTotal ?? this.commentTotal,
    );
  }

  Map<String, dynamic> toDownloadJson() => {
    'uuid': uuid,
    'index': index,
    'name': name,
    'size': size,
    'datetime_created': datetimeCreated,
    'prev': prev,
    'next': next,
    'ordered': ordered,
    'contents': contents,
    'is_long': isLong,
    'comments': comments.map((item) => item.toJson()).toList(),
    'comment_total': commentTotal,
  };
}
