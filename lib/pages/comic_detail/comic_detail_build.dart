part of '../comic_detail_page.dart';

extension _ComicDetailUiBuilders on _ComicDetailPageState {
  Future<void> _refresh() async {
    _exitSelectionMode();
    _chapterPageCache.clear();
    if (_isPica) {
      PicaApi().invalidateEpisodesCache(widget.pathWord);
    }
    await _loadLocalHistory();
    await _loadComic();
  }

  Widget _buildGroupSegments(Comic comic) {
    return SegmentedButton<String>(
      showSelectedIcon: false,
      segments: comic.groups!.entries
          .map(
            (e) => ButtonSegment(
              value: e.key,
              label: Text(
                '${e.value.name}(${e.value.count})',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          )
          .toList(),
      selected: {_selectedGroup},
      onSelectionChanged: (v) async {
        final group = v.first;
        _setState(() => _selectedGroup = group);
        await _loadLocalHistory(group: group);
        await _loadChapterPageForHistory(group: group);
      },
      style: const ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _buildSortButton(ColorScheme cs) {
    return FilledButton.tonal(
      onPressed: () => _setState(() => _reversed = !_reversed),
      style: FilledButton.styleFrom(
        minimumSize: const Size(38, 38),
        maximumSize: const Size(38, 38),
        fixedSize: const Size(38, 38),
        padding: EdgeInsets.zero,
        backgroundColor: cs.surfaceContainerHigh,
        foregroundColor: cs.onSurfaceVariant,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.mdR),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
      ),
      child: Tooltip(
        message: _reversed
            ? AppLocalizations.of(context)!.sortReverse
            : AppLocalizations.of(context)!.sortNormal,
        child: Icon(
          _reversed ? Icons.arrow_downward : Icons.arrow_upward,
          size: 20,
        ),
      ),
    );
  }

  Widget _buildDownloadToolbar(ColorScheme cs, TextTheme tt) {
    final pendingCount = _downloads.pendingCountForComic(widget.pathWord);
    final srActiveCount = _srQueue.activeTaskCountForComic(widget.pathWord);
    final selectedChapters = _displayChapters
        .where((c) => _selectedChapterIds.contains(c.uuid))
        .toList();
    final downloadableSelectedCount = selectedChapters
        .where(_isChapterDownloadable)
        .length;
    final hasUndownloadedSelected = downloadableSelectedCount > 0;

    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: _selectionMode
            ? Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: _displayChapters.any(_isChapterSelectable)
                        ? _selectAllVisibleDownloadable
                        : null,
                    child: Text(AppLocalizations.of(context)!.selectAll),
                  ),
                  FilledButton(
                    onPressed: downloadableSelectedCount == 0
                        ? null
                        : _downloadSelectedChapters,
                    child: Text(
                      AppLocalizations.of(
                        context,
                      )!.comicDetailDownloadSelectedCount(
                        downloadableSelectedCount,
                      ),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('comic-detail-sr-batch-btn'),
                    onPressed: _selectedChapterIds.isEmpty
                        ? null
                        : _downloadAndSrSelectedChapters,
                    icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                    label: Text(
                      hasUndownloadedSelected
                          ? '下载并超分 (${_selectedChapterIds.length})'
                          : '批量超分 (${_selectedChapterIds.length})',
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _showDownloadSettings,
                    child: Text(
                      AppLocalizations.of(context)!.downloadSettingsTitle,
                    ),
                  ),
                ],
              )
            : Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (pendingCount > 0)
                    ActionChip(
                      avatar: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      ),
                      label: Text(
                        AppLocalizations.of(
                          context,
                        )!.comicDetailSequentialDownloading(pendingCount),
                      ),
                      onPressed: () => context
                          .pushNamed(
                            AppRoutes.downloadCenter,
                            queryParameters: {'tab': '2'},
                          )
                          .then((_) => _handleDownloadChanged()),
                    ),
                  if (srActiveCount > 0)
                    ActionChip(
                      avatar: Icon(
                        Icons.auto_awesome_rounded,
                        size: 16,
                        color: cs.primary,
                      ),
                      label: Text('超分队列 ($srActiveCount 话)'),
                      onPressed: () => context
                          .pushNamed(
                            AppRoutes.downloadCenter,
                            queryParameters: {'tab': '2', 'sub': 'sr'},
                          )
                          .then((_) => _loadSrCachedCounts()),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _buildChapterCard(Chapter chapter) {
    final isLastRead = _lastBrowseId == chapter.uuid;
    final isRead = _readChapterUuids.contains(chapter.uuid);
    final isDownloaded = _isChapterDownloaded(chapter.uuid);
    final isQueued = _isChapterQueued(chapter.uuid);
    final isDownloading = _downloads.isDownloading(
      widget.pathWord,
      chapter.uuid,
    );
    final progress = _downloads.progressOf(widget.pathWord, chapter.uuid);
    final isSelected = _selectedChapterIds.contains(chapter.uuid);
    final downloadedSummary = isDownloaded
        ? _downloads.downloadedChapterSummary(widget.pathWord, chapter.uuid)
        : null;
    final singlePicaEpisodePages =
        _isPica &&
            _chapterTotal == 1 &&
            _chapters.length == 1 &&
            (_picaDetail?.pagesCount ?? 0) > 0
        ? _picaDetail!.pagesCount
        : 0;
    final effectivePageCount = chapter.size > 0
        ? chapter.size
        : (downloadedSummary != null && downloadedSummary.pageCount > 0
              ? downloadedSummary.pageCount
              : singlePicaEpisodePages);
    final srInfo = _srChapterCacheInfo[chapter.uuid];
    final hasSrCache =
        isDownloaded &&
        srInfo != null &&
        (effectivePageCount > 0
            ? srInfo.isCompleteFor(effectivePageCount)
            : srInfo.maxPages > 0);

    // 哔咔 /eps 不返回单话页数，size == 0 时不展示无意义的 "0P"，
    // 已下载或单话特例则显示真实页数，其余传 null 由 ChapterCard 垂直居中标题。
    final subtitle = isDownloading && progress != null
        ? AppLocalizations.of(
            context,
          )!.comicDetailDownloadProgress(progress.completed, progress.total)
        : isQueued
        ? AppLocalizations.of(context)!.comicDetailQueued
        : effectivePageCount > 0
        ? '${effectivePageCount}P'
        : null;

    return ChapterCard(
      name: chapter.name,
      subtitle: subtitle,
      isSelected: isSelected,
      isLastRead: isLastRead,
      isRead: isRead,
      isDownloaded: isDownloaded,
      hasSrCache: hasSrCache,
      progressRatio: isDownloading && progress != null ? progress.ratio : null,
      onTap: () {
        if (_selectionMode) {
          _toggleChapterSelection(chapter);
          return;
        }
        _openReader(chapter);
      },
      onLongPress: _selectionMode || !_isChapterSelectable(chapter)
          ? null
          : () => _enterSelectionMode(chapter.uuid),
    );
  }

  Widget _hero(String Function(String base) tagOf, Widget child) {
    final base = widget.heroTagBase;
    if (base == null) return child;
    return AppHero(
      tag: tagOf(base),
      createRectTween: ComicHeroTags.createRectTween,
      placeholderBuilder: _buildHeroPlaceholder,
      child: child,
    );
  }

  Widget _buildHeroPlaceholder(
    BuildContext context,
    Size heroSize,
    Widget child,
  ) {
    return SizedBox(width: heroSize.width, height: heroSize.height);
  }

  Widget _buildDetailActions(Comic comic) {
    final l10n = AppLocalizations.of(context)!;
    final buttonStyle = FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      minimumSize: const Size(0, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
    final picaCommentsCount = _picaDetail?.commentsCount ?? 0;
    final commentLabel = _isPica && picaCommentsCount > 0
        ? '${l10n.chapterCommentsComment}(${formatPopularCountL10n(l10n, picaCommentsCount)})'
        : l10n.chapterCommentsComment;

    Widget actionLabel(String text) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, maxLines: 1, softWrap: false),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed:
                    _selectionMode || _displayChapters.any(_isChapterSelectable)
                    ? _toggleDownloadSelectionMode
                    : null,
                icon: Icon(
                  _selectionMode
                      ? Icons.close
                      : Icons.download_for_offline_outlined,
                  size: 16,
                ),
                label: actionLabel(
                  _selectionMode
                      ? l10n.cancelButton
                      : l10n.downloadActionButton,
                ),
                style: buttonStyle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed:
                    (!_isPica && (comic.uuid == null || comic.uuid!.isEmpty))
                    ? null
                    : _showComicComments,
                icon: const Icon(Icons.forum_outlined, size: 16),
                label: actionLabel(commentLabel),
                style: buttonStyle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed:
                    (!_isPica && (comic.uuid == null || comic.uuid!.isEmpty)) ||
                        _collectStateLoading ||
                        _collecting
                    ? null
                    : _toggleCollect,
                // 用爱心区分「收藏」（服务端）与右上角的「书签」（本地）。
                icon: Icon(
                  _isCollected ? Icons.favorite : Icons.favorite_border,
                  size: 16,
                ),
                label: actionLabel(
                  _isCollected
                      ? l10n.alreadyCollectedLabel
                      : l10n.collectButton,
                ),
                style: buttonStyle,
              ),
            ),
          ],
        ),
        if (_isPica) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _picaLiking ? null : _togglePicaLike,
              icon: Icon(
                _picaLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                size: 18,
              ),
              label: Text(
                _picaDetail != null && _picaDetail!.displayLikes > 0
                    ? '${_picaLiked ? l10n.picaDetailLikedButton : l10n.picaDetailLikeButton} (${_picaDetail!.displayLikes})'
                    : (_picaLiked
                          ? l10n.picaDetailLikedButton
                          : l10n.picaDetailLikeButton),
              ),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ] else if (!_picaSettings.hideEntry &&
            comic.name.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('comic-detail-pica-cross-search'),
              onPressed: () => _searchSameComicInPica(comic),
              icon: const Icon(Icons.manage_search_rounded, size: 18),
              label: Text(l10n.picaCrossSearchAction),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
        if (_favoriteImageCount > 0) ...[
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('comic-detail-favorite-images-btn'),
              onPressed: () {
                context.pushNamed(
                  AppRoutes.favoriteImages,
                  extra: FavoriteImagesExtra(
                    initialWorkGroupKey: 'comic:${widget.pathWord}',
                    initialWorkName: comic.name.trim().isNotEmpty
                        ? comic.name.trim()
                        : widget.pathWord,
                  ),
                );
              },
              icon: const Icon(
                Icons.photo_library_outlined,
                size: 18,
                color: Color(0xFFFF6B8B),
              ),
              label: Text(
                l10n.comicDetailFavoriteImagesEntry(_favoriteImageCount),
              ),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 横屏（宽 > 高且 ≥640）时左右分栏：左侧漫画信息 + 操作按钮，右侧章节列表，
  /// 避免顶部按钮和内容在宽屏下被整行拉满；竖屏维持原单列滚动布局。
  Widget _buildBody(ColorScheme cs, TextTheme tt) {
    final comic = _comic!;
    final size = MediaQuery.sizeOf(context);
    final isWide = comicDetailUsesTwoPane(size);
    final infoSlivers = _buildInfoSlivers(cs, tt, comic);
    final chapterSlivers = _buildChapterSlivers(cs, tt, comic);

    if (!isWide) {
      return RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(slivers: [...infoSlivers, ...chapterSlivers]),
      );
    }

    final leftWidth = comicDetailInfoPaneWidth(size);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: leftWidth,
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                ...infoSlivers,
                const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
              ],
            ),
          ),
        ),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: cs.outlineVariant.withValues(alpha: 0.6),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(slivers: chapterSlivers),
          ),
        ),
      ],
    );
  }
}
