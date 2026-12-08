import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/app_hero.dart';

/// 图片收藏画廊的瀑布流与网格双模式展示组件（零外部依赖）。
///
/// - 瀑布流模式：根据每张收藏图记录的真实宽高比采用最短列贪心分配，完整保留
///   漫画单页竖图与跨页宽图的构图张力，纵横比约束在 [0.42, 2.4] 防止极端长条撑爆视口；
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
  });

  final List<FavoriteImage> images;
  final FavoriteImageStore store;
  final bool isMasonry;
  final bool selectionMode;
  final Set<String> selectedIds;
  final ValueChanged<int> onTapImage;
  final ValueChanged<FavoriteImage> onLongPressImage;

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
            image: image,
            file: store.resolveFile(image),
            tileWidth: tileWidth,
            aspectRatio: 0.74,
            selected: selectedIds.contains(image.id),
            selectionMode: selectionMode,
            compact: true,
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

    final colBuckets = List<List<int>>.generate(columns, (_) => <int>[]);
    final colHeights = List<double>.filled(columns, 0);

    for (var i = 0; i < images.length; i++) {
      final ratio = images[i].aspectRatio.clamp(0.42, 2.4);
      final estimatedHeight = columnWidth / ratio;
      var shortestCol = 0;
      for (var c = 1; c < columns; c++) {
        if (colHeights[c] < colHeights[shortestCol]) {
          shortestCol = c;
        }
      }
      colBuckets[shortestCol].add(i);
      colHeights[shortestCol] += estimatedHeight + spacing;
    }

    return SingleChildScrollView(
      key: const ValueKey('favorite-images-masonry-view'),
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, bottomPad),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var c = 0; c < columns; c++) ...[
            if (c > 0) const SizedBox(width: spacing),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final index in colBuckets[c]) ...[
                    _FavoriteImageCard(
                      image: images[index],
                      file: store.resolveFile(images[index]),
                      tileWidth: columnWidth,
                      aspectRatio: images[index].aspectRatio.clamp(0.42, 2.4),
                      selected: selectedIds.contains(images[index].id),
                      selectionMode: selectionMode,
                      compact: false,
                      onTap: () => onTapImage(index),
                      onLongPress: () => onLongPressImage(images[index]),
                    ),
                    const SizedBox(height: spacing),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FavoriteImageCard extends StatelessWidget {
  const _FavoriteImageCard({
    required this.image,
    required this.file,
    required this.tileWidth,
    required this.aspectRatio,
    required this.selected,
    required this.selectionMode,
    required this.compact,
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
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context)!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (tileWidth * dpr * 1.2).round().clamp(240, 1200);
    final resolvedFile = file;

    return GestureDetector(
      key: ValueKey('favorite-image-card-${image.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          borderRadius: AppRadius.mdR,
          border: selected
              ? Border.all(color: cs.primary, width: 2.5)
              : Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                  width: 0.5,
                ),
        ),
        child: ClipRRect(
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
                // 底部克制暗渐变与作品名/标注
                if (!compact)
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
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.sm,
                            AppSpacing.lg,
                            AppSpacing.sm,
                            AppSpacing.xs + 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  image.displayWorkName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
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
                      child: ColoredBox(
                        color: cs.primary.withValues(alpha: 0.22),
                      ),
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
        ),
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
