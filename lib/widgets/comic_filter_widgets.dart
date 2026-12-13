import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' as comic_model;
import '../models/general_settings.dart';
import '../models/pica_settings.dart';
import '../models/user_manager.dart';
import '../pages/comic_filter_page.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/comic_blocked_theme_syncer.dart';
import '../utils/comic_content_filter.dart';
import '../utils/comic_theme_index.dart';
import '../utils/pica_id.dart';
import '../utils/toast.dart';
import 'app_confirm_dialog.dart';
import 'app_sheet.dart';

/// 打开漫画内容屏蔽底部弹层（找漫页面现场直达，不打断当前浏览滚动位置）。
Future<void> showComicFilterSheet(
  BuildContext context, {
  List<comic_model.Theme>? initialTags,
  ApiClient? api,
}) {
  final l10n = AppLocalizations.of(context)!;
  final tt = Theme.of(context).textTheme;
  final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

  return showAppSheet<void>(
    context,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(l10n.comicFilterTitle, style: tt.titleMedium),
                ),
                IconButton(
                  tooltip: l10n.closeButton,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ComicFilterManagerBody(
              initialTags: initialTags,
              api: api,
              bottomPadding: AppSpacing.lg,
            ),
          ),
        ],
      ),
    ),
  );
}

/// 长按题材/分区/标签时的快捷屏蔽 / 取消屏蔽确认框（统一支持表站与哔咔）。
Future<bool> confirmToggleComicThemeBlock(
  BuildContext context, {
  required String pathWord,
  required String displayName,
}) async {
  final picaParsed = PicaId.parseThemePathWord(pathWord);
  final l10n = AppLocalizations.of(context)!;
  if (picaParsed != null) {
    final pica = PicaSettings();
    final name = displayName.trim().isEmpty
        ? picaParsed.label
        : displayName.trim();
    final currentlyBlocked = picaParsed.isCategory
        ? pica.isCategoryBlocked(picaParsed.label)
        : pica.isTagBlocked(picaParsed.label);

    final confirmed = await showConfirmDialog(
      context,
      title: currentlyBlocked
          ? l10n.comicFilterToggleTagUnblockTitle(name)
          : l10n.comicFilterToggleTagBlockTitle(name),
      content: currentlyBlocked
          ? l10n.comicFilterToggleTagUnblockContent
          : l10n.comicFilterToggleTagBlockContent,
      confirmLabel: l10n.confirmButton,
    );
    if (!confirmed) return false;

    final nowBlocked = picaParsed.isCategory
        ? await pica.toggleBlockedCategory(picaParsed.label)
        : await pica.toggleBlockedTag(picaParsed.label);
    if (!context.mounted) return nowBlocked;
    showToast(
      context,
      nowBlocked
          ? l10n.comicFilterTagBlockedToast(name)
          : l10n.comicFilterTagUnblockedToast(name),
    );
    return nowBlocked;
  }

  final normalized = GeneralSettings.normalizeThemePathWord(pathWord);
  if (normalized.isEmpty) return false;
  final settings = GeneralSettings();
  final name = displayName.trim().isEmpty ? normalized : displayName.trim();
  final currentlyBlocked = ComicContentFilter.isThemeInBlocklist(
    normalized,
    settings: settings,
  );

  final confirmed = await showConfirmDialog(
    context,
    title: currentlyBlocked
        ? l10n.comicFilterToggleTagUnblockTitle(name)
        : l10n.comicFilterToggleTagBlockTitle(name),
    content: currentlyBlocked
        ? l10n.comicFilterToggleTagUnblockContent
        : l10n.comicFilterToggleTagBlockContent,
    confirmLabel: l10n.confirmButton,
  );
  if (!confirmed) return false;

  // 顺手记入题材中文名，便于规则页展示中文名而不是 pathWord。
  ComicThemeIndex.instance.recordKnownThemes([
    comic_model.Theme(name: name, pathWord: normalized),
  ]);
  final nowBlocked = await settings.toggleComicBlockedTheme(normalized);
  unawaited(
    ComicBlockedThemeSyncer.instance.syncBlockedThemes(
      settings.comicBlockedThemes,
      settings: settings,
      preferredSource: UserManager().discoverSource,
    ),
  );
  if (!context.mounted) return nowBlocked;
  showToast(
    context,
    nowBlocked
        ? l10n.comicFilterTagBlockedToast(name)
        : l10n.comicFilterTagUnblockedToast(name),
  );
  return nowBlocked;
}

/// 已加载漫画全部被屏蔽规则隐藏时的友好兜底视图（绝不误报“无搜索结果”）。
class ComicAllHiddenView extends StatelessWidget {
  final bool hasMore;
  final bool loadingMore;
  final VoidCallback? onLoadMore;
  final List<comic_model.Theme>? initialTags;
  final ApiClient? api;

  const ComicAllHiddenView({
    super.key,
    this.hasMore = false,
    this.loadingMore = false,
    this.onLoadMore,
    this.initialTags,
    this.api,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final settings = GeneralSettings();

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.visibility_off_outlined,
              size: AppIconSize.empty,
              color: cs.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              l10n.comicFilterAllHiddenTitle,
              textAlign: TextAlign.center,
              style: tt.bodyLarge?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.center,
              children: [
                if (hasMore && onLoadMore != null)
                  FilledButton.tonalIcon(
                    onPressed: loadingMore ? null : onLoadMore,
                    icon: loadingMore
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.expand_more_rounded),
                    label: Text(l10n.comicFilterLoadMoreAction),
                  ),
                OutlinedButton(
                  onPressed: () =>
                      unawaited(settings.setComicFilterEnabled(false)),
                  child: Text(l10n.comicFilterPauseAction),
                ),
                FilledButton.tonal(
                  onPressed: () => unawaited(
                    showComicFilterSheet(
                      context,
                      initialTags: initialTags,
                      api: api,
                    ),
                  ),
                  child: Text(l10n.comicFilterManageAction),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
