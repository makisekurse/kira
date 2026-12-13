import 'dart:io';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/novel.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/time_format.dart';
import 'app_hero.dart';
import 'comic_card_surface.dart';
import 'cover_image.dart';
import 'cover_placeholder.dart';
import 'novel_hero_tags.dart';

/// The same cover treatment as manga cards, without rewriting CDN URLs.
class NovelCover extends StatelessWidget {
  const NovelCover({
    super.key,
    required this.url,
    this.localPath,
    this.withSurface = true,
  });

  final String url;

  /// 非 null 表示明确的本地来源；空路径或坏文件只显示占位，不回退联网。
  final String? localPath;
  final bool withSurface;

  @override
  Widget build(BuildContext context) {
    final local = localPath;
    final Widget image;
    if (local != null) {
      image = local.isEmpty
          ? const CoverPlaceholder()
          : Image.file(
              File(local),
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
              cacheWidth: (240 * MediaQuery.devicePixelRatioOf(context))
                  .round()
                  .clamp(200, 720),
              errorBuilder: (_, _, _) => const CoverPlaceholder.error(),
            );
    } else {
      image = url.isEmpty
          ? const CoverPlaceholder()
          : CoverImage(
              url: url,
              width: double.infinity,
              height: double.infinity,
            );
    }
    final cover = CoverBrightnessFilter(child: image);
    return withSurface
        ? ComicCardSurface(child: cover)
        : ClipRRect(borderRadius: AppRadius.smR, child: cover);
  }
}

class NovelBookCard extends StatelessWidget {
  const NovelBookCard({
    super.key,
    required this.book,
    required this.onTap,
    this.subtitle,
    this.onLongPress,
    this.heroTagBase,
  });

  final NovelBook book;
  final VoidCallback onTap;
  final String? subtitle;
  final VoidCallback? onLongPress;

  /// 非 null 时封面参与进详情页的 Hero 动画。
  final String? heroTagBase;

  Widget _buildHero(Widget child) {
    final base = heroTagBase;
    if (base == null) return child;
    return AppHero(
      tag: NovelHeroTags.cover(base),
      createRectTween: NovelHeroTags.createRectTween,
      placeholderBuilder: (_, heroSize, _) =>
          SizedBox(width: heroSize.width, height: heroSize.height),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final metaStyle = AppTypography.meta(
      theme.textTheme,
    )?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final meta =
        subtitle ?? book.authors.map((author) => author.name).join(' / ');
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _buildHero(NovelCover(url: book.cover))),
          const SizedBox(height: 6),
          Text(
            book.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          if (meta.isNotEmpty || book.datetimeUpdated.isNotEmpty)
            Row(
              children: [
                if (meta.isNotEmpty)
                  Expanded(
                    child: Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                  ),
                if (meta.isNotEmpty && book.datetimeUpdated.isNotEmpty)
                  const SizedBox(width: AppSpacing.xs),
                if (book.datetimeUpdated.isNotEmpty)
                  Text(
                    TimeFormat.relativeOf(book.datetimeUpdated, l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: metaStyle,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class NovelEmptyView extends StatelessWidget {
  const NovelEmptyView({
    super.key,
    required this.message,
    this.icon = Icons.menu_book_outlined,
    this.action,
  });

  final String message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: AppIconSize.empty,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpacing.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Keep covers in the app's existing size range; reserve enough room for two
/// title lines even with accessibility text scaling enabled.
SliverGridDelegate novelGridDelegate(BuildContext context, double width) {
  final columns = (width / 150).ceil().clamp(2, 8);
  final coverWidth = (width - AppSpacing.md * (columns - 1)) / columns;
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: AppSpacing.md,
    mainAxisSpacing: AppSpacing.lg,
    mainAxisExtent:
        coverWidth * 1.4 + MediaQuery.textScalerOf(context).scale(58),
  );
}
