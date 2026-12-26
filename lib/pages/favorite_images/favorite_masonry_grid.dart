import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/app_hero.dart';

import 'favorite_album_sheets.dart';

/// 图片收藏画廊的瀑布流与网格双模式展示组件（零外部依赖）。
///
/// - 瀑布流模式：根据每张收藏图记录的真实宽高比采用最短列贪心分配，完整保留
///   漫画单页竖图与跨页宽图的构图张力，纵横比约束在 [0.42, 2.4] 防止极端长条撑爆视口；
///   大列表下按视口滚动窗口 + 上下占位块虚拟化各列，仅挂载可视区及缓冲带内卡片；
/// - 网格模式：整齐 3 列（宽屏自适应更多列）快速定位与批量管理；
/// - 所有缩略图均按渲染物理像素走 [ResizeImage] 降采样解码，防止多张高清/超分图 OOM。
class FavoriteImagesGalleryView extends StatelessWidget {
  const FavoriteImagesGalleryView({
    super.key,
    required this.images,
    required this.store,
    required this.isMasonry,
    required this.selectionMode,
    required this.selectedIds,
    required this.onTapImage,
    required this.onLongPressImage,
    this.insideSingleWork = false,
  });

  final List<FavoriteImage> images;
  final FavoriteImageStore store;
  final bool isMasonry;
  final bool selectionMode;
  final Set<String> selectedIds;
  final ValueChanged<int> onTapImage;
  final ValueChanged<FavoriteImage> onLongPressImage;
  final bool insideSingleWork;

  static int masonryColumnsForWidth(double width) {
    if (width >= 960) return 4;
    if (width >= ScreenLayout.wideBreakpoint) return 3;
    return 2;
  }

  static int gridColumnsForWidth(double width) {
    if (width >= 960) return 5;
    if (width >= ScreenLayout.wideBreakpoint) return 4;
    return 3;
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final bottomPad = MediaQuery.paddingOf(context).bottom + AppSpacing.xl;

    if (!isMasonry) {
      final columns = gridColumnsForWidth(screenWidth);
      const spacing = AppSpacing.sm;
      final tileWidth =
          (screenWidth - hp * 2 - spacing * (columns - 1)) / columns;
      return GridView.builder(
        key: const ValueKey('favorite-images-grid-view'),
        padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, bottomPad),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: spacing,
          mainAxisSpacing: spacing,
          childAspectRatio: 0.74,
        ),
        itemCount: images.length,
        itemBuilder: (context, index) {
          final image = images[index];
          return _FavoriteImageCard(
            key: ValueKey('grid-item-${image.id}'),
            image: image,
            file: store.resolveFile(image),
            tileWidth: tileWidth,
            aspectRatio: 0.74,
            selected: selectedIds.contains(image.id),
            selectionMode: selectionMode,
            compact: true,
            insideSingleWork: insideSingleWork,
            onTap: () => onTapImage(index),
            onLongPress: () => onLongPressImage(image),
          );
        },
      );
    }

    final columns = masonryColumnsForWidth(screenWidth);
    const spacing = AppSpacing.sm + 2;
    final columnWidth =
        (screenWidth - hp * 2 - spacing * (columns - 1)) / columns;

    return _VirtualizedMasonryView(
      images: images,
      store: store,
      columns: columns,
      columnWidth: columnWidth,
      spacing: spacing,
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, bottomPad),
      selectionMode: selectionMode,
      selectedIds: selectedIds,
      insideSingleWork: insideSingleWork,
      onTapImage: onTapImage,
      onLongPressImage: onLongPressImage,
    );
  }
}

class _MasonryEntry {
  final int index;
  final double aspectRatio;
  final double top;
  final double bottom;

  const _MasonryEntry({
    required this.index,
    required this.aspectRatio,
    required this.top,
    required this.bottom,
  });
}

/// 视口窗口虚拟化瀑布流：缓存最短列划分与精确纵坐标，仅构建可视窗口及缓冲带内的卡片。
class _VirtualizedMasonryView extends StatefulWidget {
  const _VirtualizedMasonryView({
    required this.images,
    required this.store,
    required this.columns,
    required this.columnWidth,
    required this.spacing,
    required this.padding,
    required this.selectionMode,
    required this.selectedIds,
    required this.insideSingleWork,
    required this.onTapImage,
    required this.onLongPressImage,
  });

  final List<FavoriteImage> images;
  final FavoriteImageStore store;
  final int columns;
  final double columnWidth;
  final double spacing;
  final EdgeInsets padding;
  final bool selectionMode;
  final Set<String> selectedIds;
  final bool insideSingleWork;
  final ValueChanged<int> onTapImage;
  final ValueChanged<FavoriteImage> onLongPressImage;

  @override
  State<_VirtualizedMasonryView> createState() =>
      _VirtualizedMasonryViewState();
}

class _VirtualizedMasonryViewState extends State<_VirtualizedMasonryView> {
  static const double _overscanExtent = 600.0;
  static const int _virtualizeThreshold = 24;

  final _scrollController = ScrollController();

  List<List<_MasonryEntry>> _columnsData = const [];
  List<double> _columnHeights = const [];
  List<ValueNotifier<(int, int)>> _columnRangeNotifiers = const [];
  List<(int, int)> _scratchRanges = const [];
  bool _rangesInitialized = false;

  @override
  void initState() {
    super.initState();
    _rebuildLayout();
    _scrollController.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant _VirtualizedMasonryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.images, widget.images) ||
        oldWidget.images.length != widget.images.length ||
        oldWidget.columns != widget.columns ||
        (oldWidget.columnWidth - widget.columnWidth).abs() > 0.5) {
      _rebuildLayout();
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    for (final notifier in _columnRangeNotifiers) {
      notifier.dispose();
    }
    super.dispose();
  }

  void _rebuildLayout() {
    final cols = widget.columns;
    final colWidth = widget.columnWidth;
    final spacing = widget.spacing;
    final buckets = List<List<_MasonryEntry>>.generate(
      cols,
      (_) => <_MasonryEntry>[],
    );
    final heights = List<double>.filled(cols, 0);

    for (var i = 0; i < widget.images.length; i++) {
      final ratio = widget.images[i].aspectRatio.clamp(0.42, 2.4);
      final estimatedHeight = colWidth / ratio;
      var shortestCol = 0;
      for (var c = 1; c < cols; c++) {
        if (heights[c] < heights[shortestCol]) shortestCol = c;
      }
      final top = heights[shortestCol];
      final bottom = top + estimatedHeight + spacing;
      buckets[shortestCol].add(
        _MasonryEntry(index: i, aspectRatio: ratio, top: top, bottom: bottom),
      );
      heights[shortestCol] = bottom;
    }

    _columnsData = buckets;
    _columnHeights = heights;
    if (_columnRangeNotifiers.length != cols) {
      for (final notifier in _columnRangeNotifiers) {
        notifier.dispose();
      }
      _columnRangeNotifiers = List<ValueNotifier<(int, int)>>.generate(
        cols,
        (c) => ValueNotifier<(int, int)>((0, buckets[c].length - 1)),
      );
      _scratchRanges = List<(int, int)>.filled(cols, (0, -1));
    }
    _rangesInitialized = false;
  }

  void _onScroll() {
    if (widget.images.length <= _virtualizeThreshold) return;
    if (!_scrollController.hasClients) return;
    final nextOffset = _scrollController.offset;
    final viewportHeight = _scrollController.position.viewportDimension;
    _computeVisibleRangesInto(nextOffset, viewportHeight, _scratchRanges);
    for (var c = 0; c < _columnRangeNotifiers.length; c++) {
      final next = _scratchRanges[c];
      if (_columnRangeNotifiers[c].value != next) {
        _columnRangeNotifiers[c].value = next;
      }
    }
  }

  void _computeVisibleRangesInto(
    double offset,
    double viewportHeight,
    List<(int, int)> out,
  ) {
    final minY = offset - widget.padding.top - _overscanExtent;
    final maxY = offset - widget.padding.top + viewportHeight + _overscanExtent;
    for (var c = 0; c < _columnsData.length; c++) {
      final col = _columnsData[c];
      if (col.isEmpty) {
        out[c] = (0, -1);
        continue;
      }
      // Binary search first entry whose bottom >= minY.
      var lo = 0;
      var hi = col.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (col[mid].bottom < minY) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      final start = lo;
      // Binary search first entry whose top > maxY.
      lo = start;
      hi = col.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (col[mid].top <= maxY) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      out[c] = (start, lo - 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final virtualize = widget.images.length > _virtualizeThreshold;
    if (!_rangesInitialized) {
      if (virtualize) {
        final viewportHeight = _scrollController.hasClients
            ? _scrollController.position.viewportDimension
            : MediaQuery.sizeOf(context).height;
        final currentOffset = _scrollController.hasClients
            ? _scrollController.offset
            : 0.0;
        _computeVisibleRangesInto(
          currentOffset,
          viewportHeight,
          _scratchRanges,
        );
        for (var c = 0; c < _columnRangeNotifiers.length; c++) {
          _columnRangeNotifiers[c].value = _scratchRanges[c];
        }
      } else {
        for (var c = 0; c < _columnRangeNotifiers.length; c++) {
          _columnRangeNotifiers[c].value = (0, _columnsData[c].length - 1);
        }
      }
      _rangesInitialized = true;
    }

    return SingleChildScrollView(
      key: const ValueKey('favorite-images-masonry-view'),
      controller: _scrollController,
      padding: widget.padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var c = 0; c < _columnsData.length; c++) ...[
            if (c > 0) SizedBox(width: widget.spacing),
            Expanded(
              child: ValueListenableBuilder<(int, int)>(
                valueListenable: _columnRangeNotifiers[c],
                builder: (context, range, _) => _buildColumn(c, range),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildColumn(int colIndex, (int, int) range) {
    final entries = _columnsData[colIndex];
    final totalHeight = _columnHeights[colIndex];
    if (entries.isEmpty) return const SizedBox.shrink();
    final (start, end) = range;
    if (start > end || start >= entries.length || end < 0) {
      return SizedBox(height: totalHeight);
    }
    final topSpacer = entries[start].top;
    final bottomSpacer = (totalHeight - entries[end].bottom).clamp(
      0.0,
      double.infinity,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (topSpacer > 0) SizedBox(height: topSpacer),
        for (var i = start; i <= end; i++) ...[
          _FavoriteImageCard(
            key: ValueKey('masonry-item-${widget.images[entries[i].index].id}'),
            image: widget.images[entries[i].index],
            file: widget.store.resolveFile(widget.images[entries[i].index]),
            tileWidth: widget.columnWidth,
            aspectRatio: entries[i].aspectRatio,
            selected: widget.selectedIds.contains(
              widget.images[entries[i].index].id,
            ),
            selectionMode: widget.selectionMode,
            compact: false,
            insideSingleWork: widget.insideSingleWork,
            onTap: () => widget.onTapImage(entries[i].index),
            onLongPress: () =>
                widget.onLongPressImage(widget.images[entries[i].index]),
          ),
          SizedBox(height: widget.spacing),
        ],
        if (bottomSpacer > 0) SizedBox(height: bottomSpacer),
      ],
    );
  }
}

class _FavoriteImageCard extends StatelessWidget {
  const _FavoriteImageCard({
    super.key,
    required this.image,
    required this.file,
    required this.tileWidth,
    required this.aspectRatio,
    required this.selected,
    required this.selectionMode,
    required this.compact,
    required this.insideSingleWork,
    required this.onTap,
    required this.onLongPress,
  });

  final FavoriteImage image;
  final File? file;
  final double tileWidth;
  final double aspectRatio;
  final bool selected;
  final bool selectionMode;
  final bool compact;
  final bool insideSingleWork;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  String _captionText(AppLocalizations l10n) {
    if (!insideSingleWork) return image.displayWorkName;
    final pageLabel = formatFavoritePageLabel(image, l10n);
    final chapter = image.chapterOrVolumeName.trim();
    if (chapter.isEmpty) return pageLabel;
    return '$chapter · $pageLabel';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (tileWidth * dpr * 1.2).round().clamp(240, 1200);
    final resolvedFile = file;
    final decoration = BoxDecoration(
      borderRadius: AppRadius.mdR,
      border: selected
          ? Border.all(color: cs.primary, width: 2.5)
          : Border.all(
              color: cs.outlineVariant.withValues(alpha: 0.35),
              width: 0.5,
            ),
    );
    final clipped = ClipRRect(
      borderRadius: AppRadius.mdR,
      child: AspectRatio(
        aspectRatio: aspectRatio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: cs.surfaceContainerHighest),
            if (resolvedFile != null)
              AppHero(
                tag: 'favorite-image-${image.id}',
                child: Image(
                  image: ResizeImage(
                    FileImage(resolvedFile),
                    width: decodeWidth,
                  ),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: cs.onSurfaceVariant,
                ),
              ),
            // 底部克制暗渐变与作品名/章节页码标注
            if (!compact || insideSingleWork)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xB8000000)],
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpacing.sm,
                        compact ? AppSpacing.md : AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.xs + 2,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _captionText(l10n),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 10 : 11,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          if (image.note.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.sticky_note_2_outlined,
                              size: 13,
                              color: Colors.white70,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // 左上角画质 / 跨页徽标
            if (image.isEnhanced || image.isSpreadStitch)
              Positioned(
                top: AppSpacing.xs + 2,
                left: AppSpacing.xs + 2,
                child: IgnorePointer(
                  child: Wrap(
                    spacing: 4,
                    children: [
                      if (image.isEnhanced)
                        const _CornerBadge(
                          label: 'HD',
                          icon: Icons.auto_awesome,
                        ),
                      if (image.isSpreadStitch)
                        _CornerBadge(label: l10n.favoriteImagesSpreadBadge),
                    ],
                  ),
                ),
              ),
            // 多选态遮罩与勾选图标
            if (selectionMode) ...[
              if (selected)
                Positioned.fill(
                  child: ColoredBox(color: cs.primary.withValues(alpha: 0.22)),
                ),
              Positioned(
                top: AppSpacing.xs + 2,
                right: AppSpacing.xs + 2,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected
                        ? cs.primary
                        : Colors.black.withValues(alpha: 0.45),
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: selected
                      ? Icon(Icons.check, size: 15, color: cs.onPrimary)
                      : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return RepaintBoundary(
      child: GestureDetector(
        key: ValueKey('favorite-image-card-${image.id}'),
        onTap: onTap,
        onLongPress: onLongPress,
        child: selectionMode
            ? AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                decoration: decoration,
                child: clipped,
              )
            : DecoratedBox(decoration: decoration, child: clipped),
      ),
    );
  }
}

class _CornerBadge extends StatelessWidget {
  const _CornerBadge({required this.label, this.icon});

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: AppRadius.smR,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 10, color: Colors.white),
              const SizedBox(width: 2),
            ],
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                height: 1.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
