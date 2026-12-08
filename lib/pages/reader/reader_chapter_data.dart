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
      // If cache has no next chapter, refresh navigation silently in background.
      if (!forceRefresh && !detail.isDownloaded && detail.next == null) {
        _refreshChapterMetadata(detail);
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

  /// Refreshes cached chapter navigation fields (next/prev) silently.
  /// Only updates UI/cache when navigation changes.
  void _refreshChapterMetadata(ChapterDetail cached) {
    final chapterUuid = cached.uuid;
    _api.manga
        .getChapterDetail(widget.pathWord, chapterUuid, forceRefresh: true)
        .then((fresh) {
          if (!mounted || _currentUuid != chapterUuid || _detail == null) {
            return;
          }
          // Update only when navigation changes; content changes require manual refresh.
          if (fresh.next == cached.next && fresh.prev == cached.prev) {
            return;
          }
          _setState(() {
            final updated = _detail!.copyWith(
              next: fresh.next,
              prev: fresh.prev,
            );
            _detail = updated;
            // Sync chain so continuous reading uses latest navigation.
            if (_chainIndex < _chain.length) {
              _chain[_chainIndex] = updated;
            }
            _rebuildChainStructure();
          });
        })
        .catchError((Object _) {
          // Background refresh failures do not affect reading.
        });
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
