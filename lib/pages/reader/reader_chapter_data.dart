part of '../reader_page.dart';

extension _ReaderChapterData on _ReaderPageState {
  Future<dynamic> _handleVolumeMethod(MethodCall call) async {
    if (call.method == 'volumeKeyUp') {
      _endVolumeKeyRapidTurn();
      return;
    }
    if (call.method != 'volumeUp' && call.method != 'volumeDown') return;
    if (!_user.readerVolumeKey || !_isPageMode || _detail == null) return;
    final args = call.arguments;
    final nativeRepeat = args is Map && args['repeat'] == true;
    final now = DateTime.now();
    final prev = _lastVolumeKeyEventAt;
    _lastVolumeKeyEventAt = now;
    final rapid =
        nativeRepeat ||
        (prev != null &&
            now.difference(prev) < _ReaderPageState._volumeRapidThreshold);
    if (rapid) {
      if (nativeRepeat && _volumeRepeatFramePending) {
        _scheduleVolumeRapidEndTimer();
        return;
      }
      _beginVolumeKeyRapidTurn();
      if (nativeRepeat) {
        _volumeRepeatFramePending = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _volumeRepeatFramePending = false;
        });
      }
    }
    if (call.method == 'volumeUp') {
      _durationTracker.markActivity();
      _prevPage(forceInstant: rapid, suppressBoundaryToast: nativeRepeat);
    } else {
      _durationTracker.markActivity();
      _nextPage(forceInstant: rapid, suppressBoundaryToast: nativeRepeat);
    }
  }

  void _updateVolumeIntercept() {
    final should = _isPageMode && _user.readerVolumeKey;
    if (!should) {
      _endVolumeKeyRapidTurn();
    }
    _volumeKeyLease?.setEnabled(should);
  }

  void _onUserSettingsChanged() {
    if (!mounted) return;
    if (!_user.readerAutoScrollEnabled && _autoScrollEnabled) {
      _setAutoScroll(false);
      // 已经开始的位移动画不会因取消下一段回调而停止。
      final position = _scrollingPosition;
      position?.jumpTo(position.pixels);
    } else {
      _setState(() {});
    }
    _updateVolumeIntercept();
    _syncReadingDurationTracker();
  }

  Future<void> _loadChapter({
    bool forceRefresh = false,
    String? targetUuid,
    bool isNextSwitch = false,
    ChapterDetail? fromChapterForNextFallback,
  }) async {
    if (forceRefresh && _refreshingChapter) return;
    final uuid = (targetUuid ?? _currentUuid).trim();
    if (uuid.isEmpty) return;
    final previousPage = _currentPage;
    final isChapterSwitch = !forceRefresh && _detail != null;
    final serial = ++_loadChapterSerial;
    _loadingChapterTargetUuid = uuid;
    _setState(() {
      if (forceRefresh) {
        _refreshingChapter = true;
      } else if (isChapterSwitch) {
        _switchingChapter = true;
      } else {
        _currentUuid = uuid;
        _loading = true;
        _loadError = null;
      }
      _scrollTailIndex = -1;
    });
    _syncReadingDurationTracker();
    try {
      // 进章前先并行解析已安装的 AI 模型（纯本地文件读取 <2ms），确保首帧即可识别超分状态不闪切；
      // 不在路由转场动画期间抢跑拉起原生 Vulkan 计算设备，避免与 Flutter Impeller 争抢驱动锁。
      final aiModelFuture = _refreshActiveAiSrModel();
      ChapterDetail detail;
      try {
        detail =
            (forceRefresh
                ? null
                : await _downloads.getDownloadedChapterDetail(
                    widget.pathWord,
                    uuid,
                  )) ??
            await _api.manga.getChapterDetail(
              widget.pathWord,
              uuid,
              forceRefresh: forceRefresh,
            );
        if (detail.contents.isEmpty) {
          throw StateError('Chapter has no readable pages');
        }
      } catch (primaryError) {
        // 若缓存/接口给出的 next UUID 已失效（如服务端重传换了 UUID 导致 404/空页），
        // 立刻回查目录拿到最新下一话 UUID 补试一次，与退回目录页点击效果完全一致。
        if (!isNextSwitch ||
            fromChapterForNextFallback == null ||
            !_isPotentiallyStaleChapterUuidError(primaryError)) {
          rethrow;
        }
        final fallbackUuid = await _resolveNextChapterUuidForTap(
          fromChapterForNextFallback,
          excludeUuid: uuid,
        );
        if (fallbackUuid == null ||
            fallbackUuid.isEmpty ||
            fallbackUuid == uuid ||
            !mounted ||
            serial != _loadChapterSerial) {
          rethrow;
        }
        _loadingChapterTargetUuid = fallbackUuid;
        detail =
            (await _downloads.getDownloadedChapterDetail(
              widget.pathWord,
              fallbackUuid,
            )) ??
            await _api.manga.getChapterDetail(widget.pathWord, fallbackUuid);
        if (detail.contents.isEmpty) {
          throw StateError('Chapter has no readable pages');
        }
      }
      await aiModelFuture;
      if (!mounted || serial != _loadChapterSerial) return;
      // 首帧前同步扫描本地磁盘超分索引（纯目录列举 <3ms），避免首帧先挂原图再立刻闪切重挂。
      if (_activeSrProfile != null || _user.reader.srReuseAnyProfile) {
        await _srQueue.diskCache.loadChapterAllProfiles(
          widget.pathWord,
          detail.uuid,
        );
        if (!mounted || serial != _loadChapterSerial) return;
      }
      // 首次加载且有 initialPage 参数时跳到指定页
      final startPage = forceRefresh
          ? previousPage.clamp(1, detail.contents.length)
          : (_isFirstLoad && widget.initialPage > 1
                ? widget.initialPage.clamp(1, detail.contents.length)
                : 1);
      _isFirstLoad = false;
      if (_currentUuid != detail.uuid) {
        _clearCommentCache();
      }
      _setState(() {
        _currentUuid = detail.uuid;
        _detail = detail;
        _loading = false;
        _switchingChapter = false;
        _loadError = null;
        _refreshingChapter = false;
        _currentPage = startPage;
        _activeChapterEndUuid = null;
        _imageReloadVersions.clear();
        _imageRetryCounts.clear();
        _imageRetryTokens.clear();
        _imageNaturalSizes.clear();
        _resolvingImageSizes.clear();
        _cachedTypicalAspectRatio = null;
        _typicalAspectRatioDirty = true;
        _failedImageSources.clear();
        _mountedOriginalPageKeys.clear();
        // 重置连续阅读链：首项即当前章节。
        _chain
          ..clear()
          ..add(detail);
        _chainIndex = 0;
        _loadingNextChainChapter = false;
        _loadingPrevChainChapter = false;
        _nextChainAppendFuture = null;
        _nextChainAppendTargetUuid = null;
        _nextChainAppendNotifyOnError = false;
        _nextChainPrefetchCooldownUuid = null;
        _nextChainPrefetchCooldownUntil = null;
        _advancingToNextChainChapter = false;
        // 整章重置：丢弃上一章遗留的滚动状态与待裁剪登记。
        _chainPrunePending = false;
        _rebuildChainStructure();
        _scrollModeInitialIndex = _scrollItemIndexFor(
          chainIndex: 0,
          page: startPage,
        );
        _scrollModeInitialAlignment = 0.0;
        _bumpScrollWidgetVersion();
      });
      _syncReadingDurationTracker();
      if (_isPageMode) {
        final oldController = _pageController;
        final rawGlobal = _chainChapterStart(_chainIndex) + (startPage - 1);
        final initialItem = pageItemIndexForGlobalPage(_pageItems, rawGlobal);
        _programmaticTargetPageItem = null;
        _programmaticTurnSerial++;
        _pageController = PageController(initialPage: initialItem);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          oldController.dispose();
        });
      }
      _autoAdvancingChapter = false;
      _saveReadingHistory();
      unawaited(_syncSrChapterIndices());
      unawaited(_enqueueAutoChainChapters());
      unawaited(_preloadComments());
      // 提前读取漫画名/标签/作者/来源，供可见页与时长统计埋点复用。
      unawaited(_comicMetaFromCache());
      // 若当前章缺少下一话/上一话指针（如旧缓存或当时作为最新话离线下载），
      // 先从详情页目录缓存/会话目录/本地离线目录即时补全，再按需静默向远端校准。
      if (!forceRefresh && (detail.next == null || detail.prev == null)) {
        unawaited(_hydrateChapterNavigation(detail));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _evaluateVisibleComicPagesForStats();
        _preloadImages(startPage - 1, range: _activeSrProfile != null ? 1 : 2);
        // Chapter switches interrupt auto-scroll; resume after rebuild if enabled.
        // Wait for first images to load before resuming to avoid scrolling blanks.
        if (_autoScrollEnabled && !_isPageMode) {
          final gen = ++_autoScrollGeneration;
          Future.delayed(const Duration(seconds: 3), () {
            if (gen != _autoScrollGeneration) return;
            if (mounted && _autoScrollEnabled && !_isPageMode) {
              _continueAutoScroll();
            }
          });
        }
      });
      if (forceRefresh && mounted) {
        showToast(
          context,
          AppLocalizations.of(context)!.readerImageLinksRefreshed,
        );
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.load_chapter',
        ),
      );
      if (!mounted || serial != _loadChapterSerial) return;
      _autoAdvancingChapter = false;
      final l10n = AppLocalizations.of(context)!;
      final message = NetworkError.message(e, l10n: l10n);
      _setState(() {
        if (forceRefresh) {
          _refreshingChapter = false;
        } else if (isChapterSwitch) {
          _switchingChapter = false;
        } else {
          _loading = false;
          _loadError = message;
        }
      });
      _syncReadingDurationTracker();
      if (forceRefresh) {
        showToast(context, l10n.refreshFailedWithError(message), isError: true);
      } else if (isChapterSwitch) {
        showToast(
          context,
          l10n.readerChainChapterFailedDetail(message),
          isError: true,
        );
      }
    } finally {
      if (serial == _loadChapterSerial) {
        _loadingChapterTargetUuid = null;
        if (mounted &&
            (_switchingChapter || (forceRefresh && _refreshingChapter))) {
          _setState(() {
            _switchingChapter = false;
            if (forceRefresh) _refreshingChapter = false;
          });
        }
      }
    }
  }

  bool _isPotentiallyStaleChapterUuidError(Object error) {
    if (error is StateError) return true;
    final status = NetworkError.statusCodeOf(error);
    return status == 404 || status == 410;
  }

  /// 将已在内存中加载完毕的章节直接提升为当前独立阅读章（0ms 零网络请求，等价于从详情页目录直入该章第 1 页）。
  void _promoteLoadedChapter(ChapterDetail detail) {
    if (!mounted || detail.contents.isEmpty) return;
    ++_loadChapterSerial;
    _loadingChapterTargetUuid = null;
    if (_currentUuid != detail.uuid) {
      _clearCommentCache();
    }
    _setState(() {
      _currentUuid = detail.uuid;
      _detail = detail;
      _loading = false;
      _switchingChapter = false;
      _loadError = null;
      _refreshingChapter = false;
      _currentPage = 1;
      _activeChapterEndUuid = null;
      if (_showToolbar) {
        _showToolbar = false;
        _systemUi.setToolbarVisible(false);
      }
      _chain
        ..clear()
        ..add(detail);
      _chainIndex = 0;
      _loadingNextChainChapter = false;
      _loadingPrevChainChapter = false;
      _nextChainAppendFuture = null;
      _nextChainAppendTargetUuid = null;
      _nextChainAppendNotifyOnError = false;
      _advancingToNextChainChapter = false;
      _chainPrunePending = false;
      _scrollTailIndex = -1;
      _rebuildChainStructure();
      _scrollModeInitialIndex = _scrollItemIndexFor(chainIndex: 0, page: 1);
      _scrollModeInitialAlignment = 0.0;
      _bumpScrollWidgetVersion();
    });
    _syncReadingDurationTracker();
    if (_isPageMode) {
      final oldController = _pageController;
      final rawGlobal = _chainChapterStart(0);
      final initialItem = pageItemIndexForGlobalPage(_pageItems, rawGlobal);
      _programmaticTargetPageItem = null;
      _programmaticTurnSerial++;
      _pageController = PageController(initialPage: initialItem);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldController.dispose();
      });
    }
    _autoAdvancingChapter = false;
    _saveReadingHistory();
    unawaited(_syncSrChapterIndices());
    unawaited(_enqueueAutoChainChapters());
    unawaited(_preloadComments());
    if (detail.next == null || detail.prev == null) {
      unawaited(_hydrateChapterNavigation(detail));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _evaluateVisibleComicPagesForStats();
      _preloadImages(0, range: _activeSrProfile != null ? 1 : 2);
    });
  }

  Future<void> _refreshChapter() async {
    final detail = _detail;
    if (_loading || _refreshingChapter || detail == null) return;
    if (detail.isDownloaded) {
      showToast(
        context,
        AppLocalizations.of(context)!.readerLocalChapterNoRefresh,
      );
      return;
    }
    await _loadChapter(forceRefresh: true);
  }

  /// 在指定章节列表中定位 [chapterUuid] 的相邻上一话与下一话（过滤自环脏指针）。
  ({String? prev, String? next, int indexInList, int listLength})?
  _extractAdjacentFromList(List<Chapter> list, String chapterUuid) {
    final idx = list.indexWhere((c) => c.uuid == chapterUuid);
    if (idx < 0) return null;
    final current = list[idx];
    String? clean(String? value) {
      final trimmed = value?.trim();
      if (trimmed == null || trimmed.isEmpty || trimmed == chapterUuid) {
        return null;
      }
      return trimmed;
    }

    final prev =
        clean(current.prev) ?? (idx > 0 ? clean(list[idx - 1].uuid) : null);
    final next =
        clean(current.next) ??
        (idx + 1 < list.length ? clean(list[idx + 1].uuid) : null);
    return (prev: prev, next: next, indexInList: idx, listLength: list.length);
  }

  /// 从本地会话目录缓存、详情页磁盘缓存与本地离线章节清单查找 [chapterUuid] 的真实相邻话。
  Future<({String? prev, String? next})> _lookupAdjacentInLocalCatalog(
    String chapterUuid,
  ) async {
    String? resolvedPrev;
    String? resolvedNext;

    final preferredGroup =
        (_activeGroup != null && _activeGroup!.trim().isNotEmpty)
        ? _activeGroup!.trim()
        : (_cachedSelectedGroup?.trim().isNotEmpty == true
              ? _cachedSelectedGroup!.trim()
              : ReadingHistory.defaultGroup);

    // 1. 阅读器会话内目录弹层缓存（支持跨分页衔接）
    for (final entry in _tocSessionCache.pages.entries) {
      final hit = _extractAdjacentFromList(entry.value.list, chapterUuid);
      if (hit == null) continue;
      resolvedPrev ??= hit.prev;
      resolvedNext ??= hit.next;
      if (resolvedNext == null && hit.indexInList == hit.listLength - 1) {
        final sep = entry.key.lastIndexOf(':');
        if (sep > 0) {
          final group = entry.key.substring(0, sep);
          final page = int.tryParse(entry.key.substring(sep + 1));
          if (page != null) {
            final nextPage = _tocSessionCache.pages['$group:${page + 1}'];
            if (nextPage != null && nextPage.list.isNotEmpty) {
              resolvedNext = nextPage.list.first.uuid;
            }
          }
        }
      }
      if (resolvedPrev != null && resolvedNext != null) {
        return (prev: resolvedPrev, next: resolvedNext);
      }
    }

    // 2. 漫画详情页本地缓存（从详情页目录进入阅读器时已含最新章节页）
    try {
      final cached = await ComicDetailRepository(
        widget.pathWord,
      ).loadFromCache();
      if (cached != null && cached.chapters.isNotEmpty) {
        final cachedGroup = cached.selectedGroup.trim();
        if (cachedGroup.isEmpty ||
            cachedGroup == preferredGroup ||
            preferredGroup == ReadingHistory.defaultGroup) {
          final hit = _extractAdjacentFromList(cached.chapters, chapterUuid);
          if (hit != null) {
            resolvedPrev ??= hit.prev;
            resolvedNext ??= hit.next;
          }
        }
      }
    } catch (_) {}

    if (resolvedPrev != null && resolvedNext != null) {
      return (prev: resolvedPrev, next: resolvedNext);
    }

    // 3. 本地已下载章节列表（严格要求连续序号才补相邻话，避免跳读漏章）
    try {
      await _downloads.init();
      final downloaded = _downloads.downloadedChapters(widget.pathWord);
      final idx = downloaded.indexWhere((c) => c.chapterUuid == chapterUuid);
      if (idx >= 0) {
        final cur = downloaded[idx];
        bool isConsecutive(
          DownloadedChapterSummary earlier,
          DownloadedChapterSummary later,
        ) {
          if (earlier.chapterGroup != later.chapterGroup) return false;
          if (earlier.chapterOrder > 0 && later.chapterOrder > 0) {
            return later.chapterOrder == earlier.chapterOrder + 1;
          }
          return later.chapterIndex == earlier.chapterIndex + 1;
        }

        if (resolvedPrev == null &&
            idx > 0 &&
            isConsecutive(downloaded[idx - 1], cur)) {
          resolvedPrev = downloaded[idx - 1].chapterUuid;
        }
        if (resolvedNext == null &&
            idx + 1 < downloaded.length &&
            isConsecutive(cur, downloaded[idx + 1])) {
          resolvedNext = downloaded[idx + 1].chapterUuid;
        }
      }
    } catch (_) {}

    return (prev: resolvedPrev, next: resolvedNext);
  }

  /// 从远端章节目录分页接口按详情页同款逻辑查询 [target] 的相邻章节（含跨 100 话分页与多分组扫描）。
  Future<({String? prev, String? next})> _lookupAdjacentInRemoteCatalog(
    ChapterDetail target,
  ) async {
    final primaryGroup =
        (_activeGroup != null && _activeGroup!.trim().isNotEmpty)
        ? _activeGroup!.trim()
        : (_cachedSelectedGroup?.trim().isNotEmpty == true
              ? _cachedSelectedGroup!.trim()
              : ReadingHistory.defaultGroup);

    final candidateGroups = <String>{primaryGroup};
    final knownGroups = _tocSessionCache.comic?.groups?.keys;
    if (knownGroups != null) {
      candidateGroups.addAll(knownGroups);
    }
    try {
      final cached = await ComicDetailRepository(
        widget.pathWord,
      ).loadFromCache();
      final cachedGroups = cached?.comic.groups?.keys;
      if (cachedGroups != null) {
        candidateGroups.addAll(cachedGroups);
      }
      final cachedSelected = cached?.selectedGroup.trim() ?? '';
      if (cachedSelected.isNotEmpty) {
        candidateGroups.add(cachedSelected);
      }
    } catch (_) {}

    const pageSize = ReaderContentsSheet.pageSize;
    const maxExtraPagesToScan = 10;

    for (final group in candidateGroups) {
      final estimatedPage = target.index >= pageSize
          ? target.index ~/ pageSize
          : (_activeChapterListPage ?? 0);
      final candidatePages = <int>{
        if (estimatedPage >= 0) estimatedPage,
        if (_activeChapterListPage != null && _activeChapterListPage! >= 0)
          _activeChapterListPage!,
        0,
      };
      final visitedPages = <int>{};
      var totalCount = 0;

      Future<({String? prev, String? next})?> probePage(int page) async {
        if (!visitedPages.add(page)) return null;
        final res = await _api.manga.getChapterList(
          widget.pathWord,
          group: group,
          offset: page * pageSize,
        );
        if (res.total > totalCount) totalCount = res.total;
        if (res.list.isEmpty) return null;
        _tocSessionCache.pages['$group:$page'] = (
          list: res.list,
          total: res.total,
          fromDiskCache: false,
        );
        final hit = _extractAdjacentFromList(res.list, target.uuid);
        if (hit == null) return null;
        _activeGroup = group;
        _activeChapterListPage = page;
        var resolvedNext = hit.next;
        if (resolvedNext == null &&
            hit.indexInList == res.list.length - 1 &&
            (page + 1) * pageSize < res.total) {
          final nextPage = page + 1;
          final nextRes = await _api.manga.getChapterList(
            widget.pathWord,
            group: group,
            offset: nextPage * pageSize,
          );
          if (nextRes.list.isNotEmpty) {
            _tocSessionCache.pages['$group:$nextPage'] = (
              list: nextRes.list,
              total: nextRes.total,
              fromDiskCache: false,
            );
            resolvedNext = nextRes.list.first.uuid;
          }
        }
        return (prev: hit.prev, next: resolvedNext);
      }

      for (final page in candidatePages) {
        final matched = await probePage(page);
        if (matched != null) return matched;
      }

      if (totalCount > pageSize) {
        final totalPages = (totalCount / pageSize).ceil();
        var scannedExtra = 0;
        for (
          var page = 0;
          page < totalPages && scannedExtra < maxExtraPagesToScan;
          page++
        ) {
          if (visitedPages.contains(page)) continue;
          scannedExtra++;
          final matched = await probePage(page);
          if (matched != null) return matched;
        }
      }
    }
    return (prev: null, next: null);
  }

  /// 将补全的 `prev`/`next` 回写到当前活跃章节与连续阅读链，保持 `contents` 与离线状态不变。
  void _applyHydratedNavigation(
    String chapterUuid, {
    String? prev,
    String? next,
    bool replaceExistingNext = false,
  }) {
    if (!mounted) return;
    final cleanPrev =
        prev?.trim().isNotEmpty == true && prev!.trim() != chapterUuid
        ? prev.trim()
        : null;
    final cleanNext =
        next?.trim().isNotEmpty == true && next!.trim() != chapterUuid
        ? next.trim()
        : null;
    if (cleanPrev == null && cleanNext == null) return;

    var changed = false;
    ChapterDetail patch(ChapterDetail ch) {
      final mergedPrev = ch.prev ?? cleanPrev;
      final mergedNext = replaceExistingNext && cleanNext != null
          ? cleanNext
          : (ch.next ?? cleanNext);
      if (mergedPrev == ch.prev && mergedNext == ch.next) return ch;
      changed = true;
      return ch.copyWith(prev: mergedPrev, next: mergedNext);
    }

    ChapterDetail? nextDetail = _detail;
    if (nextDetail != null && nextDetail.uuid == chapterUuid) {
      nextDetail = patch(nextDetail);
    }
    final nextChain = <ChapterDetail>[
      for (final ch in _chain) ch.uuid == chapterUuid ? patch(ch) : ch,
    ];
    if (!changed) return;

    _setState(() {
      _detail = nextDetail;
      _chain
        ..clear()
        ..addAll(nextChain);
      _rebuildChainStructure();
    });

    // 若补齐的是当前链尾章节的 next，且用户已经处在章末或最后两页，立即触发下一话预取。
    if (_continuousReading &&
        !_switchingChapter &&
        _chain.isNotEmpty &&
        _chain.last.uuid == chapterUuid &&
        _chain.last.next != null &&
        !_loadingNextChainChapter) {
      final onChainTail = _chainIndex == _chain.length - 1;
      final nearEnd =
          _activeChapterEndUuid == chapterUuid ||
          _currentPage >= _chain.last.contents.length - 1;
      if (onChainTail && nearEnd) {
        unawaited(_appendNextChapterToChain());
      }
    }
  }

  /// 静默补全章节的 `prev`/`next` 导航指针：
  /// 1. 先查本地会话目录、详情页缓存与离线章节清单（0 网络、离线可用）；
  /// 2. 若仍缺少 `next` 且为在线章或真实落盘离线章，再静默请求最新单章元数据与章节目录核实。
  Future<void> _hydrateChapterNavigation(ChapterDetail target) async {
    final chapterUuid = target.uuid;
    var resolvedPrev = target.prev;
    var resolvedNext = target.next;

    final local = await _lookupAdjacentInLocalCatalog(chapterUuid);
    resolvedPrev ??= local.prev;
    resolvedNext ??= local.next;
    _applyHydratedNavigation(
      chapterUuid,
      prev: resolvedPrev,
      next: resolvedNext,
    );
    if (!mounted || resolvedNext != null) return;

    final allowRemoteCheck =
        !target.isDownloaded ||
        _downloads.isDownloaded(widget.pathWord, chapterUuid);
    if (!allowRemoteCheck) return;

    try {
      final fresh = await _api.manga.getChapterDetail(
        widget.pathWord,
        chapterUuid,
        forceRefresh: true,
      );
      resolvedPrev ??= fresh.prev;
      resolvedNext ??= fresh.next;
      _applyHydratedNavigation(
        chapterUuid,
        prev: resolvedPrev,
        next: resolvedNext,
      );
    } catch (_) {}

    if (!mounted || resolvedNext != null) return;

    try {
      final remote = await _lookupAdjacentInRemoteCatalog(target);
      resolvedPrev ??= remote.prev;
      resolvedNext ??= remote.next;
      _applyHydratedNavigation(
        chapterUuid,
        prev: resolvedPrev,
        next: resolvedNext,
      );
    } catch (_) {}
  }

  /// 用户主动点击「下一话」时的目录级即时解析兜底（与退回详情页目录点下一话同源）。
  ///
  /// 传入 [excludeUuid] 时跳过已失效的旧 UUID，强制从远端校准最新目录指向。
  Future<String?> _resolveNextChapterUuidForTap(
    ChapterDetail chapter, {
    String? excludeUuid,
  }) async {
    bool isAcceptable(String? candidate) {
      final trimmed = candidate?.trim();
      if (trimmed == null || trimmed.isEmpty) return false;
      if (trimmed == chapter.uuid) return false;
      if (excludeUuid != null && trimmed == excludeUuid) return false;
      return true;
    }

    if (isAcceptable(chapter.next)) {
      return chapter.next!.trim();
    }
    final local = await _lookupAdjacentInLocalCatalog(chapter.uuid);
    if (isAcceptable(local.next)) {
      _applyHydratedNavigation(
        chapter.uuid,
        prev: local.prev,
        next: local.next,
        replaceExistingNext: excludeUuid != null,
      );
      return local.next!.trim();
    }
    try {
      final fresh = await _api.manga.getChapterDetail(
        widget.pathWord,
        chapter.uuid,
        forceRefresh: true,
      );
      if (isAcceptable(fresh.next)) {
        _applyHydratedNavigation(
          chapter.uuid,
          prev: fresh.prev,
          next: fresh.next,
          replaceExistingNext: excludeUuid != null,
        );
        return fresh.next!.trim();
      }
    } catch (_) {}
    try {
      final remote = await _lookupAdjacentInRemoteCatalog(chapter);
      if (isAcceptable(remote.next)) {
        _applyHydratedNavigation(
          chapter.uuid,
          prev: remote.prev,
          next: remote.next,
          replaceExistingNext: excludeUuid != null,
        );
        return remote.next!.trim();
      }
    } catch (_) {}
    return null;
  }

  void _onBookmarksChanged() {
    if (mounted) _setState(() {});
  }

  Future<void> _toggleBookmark() async {
    final detail = _detail;
    if (detail == null) return;
    final l10n = AppLocalizations.of(context)!;
    // 快照点击时的阅读位置，避免等待期间翻页导致书签记错位置。
    final chapterUuid = _currentUuid;
    final chapterName = detail.name.isNotEmpty
        ? detail.name
        : widget.chapterName;
    final page = _currentPage;
    final meta = await _comicMetaFromCache();
    if (!mounted) return;
    final added = await _bookmarks.toggle(
      pathWord: widget.pathWord,
      comicName: widget.comicName?.isNotEmpty == true
          ? widget.comicName!
          : meta.comicName,
      cover: meta.cover,
      group: meta.group,
      chapterUuid: chapterUuid,
      chapterName: chapterName,
      page: page,
    );
    if (!mounted) return;
    showToast(context, added ? l10n.bookmarkAdded : l10n.bookmarkRemoved);
  }

  /// 从漫画详情本地缓存读取漫画名、封面、标签、作者与分组（纯缓存读取，无网络请求）。
  /// 缓存缺失或过期时依次回退到本地下载元数据、本地题材索引与书签分组元数据，确保离线与直入场景也能完整填充 [_statsComicMetaByPath]。
  Future<({String comicName, String cover, String group, List<String> tags})>
  _comicMetaFromCache() async {
    final fallbackGroup = _activeGroup?.trim() ?? '';
    String resolvedName = '';
    String resolvedCover = '';
    String resolvedGroup = fallbackGroup;
    var tags = const <String>[];
    var authors = const <String>[];
    var hasLocalDownload = false;
    try {
      final data = await ComicDetailRepository(widget.pathWord).loadFromCache();
      final comic = data?.comic;
      final cachedGroup = data?.selectedGroup.trim() ?? '';
      if (cachedGroup.isNotEmpty) _cachedSelectedGroup = cachedGroup;
      if (resolvedGroup.isEmpty && cachedGroup.isNotEmpty) {
        resolvedGroup = cachedGroup;
      }
      final name = comic?.name.trim() ?? '';
      if (name.isNotEmpty) {
        resolvedName = name;
        _cachedComicName = name;
      }
      final cover = comic?.cover.trim() ?? '';
      if (cover.isNotEmpty) {
        resolvedCover = cover;
      }
      if (comic != null) {
        tags = comic.themes
            .where((t) => t.name.trim().isNotEmpty)
            .map((t) => t.name.trim())
            .toList(growable: false);
        authors = comic.authors
            .where((a) => a.name.trim().isNotEmpty)
            .map((a) => a.name.trim())
            .toList(growable: false);
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.comic_meta_from_cache',
        ),
      );
    }

    // 回退 1：本地已下载漫画元数据（补齐名称、封面、标签与作者）。
    if (resolvedCover.isEmpty ||
        resolvedName.isEmpty ||
        tags.isEmpty ||
        authors.isEmpty) {
      try {
        final local = _downloads.getLocalComicInfo(widget.pathWord);
        if (local != null) {
          hasLocalDownload = true;
          if (resolvedName.isEmpty && local.comic.name.trim().isNotEmpty) {
            resolvedName = local.comic.name.trim();
            _cachedComicName = resolvedName;
          }
          if (tags.isEmpty && local.comic.themes.isNotEmpty) {
            tags = local.comic.themes
                .where((t) => t.name.trim().isNotEmpty)
                .map((t) => t.name.trim())
                .toList(growable: false);
          }
          if (authors.isEmpty && local.comic.authors.isNotEmpty) {
            authors = local.comic.authors
                .where((a) => a.name.trim().isNotEmpty)
                .map((a) => a.name.trim())
                .toList(growable: false);
          }
          if (resolvedCover.isEmpty) {
            final localCoverPath = local.coverPath?.trim() ?? '';
            if (localCoverPath.isNotEmpty &&
                await File(localCoverPath).exists()) {
              resolvedCover = localCoverPath;
            } else if (local.comic.cover.trim().isNotEmpty) {
              resolvedCover = local.comic.cover.trim();
            }
          }
        }
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'reader.comic_meta_from_download',
          ),
        );
      }
    }

    // 回退 2：本地题材索引（30 天 TTL，不因 6h 详情缓存过期丢失标签）。
    if (tags.isEmpty) {
      final idx = ComicThemeIndex.instance;
      final indexed = <String>[];
      for (final themePw in idx.themesFor(widget.pathWord)) {
        final display = idx.displayNameForTheme(themePw);
        if (display != null && display.trim().isNotEmpty) {
          indexed.add(display.trim());
        }
      }
      if (indexed.isNotEmpty) {
        tags = List<String>.unmodifiable(indexed);
      }
    }

    // 回退 3：本地书签分组或传入的 widget.comicName。
    if (resolvedCover.isEmpty || resolvedName.isEmpty) {
      for (final group in _bookmarks.groups) {
        if (group.pathWord != widget.pathWord) continue;
        if (resolvedName.isEmpty && group.comicName.trim().isNotEmpty) {
          resolvedName = group.comicName.trim();
        }
        if (resolvedCover.isEmpty && group.cover.trim().isNotEmpty) {
          resolvedCover = group.cover.trim();
        }
        break;
      }
    }
    if (resolvedName.isEmpty &&
        (widget.comicName?.trim().isNotEmpty ?? false)) {
      resolvedName = widget.comicName!.trim();
    }

    final resolvedSource = _isPicaComic
        ? 'pica'
        : ((_detail?.isDownloaded == true || hasLocalDownload)
              ? 'local'
              : 'online');
    if (resolvedName.isNotEmpty || tags.isNotEmpty || authors.isNotEmpty) {
      final prev = _statsComicMetaByPath[widget.pathWord];
      _statsComicMetaByPath[widget.pathWord] = (
        name: resolvedName.isNotEmpty ? resolvedName : (prev?.name ?? ''),
        tags: tags.isNotEmpty ? tags : (prev?.tags ?? const []),
        authors: authors.isNotEmpty ? authors : (prev?.authors ?? const []),
        source: resolvedSource,
      );
    }

    return (
      comicName: resolvedName,
      cover: resolvedCover,
      group: resolvedGroup,
      tags: tags,
    );
  }

  void _saveReadingHistory() {
    // 书签等入口不传 group：回退到详情缓存中的选中分组，
    // 否则历史会写入默认键，详情页按分组读取时看不到更新。
    var group = _activeGroup;
    if (group == null || group.trim().isEmpty) {
      group = _cachedSelectedGroup ?? ReadingHistory.defaultGroup;
    }
    ReadingHistory.save(
      pathWord: widget.pathWord,
      group: group,
      comicName: widget.comicName?.trim().isNotEmpty == true
          ? widget.comicName!.trim()
          : _cachedComicName?.trim() ?? '',
      chapterUuid: _currentUuid,
      chapterName: _detail?.name ?? widget.chapterName,
      chapterListPage: _activeChapterListPage,
      page: _currentPage,
      totalPage: _detail?.contents.length ?? 0,
    );
  }

  Future<void> _loadCachedSelectedGroup() async {
    if (_cachedSelectedGroup != null) return;
    try {
      final data = await ComicDetailRepository(widget.pathWord).loadFromCache();
      final group = data?.selectedGroup.trim() ?? '';
      if (group.isNotEmpty) _cachedSelectedGroup = group;
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.load_cached_selected_group',
        ),
      );
    }
  }
}
