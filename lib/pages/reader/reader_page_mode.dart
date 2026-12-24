part of '../reader_page.dart';

extension _ReaderPageMode on _ReaderPageState {
  /// 翻页条目对应的稳定 Widget key（基于章节 UUID 与页号，与链索引解耦），
  /// 供 `PageView.builder` 的 `findChildIndexCallback` 在链首裁剪后原位复用元素。
  String _pageItemKeyString(ReaderPageItem item) => switch (item) {
    ReaderSpreadPageItem(:final spread) =>
      'reader-page-spread-${spread.stableKey(_spreadPages)}',
    ReaderChapterEndPageItem(:final chapterUuid) =>
      _effectiveChapterEndAction == ReaderChapterEndAction.inlineComments
          ? 'reader-page-comments-$chapterUuid'
          : 'reader-page-end-$chapterUuid',
    ReaderCatalogExitPageItem() => 'reader-page-catalog-exit',
  };

  /// 重建翻页模式的展示页组与翻页条目列表（含独立章末过渡页与末话退出页）。
  void _rebuildSpreads({bool? spreadActive}) {
    final active = spreadActive ?? _lastSpreadActive;
    _spreadPages = flattenChainPages(_chain);
    _spreads = buildReaderSpreads(
      pages: _spreadPages,
      spreadEnabled: active,
      naturalSizes: _imageNaturalSizes,
      pairingRestarts: _pairingRestarts,
      customPairs: _customSpreadPairs,
      firstPageSingle: _user.reader.firstPageSingle,
    );
    _pageItems = buildReaderPageItems(
      chain: _chain,
      spreads: _spreads,
      pages: _spreadPages,
      includeChapterEndPages:
          _effectiveChapterEndAction != ReaderChapterEndAction.nextChapter,
    );
    _pageItemIndexByKey.clear();
    for (var i = 0; i < _pageItems.length; i++) {
      _pageItemIndexByKey[_pageItemKeyString(_pageItems[i])] = i;
    }
  }

  /// 当前阅读进度对应的全局原始页索引（0-based）。
  int get _currentGlobalPageIndex {
    if (_chain.isEmpty || _cachedChainImageCount == 0) return 0;
    final raw = _chainChapterStart(_chainIndex) + (_currentPage - 1);
    return raw.clamp(0, _cachedChainImageCount - 1);
  }

  /// 当前阅读进度所在的展示页组下标（0-based）。
  int get _currentSpreadIndex {
    if (_spreads.isEmpty && _chain.isNotEmpty) {
      _rebuildSpreads();
    }
    return spreadIndexForGlobalPage(_spreads, _currentGlobalPageIndex);
  }

  /// 当前阅读位置在翻页模式 [PageView] 中的条目下标（0-based）。
  int get _currentPageItemIndex {
    if (_pageItems.isEmpty && _chain.isNotEmpty) {
      _rebuildSpreads();
    }
    final endUuid = _activeChapterEndUuid;
    if (endUuid != null) {
      final idx = pageItemIndexForChapterEnd(_pageItems, endUuid);
      if (idx >= 0) return idx;
    }
    return pageItemIndexForGlobalPage(_pageItems, _currentGlobalPageIndex);
  }

  /// 当前章节是否已配置自定义双页配对或错位断点。
  bool get _hasCustomPairingForCurrentChapter =>
      (_customSpreadPairs[_currentUuid]?.isNotEmpty ?? false) ||
      (_pairingRestarts[_currentUuid]?.isNotEmpty ?? false);

  /// 应用用户自定义的相邻双页配对，并直接跳转锚定至该拼好的页组。
  ///
  /// 直接接收用户在预览窗中看到的最终左右页下标，在确定目标阅读方向后再推算
  /// `reversed`，保证条漫/LTR 切换到双页模式后依然所见即所得。
  void _applyCustomReadingPair(int leftLocalIndex, int rightLocalIndex) {
    final detail = _detail;
    if (detail == null) return;
    final firstLocal = leftLocalIndex < rightLocalIndex
        ? leftLocalIndex
        : rightLocalIndex;
    final secondLocal = leftLocalIndex < rightLocalIndex
        ? rightLocalIndex
        : leftLocalIndex;
    if (firstLocal < 0 ||
        secondLocal >= detail.contents.length ||
        secondLocal != firstLocal + 1) {
      return;
    }

    // 先确定切换完成后的真实阅读方向，再据此计算本组是否需要相对该方向互换。
    final willSwitchScrollDirection =
        !_isPageMode && _user.readerScrollDirection == 2;
    final targetIsRtl = willSwitchScrollDirection
        ? true
        : _user.readerScrollDirection == 1;
    final expectedLeft = targetIsRtl ? secondLocal : firstLocal;
    final reversed = leftLocalIndex != expectedLeft;

    final chapterUuid = detail.uuid;
    final existing =
        _customSpreadPairs[chapterUuid] ?? const <ReaderCustomSpreadPair>[];
    _customSpreadPairs[chapterUuid] = upsertChapterCustomSpreadPair(
      existing,
      ReaderCustomSpreadPair(
        firstLocalIndex: firstLocal,
        secondLocalIndex: secondLocal,
        reversed: reversed,
      ),
    );
    // 清理目标两页上可能冲突的旧断点，确保自定义配对生效。
    final restarts = _pairingRestarts[chapterUuid];
    if (restarts != null && restarts.isNotEmpty) {
      final cleaned = restarts
          .where((p) => p != firstLocal && p != secondLocal)
          .toList();
      if (cleaned.isEmpty) {
        _pairingRestarts.remove(chapterUuid);
      } else {
        _pairingRestarts[chapterUuid] = cleaned;
      }
    }

    _activeChapterEndUuid = null;
    _currentPage = firstLocal + 1;

    // 若当前不在双页翻页模式，自动切换到双页翻页模式让用户立即看到拼好的双页。
    final needsModeSwitch = !_isPageMode || !_lastSpreadActive;
    if (needsModeSwitch) {
      if (!_isPageMode) {
        unawaited(_user.setReaderMode(1));
        if (willSwitchScrollDirection) {
          unawaited(_user.setReaderScrollDirection(1));
        }
      }
      if (!shouldUseSpreadLayout(
        layout: _user.reader.pageLayout,
        isPageMode: true,
        viewportSize: MediaQuery.sizeOf(context),
      )) {
        unawaited(_user.reader.setPageLayout(ReaderPageLayout.forceDouble));
      }
      _onSettingsChanged();
    } else {
      final anchorGlobal = _chainChapterStart(_chainIndex) + firstLocal;
      _relayoutSpreadsPreservingAnchor(
        spreadActive: true,
        anchorGlobalOverride: anchorGlobal,
      );
    }

    _saveReadingHistory();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    showToast(
      context,
      l10n.readerCustomSpreadAppliedReading(firstLocal + 1, secondLocal + 1),
    );
  }

  /// 清除当前章节的所有自定义双页配对与错位断点，恢复默认自动拼页。
  void _resetChapterCustomPairing() {
    final detail = _detail;
    if (detail == null) return;
    final removedCustom = _customSpreadPairs.remove(detail.uuid) != null;
    final removedRestarts = _pairingRestarts.remove(detail.uuid) != null;
    if (!removedCustom && !removedRestarts) return;
    if (_isPageMode && _lastSpreadActive) {
      _relayoutSpreadsPreservingAnchor();
    } else {
      _setState(() {});
    }
    if (!mounted) return;
    showToast(
      context,
      AppLocalizations.of(context)!.readerCustomSpreadResetDone,
    );
  }

  /// 图片自然尺寸更新后延迟一帧重算双页布局，确保横图立即拆成单页且不丢当前页。
  void _scheduleSpreadRelayout() {
    if (_spreadRelayoutScheduled) return;
    _spreadRelayoutScheduled = true;
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _spreadRelayoutScheduled = false;
      if (!mounted || !_isPageMode || !_lastSpreadActive) return;
      _relayoutSpreadsPreservingAnchor();
    });
  }

  /// 竖图首次拿到自然尺寸后延迟一帧轻量刷新，使 `pairingReady` 从加载态立刻切为可见。
  void _scheduleSpreadVisibilityRefresh() {
    if (_spreadVisibilityRefreshScheduled) return;
    _spreadVisibilityRefreshScheduled = true;
    WidgetsBinding.instance.scheduleFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _spreadVisibilityRefreshScheduled = false;
      if (!mounted || !_isPageMode || !_lastSpreadActive) return;
      _setState(() {});
    });
  }

  /// 重建双页分组并把 PageView 精准同步回包含当前锚点的条目。
  ///
  /// 直接以 `targetItem` 重建 [PageController] 并递增版本键重挂 [PageView]，
  /// 彻底避免在旧页下标上先渲染一帧错页（甚至越界夹紧到章末页/触发 onPageChanged 污染当前页码）。
  void _relayoutSpreadsPreservingAnchor({
    bool? spreadActive,
    int? anchorGlobalOverride,
  }) {
    final anchorEndUuid = anchorGlobalOverride != null
        ? null
        : _activeChapterEndUuid;
    final anchorGlobal = anchorGlobalOverride ?? _currentGlobalPageIndex;
    _rebuildSpreads(spreadActive: spreadActive);
    final int targetItem;
    if (anchorEndUuid != null) {
      final endIdx = pageItemIndexForChapterEnd(_pageItems, anchorEndUuid);
      targetItem = endIdx >= 0
          ? endIdx
          : pageItemIndexForGlobalPage(_pageItems, anchorGlobal);
    } else {
      targetItem = pageItemIndexForGlobalPage(_pageItems, anchorGlobal);
    }
    if (targetItem >= 0 && targetItem < _pageItems.length) {
      final landed = _pageItems[targetItem];
      if (landed is ReaderSpreadPageItem) {
        final (ci, li) = _resolveChainImage(
          landed.spread.anchorGlobalIndex(anchorGlobal),
        );
        _syncActiveChapterFromGlobal(ci);
        _activeChapterEndUuid = null;
        _currentPage = li + 1;
      }
    }
    if (_isPageMode) {
      final oldController = _pageController;
      _programmaticTargetPageItem = null;
      _programmaticPageAnimating = false;
      _programmaticTurnSerial++;
      _pageController = PageController(initialPage: targetItem);
      _bumpScrollWidgetVersion();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldController.dispose();
      });
    }
    _setState(() {});
  }

  int _resolvedCurrentPageItem() {
    if (_pageItems.isEmpty && _chain.isNotEmpty) _rebuildSpreads();
    return _pageItems.isEmpty
        ? 0
        : (_programmaticTargetPageItem ?? _currentPageItemIndex).clamp(
            0,
            _pageItems.length - 1,
          );
  }

  void _stepToPageItem(
    int targetIdx, {
    required bool forceInstant,
    required bool forward,
  }) {
    final target = _pageItems[targetIdx];
    switch (target) {
      case ReaderSpreadPageItem(:final spread):
        final (ci, li) = _resolveChainImage(spread.firstGlobalIndex);
        final chapterChanged = _syncActiveChapterFromGlobal(ci);
        _activeChapterEndUuid = null;
        _currentPage = li + 1;
        final beforeSeq = _onPageChangedSeq;
        _jumpPageControllerTo(targetIdx, forceInstant: forceInstant);
        if (_onPageChangedSeq == beforeSeq) {
          _setState(() {});
          _saveReadingHistory();
        }
        if (forward && chapterChanged) {
          unawaited(_preloadComments());
        }
      case ReaderChapterEndPageItem(:final chapterIndex, :final chapterUuid):
        _syncActiveChapterFromGlobal(chapterIndex);
        _activeChapterEndUuid = chapterUuid;
        _currentPage = _chain[chapterIndex].contents.length;
        final beforeSeq = _onPageChangedSeq;
        _jumpPageControllerTo(targetIdx, forceInstant: forceInstant);
        if (_onPageChangedSeq == beforeSeq) {
          _setState(() {});
        }
        if (forward &&
            chapterIndex == _chain.length - 1 &&
            _chain.last.next != null &&
            !_loadingNextChainChapter) {
          unawaited(_appendNextChapterToChain());
        }
      case ReaderCatalogExitPageItem():
        if (forward) {
          _jumpPageControllerTo(targetIdx, forceInstant: forceInstant);
        }
    }
  }

  void _prevPage({
    bool forceInstant = false,
    bool suppressBoundaryToast = false,
  }) {
    if (_detail == null) return;
    final curItem = _resolvedCurrentPageItem();
    if (curItem > 0) {
      _stepToPageItem(curItem - 1, forceInstant: forceInstant, forward: false);
      return;
    }

    // 已经位于链首第 0 项
    if (_detail!.prev != null && !_continuousReading) {
      _goChapter(_detail!.prev);
    } else if (_detail!.prev != null && _continuousReading) {
      // 链首之前还有上一话：拼接上一话后跳到其章末过渡页（与滑动回翻 1 页一致）。
      final prevUuid = _detail!.prev!;
      if (_loadingPrevChainChapter) {
        if (!suppressBoundaryToast) {
          showToast(
            context,
            AppLocalizations.of(context)!.readerLoadingPrevChapter,
          );
        }
        return;
      }
      unawaited(
        _prependPrevChapterToChain().then((prepended) {
          if (!mounted) return;
          if (!prepended) {
            _goChapter(prevUuid);
            return;
          }
          final prevChapter = _chain.first;
          final endIdx = pageItemIndexForChapterEnd(
            _pageItems,
            prevChapter.uuid,
          );
          final targetIdx = endIdx >= 0
              ? endIdx
              : pageItemIndexForGlobalPage(
                  _pageItems,
                  _chainChapterStart(0) + prevChapter.contents.length - 1,
                );
          _syncActiveChapterFromGlobal(0);
          _activeChapterEndUuid = endIdx >= 0 ? prevChapter.uuid : null;
          _currentPage = prevChapter.contents.length;
          if (_isPageMode) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              _jumpPageControllerTo(
                targetIdx,
                forceInstant: _volumeKeyRapidTurning,
              );
            });
          }
          _setState(() {});
          _saveReadingHistory();
        }),
      );
    } else if (!suppressBoundaryToast) {
      showToast(context, AppLocalizations.of(context)!.readerNoPreviousChapter);
    }
  }

  /// 翻页模式辅助：按设置跳转到目标翻页条目下标（无动画/带动画），无 client 时静默跳过。
  ///
  /// 长按连发或前一段翻页动画仍在途时自动改用 [PageController.jumpToPage]，
  /// 避免反复取消并从零速重启 `animateToPage` 造成明显卡顿与跳页错位。
  void _jumpPageControllerTo(int pageItemIndex, {bool forceInstant = false}) {
    if (!_isPageMode || !_pageController.hasClients) return;
    final alreadyScrolling =
        _programmaticTargetPageItem != null ||
        _pageController.position.isScrollingNotifier.value;
    if (forceInstant || _user.readerInstantPageTurn || alreadyScrolling) {
      _programmaticTargetPageItem = null;
      _programmaticPageAnimating = false;
      _programmaticTurnSerial++;
      _pageController.jumpToPage(pageItemIndex);
      if (mounted && _canRebuildScrollList) {
        _flushPendingChainPrune();
      }
    } else {
      final turnDuration = adaptiveDuration(
        context,
        const Duration(milliseconds: 200),
      );
      if (turnDuration <= Duration.zero) {
        _programmaticTargetPageItem = null;
        _programmaticPageAnimating = false;
        _programmaticTurnSerial++;
        _pageController.jumpToPage(pageItemIndex);
        if (mounted && _canRebuildScrollList) {
          _flushPendingChainPrune();
        }
        return;
      }
      _programmaticTargetPageItem = pageItemIndex;
      _programmaticPageAnimating = true;
      final serial = ++_programmaticTurnSerial;
      unawaited(
        _pageController
            .animateToPage(
              pageItemIndex,
              duration: turnDuration,
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (_programmaticTurnSerial == serial) {
                _programmaticTargetPageItem = null;
                _programmaticPageAnimating = false;
                if (mounted && _canRebuildScrollList) {
                  _flushPendingChainPrune();
                }
              }
            }),
      );
    }
  }

  /// 翻页模式：直接跳到已拼接在 [_chain] 中指定章节的第一页（零重装、零闪屏）。
  /// 仅当 [PageController] 已挂载、目标页落在已布局滚动范围内，且跳页后实际落页校验通过时
  /// 返回 true；否则返回 false，由调用方无缝切换为整章直入，彻底杜绝「点击下一话无反应」。
  bool _jumpToChainedChapterStart(int chapterIdx) {
    if (chapterIdx < 0 || chapterIdx >= _chain.length) return false;
    if (!_isPageMode || !_pageController.hasClients) return false;
    final position = _pageController.position;
    if (!position.hasViewportDimension || !position.hasContentDimensions) {
      return false;
    }
    final viewport = position.viewportDimension;
    if (viewport <= 0) return false;
    final newStart = _chainChapterStart(chapterIdx);
    final targetItem = pageItemIndexForGlobalPage(_pageItems, newStart);
    if (targetItem < 0 || targetItem >= _pageItems.length) return false;
    final targetPixels =
        targetItem * viewport * _pageController.viewportFraction;
    if (targetPixels < position.minScrollExtent - 0.5 ||
        targetPixels > position.maxScrollExtent + 0.5) {
      return false;
    }
    // 先执行跳转并核验落页，确认真实移动后再同步状态，避免跳页被夹紧时造成状态与画面脱节。
    final beforeSeq = _onPageChangedSeq;
    _suppressingPageShiftNotification = true;
    try {
      _programmaticTargetPageItem = null;
      _programmaticPageAnimating = false;
      _programmaticTurnSerial++;
      _pageController.jumpToPage(targetItem);
    } finally {
      _suppressingPageShiftNotification = false;
    }
    final landedItem = _pageController.page?.round();
    if (landedItem != targetItem) {
      return false;
    }
    final chapterChanged = _syncActiveChapterFromGlobal(chapterIdx);
    _activeChapterEndUuid = null;
    _currentPage = 1;
    if (_showToolbar) {
      _showToolbar = false;
      _systemUi.setToolbarVisible(false);
    }
    if (_onPageChangedSeq == beforeSeq) {
      _setState(() {});
      _saveReadingHistory();
    }
    if (chapterChanged) {
      unawaited(_preloadComments());
    }
    if (mounted && _canRebuildScrollList) {
      _flushPendingChainPrune();
    }
    return true;
  }

  /// 翻页模式：用户主动翻页/越界滑动/点击下一话且下一话尚未入链时，
  /// 立即拉取下一话并在成功入链后顺滑翻入其第一页；拉取失败时保持当前页不动，
  /// 不回跳到本章第 1 页，等待限流结束后再次点击即可继续。
  void _advanceToNextChapterInPageMode({
    bool forceInstant = false,
    bool suppressBoundaryToast = false,
  }) {
    if (!_continuousReading || _chain.isEmpty) return;
    final lastChapter = _chain.last;
    final nextUuid = lastChapter.next;
    if (nextUuid == null) {
      // 链尾章节缺少 next 指针时主动反查目录，不再静默吞掉翻页操作。
      unawaited(_resolveAndGoNextChapter(lastChapter));
      return;
    }

    if (_loadingNextChainChapter && _nextChainAppendFuture == null) {
      // 刚完成追加或存在遗留过渡锁：立刻释放后继续翻入，避免永久卡在链尾。
      _loadingNextChainChapter = false;
      final cur = _currentPageItemIndex;
      if (cur + 1 < _pageItems.length) {
        _nextPage(
          forceInstant: forceInstant,
          suppressBoundaryToast: suppressBoundaryToast,
        );
        return;
      }
      _goChapter(nextUuid, fromChapter: lastChapter, isNext: true);
      return;
    }

    final alreadyInFlight =
        _nextChainAppendFuture != null &&
        _nextChainAppendTargetUuid == nextUuid;
    if (alreadyInFlight) {
      _nextChainAppendNotifyOnError = true;
      if (!suppressBoundaryToast) {
        showToast(
          context,
          AppLocalizations.of(context)!.readerLoadingNextChapter,
        );
      }
    }

    if (_advancingToNextChainChapter) return;
    _advancingToNextChainChapter = true;
    unawaited(
      _appendNextChapterToChain(userInitiated: true)
          .then((appended) {
            if (!mounted) return;
            if (!appended) {
              // 若因并发链变动导致未走 append 分支但目标章已在链中，直接进入该章。
              final alreadyChainedIdx = _chain.indexWhere(
                (c) => c.uuid == nextUuid && c.contents.isNotEmpty,
              );
              if (alreadyChainedIdx >= 0 &&
                  _chain[alreadyChainedIdx].uuid != _currentUuid) {
                if (!_jumpToChainedChapterStart(alreadyChainedIdx)) {
                  _promoteLoadedChapter(_chain[alreadyChainedIdx]);
                }
              }
              return;
            }
            final targetChapterIdx = _chain.indexWhere(
              (c) => c.uuid == nextUuid,
            );
            if (targetChapterIdx < 0) return;
            // 等追加后的那一帧布局完，让 PageView 的 itemCount 与 maxScrollExtent
            // 包含新章后再翻页，且在回调内按最新链结构重算目标索引；若未能原位落页立即降级整章直入。
            WidgetsBinding.instance.scheduleFrame();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !_isPageMode) return;
              final idx = _chain.indexWhere((c) => c.uuid == nextUuid);
              if (idx < 0) return;
              if (forceInstant ||
                  _user.readerInstantPageTurn ||
                  _volumeKeyRapidTurning) {
                if (!_jumpToChainedChapterStart(idx)) {
                  _promoteLoadedChapter(_chain[idx]);
                }
                return;
              }
              if (!_pageController.hasClients) {
                _promoteLoadedChapter(_chain[idx]);
                return;
              }
              final position = _pageController.position;
              final viewport = position.hasViewportDimension
                  ? position.viewportDimension
                  : 0.0;
              final newStart = _chainChapterStart(idx);
              final targetItem = pageItemIndexForGlobalPage(
                _pageItems,
                newStart,
              );
              final targetPixels =
                  targetItem * viewport * _pageController.viewportFraction;
              if (!position.hasContentDimensions ||
                  viewport <= 0 ||
                  targetItem < 0 ||
                  targetItem >= _pageItems.length ||
                  targetPixels < position.minScrollExtent - 0.5 ||
                  targetPixels > position.maxScrollExtent + 0.5) {
                _promoteLoadedChapter(_chain[idx]);
                return;
              }
              final chapterChanged = _syncActiveChapterFromGlobal(idx);
              _activeChapterEndUuid = null;
              _currentPage = 1;
              if (_showToolbar) {
                _showToolbar = false;
                _systemUi.setToolbarVisible(false);
              }
              final beforeSeq = _onPageChangedSeq;
              _jumpPageControllerTo(
                targetItem,
                forceInstant: forceInstant || _volumeKeyRapidTurning,
              );
              if (_onPageChangedSeq == beforeSeq) {
                _setState(() {});
                _saveReadingHistory();
              }
              if (chapterChanged) {
                unawaited(_preloadComments());
              }
            });
          })
          .whenComplete(() {
            _advancingToNextChainChapter = false;
          }),
    );
  }

  void _nextPage({
    bool forceInstant = false,
    bool suppressBoundaryToast = false,
  }) {
    if (_detail == null) return;
    final curItem = _resolvedCurrentPageItem();
    if (curItem + 1 < _pageItems.length) {
      _stepToPageItem(curItem + 1, forceInstant: forceInstant, forward: true);
      return;
    }

    // 已到链尾最后一项（末话仍有下一话且尚未追加进链）
    _advanceToNextChapterInPageMode(
      forceInstant: forceInstant,
      suppressBoundaryToast: suppressBoundaryToast,
    );
  }

  // ── 翻页模式 ──

  /// 翻页模式下某触点是否允许进入双击识别竞技场：
  /// - 已处于放大状态（需任意位置双击复位）或用户显式开启了「双击打开图片查看器」时全屏允许；
  /// - 正常阅读态仅中央 1/3 菜单区响应双击快速缩放，左右/上下 1/3 翻页热区跳过 300ms 双击等待，
  ///   单击抬手 0ms 立即翻页，快速连点翻页也不会误触发画面放大锁死手势。
  bool _canPageModeDoubleTapAt(Offset globalPosition) {
    if (!mounted || _qualityPanelOpen) return false;
    if (_pageImageZoomed ||
        _activePageZoomController.zoomed ||
        _doubleTapImageViewerEnabled) {
      return true;
    }
    final size = MediaQuery.sizeOf(context);
    if (_isVerticalPageMode) {
      final y = globalPosition.dy;
      return y >= size.height / 3 && y <= size.height * 2 / 3;
    }
    final x = globalPosition.dx;
    return x >= size.width / 3 && x <= size.width * 2 / 3;
  }

  void _handlePageModeTapAt(Offset globalPosition) {
    if (!mounted) return;
    if (_qualityPanelOpen) return;
    if (_flingBrakeGuard.consumeTap()) return;
    final onInlineComments =
        _activeChapterEndUuid != null &&
        _effectiveChapterEndAction == ReaderChapterEndAction.inlineComments;
    if (_isVerticalPageMode) {
      final screenHeight = MediaQuery.of(context).size.height;
      final y = globalPosition.dy;
      if (y < screenHeight / 3) {
        if (!onInlineComments) _prevPage();
      } else if (y > screenHeight * 2 / 3) {
        if (!onInlineComments) _nextPage();
      } else {
        _toggleToolbar();
      }
      return;
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final x = globalPosition.dx;
    if (x < screenWidth / 3) {
      if (!onInlineComments) {
        _user.readerScrollDirection == 1 ? _nextPage() : _prevPage();
      }
    } else if (x > screenWidth * 2 / 3) {
      if (!onInlineComments) {
        _user.readerScrollDirection == 1 ? _prevPage() : _nextPage();
      }
    } else {
      _toggleToolbar();
    }
  }

  /// 拖动位移是否代表"向下一页前进"。
  /// 左到右: 向左拖前进; 右到左: 向右拖前进; 垂直: 向上拖前进（与 PageView 一致）。
  bool _instantTurnForward(double delta) {
    if (_isVerticalPageMode) return delta < 0;
    final rtl = _user.readerScrollDirection == 1;
    return rtl ? delta > 0 : delta < 0;
  }

  void _onInstantTurnDragStart(DragStartDetails details) {
    _instantTurnDragDelta = 0;
    _instantTurnCommitted = false;
  }

  void _onInstantTurnDragUpdate(DragUpdateDetails details) {
    if (_instantTurnCommitted || _detail == null) return;
    _instantTurnDragDelta += _isVerticalPageMode
        ? details.delta.dy
        : details.delta.dx;
    final viewport = _isVerticalPageMode
        ? MediaQuery.sizeOf(context).height
        : MediaQuery.sizeOf(context).width;
    // 越过视口约五分之一即翻页；一次拖动只翻一页，抬手后才能再翻。
    if (_instantTurnDragDelta.abs() >= viewport * 0.2) {
      _instantTurnCommitted = true;
      if (_instantTurnForward(_instantTurnDragDelta)) {
        _nextPage();
      } else {
        _prevPage();
      }
    }
  }

  void _onInstantTurnDragEnd(DragEndDetails details) {
    _instantTurnDragDelta = 0;
    _instantTurnCommitted = false;
  }

  void _onInstantTurnDragCancel() {
    _instantTurnDragDelta = 0;
    _instantTurnCommitted = false;
  }

  Widget _buildSpreadLeafRow(
    ReaderSpread spread, {
    Key? key,
    required bool isActiveSpread,
    required bool enhanceActive,
    required bool isRtl,
  }) {
    final visualGlobals = spread.visualGlobalIndices(rtl: isRtl);
    // 用户显式指定的自定义双页直接渲染，不因某张图宽高略大于高而卡在加载态。
    final pairingReady =
        spread.isCustomPaired ||
        spread.globalIndices.every((g) {
          final (ci, li) = _resolveChainImage(g);
          final source = _chain[ci].contents[li];
          final size = _imageNaturalSizes[source];
          return (size != null && !isWideMangaImage(size)) ||
              _failedImageSources.contains(source);
        });

    final row = Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var vi = 0; vi < visualGlobals.length; vi++)
            Expanded(
              child: Builder(
                builder: (_) {
                  final g = visualGlobals[vi];
                  final (ci, li) = _resolveChainImage(g);
                  return _buildImage(
                    _chain[ci],
                    li,
                    alignment: readerSpreadImageAlignment(
                      leafCount: visualGlobals.length,
                      visualIndex: vi,
                    ),
                    enhanceActive: enhanceActive,
                  );
                },
              ),
            ),
        ],
      ),
    );

    final content = Stack(
      fit: StackFit.expand,
      children: [
        Opacity(opacity: pairingReady ? 1.0 : 0.0, child: row),
        if (!pairingReady && isActiveSpread)
          const Center(child: ExpressiveLoadingIndicator()),
      ],
    );

    final zoomed = PinchZoomable(
      controller: isActiveSpread ? _activePageZoomController : null,
      active: isActiveSpread,
      onZoomChanged: _handlePageZoomChanged,
      child: content,
    );

    final gesture = _ReaderImageGesture(
      key: ValueKey('reader-spread-${spread.stableKey(_spreadPages)}'),
      canDoubleTapAt: _canPageModeDoubleTapAt,
      onSingleTap: _handlePageModeTapAt,
      onDoubleTap: (pos) {
        if (isActiveSpread && _activePageZoomController.zoomed) {
          _activePageZoomController.animateReset(
            duration: adaptiveDuration(
              context,
              _ReaderPageState._doubleTapZoomDuration,
            ),
          );
          return;
        }
        if (_doubleTapImageViewerEnabled) {
          final width = MediaQuery.sizeOf(context).width;
          final sceneX = pos?.dx ?? 0;
          final tappedRight = pos != null && sceneX >= width / 2;
          final pickedGlobal = tappedRight && visualGlobals.length == 2
              ? visualGlobals[1]
              : visualGlobals[0];
          final (ci, li) = _resolveChainImage(pickedGlobal);
          _openImageViewer(_chain[ci], li);
          return;
        }
        if (isActiveSpread) {
          _handleReaderDoubleTapZoom(pos);
        }
      },
      child: zoomed,
    );

    final leaf =
        readerLongPressZoomTargetForMode(isPageMode: true) !=
            ReaderLongPressZoomTarget.page
        ? gesture
        : _buildLongPressZoomSurface(
            gesture,
            active: isActiveSpread && !_pageImageZoomed && !_qualityPanelOpen,
          );
    return RepaintBoundary(key: key, child: leaf);
  }

  /// 进入长按音量键极速翻页期：全程维持 GPU 交互让路与预加载推迟，
  /// 防止 `jumpToPage` 同步派发的 `ScrollEndNotification` 在每页都立刻唤醒预解码与 AI 超分。
  void _beginVolumeKeyRapidTurn() {
    _volumeKeyRapidTurning = true;
    _beginPageTurnInteraction();
    _scheduleVolumeRapidEndTimer();
  }

  void _scheduleVolumeRapidEndTimer() {
    _volumeRapidEndTimer?.cancel();
    _volumeRapidEndTimer = Timer(
      _ReaderPageState._volumeRapidEndDelay,
      _endVolumeKeyRapidTurn,
    );
  }

  /// 松开音量键（或连发超时停稳）后解除极速翻页态：恢复 GPU 让路、补跑停稳页预加载，
  /// 并刷新一次使最终停留页恢复 `enhanceActive` 触发画质增强。
  void _endVolumeKeyRapidTurn() {
    _volumeRapidEndTimer?.cancel();
    _volumeRapidEndTimer = null;
    _volumeRepeatFramePending = false;
    if (!_volumeKeyRapidTurning) return;
    _volumeKeyRapidTurning = false;
    _endPageTurnInteraction();
    if (mounted) {
      _setState(() {});
    }
  }

  /// 进入翻页交互期（手指触屏或 PageView 滚动动画开始）：
  /// 立即让原生 AI 推理在 Tile 边界挂起，把 Adreno GPU 完整交给 120Hz/144Hz 翻页合成。
  void _beginPageTurnInteraction() {
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    _pageTurnInteracting = true;
    _preloadGeneration++;
    _srQueue.setUiInteractionActive(true);
  }

  /// 翻页动画停稳或手势结束后解除让路门控，并立即执行被推迟的预加载/链加载收尾工作。
  void _endPageTurnInteraction() {
    _pageSettleTimer?.cancel();
    _pageSettleTimer = null;
    if (_pageTurnInteracting) {
      _pageTurnInteracting = false;
    }
    _srQueue.setUiInteractionActive(false);
    final pending = _deferredPageSettleWork;
    _deferredPageSettleWork = null;
    if (pending != null && mounted) {
      pending();
    }
    if (mounted && _canRebuildScrollList) {
      _flushPendingChainPrune();
    }
  }

  /// 登记翻页后的非关键重活（预解码相邻页、唤醒 P1 预热、预拉下一话）：
  /// - 滑动动画途中登记待办，等 `ScrollEndNotification` 停稳后立即执行；
  /// - 无动画点击翻页时使用 60ms 轻量防抖，连点不阻塞、停手即预热。
  void _runOrDeferPageSettleWork(VoidCallback work) {
    if (_pageTurnInteracting) {
      _deferredPageSettleWork = work;
      return;
    }
    _deferredPageSettleWork = work;
    _pageSettleTimer?.cancel();
    _pageSettleTimer = Timer(const Duration(milliseconds: 60), () {
      _pageSettleTimer = null;
      if (!mounted || _pageTurnInteracting) return;
      final pending = _deferredPageSettleWork;
      _deferredPageSettleWork = null;
      pending?.call();
    });
  }

  Widget _buildPageMode() {
    if (_pageItems.isEmpty && _chain.isNotEmpty) {
      _rebuildSpreads();
    }
    final instantTurn = _user.readerInstantPageTurn;
    // 当前页被捏合放大或打开画质实时预览时锁定翻页手势：单指拖动交给图片平移。
    final turnGesturesLocked = _pageImageZoomed || _qualityPanelOpen;
    final horizontalDrag =
        instantTurn && !_isVerticalPageMode && !turnGesturesLocked;
    final verticalDrag =
        instantTurn && _isVerticalPageMode && !turnGesturesLocked;
    final itemCount = _pageItems.length;
    final isRtl = _user.readerScrollDirection == 1;
    final activeSpreadIndex = _activeChapterEndUuid == null
        ? _currentSpreadIndex
        : -1;

    final pageView = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (_suppressingPageShiftNotification) return false;
        if (n.depth == 0 && !_programmaticPageAnimating) {
          _recordFlingBrakeScroll(n);
        }
        if (n is ScrollStartNotification && n.depth == 0) {
          if (n.dragDetails != null) {
            _programmaticTargetPageItem = null;
            _programmaticPageAnimating = false;
            _programmaticTurnSerial++;
          }
          _beginPageTurnInteraction();
        } else if (n is ScrollEndNotification && n.depth == 0) {
          _programmaticPageAnimating = false;
          _overscrollNextTriggeredForGesture = false;
          if (!_volumeKeyRapidTurning) {
            _endPageTurnInteraction();
          }
        }
        if (n is OverscrollNotification && n.depth == 0) {
          if (n.overscroll < 0) {
            _maybePrependPrevForPageMode();
          } else if (n.overscroll > 0 &&
              n.dragDetails != null &&
              !_overscrollNextTriggeredForGesture &&
              _continuousReading &&
              _chain.isNotEmpty &&
              _chain.last.next != null &&
              n.metrics.pixels >= n.metrics.maxScrollExtent - 1.0) {
            _overscrollNextTriggeredForGesture = true;
            _advanceToNextChapterInPageMode();
          }
        }
        return false;
      },
      child: GestureDetector(
        onTapUp: (details) => _handlePageModeTapAt(details.globalPosition),
        onHorizontalDragStart: horizontalDrag ? _onInstantTurnDragStart : null,
        onHorizontalDragUpdate: horizontalDrag
            ? _onInstantTurnDragUpdate
            : null,
        onHorizontalDragEnd: horizontalDrag ? _onInstantTurnDragEnd : null,
        onHorizontalDragCancel: horizontalDrag
            ? _onInstantTurnDragCancel
            : null,
        onVerticalDragStart: verticalDrag ? _onInstantTurnDragStart : null,
        onVerticalDragUpdate: verticalDrag ? _onInstantTurnDragUpdate : null,
        onVerticalDragEnd: verticalDrag ? _onInstantTurnDragEnd : null,
        onVerticalDragCancel: verticalDrag ? _onInstantTurnDragCancel : null,
        child: PageView.builder(
          // 连续阅读：章切换不重建 PageView，避免丢位置；用稳定 key。
          key: ValueKey('page-continuous-$_scrollWidgetVersion'),
          controller: _pageController,
          scrollDirection: _isVerticalPageMode
              ? Axis.vertical
              : Axis.horizontal,
          reverse: !_isVerticalPageMode && isRtl,
          allowImplicitScrolling: true,
          physics: instantTurn || turnGesturesLocked
              ? const NeverScrollableScrollPhysics()
              : null,
          itemCount: itemCount,
          findChildIndexCallback: (key) {
            if (key is ValueKey<String>) {
              return _pageItemIndexByKey[key.value];
            }
            return null;
          },
          onPageChanged: (itemIndex) {
            if (_suppressingPageShiftNotification) return;
            if (itemIndex < 0 || itemIndex >= _pageItems.length) return;
            // 程序化翻页动画途经中间页时，不回写 _currentPage，防止与连续按键目标互相拉扯。
            final pendingTarget = _programmaticTargetPageItem;
            if (pendingTarget != null) {
              if (itemIndex != pendingTarget) return;
              _programmaticTargetPageItem = null;
            }
            _onPageChangedSeq++;
            _durationTracker.markActivity();
            final item = _pageItems[itemIndex];
            switch (item) {
              case ReaderCatalogExitPageItem():
                if (!_autoAdvancingChapter) {
                  _autoAdvancingChapter = true;
                  _exitToCatalog();
                }
                return;
              case ReaderChapterEndPageItem(
                :final chapterIndex,
                :final chapterUuid,
              ):
                final chapterChanged = _syncActiveChapterFromGlobal(
                  chapterIndex,
                );
                _activePageZoomController.reset();
                _setState(() {
                  _activeChapterEndUuid = chapterUuid;
                  _currentPage = _chain[chapterIndex].contents.length;
                  _pageImageZoomed = false;
                  if (!_isDraggingSlider && _showToolbar) {
                    _showToolbar = false;
                    _systemUi.setToolbarVisible(false);
                  }
                });
                if (chapterIndex == _chain.length - 1 &&
                    _chain.last.next != null &&
                    !_loadingNextChainChapter) {
                  unawaited(_appendNextChapterToChain());
                }
                if (chapterChanged) {
                  unawaited(_preloadComments());
                }
                return;
              case ReaderSpreadPageItem(:final spread):
                final (ci, li) = _resolveChainImage(spread.firstGlobalIndex);
                final settledChapterUuid = _chain[ci].uuid;
                final chapterChanged = _syncActiveChapterFromGlobal(ci);
                _activePageZoomController.reset();
                _setState(() {
                  _activeChapterEndUuid = null;
                  _currentPage = li + 1;
                  _pageImageZoomed = false;
                  if (!_isDraggingSlider && _showToolbar) {
                    _showToolbar = false;
                    _systemUi.setToolbarVisible(false);
                  }
                });
                _saveReadingHistory();
                final (lastCi, lastLi) = _resolveChainImage(
                  spread.lastGlobalIndex,
                );
                final settledLastUuid = _chain[lastCi].uuid;
                final preloadRange = _lastSpreadActive ? 4 : 2;
                _runOrDeferPageSettleWork(() {
                  if (!mounted || _chain.isEmpty) return;
                  final resolvedCi = _chain.indexWhere(
                    (c) => c.uuid == settledChapterUuid,
                  );
                  if (resolvedCi >= 0 &&
                      li < _chain[resolvedCi].contents.length) {
                    _preloadChainImages(resolvedCi, li, range: preloadRange);
                  }
                  final resolvedLastCi = _chain.indexWhere(
                    (c) => c.uuid == settledLastUuid,
                  );
                  // 接近链尾且有下一话：预加载下一话到链中，翻过章末页即可无缝衔接
                  if (resolvedLastCi == _chain.length - 1 &&
                      resolvedLastCi >= 0 &&
                      lastLi >= _chain.last.contents.length - 2 &&
                      _chain.last.next != null &&
                      !_loadingNextChainChapter) {
                    unawaited(_appendNextChapterToChain());
                  }
                  if (chapterChanged) {
                    unawaited(_preloadComments());
                  }
                  _maybePrependPrevForPageMode();
                });
            }
          },
          itemBuilder: (_, itemIdx) {
            final item = _pageItems[itemIdx];
            final itemKey = ValueKey<String>(_pageItemKeyString(item));
            switch (item) {
              case ReaderCatalogExitPageItem():
                return SizedBox.expand(key: itemKey);
              case ReaderChapterEndPageItem(:final chapterIndex):
                final chapter = _chain[chapterIndex];
                if (_effectiveChapterEndAction ==
                    ReaderChapterEndAction.inlineComments) {
                  final useCached = _hasCommentCacheFor(chapter.uuid);
                  return ReaderInlineCommentsView(
                    key: itemKey,
                    chapterUuid: chapter.uuid,
                    chapterName: chapter.name,
                    hasNext: chapter.next != null,
                    isDownloaded: chapter.isDownloaded,
                    isVerticalScrollEmbedded: false,
                    initialComments: chapter.isDownloaded
                        ? chapter.comments
                        : (useCached ? _cachedCommentsFor(chapter.uuid) : null),
                    initialTotal: chapter.isDownloaded
                        ? chapter.commentTotal
                        : (useCached
                              ? _cachedCommentTotalFor(chapter.uuid)
                              : null),
                    onCommentsUpdated: chapter.isDownloaded
                        ? null
                        : (comments, total) => _updateCommentCache(
                            chapter.uuid,
                            comments,
                            total,
                            replaceFirstPage: true,
                          ),
                    onCatalog: _showContentsSheet,
                    onOpenFullSheet: () =>
                        _showChapterComments(chapter: chapter),
                    onNextChapter: chapter.next != null
                        ? () => _goChapter(
                            chapter.next,
                            fromChapter: chapter,
                            isNext: true,
                          )
                        : null,
                  );
                }
                return _PageModeChapterEndPage(
                  key: itemKey,
                  chapterName: chapter.name,
                  hasNext: chapter.next != null,
                  commentCount: _commentCountFor(chapter),
                  onCatalog: _showContentsSheet,
                  onComments: () => _showChapterComments(chapter: chapter),
                  onNextChapter: chapter.next != null
                      ? () => _goChapter(
                          chapter.next,
                          fromChapter: chapter,
                          isNext: true,
                        )
                      : null,
                );
              case ReaderSpreadPageItem(:final spreadIndex, :final spread):
                final isActiveSpread = spreadIndex == activeSpreadIndex;
                final allowEnhance = isActiveSpread && !_volumeKeyRapidTurning;
                if (spread.isPaired) {
                  return _buildSpreadLeafRow(
                    spread,
                    key: itemKey,
                    isActiveSpread: isActiveSpread,
                    enhanceActive: allowEnhance,
                    isRtl: isRtl,
                  );
                }
                final g = spread.firstGlobalIndex;
                final (ci, li) = _resolveChainImage(g);
                return RepaintBoundary(
                  key: itemKey,
                  child: Center(
                    child: _buildReaderImageGesture(
                      _chain[ci],
                      li,
                      zoomActive: isActiveSpread,
                      enhanceActive: allowEnhance,
                      zoomController: isActiveSpread
                          ? _activePageZoomController
                          : null,
                    ),
                  ),
                );
            }
          },
        ),
      ),
    );
    return Listener(
      onPointerDown: (_) {
        _flingBrakeGuard.onPointerDown(DateTime.now());
        _overscrollNextTriggeredForGesture = false;
        // 手指触屏即刻拉起 GPU 交互让路，让唯一在途 Tile 在滑过 18px touch-slop 前完成。
        _beginPageTurnInteraction();
      },
      onPointerUp: (_) {
        // 若仅单击未触发 PageView 滚动动画，抬手后短延迟自动解除让路门控。
        _pageSettleTimer?.cancel();
        _pageSettleTimer = Timer(const Duration(milliseconds: 90), () {
          _pageSettleTimer = null;
          if (!mounted || _volumeKeyRapidTurning) return;
          final isScrolling =
              _pageController.hasClients &&
              _pageController.position.isScrollingNotifier.value;
          if (!isScrolling) {
            _endPageTurnInteraction();
          }
        });
      },
      onPointerCancel: (_) {
        if (_volumeKeyRapidTurning) return;
        final isScrolling =
            _pageController.hasClients &&
            _pageController.position.isScrollingNotifier.value;
        if (!isScrolling) {
          _endPageTurnInteraction();
        }
      },
      child: pageView,
    );
  }
}
