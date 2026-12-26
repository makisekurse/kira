import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../utils/cover_brightness_filter.dart';
import '../../utils/favorite_gallery_prefs.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/screen_layout.dart';
import '../../widgets/cover_image.dart';

/// 按作品聚合后的分组条目。
class FavoriteWorkGroup {
  const FavoriteWorkGroup({
    required this.key,
    required this.sourceKind,
    required this.workPathWord,
    required this.workName,
    required this.workCover,
    required this.latestCreatedAt,
    required this.images,
  });

  final String key;
  final FavoriteImageSourceKind sourceKind;
  final String workPathWord;
  final String workName;
  final String workCover;
  final DateTime latestCreatedAt;
  final List<FavoriteImage> images;
}

/// 将图片列表按作品自动归类，并按指定作品排序方式输出。
List<FavoriteWorkGroup> groupFavoriteImagesByWork(
  List<FavoriteImage> images, {
  FavoriteWorkSortOrder sortOrder = FavoriteWorkSortOrder.recent,
}) {
  final buckets = <String, List<FavoriteImage>>{};
  for (final img in images) {
    buckets.putIfAbsent(img.workGroupKey, () => []).add(img);
  }
  final groups = <FavoriteWorkGroup>[];
  for (final entry in buckets.entries) {
    final list = entry.value;
    final first = list.first;
    var cover = '';
    var latest = first.createdAt;
    for (final img in list) {
      if (cover.isEmpty && img.workCover.trim().isNotEmpty) {
        cover = img.workCover.trim();
      }
      if (img.createdAt.isAfter(latest)) {
        latest = img.createdAt;
      }
    }
    groups.add(
      FavoriteWorkGroup(
        key: entry.key,
        sourceKind: first.sourceKind,
        workPathWord: first.workPathWord,
        workName: first.displayWorkName,
        workCover: cover,
        latestCreatedAt: latest,
        images: List.unmodifiable(list),
      ),
    );
  }
  switch (sortOrder) {
    case FavoriteWorkSortOrder.recent:
      groups.sort((a, b) => b.latestCreatedAt.compareTo(a.latestCreatedAt));
    case FavoriteWorkSortOrder.mostImages:
      groups.sort((a, b) {
        final cmp = b.images.length.compareTo(a.images.length);
        return cmp != 0 ? cmp : b.latestCreatedAt.compareTo(a.latestCreatedAt);
      });
    case FavoriteWorkSortOrder.workName:
      groups.sort((a, b) {
        final cmp = a.workName.compareTo(b.workName);
        return cmp != 0 ? cmp : b.latestCreatedAt.compareTo(a.latestCreatedAt);
      });
  }
  return groups;
}

/// 「按作品归类」视图：继承漫画/轻小说原始封面，离线优先读取本地封面缓存，
/// 缺封面或加载失败时平滑降级为该作品最新一张收藏图。
class FavoriteWorkGroupsView extends StatelessWidget {
  const FavoriteWorkGroupsView({
    super.key,
    required this.groups,
    required this.store,
    required this.onSelectGroup,
    this.onLongPressGroup,
    this.compactColumns = true,
    this.resolvedCovers = const {},
  });

  final List<FavoriteWorkGroup> groups;
  final FavoriteImageStore store;
  final ValueChanged<FavoriteWorkGroup> onSelectGroup;
  final ValueChanged<FavoriteWorkGroup>? onLongPressGroup;
  final bool compactColumns;
  final Map<String, String> resolvedCovers;

  static int columnsForWidth(double width, {required bool compact}) {
    if (width >= 960) return compact ? 5 : 4;
    if (width >= ScreenLayout.wideBreakpoint) return compact ? 4 : 3;
    return compact ? 3 : 2;
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final bottomPad = MediaQuery.paddingOf(context).bottom + AppSpacing.xl;
    final columns = columnsForWidth(screenWidth, compact: compactColumns);
    final spacing = compactColumns ? AppSpacing.sm + 2 : AppSpacing.md;
    final cardWidth =
        (screenWidth - hp * 2 - spacing * (columns - 1)) / columns;

    return GridView.builder(
      key: const ValueKey('favorite-work-groups-view'),
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.sm, hp, bottomPad),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        childAspectRatio: compactColumns ? 0.62 : 0.65,
      ),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        final coverSource = group.workCover.isNotEmpty
            ? group.workCover
            : (resolvedCovers[group.key] ?? '');
        return _WorkGroupCard(
          group: group,
          store: store,
          coverSource: coverSource,
          cardWidth: cardWidth,
          compact: compactColumns,
          onTap: () => onSelectGroup(group),
          onLongPress: onLongPressGroup == null
              ? null
              : () => onLongPressGroup!(group),
        );
      },
    );
  }
}

class _WorkGroupCard extends StatefulWidget {
  const _WorkGroupCard({
    required this.group,
    required this.store,
    required this.coverSource,
    required this.cardWidth,
    required this.compact,
    required this.onTap,
    this.onLongPress,
  });

  final FavoriteWorkGroup group;
  final FavoriteImageStore store;
  final String coverSource;
  final double cardWidth;
  final bool compact;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_WorkGroupCard> createState() => _WorkGroupCardState();
}

class _WorkGroupCardState extends State<_WorkGroupCard> {
  String _scheduledCacheKey = '';

  @override
  void initState() {
    super.initState();
    _maybeScheduleCoverCache();
  }

  @override
  void didUpdateWidget(covariant _WorkGroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.group.key != widget.group.key ||
        oldWidget.coverSource != widget.coverSource) {
      _maybeScheduleCoverCache();
    }
  }

  void _maybeScheduleCoverCache() {
    final source = widget.coverSource.trim();
    if (source.isEmpty) return;
    if (widget.store.resolveCachedWorkCoverSync(widget.group.key) != null) {
      return;
    }
    final dedup = '${widget.group.key}|$source';
    if (_scheduledCacheKey == dedup) return;
    _scheduledCacheKey = dedup;
    unawaited(
      widget.store.ensureWorkCoverCached(
        workGroupKey: widget.group.key,
        coverSource: source,
      ),
    );
  }

  Widget _buildFallbackFavoriteCover(int decodeWidth, ColorScheme cs) {
    final latest = widget.group.images.isNotEmpty
        ? widget.group.images.first
        : null;
    final file = latest == null ? null : widget.store.resolveFile(latest);
    if (file == null) {
      return ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Center(
          child: Icon(Icons.photo_library_outlined, color: cs.onSurfaceVariant),
        ),
      );
    }
    return Image(
      image: ResizeImage(FileImage(file), width: decodeWidth),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => ColoredBox(
        color: cs.surfaceContainerHighest,
        child: Center(
          child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
        ),
      ),
    );
  }

  Widget _buildCoverContent(int decodeWidth, ColorScheme cs) {
    final cachedCover = widget.store.resolveCachedWorkCoverSync(
      widget.group.key,
    );
    if (cachedCover != null) {
      return Image(
        key: ValueKey('work-cover-cached-${widget.group.key}'),
        image: ResizeImage(FileImage(cachedCover), width: decodeWidth),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildFallbackFavoriteCover(decodeWidth, cs),
      );
    }

    final source = widget.coverSource.trim();
    if (source.isEmpty) return _buildFallbackFavoriteCover(decodeWidth, cs);

    final isHttp =
        source.startsWith('http://') || source.startsWith('https://');
    if (!isHttp) {
      return Image(
        key: ValueKey('work-cover-local-${widget.group.key}'),
        image: ResizeImage(FileImage(File(source)), width: decodeWidth),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildFallbackFavoriteCover(decodeWidth, cs),
      );
    }

    return CoverImage(
      key: ValueKey('work-cover-net-${widget.group.key}'),
      url: source,
      width: widget.cardWidth,
      memCacheWidth: decodeWidth,
      placeholder: ColoredBox(color: cs.surfaceContainerHighest),
      errorWidget: _buildFallbackFavoriteCover(decodeWidth, cs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context)!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (widget.cardWidth * dpr * 1.15).round().clamp(240, 960);

    return Card(
      key: ValueKey('favorite-work-group-${widget.group.key}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverBrightnessFilter(
                    child: _buildCoverContent(decodeWidth, cs),
                  ),
                  if (widget.group.sourceKind == FavoriteImageSourceKind.novel)
                    Positioned(
                      top: AppSpacing.xs + 2,
                      left: AppSpacing.xs + 2,
                      child: _WorkCoverBadge(
                        label: l10n.novelTitle,
                        backgroundColor: cs.primary.withValues(alpha: 0.88),
                        textColor: cs.onPrimary,
                      ),
                    ),
                  Positioned(
                    right: AppSpacing.xs + 2,
                    bottom: AppSpacing.xs + 2,
                    child: _WorkCoverBadge(
                      label: l10n.favoriteImagesWorkCount(
                        widget.group.images.length,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                widget.compact ? AppSpacing.sm : AppSpacing.md,
                AppSpacing.xs + 2,
                widget.compact ? AppSpacing.sm : AppSpacing.md,
                AppSpacing.sm,
              ),
              child: Text(
                widget.group.workName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: (widget.compact ? tt.bodySmall : tt.titleSmall)
                    ?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkCoverBadge extends StatelessWidget {
  const _WorkCoverBadge({
    required this.label,
    this.backgroundColor,
    this.textColor = Colors.white,
  });

  final String label;
  final Color? backgroundColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor ?? Colors.black.withValues(alpha: 0.68),
        borderRadius: AppRadius.smR,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: AppTypography.meta(tt)?.copyWith(
            color: textColor,
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            height: 1.15,
          ),
        ),
      ),
    );
  }
}
