import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../l10n/app_localizations.dart';
import '../../models/chapter.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../theme/reader_chrome.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/double_page_icon.dart';
import 'reader_spread.dart';

/// 全屏双页查看器退出时回传的最终页码与状态。
typedef SpreadViewerResult = ({
  int leftLocal,
  int rightLocal,
  bool appliedReadingPair,
});

/// 自定义双页拼图与配对弹层：
/// - 默认按从右到左（日漫）顺序并排贴合中缝预览两张图片；
/// - 点击预览画面或「大图查看」可零延迟秒开全屏双页查看器，无需后台预拼图等待；
/// - 支持一键前移/后移一页纠偏、左右互换、以及自由选定本章任意两张页码；
/// - 相邻两页可直接应用为双页阅读配对，任意两页均可按需无缝拼图保存或收藏。
class ReaderCustomSpreadSheet extends StatefulWidget {
  final ChapterDetail chapter;
  final int initialLeftLocalIndex;
  final int initialRightLocalIndex;
  final bool hasCustomChapterPairing;
  final BaseCacheManager? cacheManager;
  final void Function(int leftLocalIndex, int rightLocalIndex)
  onApplyReadingPair;
  final Future<SpreadViewerResult?> Function(
    int leftLocalIndex,
    int rightLocalIndex,
  )
  onOpenSpreadViewer;
  final Future<void> Function(int leftLocalIndex, int rightLocalIndex)
  onFavoriteStitched;
  final VoidCallback? onResetChapterPairing;

  const ReaderCustomSpreadSheet({
    super.key,
    required this.chapter,
    required this.initialLeftLocalIndex,
    required this.initialRightLocalIndex,
    required this.hasCustomChapterPairing,
    this.cacheManager,
    required this.onApplyReadingPair,
    required this.onOpenSpreadViewer,
    required this.onFavoriteStitched,
    this.onResetChapterPairing,
  });

  @override
  State<ReaderCustomSpreadSheet> createState() =>
      _ReaderCustomSpreadSheetState();
}

class _ReaderCustomSpreadSheetState extends State<ReaderCustomSpreadSheet> {
  late int _leftLocalIndex;
  late int _rightLocalIndex;
  bool _busy = false;

  int get _pageCount => widget.chapter.contents.length;

  bool get _hasDistinctPages => _leftLocalIndex != _rightLocalIndex;

  bool get _isAdjacentPair => (_leftLocalIndex - _rightLocalIndex).abs() == 1;

  bool get _canShiftPrev => _leftLocalIndex > 0 && _rightLocalIndex > 0;

  bool get _canShiftNext =>
      _leftLocalIndex + 1 < _pageCount && _rightLocalIndex + 1 < _pageCount;

  @override
  void initState() {
    super.initState();
    final maxIndex = math.max(0, _pageCount - 1);
    _leftLocalIndex = widget.initialLeftLocalIndex.clamp(0, maxIndex);
    _rightLocalIndex = widget.initialRightLocalIndex.clamp(0, maxIndex);
  }

  void _shiftBoth(int delta) {
    final nextLeft = _leftLocalIndex + delta;
    final nextRight = _rightLocalIndex + delta;
    if (nextLeft < 0 ||
        nextLeft >= _pageCount ||
        nextRight < 0 ||
        nextRight >= _pageCount) {
      return;
    }
    setState(() {
      _leftLocalIndex = nextLeft;
      _rightLocalIndex = nextRight;
    });
  }

  void _swapSides() {
    setState(() {
      final tmp = _leftLocalIndex;
      _leftLocalIndex = _rightLocalIndex;
      _rightLocalIndex = tmp;
    });
  }

  void _stepSide({required bool isLeft, required int delta}) {
    final current = isLeft ? _leftLocalIndex : _rightLocalIndex;
    final next = (current + delta).clamp(0, _pageCount - 1);
    if (next == current) return;
    setState(() {
      if (isLeft) {
        _leftLocalIndex = next;
      } else {
        _rightLocalIndex = next;
      }
    });
  }

  Future<void> _pickPageForSide({required bool isLeft}) async {
    final l10n = AppLocalizations.of(context)!;
    final sideLabel = isLeft
        ? l10n.readerCustomSpreadLeftLabel
        : l10n.readerCustomSpreadRightLabel;
    final current = isLeft ? _leftLocalIndex : _rightLocalIndex;
    final other = isLeft ? _rightLocalIndex : _leftLocalIndex;
    final picked = await showDialog<int>(
      context: context,
      builder: (dialogContext) {
        final cs = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(l10n.readerCustomSpreadPickPageTitle(sideLabel)),
          content: SizedBox(
            width: 320,
            height: 300,
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisSpacing: AppSpacing.xs,
                crossAxisSpacing: AppSpacing.xs,
                childAspectRatio: 1.3,
              ),
              itemCount: _pageCount,
              itemBuilder: (_, idx) {
                final isSelected = idx == current;
                final isOther = idx == other;
                return Material(
                  color: isSelected
                      ? cs.primary
                      : (isOther
                            ? cs.secondaryContainer
                            : cs.surfaceContainerHighest),
                  borderRadius: AppRadius.smR,
                  child: InkWell(
                    key: ValueKey(
                      'custom-spread-pick-${isLeft ? 'left' : 'right'}-$idx',
                    ),
                    borderRadius: AppRadius.smR,
                    onTap: () => Navigator.of(dialogContext).pop(idx),
                    child: Center(
                      child: Text(
                        '${idx + 1}',
                        style: Theme.of(dialogContext).textTheme.labelLarge
                            ?.copyWith(
                              color: isSelected
                                  ? cs.onPrimary
                                  : (isOther
                                        ? cs.onSecondaryContainer
                                        : cs.onSurface),
                              fontWeight: isSelected || isOther
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.cancelButton),
            ),
          ],
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isLeft) {
        _leftLocalIndex = picked;
      } else {
        _rightLocalIndex = picked;
      }
    });
  }

  void _applyReadingPair() {
    if (!_isAdjacentPair || _busy) return;
    Navigator.of(context).pop();
    widget.onApplyReadingPair(_leftLocalIndex, _rightLocalIndex);
  }

  Future<void> _openFullscreenViewer() async {
    if (!_hasDistinctPages || _busy) return;
    final result = await widget.onOpenSpreadViewer(
      _leftLocalIndex,
      _rightLocalIndex,
    );
    if (!mounted || result == null) return;
    if (result.appliedReadingPair) {
      Navigator.of(context).pop();
      return;
    }
    final maxIdx = math.max(0, _pageCount - 1);
    setState(() {
      _leftLocalIndex = result.leftLocal.clamp(0, maxIdx);
      _rightLocalIndex = result.rightLocal.clamp(0, maxIdx);
    });
  }

  Future<void> _runStitchedAction(
    Future<void> Function(int leftLocalIndex, int rightLocalIndex) action,
  ) async {
    if (!_hasDistinctPages || _busy) return;
    setState(() => _busy = true);
    try {
      await action(_leftLocalIndex, _rightLocalIndex);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Widget _buildPreviewLeaf({
    required int localIndex,
    required Alignment alignment,
  }) {
    if (localIndex < 0 || localIndex >= _pageCount) {
      return const SizedBox.shrink();
    }
    final source = widget.chapter.contents[localIndex];
    if (source.isEmpty) {
      return const Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: ReaderChrome.onSurfaceSubtle,
          size: AppIconSize.placeholder,
        ),
      );
    }
    final previewDecodeHeight = (220 * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(400, 900);
    if (widget.chapter.isDownloaded) {
      return Image.file(
        File(source),
        key: ValueKey(
          'custom-spread-preview-${widget.chapter.uuid}-$localIndex',
        ),
        cacheHeight: previewDecodeHeight,
        fit: BoxFit.contain,
        alignment: alignment,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: ReaderChrome.onSurfaceSubtle,
            size: AppIconSize.placeholder,
          ),
        ),
      );
    }
    return CachedNetworkImage(
      key: ValueKey('custom-spread-preview-${widget.chapter.uuid}-$localIndex'),
      imageUrl: source,
      cacheManager: widget.cacheManager,
      fit: BoxFit.contain,
      alignment: alignment,
      memCacheHeight: previewDecodeHeight,
      placeholder: (_, _) => const Center(
        child: SizedBox.square(
          dimension: 20,
          child: ExpressiveLoadingIndicator(color: ReaderChrome.onSurface),
        ),
      ),
      errorWidget: (_, _, _) => const Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: ReaderChrome.onSurfaceSubtle,
          size: AppIconSize.placeholder,
        ),
      ),
    );
  }

  Widget _buildPreviewArea(AppLocalizations l10n) {
    final canOpen = !_busy && _hasDistinctPages;
    return Material(
      color: ReaderChrome.surface,
      borderRadius: AppRadius.mdR,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('custom-spread-preview-tap'),
        onTap: canOpen ? _openFullscreenViewer : null,
        child: SizedBox(
          height: 220,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _buildPreviewLeaf(
                        localIndex: _leftLocalIndex,
                        alignment: readerSpreadImageAlignment(
                          leafCount: 2,
                          visualIndex: 0,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _buildPreviewLeaf(
                        localIndex: _rightLocalIndex,
                        alignment: readerSpreadImageAlignment(
                          leafCount: 2,
                          visualIndex: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: AppSpacing.sm,
                top: AppSpacing.sm,
                child: _PreviewPageBadge(
                  key: const ValueKey('custom-spread-left-badge'),
                  label: l10n.readerCustomSpreadLeftBadge(_leftLocalIndex + 1),
                ),
              ),
              Positioned(
                right: AppSpacing.sm,
                top: AppSpacing.sm,
                child: _PreviewPageBadge(
                  key: const ValueKey('custom-spread-right-badge'),
                  label: l10n.readerCustomSpreadRightBadge(
                    _rightLocalIndex + 1,
                  ),
                ),
              ),
              if (canOpen)
                const Positioned(
                  right: AppSpacing.sm,
                  bottom: AppSpacing.sm,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: ReaderChrome.controlScrim,
                      borderRadius: AppRadius.smR,
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.xs + 2),
                      child: Icon(
                        Icons.open_in_full_rounded,
                        size: AppIconSize.sm,
                        color: ReaderChrome.onSurface,
                      ),
                    ),
                  ),
                ),
              if (_busy)
                Positioned.fill(
                  child: ColoredBox(
                    color: ReaderChrome.surface.withValues(alpha: 0.55),
                    child: const Center(
                      child: ExpressiveLoadingIndicator(
                        color: ReaderChrome.onSurface,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSideSelector({
    required AppLocalizations l10n,
    required bool isLeft,
    required int localIndex,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final prefix = isLeft ? 'left' : 'right';
    final label = isLeft
        ? l10n.readerCustomSpreadLeftLabel
        : l10n.readerCustomSpreadRightLabel;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: AppRadius.mdR,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppTypography.meta(tt)?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  key: ValueKey('custom-spread-$prefix-dec'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: !_busy && localIndex > 0
                      ? () => _stepSide(isLeft: isLeft, delta: -1)
                      : null,
                  icon: const Icon(Icons.remove, size: AppIconSize.md),
                ),
                Expanded(
                  child: InkWell(
                    key: ValueKey('custom-spread-$prefix-pick'),
                    borderRadius: AppRadius.smR,
                    onTap: _busy
                        ? null
                        : () => _pickPageForSide(isLeft: isLeft),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs,
                      ),
                      child: Text(
                        l10n.readerCustomSpreadPageIndicator(
                          localIndex + 1,
                          _pageCount,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelLarge?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: ValueKey('custom-spread-$prefix-inc'),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: !_busy && localIndex + 1 < _pageCount
                      ? () => _stepSide(isLeft: isLeft, delta: 1)
                      : null,
                  icon: const Icon(Icons.add, size: AppIconSize.md),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    return AppSheet(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.readerCustomSpreadTitle,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (widget.hasCustomChapterPairing &&
                    widget.onResetChapterPairing != null)
                  TextButton(
                    key: const ValueKey('custom-spread-reset-btn'),
                    onPressed: _busy
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            widget.onResetChapterPairing!();
                          },
                    child: Text(l10n.readerCustomSpreadReset),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: l10n.closeButton,
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: AppIconSize.lg),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            _buildPreviewArea(l10n),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                ActionChip(
                  key: const ValueKey('custom-spread-shift-prev-btn'),
                  avatar: const Icon(Icons.chevron_left, size: AppIconSize.md),
                  label: Text(l10n.readerCustomSpreadShiftPrev),
                  onPressed: !_busy && _canShiftPrev
                      ? () => _shiftBoth(-1)
                      : null,
                ),
                ActionChip(
                  key: const ValueKey('custom-spread-swap-btn'),
                  avatar: const Icon(Icons.swap_horiz, size: AppIconSize.md),
                  label: Text(l10n.readerCustomSpreadSwap),
                  onPressed: !_busy && _hasDistinctPages ? _swapSides : null,
                ),
                ActionChip(
                  key: const ValueKey('custom-spread-shift-next-btn'),
                  avatar: const Icon(Icons.chevron_right, size: AppIconSize.md),
                  label: Text(l10n.readerCustomSpreadShiftNext),
                  onPressed: !_busy && _canShiftNext
                      ? () => _shiftBoth(1)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                _buildSideSelector(
                  l10n: l10n,
                  isLeft: true,
                  localIndex: _leftLocalIndex,
                ),
                const SizedBox(width: AppSpacing.sm),
                _buildSideSelector(
                  l10n: l10n,
                  isLeft: false,
                  localIndex: _rightLocalIndex,
                ),
              ],
            ),
            if (!_hasDistinctPages) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                l10n.readerCustomSpreadSamePageHint,
                textAlign: TextAlign.center,
                style: AppTypography.meta(tt)?.copyWith(color: cs.error),
              ),
            ] else if (!_isAdjacentPair) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                l10n.readerCustomSpreadNonAdjacentHint,
                textAlign: TextAlign.center,
                style: AppTypography.meta(tt)
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              key: const ValueKey('custom-spread-apply-reading-btn'),
              onPressed: !_busy && _isAdjacentPair ? _applyReadingPair : null,
              icon: const DoublePageIcon(size: AppIconSize.md),
              label: Text(l10n.readerCustomSpreadApplyReading),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('custom-spread-view-stitched-btn'),
                    onPressed: !_busy && _hasDistinctPages
                        ? _openFullscreenViewer
                        : null,
                    icon: const Icon(
                      Icons.open_in_full_rounded,
                      size: AppIconSize.md,
                    ),
                    label: Text(
                      l10n.readerCustomSpreadViewStitched,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('custom-spread-favorite-stitched-btn'),
                    onPressed: !_busy && _hasDistinctPages
                        ? () => _runStitchedAction(widget.onFavoriteStitched)
                        : null,
                    icon: const Icon(
                      Icons.favorite_border,
                      size: AppIconSize.md,
                    ),
                    label: Text(
                      l10n.readerCustomSpreadFavoriteStitched,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewPageBadge extends StatelessWidget {
  final String label;

  const _PreviewPageBadge({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: ReaderChrome.controlScrim,
        borderRadius: AppRadius.smR,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: ReaderChrome.onSurface,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
