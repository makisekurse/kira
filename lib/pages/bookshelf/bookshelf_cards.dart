part of '../bookshelf_page.dart';

/// 书架专属网格卡片（支持 3 列标准与 4 列紧凑两种密度）。
///
/// 相比通用 [ComicCard]，去掉对已收藏作品意义不大的热度数字，
/// 改为展示追更进度（本地/远端看到第几话或未读+更新时间）与离线下载角标。
class _BookshelfGridCard extends StatelessWidget {
  const _BookshelfGridCard({
    required this.item,
    required this.hasUpdate,
    required this.compact,
    required this.downloadedCount,
    this.progressChapterName,
    this.heroTagBase,
    required this.onTap,
  });

  final BookshelfItem item;
  final bool hasUpdate;
  final bool compact;
  final int downloadedCount;
  final String? progressChapterName;
  final String? heroTagBase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final comic = item.comic;
    final subtitle = _buildProgressSubtitle(l10n);
    final metaStyle = (compact ? tt.labelSmall : AppTypography.meta(tt))
        ?.copyWith(
          color: hasUpdate ? cs.primary : cs.onSurfaceVariant,
          fontSize: compact ? 11 : 12,
        );

    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                _wrapHero(
                  heroTagBase,
                  ComicCardSurface(
                    child: CoverBrightnessFilter(
                      child: CoverImage(
                        url: comic.cover,
                        width: double.infinity,
                        height: double.infinity,
                      ),
                    ),
                  ),
                ),
                if (hasUpdate) const UpdateBadge(),
                if (downloadedCount > 0)
                  Positioned(
                    top: AppSpacing.xs,
                    left: AppSpacing.xs,
                    child: _OfflineMiniBadge(
                      count: downloadedCount,
                      compact: compact,
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: compact ? 4 : 6),
          Text(
            comic.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: compact ? tt.labelMedium : tt.bodySmall,
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: metaStyle,
          ),
        ],
      ),
    );
  }

  String _buildProgressSubtitle(AppLocalizations l10n) {
    final chapter = progressChapterName?.trim() ?? '';
    if (chapter.isNotEmpty) {
      return l10n.bookshelfReadProgress(chapter);
    }
    final updated = item.comic.datetimeUpdated;
    if (updated != null && updated.isNotEmpty) {
      final rel = TimeFormat.relativeOf(updated, l10n);
      return compact ? rel : '${l10n.bookshelfUnreadLabel} · $rel';
    }
    return l10n.bookshelfUnreadLabel;
  }
}

/// 书架详细追更列表卡片：复用共享 [ComicDetailedListCard]，叠加更新红标与最新话高亮。
class _BookshelfListCard extends StatelessWidget {
  const _BookshelfListCard({
    required this.item,
    required this.hasUpdate,
    required this.downloadedCount,
    this.progressChapterName,
    this.heroTagBase,
    required this.onTap,
  });

  final BookshelfItem item;
  final bool hasUpdate;
  final int downloadedCount;
  final String? progressChapterName;
  final String? heroTagBase;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ComicDetailedListCard(
      comic: item.comic,
      heroTagBase: heroTagBase,
      progressChapterName: progressChapterName,
      downloadedCount: downloadedCount,
      coverOverlay: hasUpdate ? const UpdateBadge() : null,
      highlightLatest: hasUpdate,
      showUnreadWhenNoProgress: true,
      showPopular: false,
      statusLabel: '',
      onTap: onTap,
    );
  }
}

class _OfflineMiniBadge extends StatelessWidget {
  const _OfflineMiniBadge({required this.count, required this.compact});

  final int count;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 4 : 5,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.86),
        borderRadius: AppRadius.smR,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.download_done_rounded,
            size: compact ? 11 : 12,
            color: cs.primary,
          ),
          if (!compact) ...[
            const SizedBox(width: 2),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Widget _wrapHero(String? heroTagBase, Widget child) {
  if (heroTagBase == null) return child;
  return AppHero(
    tag: ComicHeroTags.cover(heroTagBase),
    createRectTween: ComicHeroTags.createRectTween,
    placeholderBuilder: (_, heroSize, _) =>
        SizedBox(width: heroSize.width, height: heroSize.height),
    child: child,
  );
}
