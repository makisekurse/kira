part of '../comic_comments_sheet.dart';

extension _ComicActions on _ComicCommentsSheetState {
  /// 顶级评论操作菜单（支持合并评论）。
  Future<void> _showCommentActionMenuForEntry(ComicCommentDisplayEntry entry) =>
      _showCommentActionSheetFor(
        comment: entry.primaryComment,
        rawContent: entry.content,
        canBlock: !entry.isMerged,
      );

  Future<void> _showCommentActionMenu(ComicComment comment) =>
      _showCommentActionSheetFor(
        comment: comment,
        rawContent: comment.comment,
        canBlock: true,
      );

  Future<void> _showCommentActionSheetFor({
    required ComicComment comment,
    required String rawContent,
    required bool canBlock,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final content = rawContent.trim();
    if (content.isEmpty) return;

    final action = await showCommentActionSheet(
      context,
      content: content,
      userName: comment.userName,
      canBlock: canBlock,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case CommentSheetAction.copy:
        await Clipboard.setData(ClipboardData(text: content));
        if (!mounted) return;
        showToast(context, l10n.comicCommentCopied);
      case CommentSheetAction.plusOne:
        await _plusOneComment(content);
      case CommentSheetAction.block:
        await _blockCommentUser(comment);
    }
  }

  Future<void> _blockCommentUser(ComicComment comment) async {
    final l10n = AppLocalizations.of(context)!;
    final name = comment.userName.trim();
    if (_user.commentBlockNoRemind) {
      await _user.blockCommentUser(comment.userId, name);
      if (!mounted) return;
      _applyBlockedFilter();
      showToast(context, l10n.chapterCommentsUserBlocked);
      return;
    }

    final result = await showConfirmWithCheckboxDialog(
      context,
      title: l10n.chapterCommentsBlockUser,
      content: name.isEmpty
          ? l10n.chapterCommentsBlockUnnamedConfirm
          : l10n.comicCommentBlockNamedConfirm(name),
      checkboxLabel: l10n.chapterCommentsNoRemindAgain,
      confirmLabel: l10n.commentSettingsFilteringSection,
    );
    if (!result.confirmed || !mounted) return;
    if (result.checked) await _user.setCommentBlockNoRemind(true);
    await _user.blockCommentUser(comment.userId, name);
    if (!mounted) return;
    _applyBlockedFilter();
    showToast(context, l10n.chapterCommentsUserBlocked);
  }

  Future<void> _showCommentSettings() async {
    await showCommentSettingsModal(
      context,
      excludeSemantics: true,
      child: CommentSettingsPanel(
        isChapterComments: false,
        useCompactLayout: _user.commentCompactLayout,
        showUserAvatar: _user.commentShowAvatar,
        showUserName: _user.commentShowUserName,
        showCommentTime: _user.commentShowTime,
        commentFontScale: _user.commentFontScale,
        commentPreload: _user.commentPreload,
        commentInitialPages: _user.commentInitialPages,
        onLayoutChanged: (_) {},
        onShowAvatarChanged: (v) {
          if (!mounted) return;
          _setState(() {});
          _user.setCommentShowAvatar(v);
        },
        onShowUserNameChanged: (v) {
          if (!mounted) return;
          _setState(() {});
          _user.setCommentShowUserName(v);
        },
        onShowCommentTimeChanged: (v) {
          if (!mounted) return;
          _setState(() {});
          _user.setCommentShowTime(v);
        },
        onFontScaleChanged: (v) {
          if (!mounted) return;
          _setState(() {});
          _user.setCommentFontScale(v);
        },
        onPreloadChanged: (v) => _user.setCommentPreload(v),
        onInitialPagesChanged: (v) => _user.setCommentInitialPages(v),
      ),
    );
    if (!mounted) return;
    // 编辑屏蔽词/屏蔽用户后，重新过滤已加载的评论。
    _applyBlockedFilter();
  }

  Future<void> _plusOneComment(String content) async {
    final l10n = AppLocalizations.of(context)!;
    if (!_user.isLoggedIn) {
      showToast(
        context,
        l10n.chapterCommentsLoginRequiredToPost,
        isError: true,
      );
      return;
    }

    final length = CommentText.lengthOf(content);
    if (length < CommentText.minLength || length > CommentText.maxLength) {
      showToast(
        context,
        l10n.chapterCommentsPlusOneLengthInvalid,
        isError: true,
      );
      return;
    }

    try {
      await _api.manga.postComicComment(widget.comicId, content);
      if (!mounted) return;
      showToast(context, l10n.chapterCommentsPlusOneSent);
      unawaited(_loadComments());
    } catch (e) {
      if (!mounted) return;
      showToast(context, NetworkError.message(e, l10n: l10n), isError: true);
    }
  }

  Future<void> _showPostCommentDialog({ComicComment? replyTo}) async {
    final l10n = AppLocalizations.of(context)!;
    if (!_user.isLoggedIn) {
      showToast(
        context,
        l10n.chapterCommentsLoginRequiredToPost,
        isError: true,
      );
      return;
    }

    final isReply = replyTo != null;
    final replyRoot = replyTo == null ? null : _rootCommentOf(replyTo);

    await showDialog<void>(
      context: context,
      builder: (_) => CommentPostDialog(
        title: isReply
            ? l10n.comicCommentReplyTitle(replyTo.userName)
            : l10n.novelPostComment,
        hintText: isReply
            ? l10n.comicCommentReplyHint(replyTo.userName)
            : l10n.comicCommentPostHint,
        submitLabel: isReply ? l10n.novelReply : l10n.chapterCommentsPublish,
        replyQuote: isReply ? replyTo.comment : null,
        onSubmit: (content) async {
          try {
            await _api.manga.postComicComment(
              widget.comicId,
              content,
              replyId: isReply ? replyTo.id : null,
            );
            if (!mounted) return null;
            showToast(
              context,
              isReply
                  ? l10n.comicCommentReplyPosted
                  : l10n.chapterCommentsPosted,
            );
            if (isReply && replyRoot != null) {
              final index = _comments.indexWhere((c) => c.id == replyRoot.id);
              final root = index >= 0 ? _comments[index] : replyRoot;
              final replyCount = _knownReplyCount(root) + 1;
              final updated = ComicComment(
                id: root.id,
                createAt: root.createAt,
                userId: root.userId,
                userName: root.userName,
                userAvatar: root.userAvatar,
                comment: root.comment,
                replyCount: replyCount,
                parentId: root.parentId,
                parentUserId: root.parentUserId,
                parentUserName: root.parentUserName,
              );
              final currentState = _replyStateOf(root.id);
              _setState(() {
                if (index >= 0) _comments[index] = updated;
                _replyStates[root.id] = currentState.copyWith(
                  expanded: true,
                  total: replyCount,
                  error: null,
                );
                _rebuildGroupedEntries();
              });
              unawaited(_loadReplies(updated));
            } else {
              unawaited(_loadComments());
            }
            return null;
          } catch (e) {
            return NetworkError.message(e, l10n: l10n);
          }
        },
      ),
    );
  }
}
