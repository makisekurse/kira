import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../models/api_ordering.dart';
import '../models/cached_repository.dart';
import '../models/comic.dart' hide Theme;

/// 漫画收藏状态变更事件，供书架页面局部同步（避免退回详情页时全量重拉）。
class ComicCollectionChange {
  final String pathWord;
  final bool collected;
  final int sequence;

  const ComicCollectionChange({
    required this.pathWord,
    required this.collected,
    required this.sequence,
  });
}

/// Wraps comic bookshelf data for cache storage.
class ComicBookshelfData {
  final List<BookshelfItem> items;
  final int total;
  final DateTime? cacheTime;
  final String ordering;

  const ComicBookshelfData({
    required this.items,
    required this.total,
    this.cacheTime,
    this.ordering = '',
  });

  factory ComicBookshelfData.fromJson(Map<String, dynamic> json) =>
      ComicBookshelfData(
        items:
            (json['items'] as List?)
                ?.map(
                  (e) => BookshelfItem.fromJson(Map<String, dynamic>.from(e)),
                )
                .toList() ??
            [],
        total: json['total'] as int? ?? 0,
        cacheTime: json['cache_time'] is int
            ? DateTime.fromMillisecondsSinceEpoch(json['cache_time'] as int)
            : null,
        ordering: json['ordering']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
    'items': items.map((e) => e.toJson()).toList(),
    'total': total,
    'cache_time': cacheTime?.millisecondsSinceEpoch,
    'ordering': ordering,
  };
}

/// Cached repository for the comic bookshelf with 30-min TTL and
/// skip-api-if-cache-fresh behaviour.
class ComicBookshelfRepository extends CachedRepository<ComicBookshelfData> {
  static int _changeSeq = 0;

  /// 详情页收藏/取消收藏成功后的通知，书架监听它做增量同步。
  static final ValueNotifier<ComicCollectionChange?> collectionChanges =
      ValueNotifier<ComicCollectionChange?>(null);

  static void notifyCollectionChanged(
    String pathWord, {
    required bool collected,
  }) {
    final normalized = pathWord.trim();
    if (normalized.isEmpty) return;
    collectionChanges.value = ComicCollectionChange(
      pathWord: normalized,
      collected: collected,
      sequence: ++_changeSeq,
    );
  }

  ComicBookshelfRepository()
    : super(
        cacheKey: 'bookshelf_comic',
        ttl: const Duration(minutes: 30),
        skipApiIfCacheFresh: true,
        deserialize: ComicBookshelfData.fromJson,
        serialize: (d) => d.toJson(),
      );

  final _api = ApiClient();

  String _ordering = ApiOrdering.datetimeUpdated;

  /// Update the ordering parameter before fetching.
  set ordering(String value) => _ordering = value;

  @override
  Future<ComicBookshelfData> fetchFromApi() async {
    final data = await _api.manga.getBookshelf(ordering: _ordering);
    return ComicBookshelfData(
      items: data.list,
      total: data.total,
      cacheTime: DateTime.now(),
      ordering: _ordering,
    );
  }
}
