import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';

/// 单条书签行的展示数据（供漫画/轻小说书签组卡片共用）。
class BookmarkRowItem {
  const BookmarkRowItem({
    required this.dismissKey,
    required this.tapKey,
    required this.title,
    required this.meta,
    required this.onTap,
    required this.onRemove,
  });

  final Key dismissKey;
  final Key tapKey;
  final String title;
  final String meta;
  final VoidCallback onTap;
  final Future<void> Function() onRemove;
}

/// 书签页共用的作品分组卡片：封面 + 书名 + 继续阅读按钮，下方列出可左滑删除的书签条目。
class BookmarkGroupCard extends StatelessWidget {
  const BookmarkGroupCard({
    super.key,
    required this.groupDismissKey,
    required this.headerTapKey,
    required this.continueButtonKey,
    required this.title,
    required this.cover,
    required this.items,
    required this.onOpenWork,
    required this.onClearGroup,
    this.continueLabel,
    this.onContinue,
    this.disableDismiss = false,
    this.dividerIndent = 10,
    this.useMetaStyleForRow = false,
  });

  final Key groupDismissKey;
  final Key headerTapKey;
  final Key continueButtonKey;
  final String title;
  final Widget cover;
  final List<BookmarkRowItem> items;
  final VoidCallback onOpenWork;
  final Future<void> Function() onClearGroup;
  final String? continueLabel;
  final VoidCallback? onContinue;
  final bool disableDismiss;
  final double dividerIndent;
  final bool useMetaStyleForRow;

  Widget _dismissible({
    required Key key,
    required Widget child,
    required Future<void> Function() onRemove,
    required ColorScheme cs,
  }) => Dismissible(
    key: key,
    direction: disableDismiss
        ? DismissDirection.none
        : DismissDirection.endToStart,
    background: Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: AppSpacing.xl),
      color: cs.errorContainer,
      child: Icon(Icons.delete_outline, color: cs.onErrorContainer),
    ),
    // 等待落盘后由 store 通知刷新；失败或保留组头时不提前移除。
    confirmDismiss: (_) async {
      await onRemove();
      return false;
    },
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final metaStyle =
        (useMetaStyleForRow ? AppTypography.meta(tt) : tt.bodySmall)?.copyWith(
          color: cs.onSurfaceVariant,
        );

    return Card(
      margin: EdgeInsets.zero,
      color: cs.surfaceBright,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _dismissible(
            key: groupDismissKey,
            cs: cs,
            onRemove: onClearGroup,
            child: InkWell(
              key: headerTapKey,
              onTap: onOpenWork,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: AspectRatio(aspectRatio: 0.72, child: cover),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            l10n.bookmarksCount(items.length),
                            style: tt.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (continueLabel != null && onContinue != null) ...[
                      const SizedBox(width: AppSpacing.sm),
                      FilledButton.tonalIcon(
                        key: continueButtonKey,
                        onPressed: onContinue,
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            continueLabel!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.surfaceContainerHighest,
                          foregroundColor: cs.onSurfaceVariant,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                          ),
                          // 高度对齐详情页 FAB（48），压扁会显得局促。
                          minimumSize: const Size(0, 48),
                          textStyle: tt.bodySmall,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (items.isNotEmpty) ...[
            Divider(height: 1, indent: dividerIndent, endIndent: dividerIndent),
            for (final item in items)
              _dismissible(
                key: item.dismissKey,
                cs: cs,
                onRemove: item.onRemove,
                child: InkWell(
                  key: item.tapKey,
                  onTap: item.onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.bookmark,
                          size: AppIconSize.sm,
                          color: cs.primary,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.bodyMedium,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text(item.meta, maxLines: 1, style: metaStyle),
                        const SizedBox(width: AppSpacing.sm),
                        Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// 书签页空态 / 搜索无结果占位视图（漫画与轻小说书签页共用）。
class BookmarkEmptyView extends StatelessWidget {
  const BookmarkEmptyView({
    super.key,
    required this.searching,
    required this.emptySubtitle,
  });

  final bool searching;
  final String emptySubtitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching ? Icons.search_off : Icons.bookmark_border,
              size: AppIconSize.display,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              searching ? l10n.bookmarksSearchEmpty : l10n.bookmarksEmptyTitle,
              textAlign: TextAlign.center,
              style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (!searching) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                emptySubtitle,
                textAlign: TextAlign.center,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
