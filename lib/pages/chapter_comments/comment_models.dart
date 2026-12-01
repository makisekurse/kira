part of '../chapter_comments_sheet.dart';

class _CommentRow {
  final List<_CommentLayoutItem> items;

  const _CommentRow({required this.items});
}

class _CommentLayoutItem {
  final ChapterCommentDisplayEntry entry;
  final double width;

  const _CommentLayoutItem({required this.entry, required this.width});
}

class _MergedCountTagColors {
  final Color foreground;

  const _MergedCountTagColors({required this.foreground});
}
