import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/reader_settings.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import 'reader_restore_engine.dart';

/// 阅读器实时画质增强悬浮面板（窄屏停靠底部，宽屏停靠右侧）。
///
/// 面板本身非模态：用户可在面板外自由捏合缩放和拖动漫画页，实时对比线条、小字与网点细节。
class ReaderQualityPanel extends StatelessWidget {
  final ReaderSettings settings;
  final ReaderRestoreStatus restoreStatus;
  final String? restoreUnavailableReason;
  final bool sharpenSupported;
  final bool sharpenApplied;
  final bool compareOriginal;
  final VoidCallback onToggleCompare;
  final ValueChanged<ReaderRestoreMode> onRestoreModeChanged;
  final ValueChanged<ReaderRestoreLevel> onRestoreLevelChanged;
  final ValueChanged<double> onSharpnessChanged;
  final VoidCallback onResetSharpness;
  final VoidCallback onClose;

  const ReaderQualityPanel({
    super.key,
    required this.settings,
    required this.restoreStatus,
    required this.restoreUnavailableReason,
    required this.sharpenSupported,
    required this.sharpenApplied,
    required this.compareOriginal,
    required this.onToggleCompare,
    required this.onRestoreModeChanged,
    required this.onRestoreLevelChanged,
    required this.onSharpnessChanged,
    required this.onResetSharpness,
    required this.onClose,
  });

  String _formatRestoreStatus(AppLocalizations l10n) {
    if (compareOriginal &&
        (settings.restoreMode != ReaderRestoreMode.off ||
            settings.sharpness > 0)) {
      return l10n.readerQualityComparingOriginal;
    }
    if (restoreUnavailableReason != null) {
      return l10n.readerRestoreStatusUnavailable;
    }
    if (settings.restoreMode == ReaderRestoreMode.off) {
      return l10n.readerRestoreStatusOriginal;
    }
    return switch (restoreStatus.stage) {
      ReaderRestoreStage.original => l10n.readerRestoreStatusOriginal,
      ReaderRestoreStage.waiting => l10n.readerRestoreStatusWaiting,
      ReaderRestoreStage.processing => l10n.readerRestoreStatusProcessing,
      ReaderRestoreStage.ready =>
        restoreStatus.cacheHit
            ? l10n.readerRestoreStatusReadyCached
            : l10n.readerRestoreStatusReadyTimed(restoreStatus.elapsedMs),
      ReaderRestoreStage.tooLarge => l10n.readerRestoreStatusTooLarge,
      ReaderRestoreStage.unavailable => l10n.readerRestoreStatusUnavailable,
      ReaderRestoreStage.failed => l10n.readerRestoreStatusFailed,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width >= 600 && size.width > size.height;

    final restoreAvailable = restoreUnavailableReason == null;
    final restoreMode = settings.restoreMode;
    final activeLevel = settings.activeRestoreLevel;
    final levelEnabled =
        restoreAvailable && restoreMode != ReaderRestoreMode.off;

    final sharpenAllowedByMode = restoreMode == ReaderRestoreMode.off;
    final sharpenInteractive = sharpenSupported && sharpenAllowedByMode;
    final sharpness = settings.sharpness;
    final hasAnyEnhancement =
        restoreMode != ReaderRestoreMode.off || sharpness > 0;

    final panelBody = Material(
      color: cs.surfaceContainerHigh,
      elevation: 8,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: SingleChildScrollView(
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
                  if (hasAnyEnhancement)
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

              // ── Section 1: Anime4K 画质修复 ──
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
                      l10n.readerRestoreTitle,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SegmentedButton<ReaderRestoreMode>(
                      key: const ValueKey('reader-restore-mode-segment'),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: ReaderRestoreMode.off,
                          label: Text(l10n.readerRestoreModeOff),
                        ),
                        ButtonSegment(
                          value: ReaderRestoreMode.restore,
                          enabled: restoreAvailable,
                          label: Text(l10n.readerRestoreModeRestore),
                        ),
                        ButtonSegment(
                          value: ReaderRestoreMode.soft,
                          enabled: restoreAvailable,
                          label: Text(l10n.readerRestoreModeSoft),
                        ),
                      ],
                      selected: {restoreMode},
                      onSelectionChanged: (v) => onRestoreModeChanged(v.first),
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
                      key: const ValueKey('reader-restore-level-slider'),
                      value: activeLevel.index.toDouble(),
                      min: 0,
                      max: 4,
                      divisions: 4,
                      label: activeLevel.label,
                      onChanged: levelEnabled
                          ? (v) => onRestoreLevelChanged(
                              ReaderRestoreLevel.values[v.round().clamp(0, 4)],
                            )
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (final level in ReaderRestoreLevel.values)
                            Text(
                              level.label,
                              style: tt.labelSmall?.copyWith(
                                color: levelEnabled && activeLevel == level
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                                fontWeight: levelEnabled && activeLevel == level
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      _formatRestoreStatus(l10n),
                      key: const ValueKey('reader-restore-status-text'),
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),

              // ── Section 2: GPU 边缘锐化 ──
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
                                      : cs.onSurface.withValues(alpha: 0.38),
                                ),
                              ),
                              if (!sharpenAllowedByMode)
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
                                  enabled ? settings.sharpnessRestore : 0.0,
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
            ],
          ),
        ),
      ),
    );

    if (isWide) {
      return Positioned(
        top: AppSpacing.md,
        bottom: AppSpacing.md,
        right: AppSpacing.md,
        width: 340,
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
          constraints: BoxConstraints(maxHeight: size.height * 0.48),
          child: panelBody,
        ),
      ),
    );
  }
}
