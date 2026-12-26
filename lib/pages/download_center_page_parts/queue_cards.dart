part of '../download_center_page.dart';

class _QueueTaskCardShell extends StatelessWidget {
  const _QueueTaskCardShell({
    required this.selected,
    required this.selecting,
    required this.onToggleSelect,
    required this.title,
    required this.subtitle,
    required this.statusWidget,
    required this.paused,
    required this.onTogglePause,
    required this.secondaryTooltip,
    required this.secondaryIcon,
    required this.onSecondaryPressed,
    this.leading,
    this.selectIconSize,
    this.errorText,
    this.progressValue,
    this.progressLabel,
  });

  final bool selected;
  final bool selecting;
  final VoidCallback? onToggleSelect;
  final Widget? leading;
  final double? selectIconSize;
  final String title;
  final String subtitle;
  final Widget statusWidget;
  final bool paused;
  final VoidCallback? onTogglePause;
  final String secondaryTooltip;
  final IconData secondaryIcon;
  final VoidCallback? onSecondaryPressed;
  final String? errorText;
  final double? progressValue;
  final String? progressLabel;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Card(
      color: selected ? cs.primaryContainer : cs.surfaceBright,
      child: InkWell(
        borderRadius: AppRadius.mdR,
        onTap: selecting ? onToggleSelect : null,
        onLongPress: selecting ? null : onToggleSelect,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (selecting) ...[
                    Icon(
                      selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: selectIconSize,
                      color: selected ? cs.primary : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: AppSpacing.md),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.labelMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        statusWidget,
                      ],
                    ),
                  ),
                  if (!selecting) ...[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: paused
                          ? l10n.downloadResumeButton
                          : l10n.downloadPauseButton,
                      onPressed: onTogglePause,
                      icon: Icon(
                        paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: secondaryTooltip,
                      onPressed: onSecondaryPressed,
                      icon: Icon(secondaryIcon),
                    ),
                  ],
                ],
              ),
              if (errorText != null && errorText!.trim().isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  errorText!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(color: cs.error),
                ),
              ],
              if (progressValue != null && progressLabel != null) ...[
                const SizedBox(height: AppSpacing.sm),
                ClipRRect(
                  borderRadius: AppRadius.xsR,
                  child: LinearProgressIndicator(value: progressValue),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  progressLabel!,
                  style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NovelQueueTaskCard extends StatelessWidget {
  const _NovelQueueTaskCard({
    required this.task,
    required this.selected,
    required this.selecting,
    required this.onToggleSelect,
    required this.onTogglePause,
    required this.onRetry,
    required this.onDelete,
  });

  final NovelDownloadTask task;
  final bool selected;
  final bool selecting;
  final VoidCallback onToggleSelect;
  final VoidCallback? onTogglePause;
  final VoidCallback onRetry;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final status = task.status;
    final canPause =
        status == NovelDownloadStatus.queued ||
        status == NovelDownloadStatus.downloading;
    final canResume = status == NovelDownloadStatus.paused;
    final canRetry = const {
      NovelDownloadStatus.failed,
      NovelDownloadStatus.partial,
      NovelDownloadStatus.unauthorized,
      NovelDownloadStatus.locked,
      NovelDownloadStatus.needsRepair,
    }.contains(status);
    final showProgress =
        status == NovelDownloadStatus.downloading ||
        status == NovelDownloadStatus.queued ||
        status == NovelDownloadStatus.partial;

    return _QueueTaskCardShell(
      selected: selected,
      selecting: selecting,
      onToggleSelect: onToggleSelect,
      leading: _NovelTaskCover(task: task, colorScheme: cs),
      title: task.bookName,
      subtitle: task.volumeName,
      statusWidget: Text(
        _statusText(l10n),
        style: tt.labelSmall?.copyWith(color: _statusColor(cs)),
      ),
      paused: canResume,
      onTogglePause: canPause || canResume ? onTogglePause : null,
      secondaryTooltip: canRetry ? l10n.retryButton : l10n.deleteButton,
      secondaryIcon: canRetry ? Icons.refresh : Icons.delete_outline,
      onSecondaryPressed: canRetry ? onRetry : onDelete,
      errorText: task.error,
      progressValue: showProgress
          ? (task.total > 0 ? task.progress.clamp(0.0, 1.0) : 0.0)
          : null,
      progressLabel: showProgress ? '${task.completed}/${task.total}' : null,
    );
  }

  String _statusText(AppLocalizations l10n) => switch (task.status) {
    NovelDownloadStatus.queued => l10n.waitingStatus,
    NovelDownloadStatus.downloading => l10n.downloadingStatus,
    NovelDownloadStatus.paused => l10n.pausedStatus,
    NovelDownloadStatus.completed => l10n.novelDownloadCompleted,
    NovelDownloadStatus.partial => l10n.novelDownloadPartial,
    NovelDownloadStatus.failed => l10n.novelDownloadFailed,
    NovelDownloadStatus.unauthorized => l10n.novelDownloadUnauthorized,
    NovelDownloadStatus.locked => l10n.novelDownloadLocked,
    NovelDownloadStatus.needsRepair => l10n.novelDownloadNeedsRepair,
  };

  Color _statusColor(ColorScheme cs) => switch (task.status) {
    NovelDownloadStatus.completed => AppStatusColors.success(cs),
    NovelDownloadStatus.partial => AppStatusColors.warning(cs),
    NovelDownloadStatus.failed ||
    NovelDownloadStatus.unauthorized ||
    NovelDownloadStatus.locked ||
    NovelDownloadStatus.needsRepair => AppStatusColors.danger(cs),
    _ => AppStatusColors.neutral(cs),
  };
}

class _NovelTaskCover extends StatelessWidget {
  const _NovelTaskCover({required this.task, required this.colorScheme});

  final NovelDownloadTask task;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.auto_stories_outlined,
        color: colorScheme.onSurfaceVariant,
      ),
    );
    return ClipRRect(
      borderRadius: AppRadius.smR,
      child: SizedBox(
        width: 48,
        height: 64,
        child: task.book.cover.isEmpty
            ? placeholder
            : CoverImage(
                url: task.book.cover,
                width: 48,
                height: 64,
                placeholder: placeholder,
                errorWidget: placeholder,
              ),
      ),
    );
  }
}

/// 批次下载结束后有失败章节时，在队列页顶部展示的提示条。
class _BatchSummaryBanner extends StatelessWidget {
  final DownloadBatchSummary summary;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  const _BatchSummaryBanner({
    required this.summary,
    required this.onRetry,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Material(
      color: cs.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.xs,
          AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline, size: 20, color: cs.onErrorContainer),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                l10n.downloadBatchFailedCount(summary.failures.length),
                style: tt.bodyMedium?.copyWith(color: cs.onErrorContainer),
              ),
            ),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(foregroundColor: cs.onErrorContainer),
              child: Text(l10n.downloadBatchRetryAll),
            ),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close),
              iconSize: 18,
              color: cs.onErrorContainer,
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            ),
          ],
        ),
      ),
    );
  }
}

enum _QueueFilter { all, downloading, paused }

/// 漫画任务卡：沿用原队列的多选、进度、暂停和删除交互。
class _ComicQueueTaskCard extends StatelessWidget {
  const _ComicQueueTaskCard({
    required this.task,
    required this.selected,
    required this.selecting,
    required this.onToggleSelect,
    required this.onTogglePause,
    required this.onDelete,
  });

  final ComicDownloadTaskInfo task;
  final bool selected;
  final bool selecting;
  final VoidCallback? onToggleSelect;
  final VoidCallback? onTogglePause;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final progress = task.status != ComicDownloadTaskStatus.pending
        ? task.progress
        : null;
    return _QueueTaskCardShell(
      selected: selected,
      selecting: selecting,
      selectIconSize: 22,
      onToggleSelect: onToggleSelect,
      title: task.comicName,
      subtitle: task.chapterName,
      statusWidget: _comicStatusLabel(context, cs, tt),
      paused: task.status == ComicDownloadTaskStatus.paused,
      onTogglePause: onTogglePause,
      secondaryTooltip: l10n.deleteButton,
      secondaryIcon: Icons.delete_outline,
      onSecondaryPressed: onDelete,
      progressValue: progress?.ratio,
      progressLabel: progress == null
          ? null
          : progress.failed > 0
          ? l10n.downloadProgressPartial(
              (progress.ratio * 100).toStringAsFixed(0),
              progress.completed,
              progress.total,
              progress.failed,
            )
          : l10n.downloadProgressCount(
              (progress.ratio * 100).toStringAsFixed(0),
              progress.completed,
              progress.total,
            ),
    );
  }

  Widget _comicStatusLabel(BuildContext context, ColorScheme cs, TextTheme tt) {
    final l10n = AppLocalizations.of(context)!;
    final isDownloading = task.status == ComicDownloadTaskStatus.downloading;
    final isPaused = task.status == ComicDownloadTaskStatus.paused;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDownloading)
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: cs.primary,
            ),
          )
        else
          Icon(
            isPaused ? Icons.pause_circle_outline : Icons.schedule,
            size: 14,
            color: cs.onSurfaceVariant,
          ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          isDownloading
              ? l10n.downloadingStatus
              : isPaused
              ? l10n.pausedStatus
              : l10n.waitingStatus,
          style: tt.labelSmall?.copyWith(
            color: isDownloading ? cs.primary : cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
