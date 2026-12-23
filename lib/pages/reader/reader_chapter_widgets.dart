part of '../reader_page.dart';

/// Shared button style for chapter divider action buttons.
final _chapterActionButtonStyle = ReaderChrome.outlinedActionStyle;

/// Shared primary button style for "next chapter" actions.
final _chapterPrimaryButtonStyle = ReaderChrome.filledActionStyle;

/// Action buttons shown in chapter dividers: catalog, comments, and optional next chapter.
class _ChapterDividerActions extends StatelessWidget {
  final int commentCount;
  final VoidCallback onCatalog;
  final VoidCallback onComments;
  final bool hasNext;
  final VoidCallback? onNextChapter;

  const _ChapterDividerActions({
    required this.commentCount,
    required this.onCatalog,
    required this.onComments,
    this.hasNext = false,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: onCatalog,
          icon: const Icon(Icons.list),
          label: Text(l10n.chapterCommentsCatalog),
          style: _chapterActionButtonStyle,
        ),
        OutlinedButton.icon(
          onPressed: onComments,
          icon: const Icon(Icons.forum_outlined),
          label: Text(
            commentCount > 0 ? '$commentCount' : l10n.chapterCommentsComment,
          ),
          style: _chapterActionButtonStyle,
        ),
        if (hasNext)
          FilledButton.icon(
            onPressed: onNextChapter,
            icon: const Icon(Icons.skip_next),
            label: Text(l10n.chapterCommentsNext),
            style: _chapterPrimaryButtonStyle,
          ),
      ],
    );
  }
}

/// 连续阅读中章间「目录/评论条」在竖向滚动模式下的紧凑高度。
/// 最后一话的「加载下一话」位置同样渲染本条（仅按钮行），
/// 追加下一话完成替换时内容不变，不会产生跳动。
const double _chapterBridgeStripHeight = 80;

/// 连续阅读滚动模式的章间/链首桥接容器：横向随内容收缩，竖向固定紧凑高度。
class _ChapterBridgeStrip extends StatelessWidget {
  final bool isHorizontalScroll;
  final double tailExtent;
  final Widget child;

  const _ChapterBridgeStrip({
    required this.isHorizontalScroll,
    required this.tailExtent,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final padded = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: child,
    );
    if (isHorizontalScroll) {
      // 横向滚动时随内容收缩，不占满整屏宽；item 高度被列表紧约束为视口高，
      // Column 撑满高度后竖直居中，避免 Align/Center 撑满宽度。
      return ColoredBox(
        color: ReaderChrome.surface,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tailExtent),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [padded],
          ),
        ),
      );
    }
    return ColoredBox(
      color: ReaderChrome.surface,
      child: SizedBox(
        height: _chapterBridgeStripHeight,
        child: Center(child: padded),
      ),
    );
  }
}

/// 直接进入下一话模式下，滚动阅读两话之间的轻量章节分割条。
class _MinimalChapterBreak extends StatelessWidget {
  final String chapterName;
  final bool isHorizontalScroll;
  final VoidCallback? onNextChapter;

  const _MinimalChapterBreak({
    required this.chapterName,
    required this.isHorizontalScroll,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    if (isHorizontalScroll) {
      return Container(
        width: onNextChapter != null ? 56 : 28,
        color: ReaderChrome.surface,
        alignment: Alignment.center,
        child: onNextChapter != null
            ? IconButton(
                onPressed: onNextChapter,
                tooltip: AppLocalizations.of(context)!.chapterCommentsNext,
                icon: const Icon(
                  Icons.skip_next,
                  color: ReaderChrome.onSurfaceMuted,
                ),
              )
            : Container(width: 1, height: 64, color: ReaderChrome.actionBorder),
      );
    }
    return Container(
      height: onNextChapter != null ? 52 : 36,
      color: ReaderChrome.surface,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      alignment: Alignment.center,
      child: Row(
        children: [
          Expanded(child: Divider(height: 1, color: ReaderChrome.actionBorder)),
          if (onNextChapter != null) ...[
            const SizedBox(width: 10),
            TextButton.icon(
              onPressed: onNextChapter,
              style: TextButton.styleFrom(
                foregroundColor: ReaderChrome.onSurface,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.skip_next, size: 16),
              label: Text(AppLocalizations.of(context)!.chapterCommentsNext),
            ),
            const SizedBox(width: 10),
          ] else if (chapterName.trim().isNotEmpty) ...[
            const SizedBox(width: 10),
            Flexible(
              flex: 0,
              child: Text(
                chapterName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ReaderChrome.onSurfaceSubtle,
                  fontSize: 11,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(child: Divider(height: 1, color: ReaderChrome.actionBorder)),
        ],
      ),
    );
  }
}

/// Divider shown between chained chapters in continuous scroll mode.
class _ChapterDivider extends StatelessWidget {
  final int commentCount;
  final bool isHorizontalScroll;
  final double tailExtent;
  final VoidCallback onCatalog;
  final VoidCallback onComments;
  final bool hasNext;
  final VoidCallback? onNextChapter;

  const _ChapterDivider({
    required this.commentCount,
    required this.isHorizontalScroll,
    required this.tailExtent,
    required this.onCatalog,
    required this.onComments,
    this.hasNext = false,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) => _ChapterBridgeStrip(
    isHorizontalScroll: isHorizontalScroll,
    tailExtent: tailExtent,
    child: _ChapterDividerActions(
      commentCount: commentCount,
      onCatalog: onCatalog,
      onComments: onComments,
      hasNext: hasNext,
      onNextChapter: onNextChapter,
    ),
  );
}

/// "First chapter" header shown when there is no previous chapter.
class _FirstChapterHead extends StatelessWidget {
  final bool isHorizontalScroll;
  final double tailExtent;

  const _FirstChapterHead({
    required this.isHorizontalScroll,
    required this.tailExtent,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final message = Padding(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: Text(
          l10n.readerAlreadyFirstChapter,
          style: const TextStyle(
            color: ReaderChrome.onSurfaceSubtle,
            fontSize: 14,
          ),
        ),
      ),
    );
    return isHorizontalScroll
        ? SizedBox(width: tailExtent, child: message)
        : message;
  }
}

/// 连续阅读滚动模式链首触发区：链首之上还有上一话时显示在第一张图前，
/// 高度与章间分隔条一致。上滑使其进入视口即预取拼接上一话
/// （见 `_maybePrependPrevChainOnScroll`），拼接完成后本区成为新链首的触发区。
class _PrevChapterHead extends StatelessWidget {
  final bool isHorizontalScroll;
  final double tailExtent;
  final bool isLoading;

  const _PrevChapterHead({
    required this.isHorizontalScroll,
    required this.tailExtent,
    required this.isLoading,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return _ChapterBridgeStrip(
      isHorizontalScroll: isHorizontalScroll,
      tailExtent: tailExtent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLoading) ...[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: ReaderChrome.onSurfaceSubtle,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Text(
            isLoading
                ? l10n.readerLoadingPrevChapter
                : l10n.readerScrollUpPrevChapter,
            style: const TextStyle(
              color: ReaderChrome.onSurfaceSubtle,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}

/// End-of-chapter action row: catalog, comments, and optional next chapter.
class _ChapterEndActionsRow extends _ChapterDividerActions {
  const _ChapterEndActionsRow({
    required super.hasNext,
    required super.commentCount,
    required super.onCatalog,
    required super.onComments,
    super.onNextChapter,
  });
}

/// 翻页模式独立章末过渡页：全屏居中展示章节完成信息与目录/评论/下一话操作，
/// 避免将操作栏直接塞进末页图片底部而把图片压扁顶到屏幕上半截。
class _PageModeChapterEndPage extends StatelessWidget {
  final String chapterName;
  final bool hasNext;
  final int commentCount;
  final VoidCallback onCatalog;
  final VoidCallback onComments;
  final VoidCallback? onNextChapter;

  const _PageModeChapterEndPage({
    super.key,
    required this.chapterName,
    required this.hasNext,
    required this.commentCount,
    required this.onCatalog,
    required this.onComments,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ColoredBox(
      color: ReaderChrome.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chapterName.trim().isNotEmpty) ...[
                  Text(
                    chapterName,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ReaderChrome.onSurfaceMuted,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                ],
                Text(
                  hasNext
                      ? l10n.readerChapterEndCompleted
                      : l10n.readerAlreadyLastChapter,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: ReaderChrome.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                _ChapterEndActionsRow(
                  hasNext: hasNext,
                  commentCount: commentCount,
                  onCatalog: onCatalog,
                  onComments: onComments,
                  onNextChapter: onNextChapter,
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  hasNext
                      ? l10n.readerContinuePageNextChapter
                      : l10n.readerContinuePageBackToCatalog,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: ReaderChrome.onSurfaceSubtle,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tail shown at the end of scroll mode when there is no next chapter.
class _NextChapterTail extends StatelessWidget {
  final bool hasNext;
  final bool isHorizontalScroll;
  final double tailExtent;
  final int commentCount;
  final VoidCallback onCatalog;
  final VoidCallback onComments;
  final VoidCallback? onNextChapter;

  const _NextChapterTail({
    required this.hasNext,
    required this.isHorizontalScroll,
    required this.tailExtent,
    required this.commentCount,
    required this.onCatalog,
    required this.onComments,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final content = Padding(
      // 竖向滚动末尾卡是紧接在末图下方的"页脚"，上边距取 32 与左右一致，
      // 文字紧贴黑底顶部；横向滚动末尾卡是整屏高的"末页"，保留 72 的上边距。
      padding: EdgeInsets.fromLTRB(32, isHorizontalScroll ? 72 : 32, 32, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            hasNext
                ? l10n.readerContinueScrollOrTapNextChapter
                : l10n.readerAlreadyLastChapter,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: ReaderChrome.onSurfaceMuted,
              fontSize: 16,
              height: 1.6,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          _ChapterEndActionsRow(
            hasNext: hasNext,
            commentCount: commentCount,
            onCatalog: onCatalog,
            onComments: onComments,
            onNextChapter: onNextChapter,
          ),
        ],
      ),
    );

    if (isHorizontalScroll) {
      // 横向滚动时各图片按自身宽高比依次排列，末尾空白页同样随内容收缩，
      // 占满整屏宽会显得过宽；最多不超过视口宽，超出时文字换行、按钮换行。
      // 不能套 Align/Center：宽度有界时它们会撑满约束，退回整屏宽；
      // content 自带上内边距，紧约束高度下 Column 默认顶对齐，无需再包一层。
      return ColoredBox(
        color: ReaderChrome.surface,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tailExtent),
          child: content,
        ),
      );
    }

    return ColoredBox(
      color: ReaderChrome.surface,
      child: SizedBox(
        height: tailExtent,
        child: Align(alignment: Alignment.topCenter, child: content),
      ),
    );
  }
}
