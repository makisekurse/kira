import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/reader_settings.dart';
import '../models/user_manager.dart';
import '../pages/reader/reader_long_press_zoom.dart';
import '../pages/reader/reader_spread.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/app_platform.dart';
import '../utils/image_load_stats.dart';
import 'collapsible_content.dart';
import 'collapsible_switch_tile.dart';
import 'reader_settings_fold.dart';
import 'reader_status_settings.dart';
import 'settings_section.dart';

/// 漫画阅读设置的共享主体，同时服务于阅读器内底部面板（`inReader: true`）
/// 与独立「阅读设置」页面的漫画标签页（`inReader: false`）。
class ComicReaderSettingsBody extends StatefulWidget {
  const ComicReaderSettingsBody({
    super.key,
    required this.inReader,
    required this.qualitySection,
    this.onChanged,
    this.onAutoScrollVisibilityChanged,
    this.onDraggingBrightnessChanged,
  });

  final bool inReader;
  final Widget qualitySection;
  final VoidCallback? onChanged;
  final VoidCallback? onAutoScrollVisibilityChanged;
  final ValueChanged<bool>? onDraggingBrightnessChanged;

  @override
  State<ComicReaderSettingsBody> createState() =>
      _ComicReaderSettingsBodyState();
}

class _ComicReaderSettingsBodyState extends State<ComicReaderSettingsBody>
    with AutomaticKeepAliveClientMixin {
  final _user = UserManager();
  final _stats = ImageLoadStats();
  bool _autoScrollExpanded = false;
  bool _zoomExpanded = false;

  @override
  bool get wantKeepAlive => !widget.inReader;

  @override
  void initState() {
    super.initState();
    if (!widget.inReader) {
      _user.reader.addListener(_onExternalChanged);
    }
    _stats.addListener(_onExternalChanged);
  }

  @override
  void dispose() {
    if (!widget.inReader) {
      _user.reader.removeListener(_onExternalChanged);
    }
    _stats.removeListener(_onExternalChanged);
    super.dispose();
  }

  void _onExternalChanged() {
    if (mounted) setState(() {});
  }

  void _notifyChanged() {
    if (mounted) setState(() {});
    widget.onChanged?.call();
  }

  Widget _details({required bool expanded, required Widget child}) =>
      CollapsibleContent(
        expanded: expanded,
        child: Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: child,
        ),
      );

  Widget _slider({
    required String title,
    required String valueText,
    required double value,
    double min = 0,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    ValueChanged<double>? onChangeStart,
    ValueChanged<double>? onChangeEnd,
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
          onChangeStart: onChangeStart,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }

  Widget _buildAutoScrollSettings(AppLocalizations l10n) {
    final isSmooth = _user.reader.autoScrollSmooth;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.xs),
        Text(
          l10n.readerAutoScrollMode,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: AppSpacing.xs),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: false,
              label: Text(l10n.readerAutoScrollModeStepped),
            ),
            ButtonSegment(
              value: true,
              label: Text(l10n.readerAutoScrollModeSmooth),
            ),
          ],
          selected: {isSmooth},
          onSelectionChanged: (v) {
            unawaited(_user.reader.setAutoScrollSmooth(v.first));
            setState(() {});
            _notifyChanged();
          },
        ),
        const SizedBox(height: AppSpacing.sm),
        if (isSmooth)
          _slider(
            title: l10n.readerAutoScrollSpeed,
            valueText: '${_user.reader.autoScrollSpeed.toStringAsFixed(1)}×',
            value: _user.reader.autoScrollSpeed,
            min: 0.5,
            max: 10.0,
            divisions: 19,
            onChanged: (v) {
              unawaited(_user.reader.setAutoScrollSpeed(v));
              setState(() {});
            },
          )
        else ...[
          _slider(
            title: l10n.readerAutoScrollDistance,
            valueText: '${(_user.readerAutoScrollDistance * 100).round()}%',
            value: _user.readerAutoScrollDistance,
            min: 0.2,
            max: 1,
            divisions: 16,
            onChanged: (v) {
              _user.setReaderAutoScrollDistance(v);
              setState(() {});
            },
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
            onChanged: (v) {
              _user.setReaderAutoScrollPause(v);
              setState(() {});
            },
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.readerAutoResume),
          subtitle: Text(l10n.readerAutoResumeDesc),
          value: _user.readerAutoScrollResume,
          onChanged: (v) {
            _user.setReaderAutoScrollResume(v);
            setState(() {});
          },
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
            onChanged: (v) {
              _user.setReaderAutoScrollResumeDelay(v);
              setState(() {});
            },
          ),
      ],
    );
  }

  Widget _buildImageLoadingSettings(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final avg = _stats.averageMs;
    return ReaderSettingsFold(
      key: ValueKey(
        widget.inReader
            ? 'reader-image-loading-settings'
            : 'reader-settings-image-loading',
      ),
      title: l10n.readerImageLoadingSection,
      icon: Icons.image_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _slider(
            title: l10n.readerPreloadCount,
            valueText: l10n.readerPreloadCountValue(_user.reader.preloadCount),
            value: _user.reader.preloadCount.toDouble(),
            min: 2,
            max: 8,
            divisions: 6,
            onChanged: (v) {
              unawaited(_user.reader.setPreloadCount(v.round()));
              setState(() {});
            },
          ),
          Text(
            l10n.readerPreloadCountDesc,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _slider(
            title: l10n.readerTimeout,
            valueText: '${_user.imageLoadTimeout} s',
            value: _user.imageLoadTimeout.toDouble(),
            min: 3,
            max: 60,
            divisions: 57,
            onChanged: (v) {
              _user.setImageLoadTimeout(v.round());
              _notifyChanged();
            },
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
                ? l10n.closeButton
                : l10n.readerTimes(_user.imageRetryCount),
            value: _user.imageRetryCount.toDouble(),
            max: 5,
            divisions: 5,
            onChanged: (v) {
              _user.setImageRetryCount(v.round());
              _notifyChanged();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDimmingCard(AppLocalizations l10n) {
    return SettingsSection(
      child: _slider(
        title: l10n.readerDimming,
        valueText: '${(_user.readerDimming * 100).round()}%',
        value: _user.readerDimming,
        max: 0.7,
        divisions: 14,
        onChangeStart: widget.onDraggingBrightnessChanged == null
            ? null
            : (_) => widget.onDraggingBrightnessChanged!(true),
        onChangeEnd: widget.onDraggingBrightnessChanged == null
            ? null
            : (_) => widget.onDraggingBrightnessChanged!(false),
        onChanged: (v) {
          _user.setReaderDimming(v);
          _notifyChanged();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final inReader = widget.inReader;
    final prefix = inReader ? 'reader' : 'reader-settings';
    final isPageMode = _user.readerMode == 1;
    final isHorizontalScroll = !isPageMode && _user.readerScrollDirection != 2;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inReader) ...[
          Text(
            l10n.readerSettingsTitle,
            style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: AppSpacing.xl),
        ] else ...[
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
        ],
        SettingsSection(
          key: ValueKey('$prefix-mode-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.readerModePresetsTitle,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final preset in ReaderModePreset.values)
                    ChoiceChip(
                      key: ValueKey('$prefix-preset-${preset.name}'),
                      showCheckmark: false,
                      label: Text(switch (preset) {
                        ReaderModePreset.verticalScroll =>
                          l10n.readerPresetVerticalScroll,
                        ReaderModePreset.singleLtr =>
                          l10n.readerPresetSingleLtr,
                        ReaderModePreset.singleRtl =>
                          l10n.readerPresetSingleRtl,
                        ReaderModePreset.doubleLtr =>
                          l10n.readerPresetDoubleLtr,
                        ReaderModePreset.doubleRtl =>
                          l10n.readerPresetDoubleRtl,
                      }),
                      selected: _user.reader.activeModePreset == preset,
                      onSelected: (_) {
                        unawaited(_user.reader.applyModePreset(preset));
                        _notifyChanged();
                      },
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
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
                onSelectionChanged: (v) {
                  _user.setReaderMode(v.first);
                  _notifyChanged();
                },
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
                onSelectionChanged: (v) {
                  _user.setReaderScrollDirection(v.first);
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SettingsSection(
          key: ValueKey('$prefix-chapter-end-action-card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.readerChapterEndActionTitle,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpacing.sm),
              SegmentedButton<ReaderChapterEndAction>(
                key: ValueKey('$prefix-chapter-end-action-segment'),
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
                onSelectionChanged: (v) {
                  unawaited(_user.reader.setChapterEndAction(v.first));
                  _notifyChanged();
                },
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
              const SizedBox(height: AppSpacing.xs),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.readerFloatingNextChapter),
                subtitle: Text(l10n.readerFloatingNextChapterDesc),
                value: _user.reader.floatingNextChapter,
                onChanged: (v) {
                  unawaited(_user.reader.setFloatingNextChapter(v));
                  _notifyChanged();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (inReader && isDark) ...[
          _buildDimmingCard(l10n),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (!isPageMode) ...[
          SettingsSection(
            key: ValueKey('$prefix-scroll-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _slider(
                  title: l10n.readerImageGap,
                  valueText: '${_user.readerImageGap.round()} px',
                  value: _user.readerImageGap,
                  max: 20,
                  divisions: 20,
                  onChanged: (v) {
                    _user.setReaderImageGap(v);
                    _notifyChanged();
                  },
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
                    onChanged: (v) {
                      _user.setReaderHorizontalImageScale(v);
                      _notifyChanged();
                    },
                  )
                else ...[
                  _slider(
                    title: l10n.readerVerticalWidthRatio,
                    valueText:
                        '${(_user.reader.verticalWidthRatio * 100).round()}%',
                    value: _user.reader.verticalWidthRatio,
                    min: 0.3,
                    max: 1.0,
                    divisions: 14,
                    onChanged: (v) {
                      unawaited(_user.reader.setVerticalWidthRatio(v));
                      _notifyChanged();
                    },
                  ),
                  Text(
                    l10n.readerVerticalWidthRatioDesc,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.readerContinuousReading),
                  subtitle: Text(l10n.readerContinuousReadingDesc),
                  value: _user.readerContinuousReading,
                  onChanged: (v) {
                    _user.setReaderContinuousReading(v);
                    _notifyChanged();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            key: ValueKey('$prefix-auto-scroll-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CollapsibleSwitchTile(
                  title: l10n.readerAutoScroll,
                  subtitle: l10n.readerAutoScrollDesc,
                  switchKey: ValueKey(
                    inReader
                        ? 'reader-auto-scroll-switch'
                        : 'reader-settings-auto-scroll-sw',
                  ),
                  expandKey: ValueKey(
                    inReader
                        ? 'reader-auto-scroll-details-toggle'
                        : 'reader-settings-auto-scroll-ex',
                  ),
                  value: _user.readerAutoScrollEnabled,
                  expanded: _autoScrollExpanded,
                  onChanged: (v) {
                    _user.setReaderAutoScrollEnabled(v);
                    setState(() {});
                    widget.onAutoScrollVisibilityChanged?.call();
                  },
                  onToggleExpanded: () => setState(
                    () => _autoScrollExpanded = !_autoScrollExpanded,
                  ),
                ),
                _details(
                  expanded: _autoScrollExpanded,
                  child: _buildAutoScrollSettings(l10n),
                ),
              ],
            ),
          ),
        ] else ...[
          SettingsSection(
            key: ValueKey('$prefix-page-layout-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.readerPageLayout,
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.sm),
                SegmentedButton<ReaderPageLayout>(
                  key: inReader
                      ? const ValueKey('reader-page-layout-segment')
                      : null,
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
                      value: ReaderPageLayout.forceDouble,
                      label: Text(l10n.readerPageLayoutForceDouble),
                    ),
                    ButtonSegment(
                      value: ReaderPageLayout.auto,
                      label: Text(l10n.readerPageLayoutAuto),
                    ),
                  ],
                  selected: {_user.reader.pageLayout},
                  onSelectionChanged: (v) {
                    unawaited(_user.reader.setPageLayout(v.first));
                    _notifyChanged();
                  },
                ),
                if (inReader) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Builder(
                    builder: (context) {
                      final spreadActive = shouldUseSpreadLayout(
                        layout: _user.reader.pageLayout,
                        isPageMode: true,
                        viewportSize: MediaQuery.sizeOf(context),
                      );
                      final hint = switch (_user.reader.pageLayout) {
                        ReaderPageLayout.single =>
                          l10n.readerPageLayoutHintSingle,
                        ReaderPageLayout.doublePage =>
                          spreadActive
                              ? l10n.readerPageLayoutHintDoubleActive
                              : l10n.readerPageLayoutHintDoubleWaiting,
                        ReaderPageLayout.forceDouble =>
                          l10n.readerPageLayoutHintForceDouble,
                        ReaderPageLayout.auto =>
                          spreadActive
                              ? l10n.readerPageLayoutHintAutoActive
                              : l10n.readerPageLayoutHintAutoWaiting,
                      };
                      return Text(
                        hint,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      );
                    },
                  ),
                ],
                if (_user.reader.pageLayout != ReaderPageLayout.single) ...[
                  const SizedBox(height: AppSpacing.xs),
                  SwitchListTile(
                    key: inReader
                        ? const ValueKey('reader-first-page-single-switch')
                        : null,
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.readerFirstPageSingle),
                    subtitle: Text(l10n.readerFirstPageSingleDesc),
                    value: _user.reader.firstPageSingle,
                    onChanged: (v) {
                      unawaited(_user.reader.setFirstPageSingle(v));
                      _notifyChanged();
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SettingsSection(
            key: ValueKey('$prefix-page-turn-card'),
            child: Column(
              children: [
                if (AppPlatform.supportsReaderVolumeKeys)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.readerVolumeKeyPageTurn),
                    subtitle: Text(l10n.readerVolumeKeyPageTurnDesc),
                    value: _user.readerVolumeKey,
                    onChanged: (v) {
                      _user.setReaderVolumeKey(v);
                      _notifyChanged();
                    },
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.readerInstantPageTurn),
                  value: _user.readerInstantPageTurn,
                  onChanged: (v) {
                    _user.setReaderInstantPageTurn(v);
                    _notifyChanged();
                  },
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        widget.qualitySection,
        const SizedBox(height: AppSpacing.sm),
        if (!inReader) ...[
          _buildDimmingCard(l10n),
          const SizedBox(height: AppSpacing.sm),
        ],
        SettingsSection(
          key: inReader ? const ValueKey('reader-long-press-zoom-card') : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CollapsibleSwitchTile(
                title: l10n.readerLongPressZoom,
                subtitle: l10n.readerLongPressZoomDesc,
                switchKey: ValueKey(
                  inReader
                      ? 'reader-long-press-zoom-switch'
                      : 'reader-settings-lpz-switch',
                ),
                expandKey: ValueKey(
                  inReader
                      ? 'reader-long-press-zoom-details-toggle'
                      : 'reader-settings-lpz-expand',
                ),
                value: _user.reader.longPressZoomEnabled,
                expanded: _zoomExpanded,
                onChanged: (value) async {
                  await _user.reader.setLongPressZoomEnabled(value);
                  if (!mounted) return;
                  _notifyChanged();
                },
                onToggleExpanded: () =>
                    setState(() => _zoomExpanded = !_zoomExpanded),
              ),
              _details(
                expanded: _zoomExpanded,
                child: ReaderLongPressZoomSensitivityControl(
                  title: l10n.readerLongPressZoomPanSensitivity,
                  value: _user.reader.longPressZoomPanSensitivity,
                  onCommitted: (value) async {
                    await _user.reader.setLongPressZoomPanSensitivity(value);
                    if (!mounted) return;
                    widget.onChanged?.call();
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SettingsSection(
          key: inReader
              ? const ValueKey('reader-double-tap-viewer-card')
              : null,
          child: SwitchListTile(
            key: ValueKey('$prefix-double-tap-viewer-switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.readerDoubleTapImageViewer),
            subtitle: Text(l10n.readerDoubleTapImageViewerDesc),
            value: _user.reader.doubleTapImageViewer,
            onChanged: (value) async {
              await _user.reader.setDoubleTapImageViewer(value);
              if (!mounted) return;
              _notifyChanged();
            },
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SettingsSection(
          child: SwitchListTile.adaptive(
            key: ValueKey('$prefix-keep-screen-on'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.novelReaderKeepScreenOn),
            value: _user.reader.keepScreenOn,
            onChanged: (value) async {
              await _user.reader.setKeepScreenOn(value);
              if (!mounted) return;
              setState(() {});
            },
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        ReaderStatusSettingsSection(
          onChanged: widget.onChanged ?? _onExternalChanged,
        ),
        const SizedBox(height: AppSpacing.sm),
        _buildImageLoadingSettings(l10n),
      ],
    );
  }
}
