import 'dart:async';

import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/comic.dart' as comic_model;
import '../models/general_settings.dart';
import '../models/user_manager.dart';
import '../repositories/search_init_repository.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/app_logger.dart';
import '../utils/comic_blocked_theme_syncer.dart';
import '../utils/comic_content_filter.dart';
import '../utils/comic_theme_index.dart';
import '../utils/network_error.dart';
import '../utils/screen_layout.dart';
import '../utils/toast.dart';
import '../widgets/filter_chip_row.dart';
import '../widgets/setting_tile_group.dart';

/// 通用设置进入的完整「漫画屏蔽」管理页。
class ComicFilterPage extends StatelessWidget {
  const ComicFilterPage({super.key, this.api, this.initialTags});

  final ApiClient? api;
  final List<comic_model.Theme>? initialTags;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.comicFilterTitle)),
      body: ComicFilterManagerBody(api: api, initialTags: initialTags),
    );
  }
}

/// 漫画屏蔽规则管理主体，供独立设置页与发现/搜索底部弹层共用。
class ComicFilterManagerBody extends StatefulWidget {
  const ComicFilterManagerBody({
    super.key,
    this.api,
    this.initialTags,
    this.bottomPadding = AppSpacing.xl,
  });

  final ApiClient? api;
  final List<comic_model.Theme>? initialTags;
  final double bottomPadding;

  @override
  State<ComicFilterManagerBody> createState() => _ComicFilterManagerBodyState();
}

class _ComicFilterManagerBodyState extends State<ComicFilterManagerBody> {
  final _settings = GeneralSettings();
  final _themeIndex = ComicThemeIndex.instance;
  final _tagSearchController = TextEditingController();
  final _keywordController = TextEditingController();

  List<comic_model.Theme> _tags = const [];
  bool _loadingTags = false;
  Object? _tagsError;
  String _tagQuery = '';

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onChanged);
    _themeIndex.addListener(_onChanged);
    _tagSearchController.addListener(_onTagQueryChanged);
    unawaited(_themeIndex.ensureLoaded());
    _syncBlockedIndex();
    final initial = widget.initialTags;
    if (initial != null && initial.isNotEmpty) {
      _tags = List.of(initial);
      _themeIndex.recordKnownThemes(_tags);
    } else {
      unawaited(_loadOfficialTags());
    }
  }

  void _syncBlockedIndex({bool forceRefresh = false}) {
    unawaited(
      ComicBlockedThemeSyncer.instance.syncBlockedThemes(
        _settings.comicBlockedThemes,
        api: widget.api,
        settings: _settings,
        themeIndex: _themeIndex,
        preferredSource: UserManager().discoverSource,
        forceRefresh: forceRefresh,
      ),
    );
  }

  @override
  void dispose() {
    _tagSearchController.removeListener(_onTagQueryChanged);
    _tagSearchController.dispose();
    _keywordController.dispose();
    _themeIndex.removeListener(_onChanged);
    _settings.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onTagQueryChanged() {
    final next = _tagSearchController.text;
    if (next == _tagQuery || !mounted) return;
    setState(() => _tagQuery = next);
  }

  Future<void> _loadOfficialTags({bool forceRefresh = false}) async {
    setState(() {
      _loadingTags = true;
      _tagsError = null;
    });
    try {
      final repo = SearchInitRepository(
        source: UserManager().discoverSource,
        api: widget.api,
      );
      final data = forceRefresh
          ? await repo.forceRefreshApi()
          : await repo.load();
      if (!mounted) return;
      _themeIndex.recordKnownThemes(data.tags);
      setState(() {
        _tags = data.tags;
        _loadingTags = false;
      });
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'comic_filter.load_tags',
        ),
      );
      if (!mounted) return;
      setState(() {
        _loadingTags = false;
        _tagsError = e;
      });
    }
  }

  String _resolveThemeDisplayName(String pathWord) {
    final normalized = GeneralSettings.normalizeThemePathWord(pathWord);
    for (final t in _tags) {
      if (GeneralSettings.normalizeThemePathWord(t.pathWord) == normalized &&
          t.name.trim().isNotEmpty) {
        return t.name.trim();
      }
    }
    return _themeIndex.displayNameForTheme(normalized) ?? normalized;
  }

  Future<void> _addKeyword() async {
    final raw = _keywordController.text.trim();
    if (raw.isEmpty) return;
    final added = await _settings.addComicBlockedKeyword(raw);
    if (!mounted) return;
    if (added) {
      _keywordController.clear();
    } else {
      showToast(
        context,
        AppLocalizations.of(context)!.comicFilterKeywordDuplicate,
      );
    }
  }

  Future<void> _confirmClearAll() async {
    final count = _settings.comicFilterRuleCount;
    if (count == 0) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.comicFilterClearConfirmTitle),
        content: Text(l10n.comicFilterClearConfirmContent(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.confirmButton),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _settings.clearComicFilterRules();
    _syncBlockedIndex();
    if (mounted) showToast(context, l10n.comicFilterClearedToast);
  }

  String _formatTagCount(AppLocalizations l10n, int count) {
    if (count >= 100000000) {
      return l10n.hundredMillionUnit((count / 100000000).toStringAsFixed(1));
    }
    if (count >= 10000) {
      return l10n.tenThousandUnit((count / 10000).toStringAsFixed(1));
    }
    return count.toString();
  }

  Widget _buildSyncStatusBanner(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme cs,
    TextTheme tt,
    List<String> blockedThemes,
  ) {
    final status = _themeIndex.statusForBlockedThemes(blockedThemes);
    final Widget leading;
    final String text;
    if (status.syncing) {
      leading = const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
      text = l10n.comicFilterIndexSyncing(status.indexedComicCount);
    } else if (status.allCompleted && !status.hasError) {
      leading = Icon(
        Icons.check_circle_outline_rounded,
        size: AppIconSize.sm,
        color: cs.primary,
      );
      text = l10n.comicFilterIndexReady(status.indexedComicCount);
    } else {
      leading = Icon(
        Icons.sync_rounded,
        size: AppIconSize.sm,
        color: cs.onSurfaceVariant,
      );
      text = l10n.comicFilterIndexPartial(status.indexedComicCount);
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        children: [
          leading,
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              text,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          if (!status.syncing)
            IconButton(
              tooltip: l10n.comicFilterIndexRefreshTooltip,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.refresh_rounded,
                size: AppIconSize.md,
                color: cs.onSurfaceVariant,
              ),
              onPressed: () => _syncBlockedIndex(forceRefresh: true),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);
    final blockedThemes = _settings.comicBlockedThemes;
    final blockedThemeSet = _settings.comicBlockedThemeSet;
    final blockedKeywords = _settings.comicBlockedKeywords;
    final ruleCount = _settings.comicFilterRuleCount;

    final filteredTags = _tagQuery.trim().isEmpty
        ? _tags
        : _tags
              .where((t) => ComicContentFilter.matchesTagSearch(t, _tagQuery))
              .toList(growable: false);

    return ListView(
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, widget.bottomPadding),
      shrinkWrap: true,
      children: [
        SettingTileGroup(
          children: [
            SwitchListTile(
              key: const ValueKey('comic-filter-master-switch'),
              secondary: const Icon(Icons.visibility_off_outlined),
              title: Text(l10n.comicFilterEnabledTitle),
              subtitle: Text(
                l10n.comicFilterEnabledSubtitle,
                style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              value: _settings.comicFilterEnabled,
              onChanged: (v) async {
                await _settings.setComicFilterEnabled(v);
                _syncBlockedIndex();
              },
            ),
          ],
        ),
        if (ruleCount > 0) ...[
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.comicFilterActiveRulesTitle(ruleCount),
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                key: const ValueKey('comic-filter-clear-all'),
                onPressed: () => unawaited(_confirmClearAll()),
                child: Text(l10n.comicFilterClearAll),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final pw in blockedThemes)
                InputChip(
                  avatar: Icon(
                    Icons.block_rounded,
                    size: AppIconSize.sm,
                    color: cs.onErrorContainer,
                  ),
                  label: Text(_resolveThemeDisplayName(pw)),
                  backgroundColor: cs.errorContainer,
                  labelStyle: tt.labelLarge?.copyWith(
                    color: cs.onErrorContainer,
                  ),
                  deleteIconColor: cs.onErrorContainer,
                  onDeleted: () async {
                    await _settings.removeComicBlockedTheme(pw);
                    _syncBlockedIndex();
                  },
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              for (final kw in blockedKeywords)
                InputChip(
                  avatar: Icon(
                    Icons.text_fields_rounded,
                    size: AppIconSize.sm,
                    color: cs.onSecondaryContainer,
                  ),
                  label: Text(l10n.comicFilterKeywordChipPrefix(kw)),
                  backgroundColor: cs.secondaryContainer,
                  labelStyle: tt.labelLarge?.copyWith(
                    color: cs.onSecondaryContainer,
                  ),
                  deleteIconColor: cs.onSecondaryContainer,
                  onDeleted: () =>
                      unawaited(_settings.removeComicBlockedKeyword(kw)),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
            ],
          ),
          if (blockedThemes.isNotEmpty && _settings.comicFilterEnabled)
            _buildSyncStatusBanner(context, l10n, cs, tt, blockedThemes),
        ],
        const SizedBox(height: AppSpacing.lg),
        Text(
          l10n.comicFilterThemesSection,
          style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          l10n.comicFilterThemesHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          key: const ValueKey('comic-filter-tag-search'),
          controller: _tagSearchController,
          decoration: InputDecoration(
            hintText: l10n.comicFilterThemesSearchHint,
            prefixIcon: const Icon(Icons.search_rounded, size: AppIconSize.md),
            suffixIcon: _tagQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close_rounded, size: AppIconSize.md),
                    onPressed: _tagSearchController.clear,
                  )
                : null,
            isDense: true,
            filled: true,
            fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.6),
            border: OutlineInputBorder(
              borderRadius: AppRadius.fullR,
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_loadingTags && _tags.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
          )
        else if (_tagsError != null && _tags.isEmpty)
          InlineRetryNotice(
            message: l10n.comicFilterThemesLoadFailed,
            detail: NetworkError.describe(_tagsError),
            onRetry: () => unawaited(_loadOfficialTags(forceRefresh: true)),
          )
        else if (filteredTags.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text(
              l10n.comicFilterThemesEmptySearch,
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          )
        else
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final tag in filteredTags)
                Builder(
                  builder: (context) {
                    final pw = GeneralSettings.normalizeThemePathWord(
                      tag.pathWord,
                    );
                    final isBlocked = blockedThemeSet.contains(pw);
                    return FilterChip(
                      avatar: isBlocked
                          ? Icon(
                              Icons.block_rounded,
                              size: AppIconSize.sm,
                              color: cs.onErrorContainer,
                            )
                          : null,
                      label: Text.rich(
                        TextSpan(
                          text: tag.name,
                          style: TextStyle(
                            color: isBlocked
                                ? cs.onErrorContainer
                                : cs.onSurface,
                          ),
                          children: [
                            if (tag.count > 0)
                              TextSpan(
                                text: ' ${_formatTagCount(l10n, tag.count)}',
                                style: tt.bodySmall?.copyWith(
                                  color:
                                      (isBlocked
                                              ? cs.onErrorContainer
                                              : cs.onSurfaceVariant)
                                          .withValues(alpha: 0.72),
                                ),
                              ),
                          ],
                        ),
                      ),
                      selected: isBlocked,
                      selectedColor: cs.errorContainer,
                      showCheckmark: false,
                      onSelected: (_) async {
                        _themeIndex.recordKnownThemes([tag]);
                        await _settings.toggleComicBlockedTheme(pw);
                        _syncBlockedIndex();
                      },
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    );
                  },
                ),
            ],
          ),
        const SizedBox(height: AppSpacing.xl),
        Text(
          l10n.comicFilterKeywordsSection,
          style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          l10n.comicFilterKeywordsHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('comic-filter-keyword-input'),
                controller: _keywordController,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_addKeyword()),
                decoration: InputDecoration(
                  hintText: l10n.comicFilterKeywordInputHint,
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: AppRadius.mdR),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilledButton.tonal(
              key: const ValueKey('comic-filter-keyword-add-btn'),
              onPressed: () => unawaited(_addKeyword()),
              child: Text(l10n.comicFilterKeywordAdd),
            ),
          ],
        ),
      ],
    );
  }
}
