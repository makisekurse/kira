part of '../reader_page.dart';

extension _ReaderPageMode on _ReaderPageState {
  /// 重建翻页模式的展示页组列表（单页或双页拼页）。
  void _rebuildSpreads({bool? spreadActive}) {
    final active = spreadActive ?? _lastSpreadActive;
    _spreadPages = flattenChainPages(_chain);
    _spreads = buildReaderSpreads(
      pages: _spreadPages,
      spreadEnabled: active,
      naturalSizes: _imageNaturalSizes,
      pairingRestarts: _pairingRestarts,
      firstPageSingle: _user.reader.firstPageSingle,
    );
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

  /// 返回当前展示页组的「快速拼页纠偏」目标（0-based 章内页索引），不可调整时返回 null。
  int? get _currentQuickPairingTarget {
    if (!_isPageMode || !_lastSpreadActive || _spreads.isEmpty) return null;
    final spreadIdx = _currentSpreadIndex;
    if (spreadIdx < 0 || spreadIdx >= _spreads.length) return null;
    return readerQuickPairingTarget(
      pages: _spreadPages,
      spread: _spreads[spreadIdx],
      pairingRestarts: _pairingRestarts,
      naturalSizes: _imageNaturalSizes,
    );
  }

  /// 顶栏一键拼页纠偏：切换当前页组的配页断点并保持当前原始页不动。
  void _toggleQuickPairing() {
    final target = _currentQuickPairingTarget;
    if (target == null || _detail == null) return;
    final chapterUuid = _detail!.uuid;
    final currentList = _pairingRestarts[chapterUuid] ?? const <int>[];
    final result = toggleChapterPairingRestart(currentList, target);
    if (result.updated.isEmpty) {
      _pairingRestarts.remove(chapterUuid);
    } else {
      _pairingRestarts[chapterUuid] = result.updated;
    }
    _relayoutSpreadsPreservingAnchor();
    final l10n = AppLocalizations.of(context)!;
    showToast(
      context,
      result.added
          ? l10n.readerQuickPairingAdjusted
          : l10n.readerQuickPairingRestored,
    );
  }

  /// 图片自然尺寸更新后延迟一帧重算双页布局，确保横图立即拆成单页且不丢当前页。
  void _scheduleSpreadRelayout() {
    if (_spreadRelayoutScheduled) return;
    _spreadRelayoutScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _spreadRelayoutScheduled = false;
      if (!mounted || !_isPageMode || !_lastSpreadActive) return;
      _relayoutSpreadsPreservingAnchor();
    });
  }

  /// 重建双页分组并把 PageController 同步回包含当前原始页的展示页组。
  void _relayoutSpreadsPreservingAnchor({bool? spreadActive}) {
    final anchorGlobal = _currentGlobalPageIndex;
    _rebuildSpreads(spreadActive: spreadActive);
    final targetSpread = spreadIndexForGlobalPage(_spreads, anchorGlobal);
    _setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isPageMode || !_pageController.hasClients) return;
      final current = _pageController.page?.round();
      if (current != targetSpread) {
        _pageController.jumpToPage(targetSpread);
      }
    });
  }

  void _prevPage() {
    if (_detail == null) return;
    if (_spreads.isEmpty && _chain.isNotEmpty) {
      _rebuildSpreads();
    }
    final curSpread = _currentSpreadIndex;
    if (curSpread > 0) {
      final targetSpread = curSpread - 1;
      final spread = _spreads[targetSpread];
      final (ci, li) = _resolveChainImage(spread.firstGlobalIndex);
      _syncActiveChapterFromGlobal(ci);
      _currentPage = li + 1;
      _jumpPageControllerTo(targetSpread);
      _setState(() {});
      _saveReadingHistory();
      return;
    }

    // 已经位于链首第 0 组
    if (_detail!.prev != null && !_continuousReading) {
      _goChapter(_detail!.prev);
    } else if (_detail!.prev != null && _continuousReading) {
      // 链首之前还有上一话：拼接上一话后跳到其末组。
      final prevUuid = _detail!.prev!;
      if (_loadingPrevChainChapter) {
        showToast(
          context,
          AppLocalizations.of(context)!.readerLoadingPrevChapter,
        );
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
          final targetGlobal =
              _chainChapterStart(0) + prevChapter.contents.length - 1;
          final targetSpread = spreadIndexForGlobalPage(_spreads, targetGlobal);
          final anchor = _spreads[targetSpread].firstGlobalIndex;
          final (ci, li) = _resolveChainImage(anchor);
          _syncActiveChapterFromGlobal(ci);
          _currentPage = li + 1;
          if (_isPageMode) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              _jumpPageControllerTo(targetSpread);
            });
          }
          _setState(() {});
          _saveReadingHistory();
        }),
      );
    } else {
      showToast(context, AppLocalizations.of(context)!.readerNoPreviousChapter);
    }
  }

  /// 翻页模式辅助：按设置跳转到目标展示页组下标（无动画/带动画），无 client 时静默跳过。
  void _jumpPageControllerTo(int spreadIndex) {
    if (!_isPageMode || !_pageController.hasClients) return;
    if (_user.readerInstantPageTurn) {
      _pageController.jumpToPage(spreadIndex);
    } else {
      _pageController.animateToPage(
        spreadIndex,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  void _nextPage() {
    if (_detail == null) return;
    if (_spreads.isEmpty && _chain.isNotEmpty) {
      _rebuildSpreads();
    }
    final curSpread = _currentSpreadIndex;
    if (curSpread + 1 < _spreads.length) {
      final targetSpread = curSpread + 1;
      final spread = _spreads[targetSpread];
      final (ci, li) = _resolveChainImage(spread.firstGlobalIndex);
      _syncActiveChapterFromGlobal(ci);
      _currentPage = li + 1;
      _jumpPageControllerTo(targetSpread);
      _setState(() {});
      _saveReadingHistory();
      return;
    }

    // 已到链尾最后一组
    if (_continuousReading) {
      final nextUuid = _chain.last.next;
      if (nextUuid != null && !_loadingNextChainChapter) {
        _appendNextChapterToChain().then((_) {
          if (!mounted) return;
          final newChapterIdx = _chain.length - 1;
          final newStart = _chainChapterStart(newChapterIdx);
          final targetSpread = spreadIndexForGlobalPage(_spreads, newStart);
          _syncActiveChapterFromGlobal(newChapterIdx);
          _currentPage = 1;
          if (_isPageMode) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              _jumpPageControllerTo(targetSpread);
            });
          }
          _setState(() {});
          _saveReadingHistory();
        });
        return;
      }
      if (_loadingNextChainChapter) {
        showToast(
          context,
          AppLocalizations.of(context)!.readerLoadingNextChapter,
        );
        return;
      }
      // 最后一话：跳转到末尾空白页（触发返回目录）
      if (_isPageMode && _pageController.hasClients) {
        final blankPageIndex = _spreads.length;
        if (_user.readerInstantPageTurn) {
          _pageController.jumpToPage(blankPageIndex);
        } else {
          _pageController.animateToPage(
            blankPageIndex,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
          );
        }
      }
      return;
    }
  }

  // ── 翻页模式 ──

  void _handlePageModeTapAt(Offset globalPosition) {
    if (_qualityPanelOpen) return;
    if (_flingBrakeGuard.consumeTap()) return;
    if (_isVerticalPageMode) {
      final screenHeight = MediaQuery.of(context).size.height;
      final y = globalPosition.dy;
      if (y < screenHeight / 3) {
        _prevPage();
      } else if (y > screenHeight * 2 / 3) {
        _nextPage();
      } else {
        _toggleToolbar();
      }
      return;
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final x = globalPosition.dx;
    if (x < screenWidth / 3) {
      _user.readerScrollDirection == 1 ? _nextPage() : _prevPage();
    } else if (x > screenWidth * 2 / 3) {
      _user.readerScrollDirection == 1 ? _prevPage() : _nextPage();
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
    required bool isActiveSpread,
    required bool isRtl,
  }) {
    final visualGlobals = spread.visualGlobalIndices(rtl: isRtl);
    final pairingReady = spread.globalIndices.every((g) {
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
                    retryKey: g,
                    alignment: readerSpreadImageAlignment(
                      leafCount: visualGlobals.length,
                      visualIndex: vi,
                    ),
                    enhanceActive: isActiveSpread,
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
        if (!pairingReady) const Center(child: ExpressiveLoadingIndicator()),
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
      onSingleTap: _handlePageModeTapAt,
      onDoubleTap: (pos) {
        if (_qualityPanelOpen) return;
        final width = MediaQuery.sizeOf(context).width;
        final double sceneX;
        if (pos == null) {
          sceneX = 0;
        } else if (isActiveSpread && _activePageZoomController.zoomed) {
          sceneX =
              (pos.dx - _activePageZoomController.offset.dx) /
              _activePageZoomController.scale;
        } else {
          sceneX = pos.dx;
        }
        final tappedRight = pos != null && sceneX >= width / 2;
        final pickedGlobal = tappedRight && visualGlobals.length == 2
            ? visualGlobals[1]
            : visualGlobals[0];
        final (ci, li) = _resolveChainImage(pickedGlobal);
        _openImageViewer(_chain[ci], li);
      },
      child: zoomed,
    );

    if (readerLongPressZoomTargetForMode(isPageMode: true) !=
        ReaderLongPressZoomTarget.page) {
      return gesture;
    }
    return _buildLongPressZoomSurface(
      gesture,
      active: isActiveSpread && !_pageImageZoomed && !_qualityPanelOpen,
    );
  }

  Widget _buildPageMode() {
    if (_spreads.isEmpty && _chain.isNotEmpty) {
      _rebuildSpreads();
    }
    final instantTurn = _user.readerInstantPageTurn;
    // 当前页被捏合放大或打开画质实时预览时锁定翻页手势：单指拖动交给图片平移。
    final turnGesturesLocked = _pageImageZoomed || _qualityPanelOpen;
    final horizontalDrag =
        instantTurn && !_isVerticalPageMode && !turnGesturesLocked;
    final verticalDrag =
        instantTurn && _isVerticalPageMode && !turnGesturesLocked;
    final totalSpreads = _spreads.length;
    // 最后一话无下一话时，末尾追加一个空白页用于返回目录
    final hasEndBlank = _chain.last.next == null;
    final itemCount = totalSpreads + (hasEndBlank ? 1 : 0);
    final isRtl = _user.readerScrollDirection == 1;
    final activeSpreadIndex = _currentSpreadIndex;

    final pageView = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        _recordFlingBrakeScroll(n);
        if (n is OverscrollNotification && n.overscroll < 0) {
          _maybePrependPrevForPageMode();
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
          onPageChanged: (spreadIndex) {
            // 末尾空白页：返回目录
            if (hasEndBlank && spreadIndex == totalSpreads) {
              if (!_autoAdvancingChapter) {
                _autoAdvancingChapter = true;
                _exitToCatalog();
              }
              return;
            }
            if (spreadIndex < 0 || spreadIndex >= _spreads.length) return;
            final spread = _spreads[spreadIndex];
            final (ci, li) = _resolveChainImage(spread.firstGlobalIndex);
            final chapterChanged = _syncActiveChapterFromGlobal(ci);
            _activePageZoomController.reset();
            _setState(() {
              _currentPage = li + 1;
              _pageImageZoomed = false;
              if (!_isDraggingSlider) {
                _showToolbar = false;
                _systemUi.setToolbarVisible(false);
              }
            });
            _saveReadingHistory();
            _preloadChainImages(ci, li, range: _lastSpreadActive ? 4 : 2);
            // 接近链尾且有下一话：预加载下一话到链中，翻页时即可无缝衔接
            final (lastCi, lastLi) = _resolveChainImage(spread.lastGlobalIndex);
            if (lastCi == _chain.length - 1 &&
                lastLi >= _chain.last.contents.length - 2 &&
                _chain.last.next != null &&
                !_loadingNextChainChapter) {
              _appendNextChapterToChain();
            }
            if (chapterChanged) {
              _preloadComments();
            }
            _maybePrependPrevForPageMode();
          },
          itemBuilder: (_, spreadIdx) {
            if (hasEndBlank && spreadIdx == totalSpreads) {
              return const SizedBox.expand();
            }
            final spread = _spreads[spreadIdx];
            final isActiveSpread = spreadIdx == activeSpreadIndex;
            final (lastCi, lastLi) = _resolveChainImage(spread.lastGlobalIndex);
            final lastChapter = _chain[lastCi];
            final isChapterLastPage = lastLi == lastChapter.contents.length - 1;

            final Widget child;
            if (spread.isPaired) {
              child = _buildSpreadLeafRow(
                spread,
                isActiveSpread: isActiveSpread,
                isRtl: isRtl,
              );
            } else {
              final g = spread.firstGlobalIndex;
              final (ci, li) = _resolveChainImage(g);
              child = Center(
                child: _buildReaderImageGesture(
                  _chain[ci],
                  li,
                  retryKey: g,
                  zoomActive: isActiveSpread,
                  enhanceActive: isActiveSpread,
                  zoomController: isActiveSpread
                      ? _activePageZoomController
                      : null,
                ),
              );
            }

            if (isChapterLastPage) {
              return Column(
                children: [
                  Expanded(child: child),
                  _PageModeEndActions(
                    hasNext: lastChapter.next != null,
                    commentCount: _commentCountFor(lastChapter),
                    onCatalog: _exitToCatalog,
                    onComments: () =>
                        _showChapterComments(chapter: lastChapter),
                    onNextChapter: lastChapter.next != null
                        ? () => _goChapter(lastChapter.next)
                        : null,
                  ),
                ],
              );
            }
            return child;
          },
        ),
      ),
    );
    return Listener(
      onPointerDown: (_) => _flingBrakeGuard.onPointerDown(DateTime.now()),
      child: pageView,
    );
  }
}
