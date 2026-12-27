part of '../reader_page.dart';

/// 漫画阅读器统计采集扩展：
/// - 统一以「可见内容页稳定停留 ≥ 700ms」驱动计页（同日按 `(chapterUuid, pageIndex)` 去重），
///   100% 覆盖在线、磁盘/超分缓存、离线本地下载与哔咔漫画；
/// - 覆盖首落页、双页拼页（遍历 `spread.globalIndices`）、卷轴多页同屏（可见占比 ≥ 35%）；
/// - 排除失败占位页、进度条拖拽、章末过渡页与目录退出页、自动滚动空闲超时态及本次无痕态。
extension _ReaderStatsTracker on _ReaderPageState {
  static const Duration _pageDwellDuration = Duration(milliseconds: 700);
  static const Duration _comicIdleTimeout = Duration(minutes: 3);

  ReadingDurationTracker _createComicDurationTracker() {
    return ReadingDurationTracker(
      isNovel: false,
      idleTimeout: _comicIdleTimeout,
      onRecordInterval: (seconds, startedAt, endedAt) {
        final meta = _statsComicMetaByPath[widget.pathWord];
        final comicName = (meta?.name.isNotEmpty == true)
            ? meta!.name
            : (widget.comicName?.trim().isNotEmpty == true
                  ? widget.comicName!.trim()
                  : _cachedComicName?.trim());
        final source = _resolveComicStatsSource(meta);
        return ReadingStats.recordReadingDuration(
          seconds: seconds,
          isNovel: false,
          startedAt: startedAt,
          recordedAt: endedAt,
          pathWord: widget.pathWord,
          workName: comicName,
          tags: meta?.tags,
          authors: meta?.authors,
          source: source,
        );
      },
    );
  }

  String _resolveComicStatsSource(
    ({String name, List<String> tags, List<String> authors, String source})?
    meta, {
    bool? isDownloaded,
  }) {
    if (_isPicaComic) return 'pica';
    if (isDownloaded == true || _detail?.isDownloaded == true) return 'local';
    if (meta != null && meta.source.isNotEmpty) return meta.source;
    return 'online';
  }

  bool get _canCollectComicStats =>
      mounted &&
      !_loading &&
      _detail != null &&
      _readerForeground &&
      (_readerRoute?.isCurrent ?? true) &&
      ReadingStats.isEnabled &&
      !_statsIncognito &&
      !_isDraggingSlider &&
      !_durationTracker.isIdle;

  void _setStatsIncognito(bool value) {
    if (_statsIncognito == value) return;
    _setState(() => _statsIncognito = value);
    _syncReadingDurationTracker();
    if (value) {
      _cancelAllPageDwellTimers();
    } else {
      _evaluateVisibleComicPagesForStats();
    }
  }

  void _cancelAllPageDwellTimers() {
    for (final timer in _pageDwellTimers.values) {
      timer.cancel();
    }
    _pageDwellTimers.clear();
  }

  void _scheduleVisibleComicPagesEvaluation() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _evaluateVisibleComicPagesForStats();
    });
  }

  void _evaluateVisibleComicPagesForStats() {
    if (!_canCollectComicStats) {
      _cancelAllPageDwellTimers();
      return;
    }
    final visible = _collectVisibleComicPages();
    if (visible.isEmpty) {
      _cancelAllPageDwellTimers();
      return;
    }

    final visibleKeys = {for (final page in visible) page.key};
    final staleKeys = [
      for (final key in _pageDwellTimers.keys)
        if (!visibleKeys.contains(key)) key,
    ];
    for (final key in staleKeys) {
      _pageDwellTimers.remove(key)?.cancel();
    }

    for (final page in visible) {
      if (_pageDwellTimers.containsKey(page.key)) continue;
      _pageDwellTimers[page.key] = Timer(_pageDwellDuration, () {
        _pageDwellTimers.remove(page.key);
        if (!_canCollectComicStats) return;
        if (page.source.isEmpty || _failedImageSources.contains(page.source)) {
          return;
        }
        final meta = _statsComicMetaByPath[widget.pathWord];
        final comicName = (meta?.name.isNotEmpty == true)
            ? meta!.name
            : (widget.comicName?.trim().isNotEmpty == true
                  ? widget.comicName!.trim()
                  : _cachedComicName?.trim());
        unawaited(
          ReadingStats.recordComicPageVisible(
            pathWord: widget.pathWord,
            chapterUuid: page.chapterUuid,
            pageIndex: page.localIndex,
            comicName: comicName,
            tags: meta?.tags,
            authors: meta?.authors,
            source: _resolveComicStatsSource(
              meta,
              isDownloaded: page.isDownloaded,
            ),
          ),
        );
      });
    }
  }

  List<
    ({
      String key,
      String chapterUuid,
      int localIndex,
      String source,
      bool isDownloaded,
    })
  >
  _collectVisibleComicPages() {
    final result =
        <
          ({
            String key,
            String chapterUuid,
            int localIndex,
            String source,
            bool isDownloaded,
          })
        >[];
    final seen = <String>{};

    void addPage(ChapterDetail chapter, int localIndex) {
      if (localIndex < 0 || localIndex >= chapter.contents.length) return;
      final source = chapter.contents[localIndex];
      if (source.isEmpty || _failedImageSources.contains(source)) return;
      final key = '${chapter.uuid}:$localIndex';
      if (!seen.add(key)) return;
      result.add((
        key: key,
        chapterUuid: chapter.uuid,
        localIndex: localIndex,
        source: source,
        isDownloaded: chapter.isDownloaded,
      ));
    }

    if (_isPageMode) {
      if (_pageItems.isEmpty || _chain.isEmpty) return result;
      int itemIndex;
      if (_pageController.hasClients && _pageController.page != null) {
        itemIndex = _pageController.page!.round();
      } else {
        itemIndex = _resolvedCurrentPageItem();
      }
      if (itemIndex < 0 || itemIndex >= _pageItems.length) return result;
      final item = _pageItems[itemIndex];
      if (item is! ReaderSpreadPageItem) {
        // 显式排除 ReaderChapterEndPageItem 与 ReaderCatalogExitPageItem。
        return result;
      }
      for (final globalIndex in item.spread.globalIndices) {
        final (ci, li) = _resolveChainImage(globalIndex);
        if (ci >= 0 && ci < _chain.length) {
          addPage(_chain[ci], li);
        }
      }
      return result;
    }

    // 滚动模式（竖向条漫 + 横向卷轴）：遍历所有可见占比 >= 35% 的真实漫画页。
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isNotEmpty) {
      if (_continuousReading) {
        if (_chapterScrollStarts.isEmpty) _rebuildChainStructure();
        if (_chapterScrollStarts.isNotEmpty) {
          for (final p in positions) {
            if (!_isScrollItemSufficientlyVisible(p)) continue;
            final ci = _upperBoundStarts(_chapterScrollStarts, p.index);
            if (ci < 0 || ci >= _chain.length) continue;
            final start = _chapterScrollStarts[ci];
            final localIndex = p.index - start;
            if (localIndex < 0 || localIndex >= _chain[ci].contents.length) {
              continue;
            }
            addPage(_chain[ci], localIndex);
          }
        }
      } else if (_detail != null) {
        final hasHeader = _detail!.prev == null;
        final imageStart = hasHeader ? 1 : 0;
        final count = _detail!.contents.length;
        for (final p in positions) {
          if (!_isScrollItemSufficientlyVisible(p)) continue;
          final localIndex = p.index - imageStart;
          if (localIndex < 0 || localIndex >= count) continue;
          addPage(_detail!, localIndex);
        }
      }
      return result;
    }

    // 首帧尚未产生 ItemPosition 回调时的首落页兜底。
    final detail = _detail;
    if (detail != null && detail.contents.isNotEmpty) {
      final fallbackIndex = (_currentPage - 1).clamp(
        0,
        detail.contents.length - 1,
      );
      addPage(detail, fallbackIndex);
    }
    return result;
  }

  static bool _isScrollItemSufficientlyVisible(ItemPosition p) {
    final visibleTop = p.itemLeadingEdge.clamp(0.0, 1.0);
    final visibleBottom = p.itemTrailingEdge.clamp(0.0, 1.0);
    final visibleSpan = visibleBottom - visibleTop;
    if (visibleSpan <= 0) return false;
    if (visibleSpan >= 0.35) return true;
    final itemSpan = p.itemTrailingEdge - p.itemLeadingEdge;
    if (itemSpan <= 0) return false;
    return (visibleSpan / itemSpan) >= 0.35;
  }
}
