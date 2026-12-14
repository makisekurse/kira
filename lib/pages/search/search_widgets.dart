part of '../search_page.dart';

/// 排序行行尾的统一数据源切换按钮（仅「发现」页用，热辣 / 拷贝 / 哔咔三源共用同一视觉组件）。
///
/// - 启用哔咔时展示与 [FilterRowAction] 同款圆角矩形按钮（显示当前源名称 + 下拉箭头），
///   点击弹出三源菜单自由切换；
/// - 隐藏哔咔入口时退化为热辣 ↔ 拷贝一键直切。
class _DiscoverSourceSwitcher extends StatelessWidget {
  final String currentSource;
  final bool allowPica;
  final ValueChanged<String> onSelected;

  const _DiscoverSourceSwitcher({
    required this.currentSource,
    required this.allowPica,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    if (!allowPica) {
      final isCopy = currentSource == 'copy';
      return FilterRowAction(
        icon: Icons.swap_horiz,
        label: isCopy ? l10n.homeSourceCopy : l10n.homeSourceHot,
        tooltip: isCopy ? l10n.switchToHotSource : l10n.switchToCopySource,
        onPressed: () => onSelected(isCopy ? 'hot' : 'copy'),
      );
    }

    final currentLabel = switch (currentSource) {
      'copy' => l10n.homeSourceCopy,
      'pica' => l10n.homeSourcePica,
      _ => l10n.homeSourceHot,
    };

    PopupMenuItem<String> option({
      required String value,
      required String keySuffix,
      required IconData icon,
      required String label,
    }) {
      final selected = currentSource == value;
      return PopupMenuItem<String>(
        key: ValueKey('discover-source-option-$keySuffix'),
        value: value,
        child: Row(
          children: [
            Icon(
              icon,
              size: AppIconSize.md,
              color: selected ? cs.primary : cs.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                label,
                style: selected
                    ? tt.bodyMedium?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                      )
                    : tt.bodyMedium,
              ),
            ),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: AppIconSize.md,
                color: cs.primary,
              ),
          ],
        ),
      );
    }

    return PopupMenuButton<String>(
      key: const ValueKey('discover-source-switcher'),
      tooltip: currentLabel,
      padding: EdgeInsets.zero,
      onSelected: onSelected,
      itemBuilder: (context) => [
        option(
          value: 'hot',
          keySuffix: 'hot',
          icon: Icons.local_fire_department_outlined,
          label: l10n.homeSourceHot,
        ),
        option(
          value: 'copy',
          keySuffix: 'copy',
          icon: Icons.menu_book_rounded,
          label: l10n.homeSourceCopy,
        ),
        option(
          value: 'pica',
          keySuffix: 'pica',
          icon: Icons.bolt_rounded,
          label: l10n.homeSourcePica,
        ),
      ],
      child: Material(
        color: cs.secondaryContainer,
        borderRadius: AppRadius.smR,
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.swap_horiz,
                size: AppIconSize.lg,
                color: cs.onSecondaryContainer,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                currentLabel,
                style: tt.labelLarge?.copyWith(color: cs.onSecondaryContainer),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.arrow_drop_down_rounded,
                size: AppIconSize.lg,
                color: cs.onSecondaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 漫画结果网格，两个标签页共用。
class _ComicGrid extends StatelessWidget {
  final List<Comic> comics;
  final double hp;
  final double cardExtent;
  final bool loadingMore;
  final String scope;
  final void Function(Comic comic, String heroTagBase) onOpen;

  const _ComicGrid({
    required this.comics,
    required this.hp,
    required this.cardExtent,
    required this.loadingMore,
    required this.scope,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(hp, 8, hp, 0),
      sliver: SliverGrid(
        delegate: SliverChildBuilderDelegate((_, i) {
          if (i >= comics.length) {
            return const ComicCardSkeleton();
          }
          final comic = comics[i];
          final heroTagBase = ComicHeroTags.base(
            scope: scope,
            pathWord: comic.pathWord,
            index: i,
          );
          return ComicCard(
            comic: comic,
            heroTagBase: heroTagBase,
            onTap: () => onOpen(comic, heroTagBase),
          );
        }, childCount: comics.length + (loadingMore ? 6 : 0)),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: cardExtent,
          childAspectRatio: 0.55,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
        ),
      ),
    );
  }
}
