part of '../novel_comments_sheet.dart';

extension _NovelCommentsViewPart on _NovelCommentsSheetState {
  Widget _buildList(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return RefreshIndicator(
      onRefresh: _comments.refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onListScrollNotification,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (_comments.loading && _comments.items.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                sliver: SliverList.separated(
                  itemCount: 6,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, _) => const CommentSkeleton(),
                ),
              )
            else if (_comments.error != null && _comments.items.isEmpty)
              SliverErrorRetryView(
                message: _errorMessage(
                  _comments.error,
                  l10n.novelCommentsFailed,
                ),
                onRetry: _comments.refresh,
              )
            else if (_comments.items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: NovelEmptyView(
                  message: l10n.novelNoComments,
                  icon: Icons.chat_bubble_outline,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                sliver: Builder(
                  builder: (context) {
                    // 屏蔽过滤与合并结果经状态缓存，仅在数据/屏蔽/回复数变化时重算。
                    final entries = _groupedEntries;
                    return SliverList.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        return entry.isMerged
                            ? _buildMergedCommentCard(context, entry)
                            : _buildCommentCard(context, entry.primaryComment);
                      },
                    );
                  },
                ),
              ),
            if (_comments.items.isNotEmpty && _comments.hasMore)
              SliverToBoxAdapter(
                child: _comments.error != null
                    ? LoadMoreFooter(
                        loading: false,
                        onPressed: _comments.loadMore,
                        label: l10n.novelLoadMoreFailed,
                        detail: _errorMessage(_comments.error, ''),
                      )
                    : _comments.loading
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Center(child: ExpressiveLoadingIndicator()),
                      )
                    : const SizedBox(height: 32),
              ),
            SliverToBoxAdapter(child: SizedBox(height: _listBottomPadding)),
          ],
        ),
      ),
    );
  }

  /// 向下滚动隐藏，向上滚动或抵达底部时恢复。
  Widget _buildFloatingButtons(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final squareStyle = FilledButton.styleFrom(
      backgroundColor: cs.secondaryContainer,
      foregroundColor: cs.onSecondaryContainer,
      elevation: 6,
      shadowColor: AppShadows.floatingTint(0.22),
      minimumSize: const Size.square(52),
      maximumSize: const Size.square(52),
      fixedSize: const Size.square(52),
      padding: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.smR),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Positioned(
      right: AppSpacing.lg,
      bottom: AppSpacing.lg,
      child: ValueListenableBuilder<bool>(
        valueListenable: _showFloatingButtons,
        builder: (context, visible, child) {
          final duration = adaptiveDuration(
            context,
            const Duration(milliseconds: 220),
          );
          return ExcludeFocus(
            excluding: !visible,
            child: IgnorePointer(
              ignoring: !visible,
              child: ExcludeSemantics(
                excluding: !visible,
                child: AnimatedSlide(
                  offset: visible ? Offset.zero : const Offset(0, 1.2),
                  curve: Curves.easeInOutCubic,
                  duration: duration,
                  child: AnimatedOpacity(
                    key: const ValueKey(
                      'novel-comment-floating-buttons-opacity',
                    ),
                    opacity: visible ? 1 : 0,
                    duration: duration,
                    child: child!,
                  ),
                ),
              ),
            ),
          );
        },
        child: SafeArea(
          top: false,
          child: Row(
            key: _floatingButtonsKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              FilledButton.icon(
                key: const ValueKey('novel-comment-post-action'),
                style: squareStyle.copyWith(
                  backgroundColor: WidgetStatePropertyAll(cs.primary),
                  foregroundColor: WidgetStatePropertyAll(cs.onPrimary),
                  fixedSize: const WidgetStatePropertyAll(Size.fromHeight(52)),
                  minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
                  maximumSize: const WidgetStatePropertyAll(
                    Size.fromHeight(52),
                  ),
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 14),
                  ),
                ),
                onPressed: _posting || !widget.allowPosting
                    ? null
                    : () => _showPostDialog(),
                icon: const Icon(Icons.comment_outlined, size: AppIconSize.lg),
                label: Text(l10n.chapterCommentsComment),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 52,
                    child: Tooltip(
                      message: l10n.backToTop,
                      child: FilledButton(
                        key: const ValueKey('novel-comment-scroll-top-action'),
                        style: squareStyle,
                        onPressed: _scrollToTop,
                        child: const Icon(Icons.arrow_upward_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SizedBox.square(
                    dimension: 52,
                    child: Tooltip(
                      message: l10n.closeButton,
                      child: FilledButton(
                        key: const ValueKey('novel-comment-close-action'),
                        style: squareStyle,
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCommentCard(BuildContext context, NovelComment comment) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final showTime = _settings.showTime && comment.createAt.isNotEmpty;
    final showHeader =
        _settings.showAvatar || _settings.showUserName || showTime;
    final replyState = _replyStateOf(comment.id);
    final canExpandReplies =
        _replyCount(comment, replyState) > 0 || replyState.expanded;
    final displayName = comment.userName.trim().isEmpty
        ? l10n.commentSettingsAnonymousUser
        : comment.userName;

    return Container(
      key: ValueKey('novel-comment-${comment.id}'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: AppRadius.lgR,
        border: Border.all(
          color: cs.outlineVariant.withValues(alpha: 0.6),
          width: 0.8,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 只让主评论内容响应“回复楼主”；回复子树不再被父级
          // GestureDetector 包住，避免点击楼中楼时错误地使用楼主 id。
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _showPostDialog(replyTo: comment),
            onLongPress: () => _showCommentActionMenu(comment),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showHeader) ...[
                  Row(
                    children: [
                      if (_settings.showAvatar) ...[
                        AccountAvatar(avatar: comment.userAvatar, radius: 14),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Expanded(
                        child: _settings.showUserName
                            ? Text(
                                displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tt.labelMedium?.copyWith(
                                  color: cs.onSurfaceVariant.withValues(
                                    alpha: 0.78,
                                  ),
                                  fontWeight: FontWeight.w500,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      if (showTime) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            TimeFormat.relativeOf(comment.createAt, l10n),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant.withValues(
                                alpha: 0.72,
                              ),
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                ExpandableCommentText(
                  key: ValueKey('novel-comment-text-${comment.id}'),
                  text: comment.comment,
                  style: buildCommentBodyStyle(tt, compact: false),
                  backgroundColor: cs.surfaceContainerHigh,
                ),
              ],
            ),
          ),
          if (canExpandReplies) ...[
            const SizedBox(height: 10),
            _buildExpandControl(context, comment, replyState),
          ],
          if (canExpandReplies && replyState.expanded)
            _buildReplySection(context, comment, replyState),
        ],
      ),
    );
  }

  /// 展开/收起控制，样式与漫画评论区一致。
  Widget _buildExpandControl(
    BuildContext context,
    NovelComment comment,
    _NovelReplyState replyState,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return CommentExpandRepliesButton(
      expanded: replyState.expanded,
      label: replyState.expanded
          ? l10n.comicCommentCollapseReplies
          : l10n.novelCommentExpandReplies(_replyCount(comment, replyState)),
      onTap: () => _toggleReplies(comment),
    );
  }

  Widget _buildReplySection(
    BuildContext context,
    NovelComment comment,
    _NovelReplyState replyState,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final totalReplies = _replyCount(comment, replyState);
    return CommentReplySection<NovelComment>(
      replies: replyState.replies,
      totalReplies: totalReplies,
      pageSize: _NovelCommentsSheetState._replyPageSize,
      loading: replyState.loading,
      loadingMore: replyState.loadingMore,
      errorText: replyState.error == null
          ? null
          : _errorMessage(replyState.error, l10n.comicCommentReplyLoadFailed),
      loadMoreLabel: l10n.novelCommentLoadMoreReplies(
        replyState.replies.length,
        totalReplies,
      ),
      onRetryInitial: () => _loadReplies(comment),
      onLoadMore: () => _loadReplies(comment, loadMore: true),
      itemBuilder: (ctx, reply) => _buildReplyItem(ctx, reply, comment),
    );
  }

  Widget _buildReplyItem(
    BuildContext context,
    NovelComment reply,
    NovelComment parentComment,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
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
      avatar: _settings.showAvatar
          ? AccountAvatar(avatar: reply.userAvatar, radius: 11)
          : null,
      replyTargetName: !isReplyToOp && parentUserName.isNotEmpty
          ? parentUserName
          : null,
      timeText: _settings.showTime && reply.createAt.isNotEmpty
          ? TimeFormat.relativeOf(reply.createAt, l10n)
          : null,
      body: ExpandableCommentText(
        key: ValueKey('novel-comment-text-${reply.id}'),
        text: reply.comment,
        style: buildCommentBodyStyle(
          theme.textTheme,
          compact: true,
        )?.copyWith(height: 1.45),
        backgroundColor: theme.colorScheme.surfaceContainerHigh,
      ),
      onTap: () => _showPostDialog(replyTo: reply),
      onLongPress: () => _showCommentActionMenu(reply),
    );
  }
}
