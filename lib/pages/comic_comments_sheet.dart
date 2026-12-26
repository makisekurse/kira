import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic_comment.dart';
import '../models/user_manager.dart';
import '../theme/app_radius.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../utils/comment_text.dart';
import '../utils/network_error.dart';
import '../utils/time_format.dart';
import '../utils/toast.dart';
import '../widgets/account_avatar.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/app_sheet.dart';
import '../widgets/comment_action_sheet.dart';
import '../widgets/comment_shared_widgets.dart';
import '../widgets/comment_skeleton.dart';
import '../widgets/expandable_comment_text.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/merged_comment_content.dart';
import 'chapter_comments/comment_paging.dart';
import 'chapter_comments/comment_scroll_behavior.dart';
import 'chapter_comments_sheet.dart'
    show CommentFontScaler, CommentSettingsPanel, buildCommentBodyStyle;
import 'comic_comment_display.dart';
part 'comic_comments/comic_actions.dart';
part 'comic_comments/comic_data.dart';
part 'comic_comments/comic_merged.dart';
part 'comic_comments/comic_reply_build.dart';
part 'comic_comments/comment_widgets.dart';

class ComicCommentsSheet extends StatefulWidget {
  final String comicId;
  final String comicName;

  const ComicCommentsSheet({
    super.key,
    required this.comicId,
    required this.comicName,
  });

  @override
  State<ComicCommentsSheet> createState() => _ComicCommentsSheetState();
}

class _ComicCommentsSheetState extends State<ComicCommentsSheet>
    with CommentScrollBehavior<ComicCommentsSheet> {
  static const _replyPageSize = 3;
  static const _listBottomPadding = 80.0;

  final _api = ApiClient();
  final _user = UserManager();

  List<ComicComment> _comments = [];
  List<ComicCommentDisplayEntry> _groupedEntries = const [];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _total = 0;
  int _blockedCount = 0;
  final Map<int, _ComicReplyState> _replyStates = {};

  /// extension part 文件里的成员不是 State 子类成员，不能直接调用受保护的
  /// [setState]，统一经由这个转发方法。
  void _setState(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    _loadComments();
  }

  @override
  bool get canLoadMore =>
      !_loading &&
      !_loadingMore &&
      // 上一页失败后不再由滚动自动重试：失败原因已显示在列表底部，
      // 交给用户显式点击，避免近底滚动反复打同一个失败请求。
      _error == null &&
      _comments.length < _total;

  @override
  void loadMoreComments() => _loadComments(loadMore: true);

  void _scrollToTop() {
    if (scrollController.hasClients) {
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  _ComicReplyState _replyStateOf(int commentId) =>
      _replyStates[commentId] ?? const _ComicReplyState();

  int _knownReplyCount(ComicComment comment) {
    final state = _replyStateOf(comment.id);
    var count = comment.replyCount;
    if (state.total > count) count = state.total;
    if (state.replies.length > count) count = state.replies.length;
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final height = MediaQuery.sizeOf(context).height * 0.85;
    final countLabel = _buildCountLabel(l10n);

    return Align(
      alignment: Alignment.bottomCenter,
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: AppSheet.backgroundColor(cs),
                borderRadius: AppSheet.borderRadius,
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    const AppSheetHandle(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.comicCommentTitle,
                                  style: tt.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: _showCommentSettings,
                                tooltip: l10n.comicCommentSettingsTooltip,
                                icon: const Icon(Icons.tune),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Row(
                            key: const ValueKey('comic-comments-subtitle'),
                            children: [
                              Expanded(
                                child: Text(
                                  widget.comicName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (countLabel.isNotEmpty) ...[
                                const SizedBox(width: AppSpacing.sm),
                                Text(
                                  countLabel,
                                  key: const ValueKey('comic-comments-count'),
                                  maxLines: 1,
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: cs.outlineVariant),
                    Expanded(
                      child: CommentFontScaler(
                        scale: _user.commentFontScale,
                        child: _buildBody(context, cs, tt),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              right: 16,
              bottom: 16,
              child: ValueListenableBuilder<bool>(
                valueListenable: showFloatingButtons,
                builder: (context, showFloatingButtons, child) {
                  final buttonStyle = FilledButton.styleFrom(
                    backgroundColor: cs.secondaryContainer,
                    foregroundColor: cs.onSecondaryContainer,
                    elevation: 6,
                    shadowColor: AppShadows.floatingTint(0.22),
                    minimumSize: const Size(0, 52),
                    maximumSize: const Size.fromHeight(52),
                    fixedSize: const Size.fromHeight(52),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppRadius.smR,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  );

                  return AnimatedSlide(
                    offset: showFloatingButtons
                        ? Offset.zero
                        : const Offset(0, 1.2),
                    curve: Curves.easeInOutCubic,
                    duration: const Duration(milliseconds: 260),
                    child: AnimatedOpacity(
                      opacity: showFloatingButtons ? 1.0 : 0.0,
                      curve: Curves.easeInOutCubic,
                      duration: const Duration(milliseconds: 260),
                      child: SafeArea(
                        top: false,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            FilledButton.icon(
                              style: buttonStyle.copyWith(
                                backgroundColor: WidgetStatePropertyAll(
                                  cs.primary,
                                ),
                                foregroundColor: WidgetStatePropertyAll(
                                  cs.onPrimary,
                                ),
                              ),
                              onPressed: _showPostCommentDialog,
                              icon: const Icon(Icons.comment_outlined),
                              label: Text(l10n.chapterCommentsComment),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox.square(
                                  dimension: 52,
                                  child: FilledButton(
                                    style: buttonStyle.copyWith(
                                      padding: const WidgetStatePropertyAll(
                                        EdgeInsets.zero,
                                      ),
                                      minimumSize: const WidgetStatePropertyAll(
                                        Size.square(52),
                                      ),
                                      maximumSize: const WidgetStatePropertyAll(
                                        Size.square(52),
                                      ),
                                    ),
                                    onPressed: _scrollToTop,
                                    child: const Center(
                                      child: Icon(Icons.arrow_upward_rounded),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.sm),
                                SizedBox.square(
                                  dimension: 52,
                                  child: FilledButton(
                                    style: buttonStyle.copyWith(
                                      padding: const WidgetStatePropertyAll(
                                        EdgeInsets.zero,
                                      ),
                                      minimumSize: const WidgetStatePropertyAll(
                                        Size.square(52),
                                      ),
                                      maximumSize: const WidgetStatePropertyAll(
                                        Size.square(52),
                                      ),
                                    ),
                                    onPressed: () =>
                                        Navigator.of(context).maybePop(),
                                    child: const Center(
                                      child: Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                      ),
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
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 评论区计数文案：全部加载且无屏蔽时显示「N 条」；
  /// 有屏蔽时为「显示数/总数|屏蔽数」，屏蔽为 0 则不显示 |屏蔽数。
  String _buildCountLabel(AppLocalizations l10n) {
    if (_total <= 0) return '';
    final allLoaded = _comments.length + _blockedCount >= _total;
    if (allLoaded && _blockedCount == 0) {
      return l10n.chapterCommentsTotalCount(_total);
    }
    if (_blockedCount > 0) {
      return l10n.chapterCommentsCountWithBlocked(
        _comments.length,
        _total,
        _blockedCount,
      );
    }
    return '${_comments.length}/$_total';
  }

  Widget _buildBody(BuildContext context, ColorScheme cs, TextTheme tt) {
    final l10n = AppLocalizations.of(context)!;
    if (_loading && _comments.isEmpty) {
      return ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, _listBottomPadding),
        itemCount: 6,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, _) => const CommentSkeleton(),
      );
    }

    if (_error != null && _comments.isEmpty) {
      return CommentStatePlaceholder(
        title: l10n.novelCommentsFailed,
        subtitle: _error!,
        retryLabel: l10n.retryButton,
        onRetry: _loadComments,
      );
    }

    if (_comments.isEmpty) {
      return CommentStatePlaceholder(
        title: l10n.chapterCommentsEmptyTitle,
        subtitle: l10n.comicCommentEmptySubtitle,
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: handleScrollNotification,
      child: ListView.separated(
        controller: scrollController,
        physics: CommentScrollBehavior.alwaysDraggablePhysics,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, _listBottomPadding),
        itemCount:
            _groupedEntries.length +
            (_loadingMore || (_error != null && _comments.isNotEmpty) ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, index) {
          if (index == _groupedEntries.length) {
            if (_loadingMore) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: ExpressiveLoadingIndicator()),
              );
            }
            // 翻页失败：保留已加载评论，同时把真实原因和重试入口放到列表底部。
            return LoadMoreFooter(
              loading: false,
              onPressed: () => _loadComments(loadMore: true),
              label: l10n.loadMoreFailed,
              detail: _error,
            );
          }

          final entry = _groupedEntries[index];
          return _buildCommentCard(cs, tt, entry);
        },
      ),
    );
  }

  Widget _buildCommentCard(
    ColorScheme cs,
    TextTheme tt,
    ComicCommentDisplayEntry entry,
  ) {
    final comment = entry.primaryComment;
    final replyState = _replyStateOf(comment.id);
    final canExpandReplies = !entry.isMerged && _knownReplyCount(comment) > 0;
    final user = UserManager();
    final showAvatar = user.commentShowAvatar;
    final showCommentTime = user.commentShowTime;
    final isHotMerged = entry.isMerged && isHotMergedComment(entry.count);
    final bodyStyle = buildCommentBodyStyle(
      tt,
      compact: false,
    )?.copyWith(color: isHotMerged ? AppStatusColors.hotAccent : null);
    final userStyle = buildCommentUserStyle(tt, cs, compact: false);
    final timeStyle = tt.labelSmall?.copyWith(
      color: cs.onSurfaceVariant.withValues(alpha: 0.72),
      fontWeight: FontWeight.w400,
    );

    return GestureDetector(
      key: ValueKey('comic-comment-${comment.id}'),
      onTap: entry.isMerged
          ? () => _showMergedCommentUsersDialog(entry)
          : () => _showPostCommentDialog(replyTo: comment),
      onLongPress: () => _showCommentActionMenuForEntry(entry),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kCommentCardCornerRadius),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          decoration: buildCommentCardDecoration(
            cs,
            highlightAsHot: isHotMerged,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (entry.isMerged)
                MergedCommentContent(
                  count: entry.count,
                  names: entry.userNames(),
                  avatars: [
                    for (final item in entry.avatarComments())
                      AccountAvatar(
                        avatar: item.userAvatar,
                        radius: 11,
                        backgroundColor: cs.surfaceContainerHighest,
                        iconColor: cs.onSurfaceVariant,
                      ),
                  ],
                  userStyle: userStyle,
                  showAvatar: showAvatar,
                  showUserName: user.commentShowUserName,
                  body: ExpandableCommentText(
                    text: entry.content,
                    style: bodyStyle,
                    backgroundColor: cs.surfaceContainerHigh,
                  ),
                )
              else ...[
                Row(
                  children: [
                    if (showAvatar) ...[
                      AccountAvatar(
                        avatar: comment.userAvatar,
                        radius: 14,
                        backgroundColor: cs.surfaceContainerHighest,
                        iconColor: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Expanded(
                      child: Text(
                        comment.userName.trim().isEmpty
                            ? AppLocalizations.of(context)!
                                  .commentSettingsAnonymousUser
                            : comment.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: userStyle,
                      ),
                    ),
                    if (showCommentTime) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        TimeFormat.relativeOf(
                          comment.createAt,
                          AppLocalizations.of(context)!,
                        ),
                        style: timeStyle,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                _buildCommentText(
                  comment,
                  bodyStyle: bodyStyle,
                  backgroundColor: cs.surfaceContainerHigh,
                ),
              ],
              if (canExpandReplies) ...[
                const SizedBox(height: 10),
                _buildCommentActions(cs, tt, comment, replyState),
              ],
              if (canExpandReplies && replyState.expanded)
                _buildReplySection(cs, tt, comment, replyState),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCommentActions(
    ColorScheme cs,
    TextTheme tt,
    ComicComment comment,
    _ComicReplyState replyState,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return CommentExpandRepliesButton(
      expanded: replyState.expanded,
      label: replyState.expanded
          ? l10n.comicCommentCollapseReplies
          : l10n.comicCommentExpandReplies(_knownReplyCount(comment)),
      onTap: () => _toggleReplies(comment),
    );
  }

  Widget _buildCommentText(
    ComicComment comment, {
    required TextStyle? bodyStyle,
    required Color backgroundColor,
  }) {
    return ExpandableCommentText(
      key: ValueKey('comic-comment-text-${comment.id}'),
      text: comment.comment,
      style: bodyStyle,
      backgroundColor: backgroundColor,
    );
  }
}
