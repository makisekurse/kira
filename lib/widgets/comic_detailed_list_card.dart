import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/comic.dart' hide Theme;
import '../pages/home_page.dart' show ComicCard;
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/time_format.dart';
import 'app_hero.dart';
import 'comic_card_surface.dart';
import 'comic_hero_tags.dart';
import 'cover_image.dart';
import 'shimmer_skeleton.dart';

/// 漫画详细列表卡片（与收藏夹详细列表同款版式）：
/// 左侧 72×98 圆角封面 + 右侧多维信息（书名、作者、阅读进度/题材标签/最新章节或话页信息、热度、更新时间与离线话数）。
class ComicDetailedListCard extends StatelessWidget {
  static final _whitespaceRe = RegExp(r'\s+');

  const ComicDetailedListCard({
    super.key,
    required this.comic,
    this.heroTagBase,
    this.progressChapterName,
    this.extraSubtitle,
    this.themeLabels = const [],
    this.statusLabel,
    this.downloadedCount = 0,
    this.coverOverlay,
    this.highlightLatest = false,
    this.showUnreadWhenNoProgress = false,
    this.showPopular = true,
    required this.onTap,
  });

  final Comic comic;
  final String? heroTagBase;
  final String? progressChapterName;
  final String? extraSubtitle;
  final List<String> themeLabels;
  final String? statusLabel;
  final int downloadedCount;
  final Widget? coverOverlay;
  final bool highlightLatest;
  final bool showUnreadWhenNoProgress;
  final bool showPopular;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final authors = comic.authors
        .map((a) => a.name.trim())
        .where((name) => name.isNotEmpty)
        .join(' / ');
    final progress = progressChapterName?.trim() ?? '';
    final latest = comic.lastChapterName?.trim() ?? '';
    final extra = extraSubtitle?.trim() ?? '';
    final brief = (comic.brief ?? '').replaceAll(_whitespaceRe, ' ').trim();

    final resolvedThemes = <String>[];
    final seenThemes = <String>{};
    for (final raw in [...comic.themes.map((t) => t.name), ...themeLabels]) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !seenThemes.add(trimmed.toLowerCase())) continue;
      resolvedThemes.add(trimmed);
      if (resolvedThemes.length >= 4) break;
    }
    final themesText = resolvedThemes.join(' · ');

    final updatedTime =
        comic.datetimeUpdated != null && comic.datetimeUpdated!.isNotEmpty
        ? TimeFormat.relativeOf(comic.datetimeUpdated!, l10n)
        : '';
    final cleanStatus =
        statusLabel?.trim() ??
        (comic.status?['display']?.toString().trim() ?? '');

    Widget cover = ComicCardSurface(
      child: CoverBrightnessFilter(
        child: CoverImage(url: comic.cover, width: 72, height: 98),
      ),
    );
    if (heroTagBase != null) {
      cover = AppHero(
        tag: ComicHeroTags.cover(heroTagBase!),
        createRectTween: ComicHeroTags.createRectTween,
        placeholderBuilder: (_, heroSize, _) =>
            SizedBox(width: heroSize.width, height: heroSize.height),
        child: cover,
      );
    }
    if (coverOverlay != null) {
      cover = Stack(fit: StackFit.expand, children: [cover, coverOverlay!]);
    }

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 72, height: 98, child: cover),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      comic.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (authors.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        authors,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.meta(tt)
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                    if (progress.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        l10n.bookshelfReadProgress(progress),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(color: cs.onSurface),
                      ),
                    ] else if (showUnreadWhenNoProgress) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        l10n.bookshelfUnreadLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ] else if (extra.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        extra,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ] else if (themesText.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        themesText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (latest.isNotEmpty && latest != extra) ...[
                      const SizedBox(height: 2),
                      Text(
                        l10n.bookshelfLatestChapter(latest),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.meta(tt)?.copyWith(
                          color: highlightLatest
                              ? cs.primary
                              : cs.onSurfaceVariant,
                          fontWeight: highlightLatest
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ] else if (extra.isNotEmpty && themesText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        themesText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.meta(tt)
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ] else if (brief.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        brief,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.meta(tt)
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xs),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (showPopular && comic.popular > 0)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.local_fire_department,
                                size: AppIconSize.xs,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                ComicCard.formatPopular(comic.popular, l10n),
                                style: AppTypography.meta(tt)
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        if (updatedTime.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.schedule,
                                size: AppIconSize.xs,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                updatedTime,
                                style: AppTypography.meta(tt)
                                    ?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        if (cleanStatus.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: AppRadius.xsR,
                            ),
                            child: Text(
                              cleanStatus,
                              style: AppTypography.meta(tt)?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            ),
                          ),
                        if (downloadedCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.secondaryContainer,
                              borderRadius: AppRadius.xsR,
                            ),
                            child: Text(
                              l10n.bookshelfDownloadedChaptersTag(
                                downloadedCount,
                              ),
                              style: AppTypography.meta(tt)?.copyWith(
                                color: cs.onSecondaryContainer,
                                fontSize: 11,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 详细列表单行骨架占位。
class ComicDetailedListCardSkeleton extends StatelessWidget {
  const ComicDetailedListCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const ShimmerShell(
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ShimmerBox(width: 72, height: 98, radius: AppRadius.sm),
              SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(height: 2),
                    ShimmerBox(width: 180, height: 15),
                    SizedBox(height: AppSpacing.xs),
                    ShimmerBox(width: 96, height: 12),
                    SizedBox(height: AppSpacing.sm),
                    ShimmerBox(width: 140, height: 12),
                    SizedBox(height: AppSpacing.sm),
                    ShimmerBox(width: 110, height: 11),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 详细列表模式首屏 Sliver 骨架占位。
class SliverComicDetailedListSkeleton extends StatelessWidget {
  const SliverComicDetailedListSkeleton({
    super.key,
    required this.horizontalPadding,
    this.count = 6,
  });

  final double horizontalPadding;
  final int count;

  @override
  Widget build(BuildContext context) {
    return ShimmerShell(
      child: SliverPadding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          8,
          horizontalPadding,
          0,
        ),
        sliver: SliverList.separated(
          itemCount: count,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (_, _) => const ComicDetailedListCardSkeleton(),
        ),
      ),
    );
  }
}

/// 发现页工具栏行尾紧凑视图切换按钮（网格 ↔ 详细列表一键切换，热辣/拷贝/哔咔三源共用）。
class DiscoverViewModeButton extends StatelessWidget {
  const DiscoverViewModeButton({
    super.key,
    required this.isListView,
    required this.onToggle,
  });

  final bool isListView;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tooltip = isListView
        ? '${l10n.bookshelfSwitchViewTooltip}：${l10n.bookshelfViewGrid3}'
        : '${l10n.bookshelfSwitchViewTooltip}：${l10n.bookshelfViewList}';

    return Tooltip(
      message: tooltip,
      child: Material(
        key: const ValueKey('discover-view-mode-btn'),
        color: isListView ? cs.primaryContainer : cs.secondaryContainer,
        borderRadius: AppRadius.smR,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onToggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 36, minHeight: 34),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Icon(
                  isListView
                      ? Icons.view_agenda_rounded
                      : Icons.grid_view_rounded,
                  size: AppIconSize.md,
                  color: isListView
                      ? cs.onPrimaryContainer
                      : cs.onSecondaryContainer,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
