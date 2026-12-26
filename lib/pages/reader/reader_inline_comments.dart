import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../l10n/app_localizations.dart';
import '../../models/chapter_comment.dart';
import '../../models/user_manager.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/reader_chrome.dart';
import '../../utils/app_logger.dart';
import '../../utils/chapter_comment_paging.dart';
import '../../utils/network_error.dart';
import '../../utils/time_format.dart';
import '../../utils/toast.dart';
import '../../widgets/text_controller_scope.dart';
import '../chapter_comment_display.dart';
import '../chapter_comments/comment_paging.dart';

/// 漫画章末内嵌评论区（拷贝同款）：
/// - 翻页模式 / 横向滚动模式下作为独立整页渲染（内部可纵向滚动评论列表，横向翻页即切下一话）；
/// - 纵向滚动模式下以非滚动流式卡片块直接嵌在末图下方，用户顺滑下滑即可看完评论并继续进入下一话。
class ReaderInlineCommentsView extends StatefulWidget {
  final String chapterUuid;
  final String chapterName;
  final bool hasNext;
  final bool isDownloaded;
  final bool isVerticalScrollEmbedded;
  final List<ChapterComment>? initialComments;
  final int? initialTotal;
  final void Function(List<ChapterComment> comments, int total)?
  onCommentsUpdated;
  final VoidCallback onCatalog;
  final VoidCallback onOpenFullSheet;
  final VoidCallback? onNextChapter;

  const ReaderInlineCommentsView({
    super.key,
    required this.chapterUuid,
    required this.chapterName,
    required this.hasNext,
    required this.isDownloaded,
    required this.isVerticalScrollEmbedded,
    this.initialComments,
    this.initialTotal,
    this.onCommentsUpdated,
    required this.onCatalog,
    required this.onOpenFullSheet,
    this.onNextChapter,
  });

  @override
  State<ReaderInlineCommentsView> createState() =>
      _ReaderInlineCommentsViewState();
}

class _ReaderInlineCommentsViewState extends State<ReaderInlineCommentsView> {
  final _api = ApiClient();
  final _user = UserManager();
  final _scrollController = ScrollController();

  List<ChapterComment> _comments = const [];
  List<ChapterCommentDisplayEntry> _entries = const [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initFromWidget();
  }

  @override
  void didUpdateWidget(covariant ReaderInlineCommentsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chapterUuid != widget.chapterUuid) {
      _initFromWidget();
      return;
    }
    if (widget.initialComments != null &&
        widget.initialComments!.length > _comments.length) {
      _comments = List<ChapterComment>.from(widget.initialComments!);
      _total = widget.initialTotal ?? _comments.length;
      _loading = false;
      _error = null;
      _rebuildEntries();
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _initFromWidget() {
    if (widget.initialComments != null) {
      _comments = List<ChapterComment>.from(widget.initialComments!);
      _total = widget.initialTotal ?? _comments.length;
      _loading = false;
      _error = null;
      _rebuildEntries();
      return;
    }
    if (widget.isDownloaded) {
      _comments = const [];
      _entries = const [];
      _total = 0;
      _loading = false;
      _error = null;
      return;
    }
    _comments = const [];
    _entries = const [];
    _total = 0;
    _loading = true;
    _error = null;
    unawaited(_loadComments());
  }

  void _rebuildEntries() {
    if (_comments.isEmpty) {
      _entries = const [];
      return;
    }
    final filtered = _comments
        .where(
          (c) =>
              !_user.isCommentUserBlocked(c.userId, c.userName.trim()) &&
              !_user.isCommentBlockedByWord(c.comment) &&
              !_user.isCommentGroupSpam(c.comment),
        )
        .toList();
    _entries = groupChapterComments(filtered);
  }

  Future<void> _loadComments({bool loadMore = false}) async {
    if (widget.isDownloaded) return;
    if (loadMore) {
      if (_loading || _loadingMore || _comments.length >= _total) return;
      setState(() {
        _loadingMore = true;
        _error = null;
      });
    } else {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final data = await _api.manga.getChapterComments(
        widget.chapterUuid,
        limit: chapterCommentPageSize,
        offset: loadMore ? _comments.length : 0,
      );
      if (!mounted) return;
      final merged = loadMore
          ? appendDedupedById(_comments, data.list, (c) => c.id)
          : data.list;
      setState(() {
        _comments = merged;
        _total = data.total < merged.length ? merged.length : data.total;
        _loading = false;
        _loadingMore = false;
        _error = null;
        _rebuildEntries();
      });
      widget.onCommentsUpdated?.call(
        List<ChapterComment>.from(_comments),
        _total,
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader_inline_comments.load',
        ),
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = NetworkError.describe(error);
      });
    }
  }

  Future<void> _showQuickPostDialog() async {
    final l10n = AppLocalizations.of(context)!;
    if (!_user.isLoggedIn) {
      showToast(context, l10n.chapterCommentsLoginRequiredToPost);
      return;
    }
    final posted = await showDialog<String>(
      context: context,
      builder: (ctx) => TextControllerScope(
        builder: (ctx, controller) => AlertDialog(
          title: Text(l10n.readerInlineCommentsWrite),
          content: TextField(
            controller: controller,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            maxLength: 200,
            decoration: InputDecoration(
              hintText: l10n.chapterCommentsPostHint,
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.cancelButton),
            ),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isEmpty) return;
                Navigator.pop(ctx, text);
              },
              child: Text(l10n.chapterCommentsPublish),
            ),
          ],
        ),
      ),
    );
    if (posted == null || posted.isEmpty || !mounted) return;
    try {
      await _api.manga.postChapterComment(widget.chapterUuid, posted);
      if (!mounted) return;
      showToast(context, l10n.chapterCommentsPosted);
      await _loadComments();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader_inline_comments.post',
        ),
      );
      if (!mounted) return;
      showToast(
        context,
        NetworkError.message(error, l10n: l10n),
        isError: true,
      );
    }
  }

  Widget _buildHeader(BuildContext context, AppLocalizations l10n) {
    final totalCount = _total > 0 ? _total : _comments.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.chapterName.trim().isNotEmpty)
                  Text(
                    widget.chapterName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ReaderChrome.onSurfaceMuted,
                      fontSize: 12,
                    ),
                  ),
                const SizedBox(height: 2),
                Text(
                  totalCount > 0
                      ? '${l10n.readerInlineCommentsTitle} ($totalCount)'
                      : l10n.readerInlineCommentsTitle,
                  style: const TextStyle(
                    color: ReaderChrome.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (!widget.isDownloaded)
            IconButton(
              tooltip: l10n.readerInlineCommentsWrite,
              onPressed: _showQuickPostDialog,
              icon: const Icon(
                Icons.edit_outlined,
                color: ReaderChrome.onSurfaceMuted,
                size: 20,
              ),
            ),
          TextButton.icon(
            onPressed: widget.onOpenFullSheet,
            style: TextButton.styleFrom(
              foregroundColor: ReaderChrome.onSurfaceMuted,
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.open_in_full_rounded, size: 16),
            label: Text(l10n.readerInlineCommentsOpenFull),
          ),
        ],
      ),
    );
  }

  Widget _buildCommentTile(
    BuildContext context,
    ChapterCommentDisplayEntry entry,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final primary = entry.primaryComment;
    final showAvatar = _user.commentShowAvatar;
    final showUserName = _user.commentShowUserName;
    final showTime = _user.commentShowTime;
    final fontScale = _user.commentFontScale;
    final relativeTime = TimeFormat.relativeOf(entry.createAt, l10n);
    final userName = primary.userName.trim().isEmpty
        ? l10n.commentSettingsAnonymousUser
        : primary.userName.trim();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: ReaderChrome.actionFill,
        borderRadius: AppRadius.mdR,
        border: Border.all(color: ReaderChrome.actionBorder, width: 0.7),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showAvatar || showUserName || showTime || entry.isMerged) ...[
            Row(
              children: [
                if (showAvatar && primary.userAvatar.isNotEmpty) ...[
                  Builder(
                    builder: (context) {
                      final avatarPx =
                          (22 * MediaQuery.devicePixelRatioOf(context))
                              .round()
                              .clamp(44, 128);
                      return ClipOval(
                        child: CachedNetworkImage(
                          imageUrl: primary.userAvatar,
                          width: 22,
                          height: 22,
                          memCacheWidth: avatarPx,
                          memCacheHeight: avatarPx,
                          fit: BoxFit.cover,
                          errorWidget: (_, _, _) => const Icon(
                            Icons.person_outline,
                            size: 16,
                            color: ReaderChrome.onSurfaceMuted,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                if (showUserName)
                  Expanded(
                    child: Text(
                      userName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ReaderChrome.onSurfaceMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (entry.isMerged) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.22),
                      borderRadius: AppRadius.fullR,
                    ),
                    child: Text(
                      '×${entry.count}',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                if (showTime && relativeTime.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    relativeTime,
                    style: const TextStyle(
                      color: ReaderChrome.onSurfaceSubtle,
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
          ],
          Text(
            entry.content,
            style: TextStyle(
              color: ReaderChrome.onSurface,
              fontSize: 14 * fontScale,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterBar(BuildContext context, AppLocalizations l10n) {
    final hint = widget.hasNext
        ? (widget.isVerticalScrollEmbedded
              ? l10n.readerInlineCommentsScrollNext
              : l10n.readerContinuePageNextChapter)
        : l10n.readerAlreadyLastChapter;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: widget.onCatalog,
                style: OutlinedButton.styleFrom(
                  foregroundColor: ReaderChrome.onSurface,
                  side: const BorderSide(color: ReaderChrome.actionBorder),
                ),
                icon: const Icon(Icons.list, size: 18),
                label: Text(l10n.chapterCommentsCatalog),
              ),
              if (widget.hasNext && widget.onNextChapter != null)
                FilledButton.icon(
                  onPressed: widget.onNextChapter,
                  icon: const Icon(Icons.skip_next, size: 18),
                  label: Text(l10n.chapterCommentsNext),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: ReaderChrome.onSurfaceSubtle,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusContent(BuildContext context, AppLocalizations l10n) {
    if (_loading && _entries.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 36),
        child: Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2.2),
          ),
        ),
      );
    }
    if (_error != null && _entries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.forum_outlined,
              size: 32,
              color: ReaderChrome.onSurfaceMuted,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              _error!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: ReaderChrome.onSurfaceMuted,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton(
              onPressed: () => _loadComments(),
              child: Text(l10n.retryButton),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.forum_outlined,
            size: 32,
            color: ReaderChrome.onSurfaceSubtle,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            l10n.chapterCommentsEmptyTitle,
            style: const TextStyle(
              color: ReaderChrome.onSurfaceMuted,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildLoadMoreButton(AppLocalizations l10n) {
    if (widget.isDownloaded || _comments.length >= _total || _total <= 0) {
      return null;
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Center(
        child: OutlinedButton(
          onPressed: _loadingMore ? null : () => _loadComments(loadMore: true),
          style: OutlinedButton.styleFrom(
            foregroundColor: ReaderChrome.onSurface,
            side: const BorderSide(color: ReaderChrome.actionBorder),
          ),
          child: _loadingMore
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  l10n.readerInlineCommentsExpandMore(_comments.length, _total),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final loadMoreButton = _buildLoadMoreButton(l10n);

    if (widget.isVerticalScrollEmbedded) {
      return Container(
        key: ValueKey('reader-inline-comments-embedded-${widget.chapterUuid}'),
        color: ReaderChrome.surface,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 1, color: ReaderChrome.actionBorder),
            _buildHeader(context, l10n),
            if (_entries.isEmpty)
              _buildStatusContent(context, l10n)
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _entries.length; i++) ...[
                      _buildCommentTile(context, _entries[i]),
                      if (i != _entries.length - 1)
                        const SizedBox(height: AppSpacing.sm),
                    ],
                    ?loadMoreButton,
                  ],
                ),
              ),
            _buildFooterBar(context, l10n),
            const Divider(height: 1, color: ReaderChrome.actionBorder),
          ],
        ),
      );
    }

    // 翻页模式 / 横向滚动模式：整页独立渲染，评论列表独立纵向滚动，
    // 横向手势保留给外层 PageView / 横向列表顺滑翻到下一话。
    return ColoredBox(
      key: ValueKey('reader-inline-comments-page-${widget.chapterUuid}'),
      color: ReaderChrome.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, l10n),
            const Divider(height: 1, color: ReaderChrome.actionBorder),
            Expanded(
              child: _entries.isEmpty
                  ? Center(child: _buildStatusContent(context, l10n))
                  : NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (!_loading &&
                            !_loadingMore &&
                            _error == null &&
                            _comments.length < _total &&
                            notification.metrics.extentAfter < 200) {
                          unawaited(_loadComments(loadMore: true));
                        }
                        return false;
                      },
                      child: ListView.separated(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        itemCount:
                            _entries.length + (loadMoreButton != null ? 1 : 0),
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (context, index) {
                          if (loadMoreButton != null &&
                              index == _entries.length) {
                            return loadMoreButton;
                          }
                          return _buildCommentTile(context, _entries[index]);
                        },
                      ),
                    ),
            ),
            const Divider(height: 1, color: ReaderChrome.actionBorder),
            _buildFooterBar(context, l10n),
          ],
        ),
      ),
    );
  }
}
