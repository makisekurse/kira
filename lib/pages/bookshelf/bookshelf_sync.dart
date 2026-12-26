part of '../bookshelf_page.dart';

/// 书架筛选维度、本地进度解析、简繁搜索索引与后台全量同步逻辑。
extension _BookshelfSync on _BookshelfPageState {
  static List<BookshelfItem> mergeUniqueItems(
    List<BookshelfItem> current,
    List<BookshelfItem> incoming,
  ) {
    final seen = <String>{for (final item in current) item.comic.pathWord};
    final result = List<BookshelfItem>.of(current);
    for (final item in incoming) {
      if (seen.add(item.comic.pathWord)) {
        result.add(item);
      }
    }
    return result;
  }

  void _rebuildSearchIndex(List<BookshelfItem> items) {
    final index = <String, String>{};
    _appendEntriesToSearchIndex(index, items);
    _searchIndex = index;
  }

  void _appendSearchIndex(Iterable<BookshelfItem> items) {
    if (items.isEmpty) return;
    _appendEntriesToSearchIndex(_searchIndex, items);
  }

  void _appendEntriesToSearchIndex(
    Map<String, String> index,
    Iterable<BookshelfItem> items,
  ) {
    for (final item in items) {
      final comic = item.comic;
      final parts = <String>[
        comic.name,
        comic.pathWord,
        for (final author in comic.authors) author.name,
        for (final theme in comic.themes) theme.name,
      ];
      index[comic.pathWord] = ZhSearchNormalizer.normalize(parts.join(' '));
    }
  }

  bool _hasUpdate(BookshelfItem item) =>
      _updatedPathWords.contains(item.comic.pathWord);

  String? _progressChapterName(BookshelfItem item) {
    final local = _localLatestChapters[item.comic.pathWord]?.trim();
    if (local != null && local.isNotEmpty) return local;
    final remote = item.lastBrowseName?.trim();
    if (remote != null && remote.isNotEmpty) return remote;
    return null;
  }

  bool _isUnread(BookshelfItem item) {
    final pathWord = item.comic.pathWord;
    if (_localReadChapterIds[pathWord]?.isNotEmpty ?? false) return false;
    if (_localLatestChapters[pathWord]?.trim().isNotEmpty ?? false) {
      return false;
    }
    if ((item.lastBrowseId?.trim().isNotEmpty ?? false) ||
        (item.lastBrowseName?.trim().isNotEmpty ?? false)) {
      return false;
    }
    return true;
  }

  int _downloadedChapterCount(BookshelfItem item) =>
      DownloadManager().downloadedChapterIds(item.comic.pathWord).length;

  void _ensureCountsFresh() {
    final sig = Object.hash(_dataRevision, _lastDownloadedSignature);
    if (_countsRevision == sig) return;
    final downloads = DownloadManager();
    var updated = 0;
    var unread = 0;
    var downloaded = 0;
    for (final item in _items) {
      if (_hasUpdate(item)) updated++;
      if (_isUnread(item)) unread++;
      if (downloads.hasDownloadedChapters(item.comic.pathWord)) downloaded++;
    }
    _cachedUpdatedCount = updated;
    _cachedUnreadCount = unread;
    _cachedDownloadedCount = downloaded;
    _countsRevision = sig;
  }

  int get _updatedCount {
    _ensureCountsFresh();
    return _cachedUpdatedCount;
  }

  int get _unreadCount {
    _ensureCountsFresh();
    return _cachedUnreadCount;
  }

  int get _downloadedCount {
    _ensureCountsFresh();
    return _cachedDownloadedCount;
  }

  List<BookshelfItem> _visibleItems() {
    final cacheKey = (
      _dataRevision,
      _lastDownloadedSignature,
      _filter,
      _normalizedSearchQuery,
      _pinUpdates,
    );
    if (_visibleCacheKey == cacheKey) return _cachedVisibleItems;
    final downloads = DownloadManager();
    Iterable<BookshelfItem> result = switch (_filter) {
      _BookshelfFilter.all => _items,
      _BookshelfFilter.updated => _items.where(_hasUpdate),
      _BookshelfFilter.unread => _items.where(_isUnread),
      _BookshelfFilter.downloaded => _items.where(
        (item) => downloads.hasDownloadedChapters(item.comic.pathWord),
      ),
    };

    if (_normalizedSearchQuery.isNotEmpty) {
      result = result.where((item) {
        final haystack =
            _searchIndex[item.comic.pathWord] ??
            ZhSearchNormalizer.normalize(item.comic.name);
        return ZhSearchNormalizer.matchesNormalized(
          haystack,
          _normalizedSearchQuery,
        );
      });
    }

    var list = result.toList();
    if (_pinUpdates && _filter != _BookshelfFilter.updated && list.length > 1) {
      final updated = <BookshelfItem>[];
      final normal = <BookshelfItem>[];
      for (final item in list) {
        if (_hasUpdate(item)) {
          updated.add(item);
        } else {
          normal.add(item);
        }
      }
      list = [...updated, ...normal];
    }
    _visibleCacheKey = cacheKey;
    return _cachedVisibleItems = list;
  }

  Future<
    ({
      Set<String> updatedPathWords,
      Map<String, Set<String>> readChapterIds,
      Map<String, String> latestChapterNames,
    })
  >
  _resolveLocalState(Iterable<BookshelfItem> items) async {
    Map<String, Set<String>> readChapterIds = {};
    Map<String, String> latestChapterNames = {};
    try {
      final summary = await ReadingHistory.readBookshelfSummariesForComics(
        items.map((item) => item.comic.pathWord),
      );
      readChapterIds = summary.readChapterIds;
      latestChapterNames = summary.latestChapterNames;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'bookshelf_page.local_read_chapters',
        ),
      );
    }
    final updated = await BookshelfUpdateStore.comics.reconcile(
      items.map(
        (item) => BookshelfUpdateEntry(
          pathWord: item.comic.pathWord,
          lastChapterId: item.comic.lastChapterId,
          lastBrowseId: item.lastBrowseId,
        ),
      ),
      localReadIds: readChapterIds,
    );
    return (
      updatedPathWords: updated,
      readChapterIds: readChapterIds,
      latestChapterNames: latestChapterNames,
    );
  }

  Future<void> _reloadLocalChapters() async {
    final generation = ++_historyGeneration;
    final state = await _resolveLocalState(_items);
    if (!mounted || generation != _historyGeneration) return;
    _setState(() {
      _updatedPathWords = Set<String>.of(state.updatedPathWords);
      _localReadChapterIds = Map<String, Set<String>>.of(state.readChapterIds);
      _localLatestChapters = Map<String, String>.of(state.latestChapterNames);
      _markDataDirty();
    });
  }

  Future<void> _markAllUpdatesSeen() async {
    if (_items.isEmpty) return;
    await BookshelfUpdateStore.comics.markAllSeen(
      _items.map(
        (item) => BookshelfUpdateEntry(
          pathWord: item.comic.pathWord,
          lastChapterId: item.comic.lastChapterId,
        ),
      ),
    );
    if (!mounted) return;
    _setState(() {
      _updatedPathWords = <String>{};
      _markDataDirty();
    });
  }

  /// 后台串行补齐剩余收藏页并在结束时整份写入缓存，彻底消除「有更新」筛选空翻与刷新截断。
  Future<void> _syncRemainingPages(
    int syncGeneration, {
    bool isManualLoadMore = false,
  }) async {
    if (_syncingAll || _offset >= _total || !_user.isLoggedIn) return;
    _setState(() {
      _syncingAll = true;
      _loadingMore = isManualLoadMore;
      _loadMoreError = null;
    });

    var syncedAny = false;
    DateTime? syncedCacheTime;
    final existingPathWords = <String>{
      for (final item in _items) item.comic.pathWord,
    };
    try {
      while (mounted &&
          syncGeneration == _syncGeneration &&
          _user.isLoggedIn &&
          _offset < _total) {
        final delay = BookshelfPage.syncPageDelay;
        if (delay > Duration.zero) {
          await Future<void>.delayed(delay);
        }
        if (!mounted ||
            syncGeneration != _syncGeneration ||
            !_user.isLoggedIn) {
          break;
        }
        final data = await _api.manga.getBookshelf(
          offset: _offset,
          ordering: _ordering,
        );
        if (!mounted || syncGeneration != _syncGeneration) return;

        if (data.list.isEmpty) {
          _setState(() {
            _total = _items.length;
            _offset = _items.length;
          });
          break;
        }

        final added = <BookshelfItem>[
          for (final item in data.list)
            if (existingPathWords.add(item.comic.pathWord)) item,
        ];
        final nextLen = _items.length + added.length;
        final nextOffset = _offset + data.list.length;
        final nextTotal = data.total < nextLen ? nextLen : data.total;
        final deltaLocal = added.isEmpty
            ? null
            : await _resolveLocalState(added);
        if (!mounted || syncGeneration != _syncGeneration) return;

        final cacheTime = _comicCacheTime ?? DateTime.now();
        _appendSearchIndex(added);
        _setState(() {
          if (added.isNotEmpty) {
            _items.addAll(added);
          }
          if (deltaLocal != null) {
            _updatedPathWords.addAll(deltaLocal.updatedPathWords);
            _localReadChapterIds.addAll(deltaLocal.readChapterIds);
            _localLatestChapters.addAll(deltaLocal.latestChapterNames);
          }
          _markDataDirty();
          ++_historyGeneration;
          _total = nextTotal;
          _offset = nextOffset > nextTotal ? nextTotal : nextOffset;
          _comicCacheTime = cacheTime;
          _loadMoreError = null;
        });
        _notifyTotalChanged();
        syncedAny = true;
        syncedCacheTime = cacheTime;
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'bookshelf_page.sync_remaining',
        ),
      );
      if (!mounted || syncGeneration != _syncGeneration) return;
      if (_isUnauthorized(e)) {
        await _handleUnauthorized();
      } else {
        _setState(() => _loadMoreError = NetworkError.message(e));
      }
    } finally {
      if (syncedAny && syncGeneration == _syncGeneration) {
        unawaited(
          _saveComicCache(
            _items,
            _total,
            syncedCacheTime ?? _comicCacheTime ?? DateTime.now(),
            _ordering,
          ),
        );
      }
      if (mounted && syncGeneration == _syncGeneration) {
        _setState(() {
          _syncingAll = false;
          _loadingMore = false;
        });
      } else if (syncGeneration == _syncGeneration) {
        _syncingAll = false;
        _loadingMore = false;
      }
    }
  }

  void _onCollectionChanged() {
    final change = ComicBookshelfRepository.collectionChanges.value;
    if (!mounted || change == null || !_user.isLoggedIn) return;
    if (!change.collected) {
      final before = _items.length;
      final remaining = _items
          .where((item) => item.comic.pathWord != change.pathWord)
          .toList();
      if (remaining.length == before) return;
      final removedCount = before - remaining.length;
      final nextTotal = _total >= removedCount
          ? _total - removedCount
          : remaining.length;
      final nextOffset = _offset >= removedCount
          ? _offset - removedCount
          : remaining.length;
      final nextUpdated = Set<String>.of(_updatedPathWords)
        ..remove(change.pathWord);
      _searchIndex.remove(change.pathWord);
      _setState(() {
        _items = remaining;
        _updatedPathWords = nextUpdated;
        _markDataDirty();
        _total = nextTotal;
        _offset = nextOffset;
      });
      _notifyTotalChanged();
      unawaited(
        _saveComicCache(
          remaining,
          nextTotal,
          _comicCacheTime ?? DateTime.now(),
          _ordering,
        ),
      );
      return;
    }

    final exists = _items.any((item) => item.comic.pathWord == change.pathWord);
    if (!exists && !_refreshing) {
      unawaited(_load(silent: true, force: true));
    }
  }
}
