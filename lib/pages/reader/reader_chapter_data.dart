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
    if (_lastVolumeIntercept == should) return;
    _lastVolumeIntercept = should;
    _setVolumeIntercept(should);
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

  Future<void> _setVolumeIntercept(bool enabled) async {
    if (!AppPlatform.supportsReaderVolumeKeys || !_volumeChannelAvailable) {
      return;
    }
    try {
      await _ReaderPageState._volumeChannel.invokeMethod(
        enabled ? 'enable' : 'disable',
      );
    } on MissingPluginException {
      _volumeChannelAvailable = false;
    } on PlatformException catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.volume_keys',
        ),
      );
      _volumeChannelAvailable = false;
    }
  }

  Future<void> _loadChapter({
    bool forceRefresh = false,
    String? targetUuid,
  }) async {
    if (forceRefresh && _refreshingChapter) return;
    final uuid = targetUuid ?? _currentUuid;
    final previousPage = _currentPage;
    final isChapterSwitch = !forceRefresh && _detail != null;
    final serial = ++_loadChapterSerial;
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
      final detail =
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
      await aiModelFuture;
      if (detail.contents.isEmpty) {
        throw StateError('Chapter has no readable pages');
      }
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
        // 整章切换：重建图片归属注册表（供阅读统计埋点反查）
        _registerChapterStatsUrls(detail, clearFirst: true);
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
      // 提前读取漫画名/标签，让图片加载统计埋点能尽早拿到完整 meta。
      unawaited(_comicMetaFromCache());
      // 若当前章缺少下一话/上一话指针（如旧缓存或当时作为最新话离线下载），
      // 先从详情页目录缓存/会话目录/本地离线目录即时补全，再按需静默向远端校准。
      if (!forceRefresh && (detail.next == null || detail.prev == null)) {
        unawaited(_hydrateChapterNavigation(detail));
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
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
    }
  }

  /// 将已在内存中加载完毕的章节直接提升为当前独立阅读章（0ms 零网络请求，等价于从详情页目录直入该章第 1 页）。
  void _promoteLoadedChapter(ChapterDetail detail) {
    if (!mounted || detail.contents.isEmpty) return;
    ++_loadChapterSerial;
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
      _registerChapterStatsUrls(detail, clearFirst: true);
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

  /// 在指定章节列表中定位 [chapterUuid] 的相邻上一话与下一话。
  ({String? prev, String? next, int indexInList, int listLength})?
  _extractAdjacentFromList(List<Chapter> list, String chapterUuid) {
    final idx = list.indexWhere((c) => c.uuid == chapterUuid);
    if (idx < 0) return null;
    final current = list[idx];
    final prev = current.prev ?? (idx > 0 ? list[idx - 1].uuid : null);
    final next =
        current.next ?? (idx + 1 < list.length ? list[idx + 1].uuid : null);
    return (
      prev: prev?.trim().isNotEmpty == true ? prev!.trim() : null,
      next: next?.trim().isNotEmpty == true ? next!.trim() : null,
      indexInList: idx,
      listLength: list.length,
    );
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

  /// 从远端章节目录分页接口按详情页同款逻辑查询 [target] 的相邻章节（含跨 100 话分页边界）。
  Future<({String? prev, String? next})> _lookupAdjacentInRemoteCatalog(
    ChapterDetail target,
  ) async {
    final group = (_activeGroup != null && _activeGroup!.trim().isNotEmpty)
        ? _activeGroup!.trim()
        : (_cachedSelectedGroup?.trim().isNotEmpty == true
              ? _cachedSelectedGroup!.trim()
              : ReadingHistory.defaultGroup);
    const pageSize = ReaderContentsSheet.pageSize;
    final estimatedPage = target.index >= pageSize
        ? target.index ~/ pageSize
        : (_activeChapterListPage ?? 0);
    final candidatePages = <int>{
      if (estimatedPage >= 0) estimatedPage,
      if (_activeChapterListPage != null && _activeChapterListPage! >= 0)
        _activeChapterListPage!,
      0,
    };

    for (final page in candidatePages) {
      final res = await _api.manga.getChapterList(
        widget.pathWord,
        group: group,
        offset: page * pageSize,
      );
      if (res.list.isEmpty) continue;
      _tocSessionCache.pages['$group:$page'] = (
        list: res.list,
        total: res.total,
        fromDiskCache: false,
      );
      final hit = _extractAdjacentFromList(res.list, target.uuid);
      if (hit == null) continue;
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
    return (prev: null, next: null);
  }

  /// 将补全的 `prev`/`next` 回写到当前活跃章节与连续阅读链，保持 `contents` 与离线状态不变。
  void _applyHydratedNavigation(
    String chapterUuid, {
    String? prev,
    String? next,
  }) {
    if (!mounted) return;
    final cleanPrev = prev?.trim().isNotEmpty == true ? prev!.trim() : null;
    final cleanNext = next?.trim().isNotEmpty == true ? next!.trim() : null;
    if (cleanPrev == null && cleanNext == null) return;

    var changed = false;
    ChapterDetail patch(ChapterDetail ch) {
      final mergedPrev = ch.prev ?? cleanPrev;
      final mergedNext = ch.next ?? cleanNext;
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
  Future<String?> _resolveNextChapterUuidForTap(ChapterDetail chapter) async {
    if (chapter.next != null && chapter.next!.trim().isNotEmpty) {
      return chapter.next!.trim();
    }
    final local = await _lookupAdjacentInLocalCatalog(chapter.uuid);
    if (local.next != null) {
      _applyHydratedNavigation(
        chapter.uuid,
        prev: local.prev,
        next: local.next,
      );
      return local.next;
    }
    try {
      final fresh = await _api.manga.getChapterDetail(
        widget.pathWord,
        chapter.uuid,
        forceRefresh: true,
      );
      if (fresh.next != null) {
        _applyHydratedNavigation(
          chapter.uuid,
          prev: fresh.prev,
          next: fresh.next,
        );
        return fresh.next;
      }
    } catch (_) {}
    try {
      final remote = await _lookupAdjacentInRemoteCatalog(chapter);
      if (remote.next != null) {
        _applyHydratedNavigation(
          chapter.uuid,
          prev: remote.prev,
          next: remote.next,
        );
        return remote.next;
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

  /// 从漫画详情本地缓存读取漫画名、封面、标签与分组（纯缓存读取，无网络请求）。
  /// 分组缺失时回退到 widget.group（详情页入口会传入当前选中分组）。
  /// 顺带填充 [_statsComicMetaByPath]，供图片加载统计埋点复用。
  Future<({String comicName, String cover, String group, List<String> tags})>
  _comicMetaFromCache() async {
    final fallbackGroup = _activeGroup?.trim() ?? '';
    try {
      final data = await ComicDetailRepository(widget.pathWord).loadFromCache();
      final comic = data?.comic;
      final cachedGroup = data?.selectedGroup.trim() ?? '';
      if (cachedGroup.isNotEmpty) _cachedSelectedGroup = cachedGroup;
      final name = comic?.name ?? '';
      if (name.isNotEmpty) _cachedComicName = name;
      // 显式类别避免 ?. 链推断为 List<dynamic>
      var tags = const <String>[];
      if (comic != null) {
        tags = comic.themes
            .where((t) => t.name.isNotEmpty)
            .map((t) => t.name)
            .toList(growable: false);
      }
      // 懒填充缓存：供图片加载统计埋点复用，避免埋点时再次读盘
      if (comic != null) {
        _statsComicMetaByPath[widget.pathWord] = (name: name, tags: tags);
      }
      return (
        comicName: name,
        cover: comic?.cover ?? '',
        group: fallbackGroup.isNotEmpty ? fallbackGroup : cachedGroup,
        tags: tags,
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'reader.comic_meta_from_cache',
        ),
      );
      return (
        comicName: '',
        cover: '',
        group: fallbackGroup,
        tags: const <String>[],
      );
    }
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

  /// 登记某章图片 URL → 归属，供图片加载统计埋点反查。
  /// 命中磁盘缓存的图片不会进入请求层，天然不计入；本地已下载章节
  /// （以文件方式渲染）也不会触发网络请求，一并跳过登记。
  /// [clearFirst] 为 true 时先清空再登记（整章切换重建注册表，长度有界）。
  void _registerChapterStatsUrls(
    ChapterDetail chapter, {
    bool clearFirst = false,
  }) {
    if (chapter.isDownloaded) return;
    if (clearFirst) _statsImageOwnerByUrl.clear();
    final pathWord = widget.pathWord;
    for (final url in chapter.contents) {
      if (url.isEmpty) continue;
      _statsImageOwnerByUrl[url] = (
        pathWord: pathWord,
        chapterUuid: chapter.uuid,
      );
    }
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
