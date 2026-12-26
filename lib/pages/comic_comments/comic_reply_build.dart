part of '../comic_comments_sheet.dart';

extension _ComicReplyBuild on _ComicCommentsSheetState {
  Widget _buildReplySection(
    ColorScheme cs,
    TextTheme tt,
    ComicComment comment,
    _ComicReplyState replyState,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final totalReplies = replyState.total > 0
        ? replyState.total
        : comment.replyCount;
    return CommentReplySection<ComicComment>(
      replies: replyState.replies,
      totalReplies: totalReplies,
      pageSize: _ComicCommentsSheetState._replyPageSize,
      loading: replyState.loading,
      loadingMore: replyState.loadingMore,
      errorText: replyState.error == null
          ? null
          : '${l10n.comicCommentReplyLoadFailed}：${replyState.error}',
      loadMoreLabel: l10n.comicCommentLoadMoreReplies(
        replyState.replies.length,
        totalReplies,
      ),
      onRetryInitial: () => _loadReplies(comment),
      onLoadMore: () => _loadReplies(comment, loadMore: true),
      itemBuilder: (_, reply) => _buildReplyItem(cs, tt, reply, comment),
    );
  }

  Widget _buildReplyItem(
    ColorScheme cs,
    TextTheme tt,
    ComicComment reply,
    ComicComment parentComment,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final user = UserManager();
    final isReplyToOp = isReplyToCommentOp(
      replyParentUserId: reply.parentUserId,
      replyParentUserName: reply.parentUserName,
      opUserId: parentComment.userId,
      opUserName: parentComment.userName,
    );
    final parentUserName = reply.parentUserName?.trim() ?? '';
    return CommentReplyItem(
      displayName: reply.userName.trim().isEmpty
          ? l10n.commentSettingsAnonymousUser
          : reply.userName,
      avatar: user.commentShowAvatar
          ? AccountAvatar(
              avatar: reply.userAvatar,
              radius: 11,
              backgroundColor: cs.surfaceContainerHighest,
              iconColor: cs.onSurfaceVariant,
            )
          : null,
      replyTargetName: !isReplyToOp && parentUserName.isNotEmpty
          ? parentUserName
          : null,
      timeText: user.commentShowTime
          ? TimeFormat.relativeOf(reply.createAt, l10n)
          : null,
      body: _buildCommentText(
        reply,
        bodyStyle: buildCommentBodyStyle(
          tt,
          compact: true,
        )?.copyWith(height: 1.45),
        backgroundColor: cs.surfaceContainerHigh,
      ),
      onTap: () => _showPostCommentDialog(replyTo: reply),
      onLongPress: () => _showCommentActionMenu(reply),
    );
  }
}
