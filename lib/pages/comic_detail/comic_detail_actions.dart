part of '../comic_detail_page.dart';

extension _ComicDetailActions on _ComicDetailPageState {
  static bool _isUncertainPicaMutationError(Object error) {
    if (error is PicaApiException) {
      if (error.isUnauthorized) return false;
      final code = error.statusCode;
      if (code != null && code >= 400 && code < 500 && code != 429) {
        return false;
      }
    }
    return true;
  }

  Future<void> _toggleCollect() async {
    if (_isPica) {
      if (_collecting) return;
      final prev = _isCollected;
      _setState(() {
        _collecting = true;
        _isCollected = !prev;
      });
      try {
        final collected = await PicaApi().toggleFavourite(widget.pathWord);
        if (mounted) {
          _setState(() {
            _isCollected = collected;
            _picaDetail = _picaDetail?.copyWith(isFavourite: collected);
          });
        }
        PicaApi.notifyFavouriteChanged(
          widget.pathWord,
          isFavourite: collected,
          comic: _picaDetail,
        );
        await _saveCache();
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'comic_detail.pica_toggle_favourite',
          ),
        );
        var reconciled = false;
        if (_isUncertainPicaMutationError(e)) {
          try {
            final latest = await PicaApi().getComicDetail(widget.pathWord);
            if (!mounted) return;
            if (latest.isFavourite != prev) {
              reconciled = true;
              _setState(() {
                _picaDetail = latest;
                _isCollected = latest.isFavourite;
                if (!_picaLiking) _picaLiked = latest.isLiked;
              });
              PicaApi.notifyFavouriteChanged(
                widget.pathWord,
                isFavourite: latest.isFavourite,
                comic: latest,
              );
              await _saveCache();
            }
          } catch (_) {
            // 核对失败时回滚至切换前状态并展示原报错。
          }
        }
        if (!reconciled && mounted) {
          _setState(() => _isCollected = prev);
          showToast(context, e.toString(), isError: true);
        }
      } finally {
        if (mounted) _setState(() => _collecting = false);
      }
      return;
    }

    final comicId = _comic?.uuid;
    if (comicId == null || comicId.isEmpty || _collecting) return;

    final newState = !_isCollected;
    _setState(() {
      _collecting = true;
      _isCollected = newState;
    });
    try {
      await _api.manga.toggleCollect(comicId, collect: newState);
      ComicBookshelfRepository.notifyCollectionChanged(
        widget.pathWord,
        collected: newState,
      );
      await _saveCache();
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_detail.toggle_collect',
        ),
      );
      if (mounted) {
        _setState(() => _isCollected = !newState);
        await _saveCache();
      }
    } finally {
      // 早退时也要解锁，否则一次失败就再也点不动。
      if (mounted) _setState(() => _collecting = false);
    }
  }

  Future<void> _togglePicaLike() async {
    if (!_isPica || _picaLiking) return;
    final prev = _picaLiked;
    _setState(() {
      _picaLiking = true;
      _picaLiked = !prev;
    });
    try {
      final liked = await PicaApi().toggleLike(widget.pathWord);
      if (mounted) {
        final detail = _picaDetail;
        final delta = liked == prev ? 0 : (liked ? 1 : -1);
        _setState(() {
          _picaLiked = liked;
          if (detail != null) {
            final nextLikes = (detail.displayLikes + delta).clamp(0, 1 << 30);
            _picaDetail = detail.copyWith(
              totalLikes: nextLikes,
              likesCount: nextLikes,
              isLiked: liked,
              isFavourite: _isCollected,
            );
          }
        });
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_detail.pica_toggle_like',
        ),
      );
      var reconciled = false;
      if (_isUncertainPicaMutationError(e)) {
        try {
          final latest = await PicaApi().getComicDetail(widget.pathWord);
          if (!mounted) return;
          if (latest.isLiked != prev) {
            reconciled = true;
            _setState(() {
              _picaDetail = latest.copyWith(
                isFavourite: _collecting ? _isCollected : latest.isFavourite,
              );
              _picaLiked = latest.isLiked;
              if (!_collecting) _isCollected = latest.isFavourite;
            });
          }
        } catch (_) {}
      }
      if (!reconciled && mounted) {
        _setState(() => _picaLiked = prev);
        showToast(context, e.toString(), isError: true);
      }
    } finally {
      if (mounted) _setState(() => _picaLiking = false);
    }
  }

  Future<void> _showComicComments() async {
    final comic = _comic;
    if (_isPica) {
      if (comic == null) return;
      await showPicaCommentsSheet(
        context,
        comicId: widget.pathWord,
        comicName: comic.name,
      );
      return;
    }
    final comicId = comic?.uuid;
    if (comic == null || comicId == null || comicId.isEmpty) {
      showToast(
        context,
        AppLocalizations.of(context)!.comicDetailCommentsUnavailable,
        isError: true,
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width),
      backgroundColor: Colors.transparent,
      builder: (_) =>
          ComicCommentsSheet(comicId: comicId, comicName: comic.name),
    );
  }

  void _openAuthorWorks(Author author) {
    if (_isPica) {
      final name = author.name.trim();
      if (name.isEmpty) return;
      context.pushNamed(
        AppRoutes.picaComicList,
        extra: PicaComicListExtra(title: name, author: name),
      );
      return;
    }
    openComicAuthorWorks(context, author);
  }

  void _openThemeWorks(comic_model.Theme theme) {
    final picaParsed = PicaId.parseThemePathWord(theme.pathWord);
    if (picaParsed != null) {
      context.pushNamed(
        AppRoutes.picaComicList,
        extra: PicaComicListExtra(
          title: picaParsed.label,
          category: picaParsed.isCategory ? picaParsed.label : null,
          tag: picaParsed.isCategory ? null : picaParsed.label,
        ),
      );
      return;
    }
    openComicThemeWorks(context, theme);
  }

  void _openPicaChineseTeam(String team) {
    final trimmed = team.trim();
    if (trimmed.isEmpty) return;
    context.pushNamed(
      AppRoutes.picaComicList,
      extra: PicaComicListExtra(title: trimmed, chineseTeam: trimmed),
    );
  }

  void _searchSameComicInPica(Comic comic) {
    final raw = comic.name.trim();
    if (raw.isEmpty) return;
    final cleaned = PicaId.cleanTitleForSearch(raw);
    context.pushNamed(
      AppRoutes.picaSearch,
      extra: PicaSearchExtra(initialQuery: cleaned, rawTitle: raw),
    );
  }

  bool _isChapterDownloaded(String chapterUuid) =>
      _downloads.isDownloaded(widget.pathWord, chapterUuid);

  bool _isChapterQueued(String chapterUuid) =>
      _downloads.isQueued(widget.pathWord, chapterUuid);

  bool _isChapterDownloadable(Chapter chapter) =>
      !_isChapterDownloaded(chapter.uuid) && !_isChapterQueued(chapter.uuid);

  bool _isChapterSelectable(Chapter chapter) => !_isChapterQueued(chapter.uuid);

  void _enterSelectionMode([String? chapterUuid]) {
    _setState(() {
      _selectionMode = true;
      if (chapterUuid != null) {
        _selectedChapterIds.add(chapterUuid);
      }
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedChapterIds.isEmpty) return;
    _setState(() {
      _selectionMode = false;
      _selectedChapterIds.clear();
    });
  }

  void _toggleDownloadSelectionMode() {
    if (_selectionMode) {
      _exitSelectionMode();
      return;
    }
    if (_displayChapters.any(_isChapterSelectable)) {
      _enterSelectionMode();
    }
  }

  void _toggleChapterSelection(Chapter chapter) {
    if (!_isChapterSelectable(chapter)) return;
    _setState(() {
      _selectionMode = true;
      if (_selectedChapterIds.contains(chapter.uuid)) {
        _selectedChapterIds.remove(chapter.uuid);
      } else {
        _selectedChapterIds.add(chapter.uuid);
      }
      if (_selectedChapterIds.isEmpty) {
        _selectionMode = false;
      }
    });
  }

  void _selectAllVisibleDownloadable() {
    final selectableIds = _displayChapters
        .where(_isChapterSelectable)
        .map((chapter) => chapter.uuid)
        .toSet();
    // 若当前已全选则全部取消选中（但保持选中态，便于重新手动选择）。
    final allSelected =
        selectableIds.isNotEmpty &&
        selectableIds.every(_selectedChapterIds.contains);
    _setState(() {
      _selectionMode = true;
      _selectedChapterIds
        ..clear()
        ..addAll(allSelected ? const <String>{} : selectableIds);
    });
  }

  Future<void> _downloadSelectedChapters() async {
    final chapters = _displayChapters
        .where((chapter) => _selectedChapterIds.contains(chapter.uuid))
        .where(_isChapterDownloadable)
        .toList();

    if (chapters.isEmpty) {
      showToast(
        context,
        AppLocalizations.of(context)!.comicDetailSelectUndownloadedChapters,
        isError: true,
      );
      return;
    }

    final added = await _downloads.enqueueChapters(
      pathWord: widget.pathWord,
      comic: _comic!,
      chapters: chapters,
      group: _selectedGroup,
    );
    if (!mounted) return;

    final l10n = AppLocalizations.of(context)!;
    showToast(
      context,
      added > 0
          ? l10n.comicDetailAddedToDownloadQueue(added)
          : l10n.comicDetailSelectedAlreadyDownloadedOrQueued,
    );
    _exitSelectionMode();
  }

  Future<void> _downloadAndSrSelectedChapters() async {
    final comic = _comic;
    if (comic == null) return;
    final chapters = _displayChapters
        .where((chapter) => _selectedChapterIds.contains(chapter.uuid))
        .where(_isChapterSelectable)
        .toList();
    if (chapters.isEmpty) return;

    final hasUndownloaded = chapters.any(_isChapterDownloadable);
    final picked = await showSrProfilePickerSheet(
      context,
      title: hasUndownloaded ? '下载并超分' : '批量离线超分',
      subtitle: hasUndownloaded
          ? '已选 ${chapters.length} 话：未下载章节将在下载完成后自动转入后台超分队列'
          : '已选 ${chapters.length} 话离线章节，将逐话超分并写入独立 WebP 缓存（原图只读不覆盖）',
      confirmLabel: hasUndownloaded ? '开始下载并超分' : '加入超分队列',
    );
    if (picked == null || !mounted) return;

    if (hasUndownloaded) {
      final result = await _srQueue.enqueueDownloadAndSr(
        pathWord: widget.pathWord,
        comic: comic,
        chapters: chapters,
        profile: picked.profile,
        group: _selectedGroup,
        onlyLowRes: picked.onlyLowRes,
      );
      if (!mounted) return;
      showToast(
        context,
        result.srAdded > 0
            ? '已加入下载与超分队列（${result.srAdded} 话 · ${picked.profile.shortLabel}）'
            : '所选章节已在超分队列中',
      );
    } else {
      final comicName = comic.name.isNotEmpty ? comic.name : widget.pathWord;
      final added = await _srQueue.enqueueChapters(
        targets: [
          for (final ch in chapters)
            SrChapterTarget(
              comicPathWord: widget.pathWord,
              comicName: comicName,
              chapterUuid: ch.uuid,
              chapterName: ch.name.isNotEmpty ? ch.name : ch.uuid,
            ),
        ],
        profile: picked.profile,
        onlyLowRes: picked.onlyLowRes,
      );
      if (!mounted) return;
      showToast(
        context,
        added > 0
            ? '已将 $added 话加入后台超分队列（${picked.profile.shortLabel}）'
            : '所选章节已在超分队列中',
      );
    }
    _exitSelectionMode();
  }

  Future<void> _showDownloadSettings() async {
    await showDownloadSettingsSheet(
      context,
      downloads: _downloads,
      novelDownloads: NovelDownloadManager(),
    );
  }

  void _openReader(Chapter chapter) {
    context
        .pushNamed(
          AppRoutes.reader,
          pathParameters: {
            'pathWord': widget.pathWord,
            'chapterUuid': chapter.uuid,
          },
          extra: ReaderExtra(
            comicName: _comic?.name,
            group: _selectedGroup,
            chapterName: chapter.name,
            chapterListPage: _chapterPage,
          ),
        )
        .then((_) => _loadLocalHistory());
  }

  /// 通过系统分享面板分享漫画的 https 落地页链接（见 [KiraLinks.comicShareUrl]），
  /// 接收方点击后由系统或落地页拉起 kira 并打开本漫画详情页。
  Future<void> _shareComic(BuildContext buttonContext) async {
    final l10n = AppLocalizations.of(context)!;
    final name = _comic?.name ?? widget.pathWord;
    if (_isPica) {
      try {
        await SharePlus.instance.share(
          ShareParams(
            text: name,
            subject: name,
            sharePositionOrigin: shareOrigin(buttonContext),
          ),
        );
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'comic_detail.share_pica',
          ),
        );
        if (mounted) {
          showToast(
            context,
            NetworkError.message(e, l10n: l10n),
            isError: true,
          );
        }
      }
      return;
    }
    // 分享面板关闭时 app 恢复前台会触发剪贴板检测；先把自己分享的链接
    // 记为已处理，避免分享者收到自己刚分享的提示。
    unawaited(
      SharedLinkRecord.markHandled(widget.pathWord).catchError(
        (Object error, StackTrace stack) => AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'comic_detail.share_record',
        ),
      ),
    );
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: l10n.comicDetailShareContent(
            name,
            KiraLinks.comicShareUrl(widget.pathWord),
          ),
          subject: name,
          sharePositionOrigin: shareOrigin(buttonContext),
        ),
      );
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_detail.share',
        ),
      );
      if (mounted) {
        showToast(context, NetworkError.message(e, l10n: l10n), isError: true);
      }
    }
  }
}
