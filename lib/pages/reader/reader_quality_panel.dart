import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/reader_settings.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../widgets/sr_diagnostics_sheet.dart';
import 'reader_restore_engine.dart';
import 'reader_sr_model_manager.dart';

enum _OfflineScaleChoice { off, x1, x2 }

/// 阅读器实时画质增强悬浮面板（窄屏停靠底部，宽屏停靠右侧）。
///
/// 承载三层画质增强（L3 AI 精修 2× > L2 离线快速 1×·2× > L1 GPU 边缘锐化），
/// 面板本身非模态：用户可在面板外自由捏合缩放和拖动漫画页，实时对比细节。
class ReaderQualityPanel extends StatelessWidget {
  final ReaderSettings settings;
  final ReaderRestoreStatus restoreStatus;
  final String? restoreUnavailableReason;
  final ReaderRestoreStatus aiSrStatus;
  final String? aiSrUnavailableReason;
  final InstalledSrModel? activeAiSrModel;
  final bool sharpenSupported;
  final bool sharpenApplied;
  final bool compareOriginal;
  final VoidCallback onToggleCompare;
  final ValueChanged<bool>? onAiSrEnabledChanged;
  final VoidCallback? onManageAiSrModels;
  final ValueChanged<ReaderRestoreMode> onRestoreModeChanged;
  final ValueChanged<ReaderRestoreLevel> onRestoreLevelChanged;
  final ValueChanged<ReaderFastUpscaleMode>? onFastUpscaleModeChanged;
  final ValueChanged<bool>? onSrOnlyLowResChanged;
  final ValueChanged<bool>? onSrPrefetchNextChanged;
  final ValueChanged<int>? onSrPrefetchCountChanged;
  final ValueChanged<int>? onSrAutoQueueChaptersChanged;
  final ValueChanged<SrPerformanceMode>? onSrPerformanceModeChanged;
  final ValueChanged<SrCacheFormat>? onSrCacheFormatChanged;
  final ValueChanged<bool>? onSrReuseAnyProfileChanged;
  final ValueChanged<bool>? onSrProtectDownloadedCacheChanged;
  final ValueChanged<bool>? onSrPersistVulkanCacheChanged;
  final VoidCallback? onOpenDiagnostics;
  final int currentChapterCachedPages;
  final int currentChapterTotalPages;
  final bool currentChapterQueued;
  final VoidCallback? onEnqueueCurrentChapter;
  final ValueChanged<double> onSharpnessChanged;
  final VoidCallback onResetSharpness;
  final VoidCallback onClose;

  const ReaderQualityPanel({
    super.key,
    required this.settings,
    required this.restoreStatus,
    required this.restoreUnavailableReason,
    this.aiSrStatus = const ReaderRestoreStatus(ReaderRestoreStage.original),
    this.aiSrUnavailableReason,
    this.activeAiSrModel,
    required this.sharpenSupported,
    required this.sharpenApplied,
    required this.compareOriginal,
    required this.onToggleCompare,
    this.onAiSrEnabledChanged,
    this.onManageAiSrModels,
    required this.onRestoreModeChanged,
    required this.onRestoreLevelChanged,
    this.onFastUpscaleModeChanged,
    this.onSrOnlyLowResChanged,
    this.onSrPrefetchNextChanged,
    this.onSrPrefetchCountChanged,
    this.onSrAutoQueueChaptersChanged,
    this.onSrPerformanceModeChanged,
    this.onSrCacheFormatChanged,
    this.onSrReuseAnyProfileChanged,
    this.onSrProtectDownloadedCacheChanged,
    this.onSrPersistVulkanCacheChanged,
    this.onOpenDiagnostics,
    this.currentChapterCachedPages = 0,
    this.currentChapterTotalPages = 0,
    this.currentChapterQueued = false,
    this.onEnqueueCurrentChapter,
    required this.onSharpnessChanged,
    required this.onResetSharpness,
    required this.onClose,
  });

  bool get _aiSrActive => settings.aiSrEnabled && activeAiSrModel != null;

  bool get _hasAnyEnhancement =>
      _aiSrActive ||
      settings.fastUpscaleMode != ReaderFastUpscaleMode.off ||
      settings.restoreMode != ReaderRestoreMode.off ||
      settings.sharpness > 0 ||
      (settings.srReuseAnyProfile &&
          (aiSrStatus.cacheHit || restoreStatus.cacheHit));

  String _formatCacheHitLabel(ReaderRestoreStatus status) {
    final detail = status.detail;
    if (detail != null && detail.isNotEmpty) {
      return '$detail · 0 ms';
    }
    return '磁盘缓存直出 · 0 ms';
  }

  String _formatAiSrStatus(AppLocalizations l10n) {
    if (compareOriginal && _aiSrActive) {
      return l10n.readerQualityComparingOriginal;
    }
    if (aiSrStatus.stage == ReaderRestoreStage.ready && aiSrStatus.cacheHit) {
      return _formatCacheHitLabel(aiSrStatus);
    }
    if (aiSrUnavailableReason != null) {
      return l10n.readerAiSrStatusUnavailable;
    }
    if (activeAiSrModel == null) {
      return l10n.readerAiSrSelectOrDownloadHint;
    }
    if (!settings.aiSrEnabled) {
      return l10n.readerRestoreStatusOriginal;
    }
    final backend = (aiSrStatus.detail?.isNotEmpty ?? false)
        ? aiSrStatus.detail!
        : 'ncnn';
    return switch (aiSrStatus.stage) {
      ReaderRestoreStage.original => l10n.readerRestoreStatusOriginal,
      ReaderRestoreStage.waiting => l10n.readerRestoreStatusWaiting,
      ReaderRestoreStage.processing => l10n.readerAiSrStatusProcessing,
      ReaderRestoreStage.ready =>
        '现场推理 · ${aiSrStatus.elapsedMs} ms ($backend)',
      ReaderRestoreStage.skippedHighRes =>
        l10n.readerRestoreStatusSkippedHighRes,
      ReaderRestoreStage.tooLarge => l10n.readerRestoreStatusTooLarge,
      ReaderRestoreStage.unavailable => l10n.readerAiSrStatusUnavailable,
      ReaderRestoreStage.failed => l10n.readerAiSrStatusFailed,
    };
  }

  String _formatRestoreStatus(AppLocalizations l10n) {
    if (_aiSrActive) {
      return l10n.readerAiSrPausedHint;
    }
    if (compareOriginal && _hasAnyEnhancement) {
      return l10n.readerQualityComparingOriginal;
    }
    if (restoreStatus.stage == ReaderRestoreStage.ready &&
        restoreStatus.cacheHit) {
      return _formatCacheHitLabel(restoreStatus);
    }
    if (restoreUnavailableReason != null) {
      return l10n.readerRestoreStatusUnavailable;
    }
    if (!settings.hasOfflineEnhance) {
      return l10n.readerRestoreStatusOriginal;
    }
    return switch (restoreStatus.stage) {
      ReaderRestoreStage.original => l10n.readerRestoreStatusOriginal,
      ReaderRestoreStage.waiting => l10n.readerRestoreStatusWaiting,
      ReaderRestoreStage.processing => l10n.readerRestoreStatusProcessing,
      ReaderRestoreStage.ready => '现场推理 · ${restoreStatus.elapsedMs} ms',
      ReaderRestoreStage.skippedHighRes =>
        l10n.readerRestoreStatusSkippedHighRes,
      ReaderRestoreStage.tooLarge => l10n.readerRestoreStatusTooLarge,
      ReaderRestoreStage.unavailable => l10n.readerRestoreStatusUnavailable,
      ReaderRestoreStage.failed => l10n.readerRestoreStatusFailed,
    };
  }

  String _fastUpscaleLabel(AppLocalizations l10n, ReaderFastUpscaleMode mode) =>
      switch (mode) {
        ReaderFastUpscaleMode.artcnnDn => l10n.readerFastUpscaleArtcnnDn,
        ReaderFastUpscaleMode.artcnn => l10n.readerFastUpscaleArtcnn,
        ReaderFastUpscaleMode.anime4kM => l10n.readerFastUpscaleAnime4kM,
        ReaderFastUpscaleMode.anime4kL => l10n.readerFastUpscaleAnime4kL,
        ReaderFastUpscaleMode.off => l10n.readerOfflineScaleOff,
      };

  void _selectOfflineScale(_OfflineScaleChoice choice) {
    switch (choice) {
      case _OfflineScaleChoice.off:
        onRestoreModeChanged(ReaderRestoreMode.off);
        onFastUpscaleModeChanged?.call(ReaderFastUpscaleMode.off);
      case _OfflineScaleChoice.x1:
        onFastUpscaleModeChanged?.call(ReaderFastUpscaleMode.off);
        final target1x = settings.restoreMode == ReaderRestoreMode.off
            ? settings.restoreLastMode
            : settings.restoreMode;
        onRestoreModeChanged(target1x);
      case _OfflineScaleChoice.x2:
        onRestoreModeChanged(ReaderRestoreMode.off);
        final target2x = settings.fastUpscaleMode == ReaderFastUpscaleMode.off
            ? settings.fastUpscaleLastMode
            : settings.fastUpscaleMode;
        onFastUpscaleModeChanged?.call(target2x);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width >= 600 && size.width > size.height;

    final aiSrAvailable = aiSrUnavailableReason == null;
    final aiSrActive = _aiSrActive;

    final restoreAvailable = restoreUnavailableReason == null;
    final offlineInteractive = restoreAvailable && !aiSrActive;
    final fastUpscaleMode = settings.fastUpscaleMode;
    final restoreMode = settings.restoreMode;
    final activeLevel = settings.activeRestoreLevel;
    final offlineScale = fastUpscaleMode != ReaderFastUpscaleMode.off
        ? _OfflineScaleChoice.x2
        : (restoreMode != ReaderRestoreMode.off
              ? _OfflineScaleChoice.x1
              : _OfflineScaleChoice.off);
    final levelEnabled =
        offlineInteractive &&
        offlineScale == _OfflineScaleChoice.x1 &&
        restoreMode != ReaderRestoreMode.off;

    final sharpenAllowedByMode =
        !aiSrActive &&
        restoreMode == ReaderRestoreMode.off &&
        fastUpscaleMode == ReaderFastUpscaleMode.off;
    final sharpenInteractive = sharpenSupported && sharpenAllowedByMode;
    final sharpness = settings.sharpness;
    final show2xOptions =
        aiSrActive ||
        settings.aiSrEnabled ||
        offlineScale == _OfflineScaleChoice.x2;

    final panelBody = Material(
      color: cs.surfaceContainerHigh,
      elevation: 8,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.readerQualitySection,
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (_hasAnyEnhancement)
                  FilledButton.tonal(
                    key: const ValueKey('reader-quality-compare-btn'),
                    onPressed: onToggleCompare,
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      compareOriginal
                          ? l10n.readerQualityCompareAfter
                          : l10n.readerQualityCompareBefore,
                    ),
                  ),
                const SizedBox(width: AppSpacing.xs),
                TextButton(
                  key: const ValueKey('reader-quality-back-btn'),
                  onPressed: onClose,
                  child: Text(l10n.readerQualityBack),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Section 1: L3 AI 精修 2×（ncnn）──
                    if (onAiSrEnabledChanged != null ||
                        onManageAiSrModels != null) ...[
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        l10n.readerAiSrTitle,
                                        style: tt.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        activeAiSrModel?.spec.name ??
                                            l10n.readerAiSrNoModelSelected,
                                        style: tt.bodySmall?.copyWith(
                                          color: activeAiSrModel != null
                                              ? cs.primary
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (onManageAiSrModels != null)
                                  TextButton(
                                    key: const ValueKey(
                                      'reader-ai-sr-manage-btn',
                                    ),
                                    onPressed: onManageAiSrModels,
                                    child: Text(l10n.readerAiSrManageModels),
                                  ),
                                Switch(
                                  key: const ValueKey('reader-ai-sr-switch'),
                                  value: settings.aiSrEnabled,
                                  onChanged:
                                      aiSrAvailable &&
                                          onAiSrEnabledChanged != null
                                      ? (enabled) {
                                          if (enabled &&
                                              activeAiSrModel == null) {
                                            onManageAiSrModels?.call();
                                            return;
                                          }
                                          onAiSrEnabledChanged?.call(enabled);
                                        }
                                      : null,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _formatAiSrStatus(l10n),
                              key: const ValueKey('reader-ai-sr-status-text'),
                              style: tt.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                    ],

                    // ── Section 2: L2 离线快速增强（Vulkan · 支持 1× 修复 / 2× 超分）──
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            l10n.readerOfflineEnhanceTitle,
                            style: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: offlineInteractive
                                  ? cs.onSurface
                                  : cs.onSurface.withValues(alpha: 0.38),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          SegmentedButton<_OfflineScaleChoice>(
                            key: const ValueKey('reader-offline-scale-segment'),
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: _OfflineScaleChoice.off,
                                enabled: offlineInteractive,
                                label: Text(l10n.readerOfflineScaleOff),
                              ),
                              ButtonSegment(
                                value: _OfflineScaleChoice.x1,
                                enabled: offlineInteractive,
                                label: Text(l10n.readerOfflineScale1x),
                              ),
                              ButtonSegment(
                                value: _OfflineScaleChoice.x2,
                                enabled:
                                    offlineInteractive &&
                                    onFastUpscaleModeChanged != null,
                                label: Text(l10n.readerOfflineScale2x),
                              ),
                            ],
                            selected: {offlineScale},
                            onSelectionChanged: (v) =>
                                _selectOfflineScale(v.first),
                          ),
                          if (offlineScale == _OfflineScaleChoice.x1) ...[
                            const SizedBox(height: AppSpacing.sm),
                            SegmentedButton<ReaderRestoreMode>(
                              key: const ValueKey(
                                'reader-restore-mode-segment',
                              ),
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: ReaderRestoreMode.off,
                                  enabled: offlineInteractive,
                                  label: Text(l10n.readerRestoreModeOff),
                                ),
                                ButtonSegment(
                                  value: ReaderRestoreMode.restore,
                                  enabled: offlineInteractive,
                                  label: Text(l10n.readerRestoreModeRestore),
                                ),
                                ButtonSegment(
                                  value: ReaderRestoreMode.soft,
                                  enabled: offlineInteractive,
                                  label: Text(l10n.readerRestoreModeSoft),
                                ),
                              ],
                              selected: {restoreMode},
                              onSelectionChanged: (v) =>
                                  onRestoreModeChanged(v.first),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  l10n.readerRestoreLevelLabel,
                                  style: tt.bodyMedium?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                Text(
                                  activeLevel.label,
                                  style: tt.labelLarge?.copyWith(
                                    color: levelEnabled
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              key: const ValueKey(
                                'reader-restore-level-slider',
                              ),
                              value: activeLevel.index.toDouble(),
                              max: 4,
                              divisions: 4,
                              label: activeLevel.label,
                              onChanged: levelEnabled
                                  ? (v) => onRestoreLevelChanged(
                                      ReaderRestoreLevel.values[v.round().clamp(
                                        0,
                                        4,
                                      )],
                                    )
                                  : null,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  for (final level in ReaderRestoreLevel.values)
                                    Text(
                                      level.label,
                                      style: tt.labelSmall?.copyWith(
                                        color:
                                            levelEnabled && activeLevel == level
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                        fontWeight:
                                            levelEnabled && activeLevel == level
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ] else if (offlineScale ==
                              _OfflineScaleChoice.x2) ...[
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              l10n.readerFastUpscaleModelLabel,
                              style: tt.bodyMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Wrap(
                              spacing: AppSpacing.xs,
                              runSpacing: AppSpacing.xs,
                              children: [
                                for (final mode in const [
                                  ReaderFastUpscaleMode.artcnnDn,
                                  ReaderFastUpscaleMode.artcnn,
                                  ReaderFastUpscaleMode.anime4kM,
                                  ReaderFastUpscaleMode.anime4kL,
                                ])
                                  ChoiceChip(
                                    key: ValueKey(
                                      'reader-fast-upscale-${mode.storageValue}',
                                    ),
                                    label: Text(_fastUpscaleLabel(l10n, mode)),
                                    selected: fastUpscaleMode == mode,
                                    onSelected: offlineInteractive
                                        ? (selected) {
                                            if (selected) {
                                              onFastUpscaleModeChanged?.call(
                                                mode,
                                              );
                                            }
                                          }
                                        : null,
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            _formatRestoreStatus(l10n),
                            key: const ValueKey('reader-restore-status-text'),
                            style: tt.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),

                    // ── Section 3: L1 GPU 边缘锐化 ──
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.readerSharpenTitle,
                                      style: tt.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: sharpenInteractive
                                            ? cs.onSurface
                                            : cs.onSurface.withValues(
                                                alpha: 0.38,
                                              ),
                                      ),
                                    ),
                                    if (aiSrActive)
                                      Text(
                                        l10n.readerAiSrPausedHint,
                                        style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      )
                                    else if (!sharpenAllowedByMode)
                                      Text(
                                        l10n.readerSharpenPausedByRestore,
                                        style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      )
                                    else if (!sharpenSupported)
                                      Text(
                                        l10n.readerSharpenUnavailable,
                                        style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      )
                                    else if (sharpness > 0 && !sharpenApplied)
                                      Text(
                                        l10n.readerSharpenTooLarge,
                                        style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Switch(
                                key: const ValueKey('reader-sharpen-switch'),
                                value: sharpness > 0,
                                onChanged: sharpenInteractive
                                    ? (enabled) => onSharpnessChanged(
                                        enabled
                                            ? settings.sharpnessRestore
                                            : 0.0,
                                      )
                                    : null,
                              ),
                            ],
                          ),
                          if (sharpenSupported && sharpness > 0) ...[
                            const SizedBox(height: AppSpacing.xs),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  l10n.readerSharpenStrength,
                                  style: tt.bodyMedium?.copyWith(
                                    color: sharpenInteractive
                                        ? cs.onSurfaceVariant
                                        : cs.onSurface.withValues(alpha: 0.38),
                                  ),
                                ),
                                Text(
                                  '${(sharpness * 100).round()}%',
                                  style: tt.labelLarge?.copyWith(
                                    color: sharpenInteractive
                                        ? cs.primary
                                        : cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              key: const ValueKey('reader-sharpen-slider'),
                              value: sharpness,
                              divisions: 20,
                              label: '${(sharpness * 100).round()}%',
                              onChanged: sharpenInteractive
                                  ? onSharpnessChanged
                                  : null,
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                key: const ValueKey('reader-sharpen-reset-btn'),
                                onPressed: sharpenInteractive
                                    ? onResetSharpness
                                    : null,
                                child: Text(l10n.readerSharpenReset),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    // ── Section 4: 智能阈值、自动预热与后台多话队列联动 ──
                    if ((show2xOptions && onSrOnlyLowResChanged != null) ||
                        ((_aiSrActive ||
                                offlineScale != _OfflineScaleChoice.off) &&
                            (onSrPrefetchCountChanged != null ||
                                onSrPrefetchNextChanged != null ||
                                onSrAutoQueueChaptersChanged != null ||
                                onEnqueueCurrentChapter != null))) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Material(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                        clipBehavior: Clip.antiAlias,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (show2xOptions &&
                                  onSrOnlyLowResChanged != null)
                                SwitchListTile(
                                  key: const ValueKey(
                                    'reader-sr-only-low-res-switch',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(l10n.readerSrOnlyLowResTitle),
                                  subtitle: Text(l10n.readerSrOnlyLowResDesc),
                                  value: settings.srOnlyLowRes,
                                  onChanged: onSrOnlyLowResChanged,
                                ),
                              if ((_aiSrActive ||
                                      offlineScale !=
                                          _OfflineScaleChoice.off) &&
                                  onSrPrefetchCountChanged != null) ...[
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  '自动无缝预热后继页数（磁盘落盘直出）',
                                  style: tt.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                Wrap(
                                  spacing: AppSpacing.xs,
                                  runSpacing: AppSpacing.xs,
                                  children: [
                                    for (final count in const [0, 1, 2, 3, 5])
                                      ChoiceChip(
                                        key: ValueKey(
                                          'reader-sr-prefetch-count-$count',
                                        ),
                                        label: Text(
                                          count == 0 ? '关闭' : '$count 页',
                                        ),
                                        selected:
                                            settings.srPrefetchCount == count,
                                        onSelected: (selected) {
                                          if (selected) {
                                            onSrPrefetchCountChanged!(count);
                                          }
                                        },
                                      ),
                                  ],
                                ),
                              ] else if (show2xOptions &&
                                  onSrPrefetchNextChanged != null)
                                SwitchListTile(
                                  key: const ValueKey(
                                    'reader-sr-prefetch-switch',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: Text(l10n.readerSrPrefetchNextTitle),
                                  subtitle: Text(l10n.readerSrPrefetchNextDesc),
                                  value: settings.srPrefetchNext,
                                  onChanged: onSrPrefetchNextChanged,
                                ),
                              if ((_aiSrActive ||
                                      offlineScale !=
                                          _OfflineScaleChoice.off) &&
                                  onSrAutoQueueChaptersChanged != null) ...[
                                const SizedBox(height: AppSpacing.sm),
                                Text(
                                  '进入阅读顺延后台超分后续话数',
                                  style: tt.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                Wrap(
                                  spacing: AppSpacing.xs,
                                  runSpacing: AppSpacing.xs,
                                  children: [
                                    for (final count
                                        in ReaderSettings
                                            .srAutoQueueChapterOptions)
                                      ChoiceChip(
                                        key: ValueKey(
                                          'reader-sr-auto-queue-$count',
                                        ),
                                        label: Text(
                                          count == 0 ? '关闭' : '$count 话',
                                        ),
                                        selected:
                                            settings.srAutoQueueChapters ==
                                            count,
                                        onSelected: (selected) {
                                          if (selected) {
                                            onSrAutoQueueChaptersChanged!(
                                              count,
                                            );
                                          }
                                        },
                                      ),
                                  ],
                                ),
                              ],
                              if ((_aiSrActive ||
                                      offlineScale !=
                                          _OfflineScaleChoice.off) &&
                                  onEnqueueCurrentChapter != null) ...[
                                const SizedBox(height: AppSpacing.sm),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        currentChapterTotalPages > 0
                                            ? '本话已缓存 $currentChapterCachedPages / $currentChapterTotalPages 页（退阅读器仍后台续算）'
                                            : '可将本话加入后台超分队列',
                                        style: tt.bodySmall?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: AppSpacing.sm),
                                    FilledButton.tonalIcon(
                                      key: const ValueKey(
                                        'reader-sr-enqueue-chapter-btn',
                                      ),
                                      onPressed: currentChapterQueued
                                          ? null
                                          : onEnqueueCurrentChapter,
                                      icon: Icon(
                                        currentChapterQueued
                                            ? Icons.hourglass_top_rounded
                                            : Icons.playlist_add_rounded,
                                        size: 16,
                                      ),
                                      label: Text(
                                        currentChapterQueued
                                            ? '已在队列'
                                            : '后台超分本话',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],

                    // ── Section 5: 性能加速、缓存格式与跨设备复用 ──
                    if (onSrPerformanceModeChanged != null ||
                        onSrCacheFormatChanged != null ||
                        onSrReuseAnyProfileChanged != null ||
                        onSrProtectDownloadedCacheChanged != null ||
                        onSrPersistVulkanCacheChanged != null ||
                        onOpenDiagnostics != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Material(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                        clipBehavior: Clip.antiAlias,
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (onSrPerformanceModeChanged != null) ...[
                                Text(
                                  '推理性能档位',
                                  style: tt.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                SegmentedButton<SrPerformanceMode>(
                                  key: const ValueKey(
                                    'reader-sr-perf-mode-segment',
                                  ),
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                      value: SrPerformanceMode.balanced,
                                      label: Text('均衡'),
                                    ),
                                    ButtonSegment(
                                      value: SrPerformanceMode.performance,
                                      label: Text('高性能'),
                                    ),
                                    ButtonSegment(
                                      value: SrPerformanceMode.ultra,
                                      label: Text('旗舰极速'),
                                    ),
                                  ],
                                  selected: {settings.srPerformanceMode},
                                  onSelectionChanged: (v) =>
                                      onSrPerformanceModeChanged!(v.first),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '分块上限 ${settings.srPerformanceMode.maxNcnnTileSize} px（显存紧张时自动降档防闪退）',
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (onSrCacheFormatChanged != null) ...[
                                const SizedBox(height: AppSpacing.sm),
                                Text(
                                  '超分落盘格式',
                                  style: tt.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                SegmentedButton<SrCacheFormat>(
                                  key: const ValueKey(
                                    'reader-sr-cache-format-segment',
                                  ),
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                      value: SrCacheFormat.autoJpeg,
                                      label: Text('高速 JPEG'),
                                    ),
                                    ButtonSegment(
                                      value: SrCacheFormat.webp,
                                      label: Text('省空间 WebP'),
                                    ),
                                  ],
                                  selected: {settings.srCacheFormat},
                                  onSelectionChanged: (v) =>
                                      onSrCacheFormatChanged!(v.first),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  settings.srCacheFormat ==
                                          SrCacheFormat.autoJpeg
                                      ? '不透明页走硬件 JPEG (q=92) 提速落盘，含透明自动转 WebP'
                                      : '强制 WebP (q=90)，体积更小但编码稍慢',
                                  style: tt.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                              if (onSrReuseAnyProfileChanged != null)
                                SwitchListTile(
                                  key: const ValueKey(
                                    'reader-sr-reuse-any-profile-switch',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: const Text('优先直出已有超分缓存'),
                                  subtitle: const Text(
                                    '平板导入或更高档位缓存 0 ms 直出，无需当前设备重算',
                                  ),
                                  value: settings.srReuseAnyProfile,
                                  onChanged: onSrReuseAnyProfileChanged,
                                ),
                              if (onSrProtectDownloadedCacheChanged != null)
                                SwitchListTile(
                                  key: const ValueKey(
                                    'reader-sr-protect-downloaded-switch',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: const Text('保护已下载章节超分缓存'),
                                  subtitle: const Text('自动清理缓存上限时跳过已离线或导入的章节'),
                                  value: settings.srProtectDownloadedCache,
                                  onChanged: onSrProtectDownloadedCacheChanged,
                                ),
                              if (onSrPersistVulkanCacheChanged != null)
                                SwitchListTile(
                                  key: const ValueKey(
                                    'reader-sr-persist-vulkan-switch',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  dense: true,
                                  title: const Text('Vulkan 离线增强写入持久缓存'),
                                  subtitle: const Text(
                                    '关闭时仅 AI 精修落盘，Vulkan 增强阅后即删',
                                  ),
                                  value: settings.srPersistVulkanCache,
                                  onChanged: onSrPersistVulkanCacheChanged,
                                ),
                              const SizedBox(height: AppSpacing.xs),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  key: const ValueKey(
                                    'reader-sr-diagnostics-btn',
                                  ),
                                  onPressed:
                                      onOpenDiagnostics ??
                                      () => showSrDiagnosticsSheet(context),
                                  icon: const Icon(
                                    Icons.speed_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('耗时与崩溃诊断'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (isWide) {
      return Positioned(
        top: AppSpacing.md,
        bottom: AppSpacing.md,
        right: AppSpacing.md,
        width: 356,
        child: SafeArea(
          child: Align(alignment: Alignment.centerRight, child: panelBody),
        ),
      );
    }

    return Positioned(
      left: AppSpacing.md,
      right: AppSpacing.md,
      bottom: AppSpacing.md,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: size.height * 0.56),
          child: panelBody,
        ),
      ),
    );
  }
}
