part of '../download_center_page.dart';

class _SrQueueView extends StatelessWidget {
  final SrQueueManager srQueue;

  const _SrQueueView({required this.srQueue});

  String _statusLabel(SrChapterTaskStatus status) => switch (status) {
    SrChapterTaskStatus.waitingDownload => '等待下载',
    SrChapterTaskStatus.queued => '排队中',
    SrChapterTaskStatus.running => '超分中',
    SrChapterTaskStatus.paused => '已暂停',
    SrChapterTaskStatus.completed => '已完成',
    SrChapterTaskStatus.failed => '失败',
  };

  Color _statusColor(ColorScheme cs, SrChapterTaskStatus status) =>
      switch (status) {
        SrChapterTaskStatus.running => cs.primary,
        SrChapterTaskStatus.completed => AppStatusColors.success(cs),
        SrChapterTaskStatus.failed => cs.error,
        SrChapterTaskStatus.paused ||
        SrChapterTaskStatus.waitingDownload => cs.tertiary,
        SrChapterTaskStatus.queued => cs.onSurfaceVariant,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final reader = UserManager().reader;
    final tasks = srQueue.batchTasks;
    final guardReason = srQueue.guardPauseReason;
    final hasCompleted = tasks.any(
      (t) => t.status == SrChapterTaskStatus.completed,
    );
    final hasActiveOrQueued = tasks.any(
      (t) => t.isRunnable || t.status == SrChapterTaskStatus.waitingDownload,
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
      children: [
        // 护机与电量约束卡（仅约束 P2 后台批处理，不影响前台阅读）
        Card(
          margin: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (guardReason != SrGuardPauseReason.none) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: cs.tertiaryContainer,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          guardReason == SrGuardPauseReason.lowBattery
                              ? Icons.battery_alert_rounded
                              : Icons.power_off_rounded,
                          size: 16,
                          color: cs.onTertiaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            guardReason == SrGuardPauseReason.lowBattery
                                ? '电量低于 20%，后台批量超分已自动暂停（充电后自动恢复）'
                                : '已开启「仅充电时运行」，接通电源后自动恢复后台超分',
                            style: tt.bodySmall?.copyWith(
                              color: cs.onTertiaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                ],
                SwitchListTile(
                  key: const ValueKey('sr-queue-charging-only-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('仅充电时运行后台超分'),
                  subtitle: const Text('仅限制后台多话队列，不影响阅读器内实时超分'),
                  value: reader.srBgChargingOnly,
                  onChanged: (v) => reader.setSrBgChargingOnly(v),
                ),
                SwitchListTile(
                  key: const ValueKey('sr-queue-low-battery-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('电量低于 20% 自动暂停后台超分'),
                  value: reader.srBgPauseLowBattery,
                  onChanged: (v) => reader.setSrBgPauseLowBattery(v),
                ),
              ],
            ),
          ),
        ),
        if (tasks.isNotEmpty) ...[
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              if (srQueue.isGlobalPaused)
                FilledButton.tonalIcon(
                  key: const ValueKey('sr-queue-resume-all-btn'),
                  onPressed: srQueue.resumeAll,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('恢复全部'),
                )
              else if (hasActiveOrQueued)
                FilledButton.tonalIcon(
                  key: const ValueKey('sr-queue-pause-all-btn'),
                  onPressed: srQueue.pauseAll,
                  icon: const Icon(Icons.pause_rounded, size: 18),
                  label: const Text('全部暂停'),
                ),
              if (hasCompleted)
                OutlinedButton.icon(
                  key: const ValueKey('sr-queue-clear-completed-btn'),
                  onPressed: srQueue.clearCompleted,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                  label: const Text('清理已完成'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Column(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  size: 48,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.6),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  '暂无后台超分任务',
                  style: tt.titleMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '可在漫画详情页多选「下载并超分」、本地漫画页「批量离线超分」或阅读器画质面板加入',
                  textAlign: TextAlign.center,
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          )
        else
          for (final task in tasks) _buildTaskCard(context, task),
      ],
    );
  }

  Widget _buildTaskCard(BuildContext context, SrChapterTask task) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final statusColor = _statusColor(cs, task.status);

    final statsParts = <String>[
      if (task.totalPages > 0) '${task.processedPages}/${task.totalPages} 页',
      if (task.computedPages > 0) '新算 ${task.computedPages}',
      if (task.cacheHitPages > 0) '命中 ${task.cacheHitPages}',
      if (task.skippedHighResPages > 0) '跳过高清 ${task.skippedHighResPages}',
      if (task.failedPages > 0) '失败 ${task.failedPages}',
    ];

    return Card(
      key: ValueKey('sr-task-card-${task.taskId}'),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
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
                        task.comicName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        task.chapterName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text(
                    _statusLabel(task.status),
                    style: tt.labelSmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${task.profile.displayName}${statsParts.isEmpty ? '' : ' · ${statsParts.join(' · ')}'}',
              style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (task.lastError != null && task.lastError!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                task.lastError!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: tt.bodySmall?.copyWith(color: cs.error),
              ),
            ],
            if (task.totalPages > 0 &&
                task.status != SrChapterTaskStatus.waitingDownload) ...[
              const SizedBox(height: AppSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: 5,
                  value: task.progress,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (task.isRunnable)
                  IconButton(
                    tooltip: '暂停',
                    icon: const Icon(Icons.pause_rounded, size: 20),
                    onPressed: () => srQueue.pauseTask(task.taskId),
                  ),
                if (task.status == SrChapterTaskStatus.paused)
                  IconButton(
                    tooltip: '继续',
                    icon: const Icon(Icons.play_arrow_rounded, size: 20),
                    onPressed: () => srQueue.resumeTask(task.taskId),
                  ),
                if (task.status == SrChapterTaskStatus.failed ||
                    task.failedPages > 0)
                  IconButton(
                    tooltip: '重试',
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: () => srQueue.retryTask(task.taskId),
                  ),
                IconButton(
                  tooltip: '移除',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => srQueue.cancelTask(task.taskId),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
