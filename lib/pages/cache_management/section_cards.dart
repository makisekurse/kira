part of '../cache_management_page.dart';

class _FileCacheSectionCard extends StatefulWidget {
  const _FileCacheSectionCard({
    required this.section,
    required this.selectionMode,
    required this.selected,
    required this.sizeLabel,
    required this.onToggleSelected,
    required this.onClear,
    required this.onDeleteFile,
  });

  final _FileCacheSection section;
  final bool selectionMode;
  final bool selected;
  final String sizeLabel;
  final VoidCallback onToggleSelected;
  final VoidCallback onClear;
  final ValueChanged<_FileDetailEntry> onDeleteFile;

  @override
  State<_FileCacheSectionCard> createState() => _FileCacheSectionCardState();
}

class _FileCacheSectionCardState extends State<_FileCacheSectionCard> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant _FileCacheSectionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectionMode || widget.section.isEmpty) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final section = widget.section;
    final subtitle = l10n.cacheFileCountSize(
      section.fileCount,
      widget.sizeLabel,
    );
    final canExpand =
        !widget.selectionMode && !section.isEmpty && section.items.isNotEmpty;

    return Card(
      color: cs.surfaceBright,
      child: widget.selectionMode
          ? ListTile(
              enabled: !section.isEmpty,
              onTap: section.isEmpty ? null : widget.onToggleSelected,
              leading: Checkbox(
                value: widget.selected,
                onChanged: section.isEmpty
                    ? null
                    : (_) => widget.onToggleSelected(),
              ),
              title: Text(section.label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              trailing: Icon(section.icon),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  onTap: canExpand
                      ? () => setState(() => _expanded = !_expanded)
                      : null,
                  leading: Icon(section.icon),
                  title: Text(section.label),
                  subtitle: Text(subtitle, style: tt.bodySmall),
                  trailing: FilledButton.tonalIcon(
                    onPressed: section.isEmpty ? null : widget.onClear,
                    icon: const Icon(Icons.cleaning_services_rounded),
                    label: Text(l10n.cacheClearButton),
                  ),
                ),
                if (_expanded && canExpand) ...[
                  const Divider(height: 1),
                  Builder(
                    builder: (context) {
                      final textScale = MediaQuery.textScalerOf(context)
                          .scale(1)
                          .clamp(1.0, 1.8);
                      final rowExtent = 56.0 * textScale;
                      final listHeight = math.min(
                        220.0,
                        section.items.length * rowExtent,
                      );
                      return SizedBox(
                        height: listHeight,
                        child: ListView.builder(
                          key: PageStorageKey<String>(
                            'cache-file-list-${section.id}',
                          ),
                          primary: false,
                          itemExtent: rowExtent,
                          padding: EdgeInsets.zero,
                          itemCount: section.items.length,
                          itemBuilder: (context, index) {
                            final item = section.items[index];
                            return ListTile(
                              dense: true,
                              title: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                formatStorageBytes(item.sizeBytes),
                                style: tt.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              trailing: IconButton(
                                tooltip: l10n.deleteButton,
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                ),
                                onPressed: () => widget.onDeleteFile(item),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
    );
  }
}

class _AssetCacheSectionCard<T> extends StatelessWidget {
  const _AssetCacheSectionCard({
    required this.tileKey,
    required this.label,
    required this.leadingIcon,
    required this.itemIcon,
    required this.items,
    required this.isEmpty,
    required this.selectionMode,
    required this.selected,
    required this.sizeLabel,
    required this.itemId,
    required this.itemName,
    required this.itemSizeBytes,
    required this.deleteKeyPrefix,
    required this.onToggleSelected,
    required this.onClear,
    required this.onDeleteItem,
  });

  final String tileKey;
  final String label;
  final IconData leadingIcon;
  final IconData itemIcon;
  final List<T> items;
  final bool isEmpty;
  final bool selectionMode;
  final bool selected;
  final String sizeLabel;
  final String Function(T) itemId;
  final String Function(T) itemName;
  final int Function(T) itemSizeBytes;
  final String deleteKeyPrefix;
  final VoidCallback onToggleSelected;
  final VoidCallback onClear;
  final ValueChanged<T> onDeleteItem;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final subtitle = l10n.cacheFileCountSize(items.length, sizeLabel);

    return Card(
      color: cs.surfaceBright,
      child: selectionMode
          ? ListTile(
              enabled: !isEmpty,
              onTap: isEmpty ? null : onToggleSelected,
              leading: Checkbox(
                value: selected,
                onChanged: isEmpty ? null : (_) => onToggleSelected(),
              ),
              title: Text(label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              trailing: Icon(leadingIcon),
            )
          : ExpansionTile(
              key: PageStorageKey<String>(tileKey),
              shape: const Border(),
              collapsedShape: const Border(),
              leading: Icon(leadingIcon),
              title: Text(label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              children: [
                const Divider(height: 1),
                for (final item in items)
                  ListTile(
                    leading: Icon(itemIcon),
                    title: Text(itemName(item)),
                    subtitle: Text(
                      formatStorageBytes(itemSizeBytes(item)),
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    trailing: IconButton(
                      key: ValueKey('$deleteKeyPrefix${itemId(item)}'),
                      tooltip: l10n.deleteButton,
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => onDeleteItem(item),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: isEmpty ? null : onClear,
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: Text(l10n.deleteButton),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
