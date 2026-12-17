part of '../reader_page.dart';

extension _ReaderCommentsData on _ReaderPageState {
  int get _commentCount {
    if (_detail == null) return 0;
    return _commentCountFor(_detail!);
  }

  bool _hasCommentCacheFor(String chapterUuid) =>
      _commentCache.containsKey(chapterUuid);

  List<ChapterComment>? _cachedCommentsFor(String chapterUuid) =>
      _commentCache[chapterUuid];

  int _cachedCommentTotalFor(String chapterUuid) =>
      _commentTotalCache[chapterUuid] ?? 0;

  /// 获取指定章节的评论数：下载章用本地计数；在线章用命中的缓存，否则 0。
  int _commentCountFor(ChapterDetail chapter) {
    if (chapter.isDownloaded) return chapter.commentTotal;
    return _cachedCommentTotalFor(chapter.uuid);
  }

  void _updateCommentCache(
    String chapterUuid,
    List<ChapterComment> comments,
    int total, {
    bool rebuild = false,
    bool replaceFirstPage = false,
  }) {
    var nextComments = List<ChapterComment>.from(comments);
    var nextTotal = total < nextComments.length ? nextComments.length : total;

    final existing = _commentCache[chapterUuid];
    if (!replaceFirstPage &&
        existing != null &&
        existing.length > nextComments.length) {
      nextComments = List<ChapterComment>.from(existing);
    }
    final existingTotal = _commentTotalCache[chapterUuid];
    if (existingTotal != null && existingTotal > nextTotal) {
      nextTotal = existingTotal;
    }

    void apply() {
      _commentCache[chapterUuid] = nextComments;
      _commentTotalCache[chapterUuid] = nextTotal;
    }

    if (rebuild && mounted) {
      _setState(apply);
      return;
    }
    apply();
  }

  void _clearCommentCache() {
    _commentCache.clear();
    _commentTotalCache.clear();
  }

  Future<void> _preloadComments({ChapterDetail? chapter}) async {
    if (_isPicaComic) return;
    if (!_user.commentPreload &&
        _effectiveChapterEndAction != ReaderChapterEndAction.inlineComments) {
      return;
    }
    final detail = chapter ?? _detail;
    if (detail == null || detail.isDownloaded) return;
    final uuid = detail.uuid;
    if (_hasCommentCacheFor(uuid)) return;

    try {
      // 服务端每页固定 10 条，limit 传再大也只返回一页，需要连续取。
      final data = await _api.manga.getChapterCommentsPages(uuid);
      if (!mounted) return;
      _updateCommentCache(uuid, data.list, data.total, rebuild: true);
    } catch (e, stack) {
      // 预加载失败不打断阅读，保留原始错误供排查。
      unawaited(AppLogger.instance.recordWarning(e, stackTrace: stack));
    }
  }

  Future<void> _showChapterComments({ChapterDetail? chapter}) async {
    final detail = chapter ?? _detail;
    if (detail == null) return;

    // 打开评论面板期间暂停自动滚动，与设置面板保持一致
    _pauseAutoScrollForOverlay();
    if (_isPicaComic) {
      await showPicaCommentsSheet(
        context,
        comicId: widget.pathWord,
        comicName: widget.comicName ?? widget.pathWord,
      );
      if (mounted) _resumeAutoScrollAfterOverlay();
      return;
    }
    final useCachedComments = _hasCommentCacheFor(detail.uuid);
    final initialComments = detail.isDownloaded
        ? detail.comments
        : (useCachedComments ? _cachedCommentsFor(detail.uuid) : null);
    final initialTotal = detail.isDownloaded
        ? detail.commentTotal
        : (useCachedComments ? _cachedCommentTotalFor(detail.uuid) : null);

    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width),
      backgroundColor: Colors.transparent,
      builder: (_) => ChapterCommentsSheet(
        chapterUuid: detail.uuid,
        comicName: widget.comicName ?? widget.pathWord,
        chapterName: detail.name,
        initialComments: initialComments,
        initialTotal: initialTotal,
        onCommentsUpdated: detail.isDownloaded
            ? null
            : (comments, total) {
                if (!mounted || _currentUuid != detail.uuid) return;
                _updateCommentCache(
                  detail.uuid,
                  comments,
                  total,
                  rebuild: true,
                  replaceFirstPage: true,
                );
              },
        hasNextChapter: detail.next != null,
        onNextChapter: detail.next == null
            ? null
            : () {
                Navigator.of(context).maybePop();
                _goChapter(detail.next, fromChapter: detail, isNext: true);
              },
      ),
    );

    if (action == 'back_to_catalog') {
      // 从评论面板点「目录」时直接切换到阅读内目录弹层，不退出阅读页。
      if (mounted) await _showContentsSheet();
      return;
    }
    if (mounted) _resumeAutoScrollAfterOverlay();
  }
}
