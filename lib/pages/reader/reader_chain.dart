part of '../reader_page.dart';

extension _ReaderChain on _ReaderPageState {
  /// 全局图片索引 -> (章节索引, 章节内图片索引)。
  (int chapterIndex, int imageIndex) _resolveChainImage(int globalIndex) {
    if (_chain.isEmpty) return (0, 0);
    if (_chapterImageStarts.isEmpty) {
      _rebuildChainStructure();
    }
    if (globalIndex <= 0) return (0, 0);
    if (globalIndex >= _cachedChainImageCount) {
      return (_chain.length - 1, _chain.last.contents.length - 1);
    }
    final chapterIndex = _upperBoundStarts(_chapterImageStarts, globalIndex);
    return (chapterIndex, globalIndex - _chapterImageStarts[chapterIndex]);
  }

  /// 章节索引在链中的起始全局图片索引。
  int _chainChapterStart(int chapterIndex) {
    if (_chapterImageStarts.isEmpty) {
      _rebuildChainStructure();
    }
    if (chapterIndex <= 0) return 0;
    if (chapterIndex >= _chapterImageStarts.length) {
      return _cachedChainImageCount;
    }
    return _chapterImageStarts[chapterIndex];
  }

  /// 当前滚动列表的总条目数。
  int get _scrollItemCount {
    if (_scrollItems.isEmpty && _chain.isNotEmpty) {
      _rebuildChainStructure();
    }
    return _scrollItems.length;
  }

  /// 在非降 starts 中找最后一个 `starts[i] <= value` 的下标。
  int _upperBoundStarts(List<int> starts, int value) {
    var lo = 0;
    var hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (starts[mid] <= value) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// 根据章节链重建滚动 item 列表与索引缓存（含翻页模式双页分组）。
  void _rebuildChainStructure() {
    final layout = buildChainScrollLayout(
      chain: _chain,
      continuousReading: _continuousReading,
      currentChapter: _detail,
    );
    _chapterImageStarts
      ..clear()
      ..addAll(layout.chapterImageStarts);
    _chapterScrollStarts
      ..clear()
      ..addAll(layout.chapterScrollStarts);
    _cachedChainImageCount = layout.imageCount;
    _scrollItems = layout.items;
    _rebuildSpreads();
  }

  /// 清理被裁剪章节关联的缓存状态。
  void _discardPrunedChapters(List<ChapterDetail> prunedChapters) {
    for (final chapter in prunedChapters) {
      _commentCache.remove(chapter.uuid);
      _commentTotalCache.remove(chapter.uuid);
      _pairingRestarts.remove(chapter.uuid);
      _customSpreadPairs.remove(chapter.uuid);
      final retryPrefix = '${chapter.uuid}:';
      _imageReloadVersions.removeWhere((k, _) => k.startsWith(retryPrefix));
      _imageRetryCounts.removeWhere((k, _) => k.startsWith(retryPrefix));
      _imageRetryTokens.removeWhere((k, _) => k.startsWith(retryPrefix));
      for (final source in chapter.contents) {
        _imageNaturalSizes.remove(source);
        _failedImageSources.remove(source);
      }
    }
  }

  /// 滚动/翻页列表此刻能否安全执行链首裁剪：没有拖动、惯性、翻页动画，也没有在拖进度条。
  bool get _canRebuildScrollList {
    if (_isDraggingSlider) return false;
    if (_isPageMode) {
      final pageScrolling =
          _pageController.hasClients &&
          _pageController.position.isScrollingNotifier.value;
      return !_pageTurnInteracting &&
          !_volumeKeyRapidTurning &&
          _programmaticTargetPageItem == null &&
          !pageScrolling;
    }
    return _scrollingPosition == null;
  }

  /// 翻页模式链首裁剪后原位修正 [PageController] 偏移，避免销毁并重建 [PageView]
  /// 引发跨章首屏跳动与图片重新淡入闪烁。
  ///
  /// 仅当目标像素落在当前可滚动范围内（链首裁剪时新索引恒小于旧索引，天然满足）时生效；
  /// 配合 `PageView.builder` 的稳定项 key 与 `findChildIndexCallback`，当前页及相邻页的
  /// Element 与图片纹理将被原位复用。
  bool _shiftPageControllerInPlace(int targetItem) {
    if (!_pageController.hasClients) return false;
    final position = _pageController.position;
    if (!position.hasViewportDimension || !position.hasContentDimensions) {
      return false;
    }
    final viewport = position.viewportDimension;
    if (viewport <= 0) return false;
    final targetPixels =
        targetItem * viewport * _pageController.viewportFraction;
    if (targetPixels < position.minScrollExtent ||
        targetPixels > position.maxScrollExtent) {
      return false;
    }
    _suppressingPageShiftNotification = true;
    try {
      _pageController.jumpToPage(targetItem);
    } finally {
      _suppressingPageShiftNotification = false;
    }
    return true;
  }

  /// 按「前1后1」窗口裁剪连续阅读链，限制长会话内存与列表规模。
  /// 返回是否实际裁剪。调用方负责随后 setState。
  ///
  /// 链尾裁剪不改变任何现存 item 的索引，随时可做。链首裁剪会让索引整体前移，
  /// 仅在 [_canRebuildScrollList] 时执行；滚动或翻页动画途中改为登记
  /// [_chainPrunePending]，等列表停稳后由 [_flushPendingChainPrune] 补做。
  bool _pruneChainWindow({String? preserveTailUuid}) {
    if (!_continuousReading || _chain.isEmpty) return false;

    var maxKeepIndex = _chainIndex + _ReaderPageState._maxChainChaptersAhead;
    if (preserveTailUuid != null) {
      final preservedIdx = _chain.lastIndexWhere(
        (c) => c.uuid == preserveTailUuid,
      );
      if (preservedIdx > maxKeepIndex) {
        maxKeepIndex = preservedIdx;
      }
    }
    final aheadRemoveCount = _chain.length - 1 - maxKeepIndex;
    final behindRemoveCount =
        _chainIndex - _ReaderPageState._maxChainChaptersBehind;
    final pruneBehind = behindRemoveCount > 0 && _canRebuildScrollList;
    if (behindRemoveCount > 0 && !pruneBehind) _chainPrunePending = true;
    if (aheadRemoveCount <= 0 && !pruneBehind) return false;

    // 改动链结构前固定视口锚点与「当前章起始 item 索引」，重建后按两者差值
    // 还原。差值不能换成「被删掉的 item 数」：链首的 header/prevHead 会被新
    // 链首的同类占位项替换（数量不变），按删除数折算会多减一项，还原位置整整
    // 偏移一个 item 的高度。
    final viewportAnchor = pruneBehind && !_isPageMode
        ? _captureLeadingScrollAnchor()
        : null;
    final anchorBase = pruneBehind ? _currentChapterScrollStart() : 0;

    final prunedChapters = <ChapterDetail>[];
    if (aheadRemoveCount > 0) {
      prunedChapters.addAll(_chain.sublist(_chain.length - aheadRemoveCount));
      _chain.removeRange(_chain.length - aheadRemoveCount, _chain.length);
    }
    if (pruneBehind) {
      prunedChapters.addAll(_chain.sublist(0, behindRemoveCount));
      _chain.removeRange(0, behindRemoveCount);
      _chainIndex -= behindRemoveCount;
    }

    _discardPrunedChapters(prunedChapters);
    _rebuildChainStructure();

    // 仅头部裁剪会移动当前项索引，需要对齐阅读控件位置。
    // 只裁链尾时保持现有滚动/翻页位置。
    if (!pruneBehind) return true;

    final page = _currentPage.clamp(
      1,
      _detail?.contents.isNotEmpty == true ? _detail!.contents.length : 1,
    );
    if (_isPageMode) {
      final initialItem = _currentPageItemIndex;
      if (!_shiftPageControllerInPlace(initialItem)) {
        final oldController = _pageController;
        _pageController = PageController(initialPage: initialItem);
        _bumpScrollWidgetVersion();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          oldController.dispose();
        });
      }
    } else if (_chain.isNotEmpty) {
      if (viewportAnchor != null) {
        final shift = _currentChapterScrollStart() - anchorBase;
        final maxIndex = _scrollItems.isEmpty ? 0 : _scrollItems.length - 1;
        _scrollModeInitialIndex = (viewportAnchor.index + shift).clamp(
          0,
          maxIndex,
        );
        _scrollModeInitialAlignment = viewportAnchor.alignment;
      } else {
        _scrollModeInitialIndex = _scrollItemIndexFor(
          chainIndex: _chainIndex,
          page: page,
        );
        _scrollModeInitialAlignment = 0.0;
      }
      _bumpScrollWidgetVersion();
      // 列表重建会打断自动滚动，裁剪后按需恢复。
      if (_autoScrollEnabled) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _autoScrollEnabled && !_isPageMode) {
            _restartAutoScroll();
          }
        });
      }
    }
    return true;
  }

  /// 列表静止后补做被推迟的链首裁剪。
  ///
  /// 不在通知回调里直接裁剪，而是排到本帧结束后：
  /// - `ScrollEndNotification` 可能在布局阶段派发（越界回弹收敛时），此刻
  ///   setState 会撞上「build 期间 markNeedsBuild」；
  /// - 抬手与最后一次位移可能同批到达，通知派发时 item 位置快照还停留在上
  ///   一帧，按它还原锚点会差出这段位移。等本帧布局与位置上报都结束再裁剪，
  ///   锚点即真实当前位置。
  void _flushPendingChainPrune() {
    if (!_chainPrunePending) return;
    // addPostFrameCallback 自身不会调度新帧，静止时可能一直没有下一帧。
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_chainPrunePending || !_canRebuildScrollList) return;
      _chainPrunePending = false;
      if (_pruneChainWindow()) _setState(() {});
    });
  }

  /// 视口中最靠近起始侧的可见项（leadingEdge 最小）。
  ({int index, double alignment})? _captureLeadingScrollAnchor() {
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return null;

    ItemPosition? leadingPosition;
    for (final position in positions) {
      if (leadingPosition == null ||
          position.itemLeadingEdge < leadingPosition.itemLeadingEdge) {
        leadingPosition = position;
      }
    }
    if (leadingPosition == null) return null;
    return (
      index: leadingPosition.index,
      alignment: leadingPosition.itemLeadingEdge,
    );
  }

  /// 当前章第一张图在滚动 item 列表中的索引（结构未建时先建）。
  ///
  /// 链首/链尾增删章前后各取一次，两者之差就是现存 item 的真实索引位移——
  /// 它天然排除了「链首占位项被替换而非删除」这类结构差异。
  int _currentChapterScrollStart() {
    if (_chapterScrollStarts.isEmpty) {
      _rebuildChainStructure();
    }
    if (_chapterScrollStarts.isEmpty) return 0;
    return _chapterScrollStarts[_chainIndex.clamp(
      0,
      _chapterScrollStarts.length - 1,
    )];
  }

  /// 显式切换章节统一入口（底栏上一话/下一话、章末过渡页/内嵌评论「下一话」、评论弹层「下一话」、阅读内目录选章）：
  /// - 同目标请求已在途时复用原请求并提示正在加载，绝不因连点自增 serial 互相取消并触发 210 限流；
  /// - 后台预取已在拉同一章时直接复用该在途 Future，完成后零网络切入；
  /// - 若目标话已在内存中就绪：翻页模式优先原位 0ms 跳入并核验落页，否则 0ms 直接提升为当前独立章；
  /// - 若目标话尚未入链（或 `uuid` 缺失/自环需从目录反查）：走与详情页目录点击完全一致的整章加载通道。
  void _goChapter(
    String? uuid, {
    ChapterDetail? fromChapter,
    bool isNext = false,
  }) {
    if (!mounted) return;
    _advancingToNextChainChapter = false;
    _programmaticTargetPageItem = null;
    _programmaticPageAnimating = false;
    _programmaticTurnSerial++;
    if (_showToolbar) {
      _setState(() => _showToolbar = false);
      _systemUi.setToolbarVisible(false);
    }

    var trimmed = uuid?.trim() ?? '';
    final anchor = fromChapter ?? _detail;
    if (isNext && anchor != null && trimmed == anchor.uuid) {
      // 防御接口/缓存自环脏数据：next 指向自身时视为缺失，改走目录反查。
      trimmed = '';
    }
    if (trimmed.isEmpty) {
      if (!isNext || anchor == null) return;
      unawaited(_resolveAndGoNextChapter(anchor));
      return;
    }

    final existingIdx = _chain.indexWhere(
      (c) => c.uuid == trimmed && c.contents.isNotEmpty,
    );
    if (existingIdx >= 0 && _chain[existingIdx].uuid != _currentUuid) {
      if (_continuousReading &&
          _isPageMode &&
          _jumpToChainedChapterStart(existingIdx)) {
        return;
      }
      _promoteLoadedChapter(_chain[existingIdx]);
      return;
    }

    // 同一目标章节已经在整章加载中：绝不重复打接口取消前一次请求。
    if (_switchingChapter && _loadingChapterTargetUuid == trimmed) {
      showToast(
        context,
        AppLocalizations.of(context)!.readerLoadingNextChapter,
      );
      return;
    }

    // 同一目标章节已在后台预取中：复用该在途 Future，避免并发双发撞 210 限流。
    final inFlightAppend = _nextChainAppendFuture;
    if (inFlightAppend != null && _nextChainAppendTargetUuid == trimmed) {
      _nextChainAppendNotifyOnError = true;
      unawaited(
        _joinInFlightNextChapterForTap(
          trimmed,
          inFlightAppend: inFlightAppend,
          fromChapter: anchor,
          isNext: isNext,
        ),
      );
      return;
    }

    unawaited(
      _loadChapter(
        targetUuid: trimmed,
        isNextSwitch: isNext,
        fromChapterForNextFallback: isNext ? anchor : null,
      ),
    );
  }

  /// 复用已在途的下一话预取 Future，成功入链即 0ms 切入；若因链变动未入链则回落整章加载。
  Future<void> _joinInFlightNextChapterForTap(
    String targetUuid, {
    required Future<bool> inFlightAppend,
    required ChapterDetail? fromChapter,
    required bool isNext,
  }) async {
    if (_switchingChapter && _loadingChapterTargetUuid == targetUuid) return;
    final serial = ++_loadChapterSerial;
    _loadingChapterTargetUuid = targetUuid;
    _setState(() => _switchingChapter = true);
    var appended = false;
    try {
      appended = await inFlightAppend;
    } finally {
      if (serial == _loadChapterSerial) {
        _loadingChapterTargetUuid = null;
        if (mounted && _switchingChapter) {
          _setState(() => _switchingChapter = false);
        }
      }
    }
    if (!mounted || serial != _loadChapterSerial) return;
    if (appended) {
      final idx = _chain.indexWhere(
        (c) => c.uuid == targetUuid && c.contents.isNotEmpty,
      );
      if (idx >= 0) {
        if (_continuousReading &&
            _isPageMode &&
            _jumpToChainedChapterStart(idx)) {
          return;
        }
        _promoteLoadedChapter(_chain[idx]);
        return;
      }
      // 极少数情况下链已被并发改写导致目标未保留在链内，回退整章直入。
      await _loadChapter(
        targetUuid: targetUuid,
        isNextSwitch: isNext,
        fromChapterForNextFallback: isNext ? fromChapter : null,
      );
    }
  }

  Future<void> _resolveAndGoNextChapter(ChapterDetail anchor) async {
    final resolveKey = 'resolve:${anchor.uuid}';
    if (_switchingChapter && _loadingChapterTargetUuid == resolveKey) {
      showToast(
        context,
        AppLocalizations.of(context)!.readerLoadingNextChapter,
      );
      return;
    }
    final serial = ++_loadChapterSerial;
    _loadingChapterTargetUuid = resolveKey;
    _setState(() => _switchingChapter = true);
    String? resolved;
    try {
      resolved = await _resolveNextChapterUuidForTap(anchor);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.resolve_next_chapter',
        ),
      );
    } finally {
      if (serial == _loadChapterSerial &&
          _loadingChapterTargetUuid == resolveKey) {
        _loadingChapterTargetUuid = null;
      }
    }
    if (!mounted || serial != _loadChapterSerial) return;
    if (resolved == null || resolved.isEmpty) {
      _setState(() => _switchingChapter = false);
      showToast(
        context,
        AppLocalizations.of(context)!.readerAlreadyLastChapter,
      );
      return;
    }
    final existingIdx = _chain.indexWhere(
      (c) => c.uuid == resolved && c.contents.isNotEmpty,
    );
    if (existingIdx >= 0 && _chain[existingIdx].uuid != _currentUuid) {
      _setState(() => _switchingChapter = false);
      if (_continuousReading &&
          _isPageMode &&
          _jumpToChainedChapterStart(existingIdx)) {
        return;
      }
      _promoteLoadedChapter(_chain[existingIdx]);
      return;
    }
    await _loadChapter(
      targetUuid: resolved,
      isNextSwitch: true,
      fromChapterForNextFallback: anchor,
    );
  }

  /// 从上游限流报错（如 `Expected available in 8 seconds.`）推导后台预取退避时长。
  Duration _nextChainPrefetchBackoff(Object error) {
    final text = NetworkError.message(error);
    final match = RegExp(
      r'Expected available in\s+(\d+)\s+seconds?',
      caseSensitive: false,
    ).firstMatch(text);
    if (match != null) {
      final seconds = int.tryParse(match.group(1) ?? '');
      if (seconds != null && seconds > 0) {
        return Duration(seconds: seconds.clamp(1, 30));
      }
    }
    return const Duration(seconds: 5);
  }

  /// 连续阅读：在链尾追加下一话。返回是否成功追加目标章节。
  ///
  /// - [userInitiated] 为 false（默认，后台预加载）时：遵守限流/失败退避窗口，
  ///   失败仅记录日志、不打扰正在看当前章的用户弹出红框报错；
  /// - [userInitiated] 为 true（用户主动翻页/滑到底/点下一话）时：忽略后台退避
  ///   立即请求（若同目标请求已在途则复用并升级错误提示），失败向用户展示原因，
  ///   同时保持当前位置不变，等限流结束后再次点击即可正常进入。
  Future<bool> _appendNextChapterToChain({bool userInitiated = false}) async {
    if (_chain.isEmpty) return false;
    final lastChapter = _chain.last;
    final nextUuid = lastChapter.next;
    if (nextUuid == null) return false;

    final inFlight = _nextChainAppendFuture;
    if (inFlight != null && _nextChainAppendTargetUuid == nextUuid) {
      if (userInitiated) _nextChainAppendNotifyOnError = true;
      return inFlight;
    }
    if (_loadingNextChainChapter) {
      // 无在途 Future 但锁仍为 true（说明是上次追加的帧末解锁尚未执行）：
      // 用户主动操作时立即释放残留锁，防止偶发卡死。
      if (userInitiated && _nextChainAppendFuture == null) {
        _loadingNextChainChapter = false;
      } else {
        return false;
      }
    }

    if (!userInitiated &&
        _nextChainPrefetchCooldownUuid == nextUuid &&
        _nextChainPrefetchCooldownUntil != null &&
        DateTime.now().isBefore(_nextChainPrefetchCooldownUntil!)) {
      return false;
    }

    _loadingNextChainChapter = true;
    _nextChainAppendTargetUuid = nextUuid;
    _nextChainAppendNotifyOnError = userInitiated;
    final future = _runAppendNextChapter(
      lastChapterUuid: lastChapter.uuid,
      nextUuid: nextUuid,
    );
    _nextChainAppendFuture = future;
    return future;
  }

  Future<bool> _runAppendNextChapter({
    required String lastChapterUuid,
    required String nextUuid,
  }) async {
    var scheduledReset = false;
    try {
      final next =
          (await _downloads.getDownloadedChapterDetail(
            widget.pathWord,
            nextUuid,
          )) ??
          await _api.manga.getChapterDetail(widget.pathWord, nextUuid);
      if (next.contents.isEmpty) {
        throw StateError('Chapter has no readable pages');
      }
      if (!mounted) return false;
      // 等待期间章节链可能已被整章切换或变更，链尾对不上时放弃本次追加。
      if (_chain.isEmpty || _chain.last.uuid != lastChapterUuid) {
        return false;
      }
      _nextChainPrefetchCooldownUuid = null;
      _nextChainPrefetchCooldownUntil = null;
      _setState(() {
        _chain.add(next);
        // 不在这里解除加载锁：见 _scheduleChainLoadingReset。
        _rebuildChainStructure();
        // 链尾增长：登记新章图片归属（供阅读统计埋点反查）
        _registerChapterStatsUrls(next);
        // 链尾增长后按「前1后1」窗口裁剪，但保护刚拼入的新章不被同帧误删。
        _pruneChainWindow(preserveTailUuid: next.uuid);
      });
      // 若追加章节来自旧缓存或离线记录且缺少 next/prev，后台自动从目录补全。
      if (next.next == null || next.prev == null) {
        unawaited(_hydrateChapterNavigation(next));
      }
      // 追加后立即预加载该话评论，使分隔区评论按钮能显示数量
      if (_user.commentPreload) unawaited(_preloadComments(chapter: next));
      unawaited(_syncSrChapterIndices());
      // 若当前未处于翻页交互，顺手把新拼入章节的首图预热进图片缓存，减少跨章首帧等待。
      if (!_pageTurnInteracting && _chain.isNotEmpty) {
        final preloadRange = _isPageMode && _lastSpreadActive ? 4 : 2;
        _preloadChainImages(
          _chainIndex.clamp(0, _chain.length - 1),
          (_currentPage - 1).clamp(0, _chain[_chainIndex].contents.length - 1),
          range: preloadRange,
        );
      }
      scheduledReset = true;
      _scheduleChainLoadingReset(isPrev: false);
      return true;
    } catch (e, stack) {
      final notifyOnError = _nextChainAppendNotifyOnError;
      _nextChainPrefetchCooldownUuid = nextUuid;
      _nextChainPrefetchCooldownUntil = DateTime.now().add(
        _nextChainPrefetchBackoff(e),
      );
      // 追加失败保持链不变，用户可手动重试（再次翻页/点下一话会立即触发）。
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.chain.append',
        ),
      );
      if (mounted && notifyOnError) {
        final l10n = AppLocalizations.of(context)!;
        showToast(
          context,
          l10n.readerChainChapterFailedDetail(
            NetworkError.message(e, l10n: l10n),
          ),
          isError: true,
        );
      }
      return false;
    } finally {
      if (_nextChainAppendTargetUuid == nextUuid) {
        _nextChainAppendFuture = null;
        _nextChainAppendTargetUuid = null;
        _nextChainAppendNotifyOnError = false;
      }
      if (!scheduledReset) {
        _loadingNextChainChapter = false;
      }
    }
  }

  /// 连续阅读：在链首插入上一话。滚动模式头部触发区上滑 / 翻页模式链首回翻
  /// 需要拼接上一话时调用。返回是否成功拼接（链首即所取上一话）。
  /// 拼接会移动列表头部索引：滚动模式按视口锚点还原位置，翻页模式重建
  /// PageController 指向原内容，用户所在画面保持不动。
  Future<bool> _prependPrevChapterToChain() async {
    if (_loadingPrevChainChapter || _chain.isEmpty) return false;
    final firstChapter = _chain.first;
    final prevUuid = firstChapter.prev;
    if (prevUuid == null) return false;
    _setState(() {
      // 立即反馈：触发区切换为「正在加载上一话…」，避免取数期间无任何提示。
      _loadingPrevChainChapter = true;
    });
    try {
      final prev =
          (await _downloads.getDownloadedChapterDetail(
            widget.pathWord,
            prevUuid,
          )) ??
          await _api.manga.getChapterDetail(widget.pathWord, prevUuid);
      if (prev.contents.isEmpty) {
        throw StateError('Chapter has no readable pages');
      }
      if (!mounted) return false;
      // 等待期间链首可能已被裁剪/切换，章节对不上时放弃本次拼接。
      if (_chain.isEmpty || _chain.first.uuid != firstChapter.uuid) {
        _loadingPrevChainChapter = false;
        _setState(() {});
        return false;
      }
      // 改动链结构前记录视口锚点与当前章起始索引，重建后按差值还原。
      final viewportAnchor = !_isPageMode
          ? _captureLeadingScrollAnchor()
          : null;
      final startBounds = _currentChapterScrollStart();
      _setState(() {
        _chain.insert(0, prev);
        _chainIndex += 1;
        // 不在这里解除加载锁：见 _schedulePrevChainLoadingReset。
        _rebuildChainStructure();
        // 链首增长：登记新章图片归属（供阅读统计埋点反查）
        _registerChapterStatsUrls(prev);
      });
      if (_isPageMode) {
        final initialItem = _currentPageItemIndex;
        final oldController = _pageController;
        _pageController = PageController(initialPage: initialItem);
        _bumpScrollWidgetVersion();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          oldController.dispose();
        });
      } else if (_chain.isNotEmpty) {
        final shift = _chapterScrollStarts[_chainIndex] - startBounds;
        if (viewportAnchor != null) {
          final maxIndex = _scrollItems.isEmpty ? 0 : _scrollItems.length - 1;
          _scrollModeInitialIndex = (viewportAnchor.index + shift).clamp(
            0,
            maxIndex,
          );
          _scrollModeInitialAlignment = viewportAnchor.alignment;
        } else {
          _scrollModeInitialIndex = _scrollItemIndexFor(
            chainIndex: _chainIndex,
            page: _currentPage,
          );
          _scrollModeInitialAlignment = 0.0;
        }
        _bumpScrollWidgetVersion();
      }
      // 拼接后预加载该话评论，使分隔区评论按钮能显示数量
      if (_user.commentPreload) unawaited(_preloadComments(chapter: prev));
      unawaited(_syncSrChapterIndices());
      _scheduleChainLoadingReset(isPrev: true);
      return true;
    } catch (e, stack) {
      _loadingPrevChainChapter = false;
      if (mounted) _setState(() {});
      // 拼接失败保持链不变：滚动模式可继续上滑重试；翻页模式由调用方降级整章跳转。
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.chain.prepend',
        ),
      );
      return false;
    }
  }

  /// 拼接成功后，延迟到「替换阅读列表的那一帧」结束再解除加载锁。
  void _scheduleChainLoadingReset({required bool isPrev}) {
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (isPrev) {
        if (_loadingPrevChainChapter) {
          _setState(() => _loadingPrevChainChapter = false);
        }
      } else if (_loadingNextChainChapter) {
        _setState(() => _loadingNextChainChapter = false);
      }
    });
  }

  /// 翻页模式：停在链首话第一页且链首之上还有上一话时，拼接上一话。
  ///
  /// PageView 在索引 0 之前没有页面，原生拖动回翻在物理上无页可去；点按
  /// 翻页走 [_prevPage] 的「拼接 + 跳页」路径才有响应。把上一话拼进链后，
  /// 索引 0 之前就有真实页面，拖动即可直接回翻到上一话末页。
  /// 按需触发、不做进页预取（章节详情请求数与不拼接时一致）：
  /// - 翻页回到链首话第一页：onPageChanged 触发（对上一话取数与点按路径相同）；
  /// - 在第一页直接回翻拖动：PageView 的 OverscrollNotification（overscroll < 0）
  ///   触发，见 _buildPageMode 的通知处理。
  void _maybePrependPrevForPageMode() {
    if (!_isPageMode || !_continuousReading) return;
    if (_loading || _loadingPrevChainChapter) return;
    if (_chain.isEmpty || _chain.first.prev == null) return;
    // 仅当活动章节就是链首且停在第一页时，索引 0 之前才没有已拼接内容。
    if (_chainIndex != 0 || _currentPage != 1) return;
    unawaited(_prependPrevChapterToChain());
  }

  /// 根据全局图片位置更新当前所在章节，用于导航栏显示与历史记录。
  /// 返回章节是否发生变化（需要刷新评论缓存等）。
  ///
  /// 窗口裁剪的时机由阅读模式决定，不在此处统一处理：
  /// - 翻页模式登记待裁剪并在停稳后原位修正 PageController，不在翻页动画途中
  ///   强拆重建 PageView；
  /// - 滚动模式由 `_onItemPositionsChangedContinuous` 在同一帧内裁剪——延后
  ///   一帧会让视口锚点落后一帧的位移，还原时反而跳一下。
  bool _syncActiveChapterFromGlobal(int chapterIndex) {
    if (chapterIndex < 0 || chapterIndex >= _chain.length) return false;
    if (chapterIndex == _chainIndex) return false;
    final newDetail = _chain[chapterIndex];
    _chainIndex = chapterIndex;
    _detail = newDetail;
    _currentUuid = newDetail.uuid;
    unawaited(
      _srQueue.diskCache.touchChapter(
        widget.pathWord,
        newDetail.uuid,
        chapterName: newDetail.name,
        totalPages: newDetail.contents.length,
      ),
    );
    unawaited(_enqueueAutoChainChapters());
    if (newDetail.next == null || newDetail.prev == null) {
      unawaited(_hydrateChapterNavigation(newDetail));
    }
    if (_isPageMode) {
      _chainPrunePending = true;
      if (_canRebuildScrollList) {
        _flushPendingChainPrune();
      }
    }
    return true;
  }
}
