part of '../chapter_comments_sheet.dart';

class _CommentCard extends StatelessWidget {
  final ChapterCommentDisplayEntry entry;
  final String relativeTime;
  final bool compact;
  final bool showAvatar;
  final bool showUserName;
  final bool showCommentTime;

  /// 长按 / 右键评论时触发（携带触发位置，用于弹出上下文菜单）。
  final void Function(ChapterCommentDisplayEntry entry, Offset position)?
  onLongPress;

  /// 点击合并评论时触发（单条评论不响应点击）。
  final void Function(ChapterCommentDisplayEntry entry)? onTapMerged;

  const _CommentCard({
    required this.entry,
    required this.relativeTime,
    this.compact = false,
    this.showAvatar = true,
    this.showUserName = true,
    this.showCommentTime = true,
    this.onLongPress,
    this.onTapMerged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final horizontalPadding = compact ? 10.0 : 12.0;
    final topPadding = compact ? 8.0 : 12.0;
    final bottomPadding = compact ? 4.0 : 12.0;
    final avatarSize = compact ? 20.0 : 28.0;
    final contentSpacing = compact ? 9.0 : 8.0;
    final userStyle = buildCommentUserStyle(tt, cs, compact: compact);
    final timeStyle = _buildCommentTimeStyle(tt, cs);
    final showMetaRow = showAvatar || showUserName || showCommentTime;
    final isHotMerged = entry.isMerged && isHotMergedComment(entry.count);
    final bodyStyle = buildCommentBodyStyle(
      tt,
      compact: compact,
    )?.copyWith(color: isHotMerged ? AppStatusColors.hotAccent : null);
    // 仅合并评论响应点击：弹出所有发表该评论的用户列表。
    final tapMerged = entry.isMerged && onTapMerged != null
        ? () => onTapMerged!(entry)
        : null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: tapMerged,
      onLongPressStart: onLongPress == null
          ? null
          : (details) => onLongPress!(entry, details.globalPosition),
      onSecondaryTapDown: onLongPress == null
          ? null
          : (details) => onLongPress!(entry, details.globalPosition),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kCommentCardCornerRadius),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            topPadding,
            horizontalPadding,
            bottomPadding,
          ),
          decoration: buildCommentCardDecoration(
            cs,
            highlightAsHot: isHotMerged,
          ),
          child: entry.isMerged
              ? MergedCommentContent(
                  count: entry.count,
                  names: entry.userNames(),
                  avatars: [
                    for (final comment in entry.avatarComments())
                      AccountAvatar(
                        avatar: comment.userAvatar,
                        radius: (compact ? 19 : 22) / 2,
                        backgroundColor: cs.surfaceContainerHighest,
                        iconColor: cs.onSurfaceVariant,
                      ),
                  ],
                  compact: compact,
                  contentSpacing: contentSpacing,
                  userStyle: userStyle,
                  showAvatar: showAvatar,
                  showUserName: showUserName,
                  body: Text(entry.content, style: bodyStyle),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showMetaRow) ...[
                      Row(
                        children: [
                          if (showAvatar) ...[
                            AccountAvatar(
                              avatar: entry.primaryComment.userAvatar,
                              radius: avatarSize / 2,
                              backgroundColor: cs.surfaceContainerHighest,
                              iconColor: cs.onSurfaceVariant,
                            ),
                            SizedBox(width: compact ? 6 : 8),
                          ],
                          if (showUserName)
                            Expanded(
                              child: Text(
                                entry.primaryComment.userName.trim().isEmpty
                                    ? AppLocalizations.of(context)!
                                          .commentSettingsAnonymousUser
                                    : entry.primaryComment.userName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: userStyle,
                              ),
                            ),
                          if (showUserName && showCommentTime)
                            SizedBox(width: compact ? 6 : 8),
                          if (showCommentTime)
                            Text(relativeTime, style: timeStyle),
                        ],
                      ),
                      SizedBox(height: contentSpacing),
                    ],
                    Text(entry.content, style: bodyStyle),
                  ],
                ),
        ),
      ),
    );
  }
}
