import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../models/comic.dart' as comic_model;
import '../routing/app_router.dart';
import '../theme/app_radius.dart';
import '../utils/toast.dart';

void openComicAuthorWorks(BuildContext context, comic_model.Author author) {
  final pathWord = author.pathWord.trim();
  if (pathWord.isEmpty) {
    showToast(
      context,
      AppLocalizations.of(context)!.comicDetailAuthorUnavailable,
      isError: true,
    );
    return;
  }
  context.pushNamed(
    AppRoutes.ranking,
    extra: RankingExtra(
      authorPathWord: pathWord,
      authorName: author.name.trim().isEmpty ? pathWord : author.name.trim(),
    ),
  );
}

void openComicThemeWorks(BuildContext context, comic_model.Theme theme) {
  final pathWord = theme.pathWord.trim();
  if (pathWord.isEmpty) {
    showToast(
      context,
      AppLocalizations.of(context)!.comicDetailThemeUnavailable,
      isError: true,
    );
    return;
  }
  context.pushNamed(
    AppRoutes.ranking,
    extra: RankingExtra(
      themePathWord: pathWord,
      themeName: theme.name.trim().isEmpty ? pathWord : theme.name.trim(),
    ),
  );
}

/// 漫画详情信息区的 chip 组件（作者/状态/地区/主题），供漫画详情页与
/// 本地漫画详情页共用，保证两处渲染一致。
class InfoChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color textColor;
  final VoidCallback? onTap;

  const InfoChip({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.textColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: textColor),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: textColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) {
      return DecoratedBox(
        decoration: BoxDecoration(color: color, borderRadius: AppRadius.lgR),
        child: content,
      );
    }
    return Material(
      color: color,
      borderRadius: AppRadius.lgR,
      child: InkWell(onTap: onTap, borderRadius: AppRadius.lgR, child: content),
    );
  }
}

class AuthorChip extends StatelessWidget {
  final comic_model.Author author;
  final VoidCallback onTap;

  const AuthorChip({super.key, required this.author, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InfoChip(
      icon: Icons.person_search_outlined,
      label: author.name,
      color: cs.primaryContainer,
      textColor: cs.onPrimaryContainer,
      onTap: onTap,
    );
  }
}

class ThemeChip extends StatelessWidget {
  final comic_model.Theme theme;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool blocked;
  final Color color;
  final Color textColor;

  const ThemeChip({
    super.key,
    required this.theme,
    required this.onTap,
    this.onLongPress,
    this.blocked = false,
    required this.color,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bgColor = blocked ? cs.errorContainer : color;
    final fgColor = blocked ? cs.onErrorContainer : textColor;
    return Material(
      color: bgColor,
      borderRadius: AppRadius.lgR,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: AppRadius.lgR,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                blocked ? Icons.block_rounded : Icons.label_outline,
                size: 12,
                color: fgColor,
              ),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  theme.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: fgColor,
                    fontWeight: FontWeight.w500,
                    decoration: blocked ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 热度数字格式化（直接传入 l10n）：≥1 亿显示 x.x亿，≥1 万显示 x.x万。
String formatPopularCountL10n(AppLocalizations l10n, int n) {
  if (n >= 100000000) {
    return l10n.hundredMillionUnit((n / 100000000).toStringAsFixed(1));
  }
  if (n >= 10000) {
    return l10n.tenThousandUnit((n / 10000).toStringAsFixed(1));
  }
  return n.toString();
}

/// 热度数字格式化：≥1 亿显示 x.x亿，≥1 万显示 x.x万。
String formatPopularCount(BuildContext context, int n) =>
    formatPopularCountL10n(AppLocalizations.of(context)!, n);
