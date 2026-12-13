import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/comment_text.dart';
import '../utils/time_format.dart';
import 'app_sheet.dart';
import 'comment_skeleton.dart';
import 'text_controller_scope.dart';

/// 判断楼中楼回复是否直接回复楼主（OP），若是则省略「→ 楼主」提示。
bool isReplyToCommentOp({
  required String? replyParentUserId,
  required String? replyParentUserName,
  required String opUserId,
  required String opUserName,
}) {
  final parentId = replyParentUserId?.trim() ?? '';
  final rootId = opUserId.trim();
  if (parentId.isNotEmpty && rootId.isNotEmpty) return parentId == rootId;
  final parentName = replyParentUserName?.trim() ?? '';
  final rootName = opUserName.trim();
  if (parentName.isNotEmpty && rootName.isNotEmpty) {
    return parentName == rootName;
  }
  return false;
}

/// 合并评论的成员列表底部弹窗，供漫画评论、章节评论、轻小说评论共用。
Future<T?> showMergedCommentUsersSheet<T>(
  BuildContext context, {
  required List<T> comments,
  required String Function(T comment) createAtOf,
  required Widget Function(
    BuildContext sheetContext,
    T comment,
    double maxWidth,
  )
  itemBuilder,
  bool showTimeRange = true,
  bool useAppSheet = true,
  double maxHeightFactor = 0.5,
  double spacing = AppSpacing.sm,
  TextStyle? Function(TextTheme tt, ColorScheme cs)? timeStyleBuilder,
}) {
  final l10n = AppLocalizations.of(context)!;
  final screenHeight = MediaQuery.sizeOf(context).height;

  Widget buildBody(BuildContext sheetContext) {
    final cs = Theme.of(sheetContext).colorScheme;
    final tt = Theme.of(sheetContext).textTheme;
    final hasRange =
        showTimeRange &&
        comments.isNotEmpty &&
        createAtOf(comments.first).isNotEmpty &&
        createAtOf(comments.last).isNotEmpty;
    final timeStyle =
        timeStyleBuilder?.call(tt, cs) ??
        tt.labelSmall?.copyWith(
          color: cs.onSurfaceVariant.withValues(alpha: 0.72),
        );

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasRange)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              '${TimeFormat.relativeOf(createAtOf(comments.last), l10n)} ~ '
              '${TimeFormat.relativeOf(createAtOf(comments.first), l10n)}',
              textAlign: TextAlign.center,
              style: timeStyle,
            ),
          ),
        Flexible(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LayoutBuilder(
                  builder: (ctx, constraints) => Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final c in comments)
                        itemBuilder(ctx, c, constraints.maxWidth),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return useAppSheet ? AppSheet(child: content) : SafeArea(child: content);
  }

  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: useAppSheet ? Colors.transparent : null,
    showDragHandle: !useAppSheet,
    isScrollControlled: true,
    constraints: BoxConstraints(
      minHeight: screenHeight / 3,
      maxHeight: screenHeight * maxHeightFactor,
    ),
    builder: buildBody,
  );
}

/// 发表/回复评论共用对话框内容（搭配 [showDialog] 或 [DialogRoute] 使用）。
///
/// [onSubmit] 返回 `null` 表示成功并关闭对话框，返回 `''` 表示失败但错误已由外部提示
/// （如 Toast），返回非空字符串则显示在输入框下方的 `errorText`。
class CommentPostDialog extends StatefulWidget {
  const CommentPostDialog({
    super.key,
    required this.title,
    required this.hintText,
    required this.submitLabel,
    required this.onSubmit,
    this.replyQuote,
    this.submitKey,
  });

  final String title;
  final String hintText;
  final String submitLabel;
  final String? replyQuote;
  final Key? submitKey;
  final Future<String?> Function(String content) onSubmit;

  @override
  State<CommentPostDialog> createState() => _CommentPostDialogState();
}

class _CommentPostDialogState extends State<CommentPostDialog> {
  bool _submitting = false;
  String? _errorText;

  Future<void> _handleSubmit(TextEditingController controller) async {
    final l10n = AppLocalizations.of(context)!;
    final content = controller.text.trim();
    if (!CommentText.isValid(content)) {
      setState(() => _errorText = l10n.chapterCommentsLengthRange);
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    final error = await widget.onSubmit(content);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _errorText = error.isEmpty ? null : error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final replyQuote = widget.replyQuote;
    return TextControllerScope(
      builder: (dialogContext, controller) => StatefulBuilder(
        builder: (dialogContext, setLocal) {
          final canSubmit =
              !_submitting && CommentText.isValid(controller.text);
          return AlertDialog(
            title: Text(widget.title),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (replyQuote != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(
                          dialogContext,
                        ).colorScheme.surfaceContainerLow,
                        borderRadius: AppRadius.mdR,
                      ),
                      child: Text(
                        replyQuote,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(dialogContext).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  TextField(
                    controller: controller,
                    autofocus: true,
                    enabled: !_submitting,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: CommentText.maxLength,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(CommentText.maxLength),
                    ],
                    textInputAction: TextInputAction.newline,
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      helperText: l10n.chapterCommentsLengthHelper,
                      errorText: _errorText,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      if (_errorText != null) {
                        setState(() => _errorText = null);
                      } else {
                        setLocal(() {});
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: _submitting
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: Text(l10n.cancelButton),
              ),
              FilledButton(
                key: widget.submitKey,
                onPressed: canSubmit ? () => _handleSubmit(controller) : null,
                child: _submitting
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(widget.submitLabel),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 展开/收起楼中楼回复按钮，漫画与轻小说评论区共用。
class CommentExpandRepliesButton extends StatelessWidget {
  const CommentExpandRepliesButton({
    super.key,
    required this.expanded,
    required this.label,
    required this.onTap,
  });

  final bool expanded;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      borderRadius: AppRadius.fullR,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(width: 2),
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 楼中楼回复列表区（含骨架屏、错态重试、空态、分割线与加载更多）。
class CommentReplySection<T> extends StatelessWidget {
  const CommentReplySection({
    super.key,
    required this.replies,
    required this.totalReplies,
    required this.pageSize,
    required this.loading,
    required this.loadingMore,
    required this.errorText,
    required this.loadMoreLabel,
    required this.onRetryInitial,
    required this.onLoadMore,
    required this.itemBuilder,
  });

  final List<T> replies;
  final int totalReplies;
  final int pageSize;
  final bool loading;
  final bool loadingMore;
  final String? errorText;
  final String loadMoreLabel;
  final VoidCallback onRetryInitial;
  final VoidCallback onLoadMore;
  final Widget Function(BuildContext context, T reply) itemBuilder;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final skeletonCount = totalReplies.clamp(1, pageSize);

    return Container(
      margin: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (loading && replies.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Column(
                children: [
                  for (var i = 0; i < skeletonCount; i++) ...[
                    if (i > 0) const SizedBox(height: AppSpacing.md),
                    const CommentReplySkeleton(),
                  ],
                ],
              ),
            ),
          if (errorText != null && replies.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      errorText!,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                  TextButton(
                    onPressed: onRetryInitial,
                    child: Text(l10n.retryButton),
                  ),
                ],
              ),
            ),
          if (!loading && replies.isEmpty && errorText == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                l10n.comicCommentEmptyReplies,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          for (var i = 0; i < replies.length; i++)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Column(
                children: [
                  itemBuilder(context, replies[i]),
                  if (i < replies.length - 1)
                    Divider(
                      height: 24,
                      thickness: 0.5,
                      color: cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                ],
              ),
            ),
          if (errorText != null && replies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextButton.icon(
                onPressed: loadingMore ? null : onLoadMore,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(l10n.comicCommentRetryLoadMoreReplies),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: Size.zero,
                ),
              ),
            ),
          if (errorText == null &&
              replies.isNotEmpty &&
              replies.length < totalReplies)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextButton.icon(
                onPressed: loadingMore ? null : onLoadMore,
                icon: loadingMore
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      )
                    : const Icon(Icons.expand_more_rounded, size: 18),
                label: Text(loadMoreLabel),
                style: TextButton.styleFrom(
                  foregroundColor: cs.primary,
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: Size.zero,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 单条楼中楼回复行（头像 + 用户名/被回复人 + 时间 + 正文）。
class CommentReplyItem extends StatelessWidget {
  const CommentReplyItem({
    super.key,
    required this.displayName,
    required this.body,
    required this.onTap,
    required this.onLongPress,
    this.avatar,
    this.replyTargetName,
    this.timeText,
  });

  final String displayName;
  final Widget? avatar;
  final String? replyTargetName;
  final String? timeText;
  final Widget body;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final userStyle = tt.labelSmall?.copyWith(
      color: cs.onSurfaceVariant.withValues(alpha: 0.78),
      fontWeight: FontWeight.w500,
    );
    final replyTargetStyle = userStyle?.copyWith(
      color: cs.primary.withValues(alpha: 0.9),
      fontWeight: FontWeight.w600,
    );
    final timeStyle = tt.labelSmall?.copyWith(
      color: cs.onSurfaceVariant.withValues(alpha: 0.72),
      fontWeight: FontWeight.w400,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (avatar != null) ...[
            avatar!,
            const SizedBox(width: AppSpacing.sm),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: userStyle,
                            ),
                          ),
                          if (replyTargetName != null &&
                              replyTargetName!.isNotEmpty) ...[
                            const SizedBox(width: AppSpacing.xs),
                            Icon(
                              Icons.arrow_right_alt_rounded,
                              size: 14,
                              color: cs.onSurfaceVariant.withValues(
                                alpha: 0.78,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Flexible(
                              child: Text(
                                replyTargetName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: replyTargetStyle,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (timeText != null && timeText!.isNotEmpty) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        timeText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: timeStyle,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                body,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 评论区空态/加载失败占位视图，供章节评论与漫画评论共用。
class CommentStatePlaceholder extends StatelessWidget {
  const CommentStatePlaceholder({
    super.key,
    required this.title,
    required this.subtitle,
    this.retryLabel,
    this.onRetry,
  });

  final String title;
  final String subtitle;
  final String? retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.forum_outlined, size: 40, color: cs.onSurfaceVariant),
            const SizedBox(height: AppSpacing.md),
            Text(
              title,
              style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (onRetry != null && retryLabel != null) ...[
              const SizedBox(height: AppSpacing.md),
              FilledButton.tonal(onPressed: onRetry, child: Text(retryLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// 键盘弹出时保持顶边不动、底边抬至输入法上方的评论设置底部面板容器。
Future<void> showCommentSettingsModal(
  BuildContext context, {
  required Widget child,
  bool excludeSemantics = false,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Colors.transparent,
  isScrollControlled: true,
  constraints: BoxConstraints(
    maxHeight: MediaQuery.sizeOf(context).height * 0.85,
  ),
  builder: (sheetContext) {
    final sheetSize = MediaQuery.sizeOf(sheetContext);
    final keyboard = MediaQuery.viewInsetsOf(sheetContext).bottom;
    final sheetHeight = (sheetSize.height * 0.85 - keyboard)
        .clamp(0.0, sheetSize.height)
        .toDouble();
    final content = SizedBox(
      width: sheetSize.width,
      height: sheetHeight,
      child: excludeSemantics ? ExcludeSemantics(child: child) : child,
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: content,
      ),
    );
  },
);
