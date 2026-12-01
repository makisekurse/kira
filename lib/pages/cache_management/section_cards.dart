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
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.builder(
                      key: PageStorageKey<String>(
                        'cache-file-list-${section.id}',
                      ),
                      primary: false,
                      shrinkWrap: true,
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
                            _FontCacheSectionCard._formatFileSize(
                              item.sizeBytes,
                            ),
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
                  ),
                ],
              ],
            ),
    );
  }
}

class _FontCacheSectionCard extends StatelessWidget {
  const _FontCacheSectionCard({
    required this.section,
    required this.selectionMode,
    required this.selected,
    required this.sizeLabel,
    required this.onToggleSelected,
    required this.onClear,
    required this.onDeleteFont,
  });

  final _FontCacheSection section;
  final bool selectionMode;
  final bool selected;
  final String sizeLabel;
  final VoidCallback onToggleSelected;
  final VoidCallback onClear;
  final ValueChanged<_FontCacheEntry> onDeleteFont;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final subtitle = l10n.cacheFileCountSize(section.fonts.length, sizeLabel);

    return Card(
      color: cs.surfaceBright,
      child: selectionMode
          ? ListTile(
              enabled: !section.isEmpty,
              onTap: section.isEmpty ? null : onToggleSelected,
              leading: Checkbox(
                value: selected,
                onChanged: section.isEmpty ? null : (_) => onToggleSelected(),
              ),
              title: Text(section.label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              trailing: const Icon(Icons.font_download_outlined),
            )
          : ExpansionTile(
              key: const PageStorageKey<String>('cache-font-tile'),
              shape: const Border(),
              collapsedShape: const Border(),
              leading: const Icon(Icons.font_download_outlined),
              title: Text(section.label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              children: [
                const Divider(height: 1),
                for (final font in section.fonts)
                  ListTile(
                    leading: const Icon(Icons.text_fields),
                    title: Text(font.name),
                    subtitle: Text(
                      _FontCacheSectionCard._formatFileSize(font.sizeBytes),
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    trailing: IconButton(
                      key: ValueKey('cache-delete-font-${font.id}'),
                      tooltip: l10n.deleteButton,
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => onDeleteFont(font),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: section.isEmpty ? null : onClear,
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

  static String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  }
}

class _SrModelCacheSectionCard extends StatelessWidget {
  const _SrModelCacheSectionCard({
    required this.section,
    required this.selectionMode,
    required this.selected,
    required this.sizeLabel,
    required this.onToggleSelected,
    required this.onClear,
    required this.onDeleteModel,
  });

  final _SrModelCacheSection section;
  final bool selectionMode;
  final bool selected;
  final String sizeLabel;
  final VoidCallback onToggleSelected;
  final VoidCallback onClear;
  final ValueChanged<_SrModelCacheEntry> onDeleteModel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final subtitle = l10n.cacheFileCountSize(section.models.length, sizeLabel);

    return Card(
      color: cs.surfaceBright,
      child: selectionMode
          ? ListTile(
              enabled: !section.isEmpty,
              onTap: section.isEmpty ? null : onToggleSelected,
              leading: Checkbox(
                value: selected,
                onChanged: section.isEmpty ? null : (_) => onToggleSelected(),
              ),
              title: Text(section.label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              trailing: const Icon(Icons.auto_awesome_outlined),
            )
          : ExpansionTile(
              key: const PageStorageKey<String>('cache-sr-model-tile'),
              shape: const Border(),
              collapsedShape: const Border(),
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(section.label),
              subtitle: Text(subtitle, style: tt.bodySmall),
              children: [
                const Divider(height: 1),
                for (final model in section.models)
                  ListTile(
                    leading: const Icon(Icons.memory_outlined),
                    title: Text(model.name),
                    subtitle: Text(
                      _FontCacheSectionCard._formatFileSize(model.sizeBytes),
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    trailing: IconButton(
                      key: ValueKey('cache-delete-sr-model-${model.id}'),
                      tooltip: l10n.deleteButton,
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () => onDeleteModel(model),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: section.isEmpty ? null : onClear,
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
