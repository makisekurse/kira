part of '../novel_comments_sheet.dart';

extension _NovelMergedComments on _NovelCommentsSheetState {
  Widget _buildMergedCommentCard(
    BuildContext context,
    NovelCommentDisplayEntry entry,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final hot = entry.count >= 10;
    return Material(
      key: ValueKey('novel-merged-comment-${entry.primaryComment.id}'),
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.lgR,
        side: BorderSide(
          color: hot
              ? AppStatusColors.hotAccent.withValues(alpha: 0.56)
              : cs.outlineVariant.withValues(alpha: 0.6),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showMergedCommentUsers(entry),
        onLongPress: () =>
            _showCommentActionMenu(entry.primaryComment, entry: entry),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: MergedCommentContent(
            count: entry.count,
            names: entry.userNames(),
            avatars: [
              for (final comment in entry.avatarComments())
                AccountAvatar(avatar: comment.userAvatar, radius: 11),
            ],
            showAvatar: _settings.showAvatar,
            showUserName: _settings.showUserName,
            userStyle: tt.labelMedium?.copyWith(
              color: cs.onSurfaceVariant.withValues(alpha: 0.78),
              fontWeight: FontWeight.w500,
            ),
            body: ExpandableCommentText(
              key: ValueKey('novel-merged-text-${entry.primaryComment.id}'),
              text: entry.content,
              backgroundColor: cs.surfaceContainerHigh,
              style: buildCommentBodyStyle(
                tt,
                compact: false,
              )?.copyWith(color: hot ? AppStatusColors.hotAccent : null),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showMergedCommentUsers(NovelCommentDisplayEntry entry) async {
    final generation = _accountGeneration;
    final comments = [...entry.comments]
      ..sort((a, b) => b.createAt.compareTo(a.createAt));
    final selected = await showMergedCommentUsersSheet<NovelComment>(
      context,
      comments: comments,
      createAtOf: (c) => c.createAt,
      showTimeRange: _settings.showTime,
      itemBuilder: (sheetContext, comment, maxWidth) {
        final cs = Theme.of(sheetContext).colorScheme;
        final tt = Theme.of(sheetContext).textTheme;
        return ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth * 0.8, minHeight: 48),
          child: Material(
            color: cs.surfaceContainerHighest,
            borderRadius: AppRadius.mdR,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('novel-merged-member-${comment.id}'),
              onTap: () => Navigator.of(sheetContext).pop(comment),
              onLongPress: () => _showCommentActionMenu(comment),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_settings.showAvatar) ...[
                      AccountAvatar(avatar: comment.userAvatar, radius: 10),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _displayName(comment),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.labelMedium,
                          ),
                          if (_settings.showTime && comment.createAt.isNotEmpty)
                            Text(
                              TimeFormat.relativeOf(
                                comment.createAt,
                                AppLocalizations.of(sheetContext)!,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tt.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (!mounted || generation != _accountGeneration || selected == null) {
      return;
    }
    await _showPostDialog(replyTo: selected);
  }
}
