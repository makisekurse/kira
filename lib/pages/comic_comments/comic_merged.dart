part of '../comic_comments_sheet.dart';

extension _ComicMerged on _ComicCommentsSheetState {
  /// 点击合并评论：展示成员，按时间从新到旧排列；选中后关闭列表再回复。
  Future<void> _showMergedCommentUsersDialog(
    ComicCommentDisplayEntry entry,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    final comments = [...entry.comments]
      ..sort((a, b) {
        final ta = TimeFormat.tryParse(a.createAt);
        final tb = TimeFormat.tryParse(b.createAt);
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb.compareTo(ta);
      });

    final selected = await showMergedCommentUsersSheet<ComicComment>(
      context,
      comments: comments,
      createAtOf: (c) => c.createAt,
      itemBuilder: (ctx, c, maxWidth) =>
          _buildMergedUserCard(ctx, c, l10n, maxWidth),
    );
    if (!mounted || selected == null) return;
    await _showPostCommentDialog(replyTo: selected);
  }

  /// 合并评论用户卡片：按内容宽度自适应，多个卡片同行排列放不下才换行。
  Widget _buildMergedUserCard(
    BuildContext context,
    ComicComment comment,
    AppLocalizations l10n,
    double maxWidth,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final name = comment.userName.trim();
    final displayName = name.isEmpty ? l10n.commentSettingsAnonymousUser : name;
    final userStyle = buildCommentUserStyle(
      tt,
      cs,
      compact: true,
    )?.copyWith(color: cs.onSurface);
    final timeStyle = tt.labelSmall?.copyWith(color: cs.onSurfaceVariant);
    final borderRadius = BorderRadius.circular(kCommentCardCornerRadius);
    const avatarGap = 6.0;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth * 0.8),
      child: IntrinsicWidth(
        child: Material(
          color: Colors.transparent,
          borderRadius: borderRadius,
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: buildCommentCardDecoration(
              cs,
              highlightAsHot: false,
              withShadow: false,
              backgroundColor: cs.surfaceContainerHighest,
            ),
            child: InkWell(
              key: ValueKey('comic-merged-member-${comment.id}'),
              borderRadius: borderRadius,
              onTap: () => Navigator.of(context).pop(comment),
              onLongPress: () => _showCommentActionMenu(comment),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_user.commentShowAvatar) ...[
                        AccountAvatar(
                          avatar: comment.userAvatar,
                          radius: 10,
                          backgroundColor: cs.surfaceContainerHighest,
                          iconColor: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: avatarGap),
                      ],
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: userStyle,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              TimeFormat.relativeOf(comment.createAt, l10n),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: timeStyle,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
