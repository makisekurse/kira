import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_radius.dart';

/// 评论长按/点击底部操作菜单的结果动作。
enum CommentSheetAction { copy, plusOne, block }

/// 漫画评论区与轻小说评论区共用的操作菜单（复制 / +1 / 屏蔽用户）。
Future<CommentSheetAction?> showCommentActionSheet(
  BuildContext context, {
  required String content,
  required String userName,
  bool canBlock = true,
}) {
  final l10n = AppLocalizations.of(context)!;
  return showModalBottomSheet<CommentSheetAction>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * 0.8,
    ),
    builder: (sheetContext) {
      final cs = Theme.of(sheetContext).colorScheme;
      final tt = Theme.of(sheetContext).textTheme;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    l10n.chapterCommentsActionTitle,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: l10n.closeButton,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: AppRadius.mdR,
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Text(
                  content,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium,
                ),
              ),
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: Text(l10n.copyButton),
                onTap: () =>
                    Navigator.of(sheetContext).pop(CommentSheetAction.copy),
              ),
              ListTile(
                leading: const Icon(Icons.add_comment_outlined),
                title: const Text('+1'),
                subtitle: Text(l10n.chapterCommentsPlusOneSubtitle),
                onTap: () =>
                    Navigator.of(sheetContext).pop(CommentSheetAction.plusOne),
              ),
              if (canBlock)
                ListTile(
                  leading: const Icon(Icons.block_outlined),
                  title: Text(l10n.chapterCommentsBlockUser),
                  subtitle: Text(
                    l10n.chapterCommentsHideUserComments(userName),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(CommentSheetAction.block),
                ),
            ],
          ),
        ),
      );
    },
  );
}
