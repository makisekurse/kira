import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/screen_layout.dart';

/// 按作品聚合后的分组条目。
class FavoriteWorkGroup {
  const FavoriteWorkGroup({
    required this.key,
    required this.sourceKind,
    required this.workPathWord,
    required this.workName,
    required this.images,
  });

  final String key;
  final FavoriteImageSourceKind sourceKind;
  final String workPathWord;
  final String workName;
  final List<FavoriteImage> images;
}

/// 将图片列表按作品自动归类，按每部作品最新一张收藏时间倒序排列。
List<FavoriteWorkGroup> groupFavoriteImagesByWork(List<FavoriteImage> images) {
  final buckets = <String, List<FavoriteImage>>{};
  for (final img in images) {
    buckets.putIfAbsent(img.workGroupKey, () => []).add(img);
  }
  final groups = <FavoriteWorkGroup>[];
  for (final entry in buckets.entries) {
    final list = entry.value;
    final first = list.first;
    groups.add(
      FavoriteWorkGroup(
        key: entry.key,
        sourceKind: first.sourceKind,
        workPathWord: first.workPathWord,
        workName: first.displayWorkName,
        images: List.unmodifiable(list),
      ),
    );
  }
  groups.sort(
    (a, b) => b.images.first.createdAt.compareTo(a.images.first.createdAt),
  );
  return groups;
}

/// 「按作品归类」视图：每部作品以精美封面/拼贴卡片展示，点击进入该作品专属图片列表。
class FavoriteWorkGroupsView extends StatelessWidget {
  const FavoriteWorkGroupsView({
    super.key,
    required this.groups,
    required this.store,
    required this.onSelectGroup,
  });

  final List<FavoriteWorkGroup> groups;
  final FavoriteImageStore store;
  final ValueChanged<FavoriteWorkGroup> onSelectGroup;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final bottomPad = MediaQuery.paddingOf(context).bottom + AppSpacing.xl;
    final columns = screenWidth >= 960
        ? 4
        : screenWidth >= ScreenLayout.wideBreakpoint
        ? 3
        : 2;
    const spacing = AppSpacing.md;
    final cardWidth =
        (screenWidth - hp * 2 - spacing * (columns - 1)) / columns;

    return GridView.builder(
      key: const ValueKey('favorite-work-groups-view'),
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, bottomPad),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        childAspectRatio: 0.78,
      ),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        return _WorkGroupCard(
          group: group,
          store: store,
          cardWidth: cardWidth,
          onTap: () => onSelectGroup(group),
        );
      },
    );
  }
}

class _WorkGroupCard extends StatelessWidget {
  const _WorkGroupCard({
    required this.group,
    required this.store,
    required this.cardWidth,
    required this.onTap,
  });

  final FavoriteWorkGroup group;
  final FavoriteImageStore store;
  final double cardWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context)!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (cardWidth * dpr * 1.1).round().clamp(240, 960);

    final previews = group.images.take(3).toList(growable: false);
    return Card(
      key: ValueKey('favorite-work-group-${group.key}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _buildCollage(context, previews, decodeWidth, cs)),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                AppSpacing.sm + 2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.workName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(
                        l10n.favoriteImagesWorkCount(group.images.length),
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        '·',
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        group.sourceKind == FavoriteImageSourceKind.novel
                            ? l10n.favoriteImagesSourceNovel
                            : l10n.favoriteImagesSourceComic,
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: cs.primary),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCollage(
    BuildContext context,
    List<FavoriteImage> previews,
    int decodeWidth,
    ColorScheme cs,
  ) {
    if (previews.length == 1) {
      return _thumb(store.resolveFile(previews[0]), decodeWidth, cs);
    }
    if (previews.length == 2) {
      return Row(
        children: [
          Expanded(
            child: _thumb(store.resolveFile(previews[0]), decodeWidth ~/ 2, cs),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: _thumb(store.resolveFile(previews[1]), decodeWidth ~/ 2, cs),
          ),
        ],
      );
    }
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: _thumb(store.resolveFile(previews[0]), decodeWidth, cs),
        ),
        const SizedBox(width: 2),
        Expanded(
          flex: 2,
          child: Column(
            children: [
              Expanded(
                child: _thumb(
                  store.resolveFile(previews[1]),
                  decodeWidth ~/ 2,
                  cs,
                ),
              ),
              const SizedBox(height: 2),
              Expanded(
                child: _thumb(
                  store.resolveFile(previews[2]),
                  decodeWidth ~/ 2,
                  cs,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _thumb(File? file, int decodeWidth, ColorScheme cs) {
    if (file == null) {
      return ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
      );
    }
    return ClipRRect(
      borderRadius: AppRadius.xsR,
      child: Image(
        image: ResizeImage(FileImage(file), width: decodeWidth.clamp(160, 960)),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(
          color: cs.surfaceContainerHighest,
          child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
        ),
      ),
    );
  }
}
