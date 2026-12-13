part of '../bookshelf_page.dart';

extension _BookshelfGrids on _BookshelfPageState {
  Widget _buildEmptyState(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.favorite_border,
            size: AppIconSize.display,
            color: cs.onSurfaceVariant,
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            l10n.bookshelfEmpty,
            style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            l10n.goFindSomething(l10n.comicTabLabel),
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.tonalIcon(
            onPressed: () => unawaited(_load(force: true)),
            icon: const Icon(Icons.refresh),
            label: Text(l10n.refreshButton),
          ),
        ],
      ),
    );
  }

  Widget _buildScanningUpdates(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final targetTotal = _total > _items.length ? _total : _items.length;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox.square(
            dimension: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            l10n.bookshelfCheckingUpdatesProgress(_items.length, targetTotal),
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildFilteredEmptyState(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isSearch = _searchQuery.trim().isNotEmpty;
    final isUpdatedFilter = _filter == _BookshelfFilter.updated && !isSearch;
    final icon = isSearch
        ? Icons.search_off_rounded
        : isUpdatedFilter
        ? Icons.check_circle_outline
        : Icons.filter_list_off_rounded;
    final message = isSearch
        ? l10n.bookshelfSearchEmpty
        : isUpdatedFilter
        ? l10n.noComicUpdates
        : l10n.bookshelfFilterEmpty;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.empty, color: cs.onSurfaceVariant),
          const SizedBox(height: AppSpacing.md),
          Text(
            message,
            style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildComicCollection(
    BuildContext context,
    double hp,
    List<BookshelfItem> visible,
  ) {
    if (_viewMode == _BookshelfViewMode.list) {
      return _buildComicList(context, hp, visible);
    }
    return _buildComicGrid(context, hp, visible);
  }

  Widget _buildComicGrid(
    BuildContext context,
    double hp,
    List<BookshelfItem> visible,
  ) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compact = _viewMode == _BookshelfViewMode.grid4;
    final skeletonCount = _loadingMore ? (compact ? 8 : 6) : 0;
    final totalCount = visible.length + skeletonCount;
    final delegate = compact
        ? SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _compactColumnCount(screenWidth),
            childAspectRatio: 0.56,
            mainAxisSpacing: AppSpacing.sm,
            crossAxisSpacing: AppSpacing.sm,
          )
        : SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: ScreenLayout.cardExtent(screenWidth),
            childAspectRatio: 0.54,
            mainAxisSpacing: AppSpacing.md,
            crossAxisSpacing: AppSpacing.md,
          );

    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hp),
      sliver: SliverGrid(
        delegate: SliverChildBuilderDelegate((_, i) {
          if (i >= visible.length) {
            return const ComicCardSkeleton();
          }
          final item = visible[i];
          final heroTagBase = ComicHeroTags.base(
            scope: _filter == _BookshelfFilter.updated
                ? 'bookshelf-updates'
                : 'bookshelf',
            pathWord: item.comic.pathWord,
            index: i,
          );
          return _BookshelfGridCard(
            item: item,
            hasUpdate: _hasUpdate(item),
            compact: compact,
            downloadedCount: _downloadedChapterCount(item),
            progressChapterName: _progressChapterName(item),
            heroTagBase: heroTagBase,
            onTap: () => _openComicDetail(item, heroTagBase),
          );
        }, childCount: totalCount),
        gridDelegate: delegate,
      ),
    );
  }

  Widget _buildComicList(
    BuildContext context,
    double hp,
    List<BookshelfItem> visible,
  ) {
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: hp),
      sliver: SliverList.separated(
        itemCount: visible.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
        itemBuilder: (_, i) {
          final item = visible[i];
          final heroTagBase = ComicHeroTags.base(
            scope: _filter == _BookshelfFilter.updated
                ? 'bookshelf-list-updates'
                : 'bookshelf-list',
            pathWord: item.comic.pathWord,
            index: i,
          );
          return _BookshelfListCard(
            item: item,
            hasUpdate: _hasUpdate(item),
            downloadedCount: _downloadedChapterCount(item),
            progressChapterName: _progressChapterName(item),
            heroTagBase: heroTagBase,
            onTap: () => _openComicDetail(item, heroTagBase),
          );
        },
      ),
    );
  }

  int _compactColumnCount(double screenWidth) {
    final width = ScreenLayout.contentWidth(screenWidth);
    if (width >= 960) return 6;
    if (width >= 600) return 5;
    return 4;
  }

  Future<void> _openComicDetail(BookshelfItem item, String heroTagBase) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final pathWord = item.comic.pathWord;
    unawaited(
      BookshelfUpdateStore.comics.markSeen(pathWord, item.comic.lastChapterId),
    );
    await context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': pathWord},
      extra: ComicDetailExtra(
        initialComic: item.comic,
        heroTagBase: heroTagBase,
        lastBrowseId: item.lastBrowseId,
        lastBrowseName: item.lastBrowseName,
      ),
    );
    if (!mounted) return;
    // 详情返回后不再调用危险的 limit=currentCount 全量重拉：
    // 取消收藏由 ComicBookshelfRepository.collectionChanges 即时移除，
    // 已看基准与本地阅读章节通过轻量本地重读秒级刷新。
    await _reloadLocalChapters();
  }
}
