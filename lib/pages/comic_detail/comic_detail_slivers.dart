part of '../comic_detail_page.dart';

extension _ComicDetailSlivers on _ComicDetailPageState {
  List<Widget> _buildInfoSlivers(ColorScheme cs, TextTheme tt, Comic comic) {
    final l10n = AppLocalizations.of(context)!;
    final authors = comic.authors
        .where((author) => author.name.trim().isNotEmpty)
        .toList();
    final filterMatch = ComicContentFilter.matchComic(comic);
    final matchReasons =
        filterMatch?.describeReasons(comicThemes: comic.themes) ?? const [];
    return [
      if (matchReasons.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              0,
            ),
            child: Container(
              key: const ValueKey('comic-detail-filter-notice'),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: cs.errorContainer.withValues(alpha: 0.72),
                borderRadius: AppRadius.mdR,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.visibility_off_outlined,
                    size: AppIconSize.sm,
                    color: cs.onErrorContainer,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      l10n.comicFilterDetailMatchedNotice(
                        matchReasons.join('、'),
                      ),
                      style: tt.bodySmall?.copyWith(color: cs.onErrorContainer),
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(showComicFilterSheet(context)),
                    style: TextButton.styleFrom(
                      foregroundColor: cs.onErrorContainer,
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                      ),
                    ),
                    child: Text(l10n.comicFilterManageAction),
                  ),
                ],
              ),
            ),
          ),
        ),
      // ── 漫画信息卡片 ──
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _hero(
                ComicHeroTags.cover,
                ClipRRect(
                  borderRadius: AppRadius.mdR,
                  child: CoverBrightnessFilter(
                    child: CoverImage(
                      url: comic.cover,
                      width: 120,
                      height: 160,
                      placeholder: ColoredBox(
                        color: cs.surfaceContainerHighest,
                      ),
                      errorWidget: Container(
                        color: cs.surfaceContainerHighest,
                        child: Icon(
                          Icons.broken_image,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      comic.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    if (authors.isNotEmpty ||
                        comic.status != null ||
                        comic.region != null ||
                        comic.themes.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final author in authors)
                            AuthorChip(
                              author: author,
                              onTap: () => _openAuthorWorks(author),
                            ),
                          if (comic.status != null)
                            InfoChip(
                              icon: Icons.timelapse,
                              label: comic.status!['display'] ?? '',
                              color: cs.primaryContainer,
                              textColor: cs.onPrimaryContainer,
                            ),
                          if (comic.region != null)
                            InfoChip(
                              icon: Icons.public,
                              label: comic.region!['display'] ?? '',
                              color: cs.secondaryContainer,
                              textColor: cs.onSecondaryContainer,
                            ),
                          if (_isPica &&
                              _picaDetail != null &&
                              _picaDetail!.chineseTeam.trim().isNotEmpty)
                            GestureDetector(
                              onTap: () => _openPicaChineseTeam(
                                _picaDetail!.chineseTeam,
                              ),
                              child: InfoChip(
                                icon: Icons.translate_rounded,
                                label: l10n.picaDetailChineseTeam(
                                  _picaDetail!.chineseTeam.trim(),
                                ),
                                color: cs.secondaryContainer,
                                textColor: cs.onSecondaryContainer,
                              ),
                            ),
                          if (_isPica &&
                              _picaDetail != null &&
                              _picaDetail!.pagesCount > 0)
                            InfoChip(
                              icon: Icons.collections_outlined,
                              label: l10n.picaDetailPagesCount(
                                _picaDetail!.pagesCount,
                              ),
                              color: cs.surfaceContainerHighest,
                              textColor: cs.onSurfaceVariant,
                            ),
                          for (final theme in comic.themes)
                            ThemeChip(
                              theme: theme,
                              blocked: ComicContentFilter.isThemeInBlocklist(
                                theme.pathWord,
                              ),
                              onTap: () => _openThemeWorks(theme),
                              onLongPress: theme.pathWord.trim().isEmpty
                                  ? null
                                  : () => unawaited(
                                      confirmToggleComicThemeBlock(
                                        context,
                                        pathWord: theme.pathWord,
                                        displayName: theme.name,
                                      ),
                                    ),
                              color: cs.tertiaryContainer,
                              textColor: cs.onTertiaryContainer,
                            ),
                        ],
                      ),
                    if (comic.popular > 0) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.local_fire_department,
                            size: 14,
                            color: cs.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            formatPopularCount(context, comic.popular),
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (_isPica &&
                              _picaDetail != null &&
                              _picaDetail!.displayLikes > 0) ...[
                            const SizedBox(width: AppSpacing.md),
                            Icon(
                              Icons.thumb_up_alt_outlined,
                              size: 13,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              formatPopularCount(
                                context,
                                _picaDetail!.displayLikes,
                              ),
                              style: tt.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    if (comic.datetimeUpdated != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: [
                          Icon(
                            Icons.update,
                            size: 14,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Text(
                            TimeFormat.relativeOf(
                              comic.datetimeUpdated!,
                              AppLocalizations.of(context)!,
                            ),
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      // ── 简介 ──（横屏左栏空间充裕，默认展开；竖屏仍折叠 3 行）
      if (comic.brief != null && comic.brief!.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Builder(
              builder: (context) {
                final expanded =
                    _briefExpanded ||
                    comicDetailUsesTwoPane(MediaQuery.sizeOf(context));
                return GestureDetector(
                  onTap: () =>
                      _setState(() => _briefExpanded = !_briefExpanded),
                  child: Text(
                    comic.brief!,
                    maxLines: expanded ? null : 3,
                    overflow: expanded ? null : TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: _buildDetailActions(comic),
        ),
      ),
    ];
  }

  List<Widget> _buildChapterSlivers(ColorScheme cs, TextTheme tt, Comic comic) {
    return [
      // ── 分组切换 ──
      if (comic.groups != null && comic.groups!.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _totalPages <= 1
                // 无分页时把排序按钮放到分组按钮后面，节省空间
                ? Row(
                    children: [
                      Expanded(child: _buildGroupSegments(comic)),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        child: _refreshingComic
                            ? const Padding(
                                key: ValueKey('comic_detail_refreshing'),
                                padding: EdgeInsets.only(left: 8),
                                child: SizedBox.square(
                                  dimension: 38,
                                  child: Center(
                                    child: SizedBox.square(
                                      dimension: 22,
                                      child: ExpressiveLoadingIndicator(),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(
                                key: ValueKey('comic_detail_not_refreshing'),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: _buildSortButton(cs),
                      ),
                    ],
                  )
                : _buildGroupSegments(comic),
          ),
        ),
      // ── 分页 + 排序 ──
      if (_totalPages > 1)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: List.generate(_totalPages, (i) {
                        final isSelected = i == _chapterPage;
                        final pageButtonShape = RoundedRectangleBorder(
                          borderRadius: AppRadius.mdR,
                        );
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: isSelected
                              ? FilledButton(
                                  onPressed: () {},
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(38, 38),
                                    maximumSize: const Size(38, 38),
                                    fixedSize: const Size(38, 38),
                                    padding: EdgeInsets.zero,
                                    backgroundColor: cs.primary,
                                    foregroundColor: cs.onPrimary,
                                    disabledBackgroundColor: cs.primary,
                                    disabledForegroundColor: cs.onPrimary,
                                    shape: pageButtonShape,
                                    tapTargetSize: MaterialTapTargetSize.padded,
                                    visualDensity: VisualDensity.standard,
                                  ),
                                  child: Text('${i + 1}'),
                                )
                              : FilledButton.tonal(
                                  onPressed: () => _loadChapterPage(i),
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(38, 38),
                                    maximumSize: const Size(38, 38),
                                    fixedSize: const Size(38, 38),
                                    padding: EdgeInsets.zero,
                                    backgroundColor: cs.surfaceContainerHigh,
                                    foregroundColor: cs.onSurfaceVariant,
                                    shape: pageButtonShape,
                                    tapTargetSize: MaterialTapTargetSize.padded,
                                    visualDensity: VisualDensity.standard,
                                  ),
                                  child: Text('${i + 1}'),
                                ),
                        );
                      }),
                    ),
                  ),
                ),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: _refreshingComic
                      ? const Padding(
                          key: ValueKey('comic_detail_refreshing'),
                          padding: EdgeInsets.only(left: 8),
                          child: SizedBox.square(
                            dimension: 38,
                            child: Center(
                              child: SizedBox.square(
                                dimension: 22,
                                child: ExpressiveLoadingIndicator(),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(
                          key: ValueKey('comic_detail_not_refreshing'),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: _buildSortButton(cs),
                ),
              ],
            ),
          ),
        ),
      _buildDownloadToolbar(cs, tt),
      // ── 章节网格 ──
      if (_loadingChapters &&
          (!_keepShowingCachedChapters || _chapters.isEmpty))
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: ExpressiveLoadingIndicator()),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            delegate: SliverChildBuilderDelegate((_, i) {
              final ch = _displayChapters[i];
              return _buildChapterCard(ch);
            }, childCount: _displayChapters.length),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 150,
              mainAxisExtent: chapterTileExtent(
                MediaQuery.textScalerOf(context).scale(1),
              ),
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
          ),
        ),
      if (_isPica && _picaRecommendations.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Builder(
            builder: (context) {
              final l10n = AppLocalizations.of(context)!;
              final route = _picaSettings.effectiveImageRoute;
              final recs = ComicContentFilter.filterPicaComics(
                _picaRecommendations,
                settings: _generalSettings,
                picaSettings: _picaSettings,
              ).visible;
              if (recs.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader(
                      icon: Icons.auto_awesome_outlined,
                      title: l10n.picaDetailRecommendations,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SizedBox(
                      height: 214,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: recs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, i) {
                          final item = recs[i];
                          final recComic = item.toKiraComic(route);
                          final heroBase = ComicHeroTags.base(
                            scope: 'pica-rec',
                            pathWord: recComic.pathWord,
                            index: i,
                          );
                          return SizedBox(
                            width: 112,
                            child: ComicCard(
                              comic: recComic,
                              heroTagBase: heroBase,
                              onTap: () => openPicaComicDetail(
                                context,
                                item,
                                heroTagBase: heroBase,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
      SliverPadding(
        padding: EdgeInsets.only(bottom: _readingActionsBottomPadding),
      ),
    ];
  }
}
