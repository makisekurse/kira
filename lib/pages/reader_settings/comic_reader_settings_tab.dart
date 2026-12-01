part of '../reader_settings_page.dart';

class _ComicReaderSettingsTab extends StatefulWidget {
  const _ComicReaderSettingsTab();

  @override
  State<_ComicReaderSettingsTab> createState() =>
      _ComicReaderSettingsTabState();
}

class _ComicReaderSettingsTabState extends State<_ComicReaderSettingsTab>
    with AutomaticKeepAliveClientMixin {
  final _user = UserManager();
  final _stats = ImageLoadStats();
  bool _autoScrollExpanded = false;
  bool _zoomExpanded = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _user.reader.addListener(_onChanged);
    _stats.addListener(_onChanged);
  }

  @override
  void dispose() {
    _user.reader.removeListener(_onChanged);
    _stats.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Widget _slider({
    required String title,
    required String valueText,
    required double value,
    double min = 0,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            Text(title, style: theme.textTheme.bodyMedium),
            Text(
              valueText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          label: valueText,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildAutoScrollSettings(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slider(
          title: l10n.readerAutoScrollDistance,
          valueText: '${(_user.readerAutoScrollDistance * 100).round()}%',
          value: _user.readerAutoScrollDistance,
          min: 0.2,
          max: 1,
          divisions: 16,
          onChanged: (v) => _user.setReaderAutoScrollDistance(v),
        ),
        _slider(
          title: l10n.readerAutoScrollPause,
          valueText: l10n.readerSeconds(
            _user.readerAutoScrollPause.toStringAsFixed(1),
          ),
          value: _user.readerAutoScrollPause,
          min: 0.5,
          max: 8,
          divisions: 15,
          onChanged: (v) => _user.setReaderAutoScrollPause(v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.readerAutoResume),
          subtitle: Text(l10n.readerAutoResumeDesc),
          value: _user.readerAutoScrollResume,
          onChanged: (v) => _user.setReaderAutoScrollResume(v),
        ),
        if (_user.readerAutoScrollResume)
          _slider(
            title: l10n.readerAutoResumeDelay,
            valueText: l10n.readerSeconds(
              _user.readerAutoScrollResumeDelay.toStringAsFixed(1),
            ),
            value: _user.readerAutoScrollResumeDelay.clamp(1.0, 5.0),
            min: 1,
            max: 5,
            divisions: 8,
            onChanged: (v) => _user.setReaderAutoScrollResumeDelay(v),
          ),
      ],
    );
  }

  Widget _buildImageLoadingSettings(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final avg = _stats.averageMs;
    return ReaderSettingsFold(
      key: const ValueKey('reader-settings-image-loading'),
      title: l10n.readerImageLoadingSection,
      icon: Icons.image_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slider(
            title: l10n.readerTimeout,
            valueText: '${_user.imageLoadTimeout} s',
            value: _user.imageLoadTimeout.toDouble(),
            min: 3,
            max: 60,
            divisions: 57,
            onChanged: (v) => _user.setImageLoadTimeout(v.round()),
          ),
          Text(
            l10n.readerTimeoutDesc,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (avg != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              l10n.readerRecentLoadStats(
                _stats.sampleCount,
                (avg / 1000).toStringAsFixed(1),
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          _slider(
            title: l10n.readerRetryCount,
            valueText: _user.imageRetryCount == 0
                ? l10n.offButton
                : l10n.readerTimes(_user.imageRetryCount),
            value: _user.imageRetryCount.toDouble(),
            max: 5,
            divisions: 5,
            onChanged: (v) => _user.setImageRetryCount(v.round()),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isPageMode = _user.readerMode == 1;
    final isHorizontalScroll = !isPageMode && _user.readerScrollDirection != 2;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: cs.secondaryContainer.withValues(alpha: 0.45),
              borderRadius: AppRadius.mdR,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: AppIconSize.lg,
                  color: cs.onSecondaryContainer,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    l10n.readerSettingsLivePreviewHint,
                    style: tt.bodySmall?.copyWith(
                      color: cs.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SettingsSection(
            key: const ValueKey('reader-settings-mode-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.view_day),
                      label: Text(l10n.readerScrollMode),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.auto_stories),
                      label: Text(l10n.readerPageMode),
                    ),
                  ],
                  selected: {_user.readerMode},
                  onSelectionChanged: (v) => _user.setReaderMode(v.first),
                ),
                const SizedBox(height: AppSpacing.lg),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.arrow_forward),
                      label: Text(l10n.readerLeftToRight),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.arrow_back),
                      label: Text(l10n.readerRightToLeft),
                    ),
                    ButtonSegment(
                      value: 2,
                      icon: const Icon(Icons.arrow_downward),
                      label: Text(l10n.readerTopToBottom),
                    ),
                  ],
                  selected: {_user.readerScrollDirection},
                  onSelectionChanged: (v) =>
                      _user.setReaderScrollDirection(v.first),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            key: const ValueKey('reader-settings-chapter-end-action-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.readerChapterEndActionTitle,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.sm),
                SegmentedButton<ReaderChapterEndAction>(
                  key: const ValueKey(
                    'reader-settings-chapter-end-action-segment',
                  ),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: ReaderChapterEndAction.inlineComments,
                      label: Text(l10n.readerChapterEndActionInlineComments),
                    ),
                    ButtonSegment(
                      value: ReaderChapterEndAction.nextChapter,
                      label: Text(l10n.readerChapterEndActionNextChapter),
                    ),
                    ButtonSegment(
                      value: ReaderChapterEndAction.endPage,
                      label: Text(l10n.readerChapterEndActionEndPage),
                    ),
                  ],
                  selected: {_user.reader.chapterEndAction},
                  onSelectionChanged: (v) =>
                      _user.reader.setChapterEndAction(v.first),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(switch (_user.reader.chapterEndAction) {
                  ReaderChapterEndAction.inlineComments =>
                    l10n.readerChapterEndActionDescInlineComments,
                  ReaderChapterEndAction.nextChapter =>
                    l10n.readerChapterEndActionDescNextChapter,
                  ReaderChapterEndAction.endPage =>
                    l10n.readerChapterEndActionDescEndPage,
                }, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (!isPageMode) ...[
            SettingsSection(
              key: const ValueKey('reader-settings-scroll-card'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _slider(
                    title: l10n.readerImageGap,
                    valueText: '${_user.readerImageGap.round()} px',
                    value: _user.readerImageGap,
                    max: 20,
                    divisions: 20,
                    onChanged: (v) => _user.setReaderImageGap(v),
                  ),
                  if (isHorizontalScroll)
                    _slider(
                      title: l10n.readerHorizontalImageScale,
                      valueText:
                          '${(_user.readerHorizontalImageScale * 100).round()}%',
                      value: _user.readerHorizontalImageScale,
                      min: 0.7,
                      max: 1,
                      divisions: 6,
                      onChanged: (v) => _user.setReaderHorizontalImageScale(v),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.readerContinuousReading),
                    subtitle: Text(l10n.readerContinuousReadingDesc),
                    value: _user.readerContinuousReading,
                    onChanged: (v) => _user.setReaderContinuousReading(v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SettingsSection(
              key: const ValueKey('reader-settings-auto-scroll-card'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CollapsibleSwitchTile(
                    title: l10n.readerAutoScroll,
                    subtitle: l10n.readerAutoScrollDesc,
                    switchKey: const ValueKey('reader-settings-auto-scroll-sw'),
                    expandKey: const ValueKey('reader-settings-auto-scroll-ex'),
                    value: _user.readerAutoScrollEnabled,
                    expanded: _autoScrollExpanded,
                    onChanged: (v) => _user.setReaderAutoScrollEnabled(v),
                    onToggleExpanded: () => setState(
                      () => _autoScrollExpanded = !_autoScrollExpanded,
                    ),
                  ),
                  CollapsibleContent(
                    expanded: _autoScrollExpanded,
                    child: Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: _buildAutoScrollSettings(l10n),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            SettingsSection(
              key: const ValueKey('reader-settings-page-layout-card'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    l10n.readerPageLayout,
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  SegmentedButton<ReaderPageLayout>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: ReaderPageLayout.single,
                        label: Text(l10n.readerPageLayoutSingle),
                      ),
                      ButtonSegment(
                        value: ReaderPageLayout.doublePage,
                        label: Text(l10n.readerPageLayoutDouble),
                      ),
                      ButtonSegment(
                        value: ReaderPageLayout.auto,
                        label: Text(l10n.readerPageLayoutAuto),
                      ),
                    ],
                    selected: {_user.reader.pageLayout},
                    onSelectionChanged: (v) =>
                        unawaited(_user.reader.setPageLayout(v.first)),
                  ),
                  if (_user.reader.pageLayout != ReaderPageLayout.single) ...[
                    const SizedBox(height: AppSpacing.xs),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l10n.readerFirstPageSingle),
                      subtitle: Text(l10n.readerFirstPageSingleDesc),
                      value: _user.reader.firstPageSingle,
                      onChanged: (v) =>
                          unawaited(_user.reader.setFirstPageSingle(v)),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SettingsSection(
              key: const ValueKey('reader-settings-page-turn-card'),
              child: Column(
                children: [
                  if (AppPlatform.supportsReaderVolumeKeys)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(l10n.readerVolumeKeyPageTurn),
                      subtitle: Text(l10n.readerVolumeKeyPageTurnDesc),
                      value: _user.readerVolumeKey,
                      onChanged: (v) => _user.setReaderVolumeKey(v),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.readerInstantPageTurn),
                    value: _user.readerInstantPageTurn,
                    onChanged: (v) => _user.setReaderInstantPageTurn(v),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          const _ComicReaderQualityCard(),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            child: _slider(
              title: l10n.readerDimming,
              valueText: '${(_user.readerDimming * 100).round()}%',
              value: _user.readerDimming,
              max: 0.7,
              divisions: 14,
              onChanged: (v) => _user.setReaderDimming(v),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CollapsibleSwitchTile(
                  title: l10n.readerLongPressZoom,
                  subtitle: l10n.readerLongPressZoomDesc,
                  switchKey: const ValueKey('reader-settings-lpz-switch'),
                  expandKey: const ValueKey('reader-settings-lpz-expand'),
                  value: _user.reader.longPressZoomEnabled,
                  expanded: _zoomExpanded,
                  onChanged: (v) =>
                      unawaited(_user.reader.setLongPressZoomEnabled(v)),
                  onToggleExpanded: () =>
                      setState(() => _zoomExpanded = !_zoomExpanded),
                ),
                CollapsibleContent(
                  expanded: _zoomExpanded,
                  child: Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: ReaderLongPressZoomSensitivityControl(
                      title: l10n.readerLongPressZoomPanSensitivity,
                      value: _user.reader.longPressZoomPanSensitivity,
                      onCommitted: (v) => unawaited(
                        _user.reader.setLongPressZoomPanSensitivity(v),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            child: SwitchListTile(
              key: const ValueKey('reader-settings-double-tap-viewer-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.readerDoubleTapImageViewer),
              subtitle: Text(l10n.readerDoubleTapImageViewerDesc),
              value: _user.reader.doubleTapImageViewer,
              onChanged: (v) =>
                  unawaited(_user.reader.setDoubleTapImageViewer(v)),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            child: SwitchListTile.adaptive(
              key: const ValueKey('reader-settings-keep-screen-on'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.novelReaderKeepScreenOn),
              value: _user.reader.keepScreenOn,
              onChanged: (v) => unawaited(_user.reader.setKeepScreenOn(v)),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ReaderStatusSettingsSection(onChanged: _onChanged),
          const SizedBox(height: AppSpacing.sm),
          _buildImageLoadingSettings(l10n),
        ],
      ),
    );
  }
}
