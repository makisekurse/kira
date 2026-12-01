part of '../chapter_comments_sheet.dart';

class CommentSettingsPanel extends StatefulWidget {
  final bool useCompactLayout;
  final bool showUserAvatar;
  final bool showUserName;
  final bool showCommentTime;
  final double commentFontScale;
  final bool commentPreload;
  final int commentInitialPages;

  /// Chapter-comment-only sections are shown only when true.
  /// Comic comments reuse this panel with false.
  final bool isChapterComments;

  /// Hide filtering controls for comment sources that only share appearance.
  final bool showFilteringSettings;
  final ValueChanged<bool> onLayoutChanged;
  final ValueChanged<bool> onShowAvatarChanged;
  final ValueChanged<bool> onShowUserNameChanged;
  final ValueChanged<bool> onShowCommentTimeChanged;
  final ValueChanged<double> onFontScaleChanged;
  final ValueChanged<bool> onPreloadChanged;
  final ValueChanged<int> onInitialPagesChanged;

  const CommentSettingsPanel({
    super.key,
    required this.useCompactLayout,
    required this.showUserAvatar,
    required this.showUserName,
    required this.showCommentTime,
    required this.commentFontScale,
    required this.commentPreload,
    required this.commentInitialPages,
    this.isChapterComments = true,
    this.showFilteringSettings = true,
    required this.onLayoutChanged,
    required this.onShowAvatarChanged,
    required this.onShowUserNameChanged,
    required this.onShowCommentTimeChanged,
    required this.onFontScaleChanged,
    required this.onPreloadChanged,
    required this.onInitialPagesChanged,
  });

  @override
  State<CommentSettingsPanel> createState() => _CommentSettingsPanelState();
}

class _CommentSettingsPanelState extends State<CommentSettingsPanel> {
  late bool _useCompactLayout;
  late bool _showUserAvatar;
  late bool _showUserName;
  late bool _showCommentTime;
  late double _commentFontScale;
  late bool _commentPreload;
  late int _commentInitialPages;

  @override
  void initState() {
    super.initState();
    _useCompactLayout = widget.useCompactLayout;
    _showUserAvatar = widget.showUserAvatar;
    _showUserName = widget.showUserName;
    _showCommentTime = widget.showCommentTime;
    _commentFontScale = widget.commentFontScale;
    _commentPreload = widget.commentPreload;
    _commentInitialPages = widget.commentInitialPages;
  }

  Widget _buildSection(String title, List<Widget> children) {
    return SettingsSection(
      key: ValueKey('comment-settings-section-$title'),
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final defaultFontSizePx = _defaultCommentFontSizePx(
      tt,
      compact: _useCompactLayout,
    );
    final minFontSizePx = _commentFontMinPx(defaultFontSizePx);
    final maxFontSizePx = _commentFontMaxPx(defaultFontSizePx);
    final currentFontSizePx = _commentFontScaleToPx(
      defaultFontSizePx,
      _commentFontScale,
    ).clamp(minFontSizePx, maxFontSizePx);

    return AppSheet(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSection(l10n.commentSettingsDisplaySection, [
              if (widget.isChapterComments) ...[
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.dashboard_outlined),
                        label: Text(l10n.commentSettingsCompactLayout),
                      ),
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.view_agenda_outlined),
                        label: Text(l10n.commentSettingsListLayout),
                      ),
                    ],
                    selected: {_useCompactLayout},
                    onSelectionChanged: (values) {
                      final value = values.first;
                      setState(() => _useCompactLayout = value);
                      widget.onLayoutChanged(value);
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.commentSettingsShowAvatar),
                value: _showUserAvatar,
                onChanged: (value) {
                  setState(() => _showUserAvatar = value);
                  widget.onShowAvatarChanged(value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.commentSettingsShowUserName),
                value: _showUserName,
                onChanged: (value) {
                  setState(() => _showUserName = value);
                  widget.onShowUserNameChanged(value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.commentSettingsShowCommentTime),
                value: _showCommentTime,
                onChanged: (value) {
                  setState(() => _showCommentTime = value);
                  widget.onShowCommentTimeChanged(value);
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.commentSettingsFontSizeTitle,
                      style: tt.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    '${currentFontSizePx.round()} px',
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              Slider(
                value: currentFontSizePx,
                min: minFontSizePx,
                max: maxFontSizePx,
                divisions: ((maxFontSizePx - minFontSizePx) / 1).round(),
                label: '${currentFontSizePx.round()} px',
                onChanged: (value) {
                  final nextScale = _commentFontPxToScale(
                    defaultFontSizePx,
                    value,
                  );
                  setState(() => _commentFontScale = nextScale);
                  widget.onFontScaleChanged(nextScale);
                },
              ),
            ]),
            if (widget.isChapterComments) ...[
              const SizedBox(height: AppSpacing.md),
              _buildSection(l10n.commentSettingsLoadingSection, [
                Text(
                  l10n.commentSettingsInitialCountTitle(
                    _commentInitialPages * chapterCommentPageSize,
                  ),
                  style: tt.bodyMedium,
                ),
                const SizedBox(height: AppSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                      ),
                    ),
                    segments: [
                      for (var pages = 1; pages <= 5; pages++)
                        ButtonSegment(value: pages, label: Text('$pages')),
                    ],
                    selected: {_commentInitialPages},
                    onSelectionChanged: (values) {
                      final pages = values.first;
                      setState(() => _commentInitialPages = pages);
                      widget.onInitialPagesChanged(pages);
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.commentSettingsPreloadTitle),
                  subtitle: Text(l10n.commentSettingsPreloadDesc),
                  value: _commentPreload,
                  onChanged: (value) {
                    setState(() => _commentPreload = value);
                    widget.onPreloadChanged(value);
                  },
                ),
              ]),
            ],
            if (widget.showFilteringSettings) ...[
              const SizedBox(height: AppSpacing.md),
              _buildSection(l10n.commentSettingsFilteringSection, [
                _buildBlockwordsSection(cs, tt),
                const SizedBox(height: AppSpacing.sm),
                _buildBlockPresetsSection(cs, tt),
                const SizedBox(height: AppSpacing.sm),
                _buildBlockedUsersSection(cs, tt),
              ]),
            ],
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockwordsSection(ColorScheme cs, TextTheme tt) {
    final user = UserManager();

    return ListenableBuilder(
      listenable: user,
      builder: (context, _) {
        final words = user.commentBlockwords;
        return _BlockwordsEditor(
          words: words,
          onChanged: (list) => user.setCommentBlockwords(list),
          onClear: () => user.clearCommentBlockwords(),
        );
      },
    );
  }

  Widget _buildBlockPresetsSection(ColorScheme cs, TextTheme tt) {
    final user = UserManager();
    final l10n = AppLocalizations.of(context)!;

    return ListenableBuilder(
      listenable: user,
      builder: (context, _) {
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.commentSettingsBlockGroupSpam),
          subtitle: Text(
            l10n.commentSettingsBlockGroupSpamDesc,
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          value: user.commentBlockGroupSpam,
          onChanged: (v) => user.setCommentBlockGroupSpam(v),
        );
      },
    );
  }

  Widget _buildBlockedUsersSection(ColorScheme cs, TextTheme tt) {
    final user = UserManager();

    return ListenableBuilder(
      listenable: user,
      builder: (context, _) {
        final list = user.commentBlockedUsers;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                AppLocalizations.of(context)!.commentSettingsBlacklistSection,
                style: tt.bodyMedium,
              ),
            ),
            if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  AppLocalizations.of(context)!.commentSettingsBlacklistDesc,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              )
            else ...[
              for (final raw in list)
                _BlockedUserTile(
                  rawKey: raw,
                  onRemove: () => user.unblockCommentUser(raw),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: Text(
                    AppLocalizations.of(context)!.commentSettingsClearBlacklist,
                  ),
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  onPressed: () => user.clearCommentBlockedUsers(),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _BlockedUserTile extends StatelessWidget {
  final String rawKey;
  final VoidCallback onRemove;

  const _BlockedUserTile({required this.rawKey, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sep = rawKey.indexOf('|');
    final userName = sep < 0 ? '' : rawKey.substring(sep + 1);
    final displayName = userName.isNotEmpty
        ? userName
        : AppLocalizations.of(context)!.commentSettingsAnonymousUser;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      title: Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: AppLocalizations.of(
          context,
        )!.commentSettingsRemoveFromBlacklist,
        icon: const Icon(Icons.remove_circle_outline, size: 22),
        color: cs.error,
        onPressed: onRemove,
      ),
    );
  }
}

class _BlockwordsEditor extends StatefulWidget {
  final List<String> words;
  final ValueChanged<List<String>> onChanged;
  final VoidCallback onClear;

  const _BlockwordsEditor({
    required this.words,
    required this.onChanged,
    required this.onClear,
  });

  @override
  State<_BlockwordsEditor> createState() => _BlockwordsEditorState();
}

class _BlockwordsEditorState extends State<_BlockwordsEditor> {
  late List<String> _words;
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _words = List.from(widget.words);
  }

  @override
  void didUpdateWidget(covariant _BlockwordsEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部清空或修改时同步本地编辑态，避免与持久化值脱节。
    if (oldWidget.words != widget.words) {
      _words = List.from(widget.words);
    }
  }

  void _addWord() {
    final text = _controller.text.trim();
    if (text.isEmpty || _words.contains(text)) return;
    setState(() {
      _words.add(text);
      _controller.clear();
    });
    widget.onChanged(List.from(_words));
  }

  void _removeWord(int index) {
    setState(() => _words.removeAt(index));
    widget.onChanged(List.from(_words));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.commentSettingsBlockwordsSection,
          style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.commentSettingsBlockwordsDesc,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: l10n.commentSettingsBlockwordsHint,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _addWord(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(onPressed: _addWord, icon: const Icon(Icons.add)),
          ],
        ),
        if (_words.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < _words.length; i++)
                Chip(
                  label: Text(_words[i]),
                  onDeleted: () => _removeWord(i),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: Text(l10n.commentSettingsClearBlockwords),
              style: TextButton.styleFrom(foregroundColor: cs.error),
              onPressed: widget.onClear,
            ),
          ),
        ],
      ],
    );
  }
}
