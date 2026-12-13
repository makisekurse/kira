import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/settings_section.dart';

/// 哔咔专属筛选管理区块（嵌入漫画屏蔽管理页与屏蔽弹层）：
/// - 分区黑名单（全局屏蔽 + 自动隐藏搜索筛选项）
/// - 分类广场隐藏分类（仅控制首页广场显示）
/// - 屏蔽标签（与哔咔详情页长按标签联动）
class PicaFilterSection extends StatefulWidget {
  const PicaFilterSection({super.key, this.initiallyExpanded = false});

  final bool initiallyExpanded;

  @override
  State<PicaFilterSection> createState() => _PicaFilterSectionState();
}

class _PicaFilterSectionState extends State<PicaFilterSection> {
  final _pica = PicaSettings();
  final _tagController = TextEditingController();
  late bool _blockedExpanded = widget.initiallyExpanded;
  bool _hiddenExpanded = false;

  @override
  void initState() {
    super.initState();
    _pica.addListener(_onChanged);
  }

  @override
  void dispose() {
    _pica.removeListener(_onChanged);
    _tagController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _addBlockedTag() async {
    final raw = _tagController.text.trim();
    if (raw.isEmpty) return;
    if (!_pica.isTagBlocked(raw)) {
      await _pica.toggleBlockedTag(raw);
    }
    _tagController.clear();
  }

  @override
  Widget build(BuildContext context) {
    if (_pica.hideEntry) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          icon: Icons.block_rounded,
          title:
              '${l10n.picaFilterBlockedCategoriesTitle} (${_pica.blockedCategories.length})',
          description: l10n.picaFilterBlockedCategoriesDesc,
          trailing: IconButton(
            icon: Icon(
              _blockedExpanded
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
            ),
            onPressed: () =>
                setState(() => _blockedExpanded = !_blockedExpanded),
          ),
          child: _blockedExpanded
              ? Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final cat in kPicaBuiltInCategories)
                      FilterChip(
                        label: Text(cat),
                        selected: _pica.isCategoryBlocked(cat),
                        selectedColor: cs.errorContainer,
                        checkmarkColor: cs.onErrorContainer,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) =>
                            unawaited(_pica.toggleBlockedCategory(cat)),
                      ),
                  ],
                )
              : InkWell(
                  onTap: () => setState(() => _blockedExpanded = true),
                  child: Text(
                    _pica.blockedCategories.isEmpty
                        ? l10n.picaFilterBlockedCategoriesDesc
                        : _pica.blockedCategories.join('、'),
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.md),
        SettingsSection(
          icon: Icons.tag_rounded,
          title:
              '${l10n.picaFilterBlockedTagsTitle} (${_pica.blockedTags.length})',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tagController,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => unawaited(_addBlockedTag()),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: l10n.picaFilterBlockedTagsHint,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  FilledButton.tonal(
                    onPressed: _addBlockedTag,
                    child: Text(l10n.commentSettingsAddButton),
                  ),
                ],
              ),
              if (_pica.blockedTags.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final tag in _pica.blockedTags)
                      InputChip(
                        label: Text(tag),
                        visualDensity: VisualDensity.compact,
                        onDeleted: () => unawaited(_pica.toggleBlockedTag(tag)),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        SettingsSection(
          icon: Icons.visibility_off_outlined,
          title:
              '${l10n.picaFilterHiddenCategoriesTitle} (${_pica.hiddenCategories.length})',
          description: l10n.picaFilterHiddenCategoriesDesc,
          trailing: IconButton(
            icon: Icon(
              _hiddenExpanded
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
            ),
            onPressed: () => setState(() => _hiddenExpanded = !_hiddenExpanded),
          ),
          child: _hiddenExpanded
              ? Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final cat in kPicaBuiltInCategories)
                      FilterChip(
                        label: Text(cat),
                        selected: _pica.isCategoryHidden(cat),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onSelected: (_) =>
                            unawaited(_pica.toggleHiddenCategory(cat)),
                      ),
                  ],
                )
              : InkWell(
                  onTap: () => setState(() => _hiddenExpanded = true),
                  child: Text(
                    _pica.hiddenCategories.isEmpty
                        ? l10n.picaFilterHiddenCategoriesDesc
                        : _pica.hiddenCategories.join('、'),
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
        ),
      ],
    );
  }
}
