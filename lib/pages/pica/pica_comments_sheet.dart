import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../api/pica/pica_api.dart';
import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../models/user_manager.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/time_format.dart';
import '../../utils/toast.dart';
import '../../widgets/account_avatar.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/load_more_footer.dart';

/// 展示哔咔漫画评论弹层（支持置顶评论、点赞、发评论及子回复抽屉）。
Future<void> showPicaCommentsSheet(
  BuildContext context, {
  required String comicId,
  required String comicName,
}) {
  return showAppSheet<void>(
    context,
    child: _PicaCommentsSheetBody(comicId: comicId, comicName: comicName),
  );
}

class _PicaCommentsSheetBody extends StatefulWidget {
  const _PicaCommentsSheetBody({
    required this.comicId,
    required this.comicName,
    this.parentComment,
  });

  final String comicId;
  final String comicName;
  final PicaComment? parentComment;

  @override
  State<_PicaCommentsSheetBody> createState() => _PicaCommentsSheetBodyState();
}

class _PicaCommentsSheetBodyState extends State<_PicaCommentsSheetBody> {
  final _api = PicaApi();
  final _user = UserManager();
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  List<PicaComment> _comments = [];
  final Set<String> _likingCommentIds = {};
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  String? _error;
  int _page = 1;
  int _totalPages = 1;
  int _total = 0;

  bool get _isSubMode => widget.parentComment != null;
  bool get _hasMore => _page < _totalPages;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_loadFirst());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        _loading ||
        _loadingMore ||
        !_hasMore) {
      return;
    }
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 240) {
      unawaited(_loadMore());
    }
  }

  bool _isVisibleComment(PicaComment c) {
    if (_user.isCommentUserBlocked(c.userId, c.userName)) return false;
    if (_user.isCommentBlockedByWord(c.content)) return false;
    if (_user.isCommentGroupSpam(c.content)) return false;
    return true;
  }

  Future<void> _loadFirst() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = _isSubMode
          ? await _api.getSubComments(widget.parentComment!.id)
          : await _api.getComments(widget.comicId);
      if (!mounted) return;
      setState(() {
        _comments = res.items.where(_isVisibleComment).toList();
        _page = res.page;
        _totalPages = res.totalPages;
        _total = res.total;
        _loading = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_comments.load_first',
        ),
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final res = _isSubMode
          ? await _api.getSubComments(widget.parentComment!.id, page: _page + 1)
          : await _api.getComments(widget.comicId, page: _page + 1);
      if (!mounted) return;
      setState(() {
        _comments.addAll(res.items.where(_isVisibleComment));
        _page = res.page;
        _totalPages = res.totalPages;
        _total = res.total;
        _loadingMore = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_comments.load_more',
        ),
      );
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _toggleLike(int index) async {
    if (index < 0 || index >= _comments.length) return;
    final c = _comments[index];
    if (_likingCommentIds.contains(c.id)) return;
    setState(() => _likingCommentIds.add(c.id));
    try {
      final liked = await _api.toggleCommentLike(c.id);
      if (!mounted) return;
      final currentIndex = _comments.indexWhere((item) => item.id == c.id);
      if (currentIndex < 0) return;
      final current = _comments[currentIndex];
      final delta = liked == current.isLiked ? 0 : (liked ? 1 : -1);
      setState(() {
        _comments[currentIndex] = PicaComment(
          id: current.id,
          content: current.content,
          userId: current.userId,
          userName: current.userName,
          userAvatarUrl: current.userAvatarUrl,
          createdAt: current.createdAt,
          likesCount: (current.likesCount + delta).clamp(0, 1 << 30),
          commentsCount: current.commentsCount,
          isLiked: liked,
          isTop: current.isTop,
        );
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_comments.toggle_like',
        ),
      );
      if (mounted) showToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) {
        setState(() => _likingCommentIds.remove(c.id));
      } else {
        _likingCommentIds.remove(c.id);
      }
    }
  }

  Future<void> _send() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending || !PicaSettings().isLoggedIn) return;
    setState(() => _sending = true);
    try {
      if (_isSubMode) {
        await _api.postReply(widget.parentComment!.id, text);
      } else {
        await _api.postComment(widget.comicId, text);
      }
      if (!mounted) return;
      _inputController.clear();
      FocusScope.of(context).unfocus();
      showToast(context, AppLocalizations.of(context)!.picaCommentsPostSuccess);
      await _loadFirst();
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'pica_comments.send',
        ),
      );
      if (mounted) showToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _openSubComments(PicaComment comment) {
    unawaited(
      showAppSheet<void>(
        context,
        child: _PicaCommentsSheetBody(
          comicId: widget.comicId,
          comicName: widget.comicName,
          parentComment: comment,
        ),
      ),
    );
  }

  Widget _buildCommentTile(
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    PicaComment comment, {
    int? index,
    bool isParentHeader = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AccountAvatar(avatar: comment.userAvatarUrl, radius: 16),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (comment.isTop) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: AppRadius.xsR,
                        ),
                        child: Text(
                          l10n.picaCommentsTopBadge,
                          style: tt.labelSmall?.copyWith(
                            color: cs.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                    Expanded(
                      child: Text(
                        comment.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (comment.createdAt.isNotEmpty)
                      Text(
                        TimeFormat.relativeOf(comment.createdAt, l10n),
                        style: tt.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                SelectableText(comment.content, style: tt.bodyMedium),
                if (!isParentHeader && index != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Row(
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _likingCommentIds.contains(comment.id)
                            ? null
                            : () => unawaited(_toggleLike(index)),
                        icon: Icon(
                          comment.isLiked
                              ? Icons.thumb_up_rounded
                              : Icons.thumb_up_outlined,
                          size: 15,
                          color: comment.isLiked
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                        label: Text(
                          '${comment.likesCount}',
                          style: tt.labelSmall,
                        ),
                      ),
                      if (!_isSubMode) ...[
                        const SizedBox(width: AppSpacing.sm),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _openSubComments(comment),
                          icon: Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 15,
                            color: cs.onSurfaceVariant,
                          ),
                          label: Text(
                            comment.commentsCount > 0
                                ? '${comment.commentsCount}'
                                : l10n.picaCommentsSubTitle,
                            style: tt.labelSmall,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _isSubMode
                          ? l10n.picaCommentsSubTitle
                          : (_total > 0
                                ? '${l10n.picaCommentsTitle} ($_total)'
                                : l10n.picaCommentsTitle),
                      style: tt.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.closeButton,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (_isSubMode) ...[
              Container(
                color: cs.surfaceContainerLow,
                child: _buildCommentTile(
                  l10n,
                  cs,
                  tt,
                  widget.parentComment!,
                  isParentHeader: true,
                ),
              ),
              const Divider(height: 1),
            ],
            Expanded(
              child: _loading
                  ? const Center(child: ExpressiveLoadingIndicator())
                  : _error != null
                  ? ErrorRetryView(
                      message: _error,
                      onRetry: () => unawaited(_loadFirst()),
                    )
                  : _comments.isEmpty
                  ? Center(
                      child: Text(
                        l10n.picaCommentsEmpty,
                        style: tt.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _loadFirst,
                      child: ListView.separated(
                        controller: _scrollController,
                        itemCount: _comments.length + 1,
                        separatorBuilder: (_, i) => i < _comments.length - 1
                            ? const Divider(height: 1, indent: 56)
                            : const SizedBox.shrink(),
                        itemBuilder: (context, i) {
                          if (i == _comments.length) {
                            if (!_hasMore && !_loadingMore) {
                              return const SizedBox(height: AppSpacing.md);
                            }
                            return LoadMoreFooter(
                              loading: _loadingMore,
                              onPressed: _loadMore,
                              label: l10n.loadMoreProgress(_page, _totalPages),
                            );
                          }
                          return _buildCommentTile(
                            l10n,
                            cs,
                            tt,
                            _comments[i],
                            index: i,
                          );
                        },
                      ),
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      minLines: 1,
                      maxLines: 3,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: _isSubMode
                            ? l10n.picaCommentsReplyHint(
                                widget.parentComment!.userName,
                              )
                            : l10n.picaCommentsInputHint,
                        filled: true,
                        fillColor: cs.surfaceContainerHighest.withValues(
                          alpha: 0.6,
                        ),
                        border: const OutlineInputBorder(
                          borderRadius: AppRadius.fullR,
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.sm,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  IconButton.filledTonal(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
