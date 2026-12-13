import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/app_sheet.dart';
import 'pica_ui_helpers.dart';

class PicaSearchFilterResult {
  final PicaSortType sort;
  final List<String> categories;

  const PicaSearchFilterResult({required this.sort, required this.categories});
}

/// 哔咔高级搜索筛选弹窗：排序 + 多分类限定（自动隐藏分区黑名单内的分类）。
Future<PicaSearchFilterResult?> showPicaSearchFilterSheet(
  BuildContext context, {
  required PicaSortType initialSort,
  required List<String> initialCategories,
}) {
  return showAppSheet<PicaSearchFilterResult>(
    context,
    child: _PicaSearchFilterBody(
      initialSort: initialSort,
      initialCategories: initialCategories,
    ),
  );
}

class _PicaSearchFilterBody extends StatefulWidget {
  const _PicaSearchFilterBody({
    required this.initialSort,
    required this.initialCategories,
  });

  final PicaSortType initialSort;
  final List<String> initialCategories;

  @override
  State<_PicaSearchFilterBody> createState() => _PicaSearchFilterBodyState();
}

class _PicaSearchFilterBodyState extends State<_PicaSearchFilterBody> {
  final _pica = PicaSettings();
  late PicaSortType _sort = widget.initialSort;
  late final Set<String> _selected = Set<String>.of(widget.initialCategories);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;
    // 自动剔除用户已加入分区黑名单的分类，避免误选。
    final visibleCategories = [
      for (final cat in kPicaBuiltInCategories)
        if (!_pica.isCategoryBlocked(cat)) cat,
    ];

    return ConstrainedBox(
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
                  child: Text(
                    l10n.picaSearchFilterTitle,
                    style: tt.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _sort = PicaSortType.dd;
                      _selected.clear();
                    });
                  },
                  child: Text(l10n.picaSearchFilterClear),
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
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.sortMethod,
                    style: tt.titleSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final sort in PicaSortType.values)
                        ChoiceChip(
                          label: Text(picaSortLabel(l10n, sort)),
                          selected: _sort == sort,
                          onSelected: (_) => setState(() => _sort = sort),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    l10n.picaSearchFilterCategories,
                    style: tt.titleSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final cat in visibleCategories)
                        FilterChip(
                          label: Text(cat),
                          selected: _selected.contains(cat),
                          visualDensity: VisualDensity.compact,
                          onSelected: (on) {
                            setState(() {
                              if (on) {
                                _selected.add(cat);
                              } else {
                                _selected.remove(cat);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  Navigator.of(context).pop(
                    PicaSearchFilterResult(
                      sort: _sort,
                      categories: _selected.toList(growable: false),
                    ),
                  );
                },
                child: Text(l10n.picaSearchFilterApply),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
