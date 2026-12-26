import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../routing/app_router.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/pica_id.dart';

/// 哔咔路由名称（供网络页、首页状态条与账号页共享）。
String picaRouteShortLabel(AppLocalizations l10n, PicaApiRoute route) =>
    switch (route) {
      PicaApiRoute.go2778 => 'go2778',
      PicaApiRoute.picacomic => 'picacomic',
      PicaApiRoute.custom => l10n.picaRouteCustom,
    };

String picaQualityLabel(AppLocalizations l10n, PicaImageQuality quality) =>
    switch (quality) {
      PicaImageQuality.original => l10n.picaQualityOriginal,
      PicaImageQuality.high => l10n.picaQualityHigh,
      PicaImageQuality.medium => l10n.picaQualityMedium,
      PicaImageQuality.low => l10n.picaQualityLow,
    };

String picaSortLabel(AppLocalizations l10n, PicaSortType sort) =>
    switch (sort) {
      PicaSortType.dd => l10n.picaSortNewest,
      PicaSortType.da => l10n.picaSortOldest,
      PicaSortType.ld => l10n.picaSortMostLiked,
      PicaSortType.vd => l10n.picaSortMostViewed,
    };

String picaPeriodLabel(AppLocalizations l10n, PicaLeaderboardPeriod period) =>
    switch (period) {
      PicaLeaderboardPeriod.h24 => l10n.picaLeaderboardH24,
      PicaLeaderboardPeriod.d7 => l10n.picaLeaderboardD7,
      PicaLeaderboardPeriod.d30 => l10n.picaLeaderboardD30,
    };

void openPicaComicDetail(
  BuildContext context,
  PicaComicSummary comic, {
  String? heroTagBase,
}) {
  final pathWord = PicaId.comicPathWord(comic.id);
  if (pathWord.isEmpty) return;
  final route = PicaSettings().effectiveImageRoute;
  context.pushNamed(
    AppRoutes.comicDetail,
    pathParameters: {'pathWord': pathWord},
    extra: ComicDetailExtra(
      initialComic: comic.toKiraComic(route),
      heroTagBase: heroTagBase,
    ),
  );
}

/// 哔咔未登录时的统一引导卡片。
class PicaLoginPromptView extends StatelessWidget {
  const PicaLoginPromptView({super.key, this.onAfterLogin});

  final VoidCallback? onAfterLogin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final pica = PicaSettings();

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Card(
            color: cs.surfaceBright,
            shape: const RoundedRectangleBorder(borderRadius: AppRadius.lgR),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: AppRadius.lgR,
                    ),
                    child: Icon(
                      Icons.lock_person_outlined,
                      size: AppIconSize.xl,
                      color: cs.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    l10n.picaLoginPromptTitle,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    l10n.picaLoginPromptDesc,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    alignment: WrapAlignment.center,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.dns_outlined, size: 16),
                        label: Text(picaRouteShortLabel(l10n, pica.apiRoute)),
                        visualDensity: VisualDensity.compact,
                      ),
                      Chip(
                        avatar: const Icon(Icons.hd_outlined, size: 16),
                        label: Text(picaQualityLabel(l10n, pica.imageQuality)),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  FilledButton.icon(
                    onPressed: () async {
                      await context.pushNamed(AppRoutes.picaAccount);
                      if (PicaSettings().isLoggedIn) {
                        onAfterLogin?.call();
                      }
                    },
                    icon: const Icon(Icons.login_rounded, size: 18),
                    label: Text(l10n.picaLoginAction),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 哔咔 4 档排序横向胶囊行。
class PicaSortChipsRow extends StatelessWidget {
  const PicaSortChipsRow({
    super.key,
    required this.selected,
    required this.onSelected,
    this.trailing,
  });

  final PicaSortType selected;
  final ValueChanged<PicaSortType> onSelected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final sort in PicaSortType.values) ...[
                  ChoiceChip(
                    label: Text(picaSortLabel(l10n, sort)),
                    selected: selected == sort,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (_) {
                      if (sort != selected) onSelected(sort);
                    },
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
              ],
            ),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: AppSpacing.xs),
          trailing!,
        ],
      ],
    );
  }
}
