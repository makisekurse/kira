part of '../download_center_page.dart';

class _BackgroundKeepAliveBanner extends StatelessWidget {
  final bool hasActiveWork;

  const _BackgroundKeepAliveBanner({required this.hasActiveWork});

  @override
  Widget build(BuildContext context) {
    final controller = DownloadForegroundController.activeInstance;
    if (controller == null) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final status = controller.keepAliveStatus;
        if (!status.supported) return const SizedBox.shrink();

        final needsAttention =
            status.needsAttention ||
            (status.lastError != null && status.lastError!.isNotEmpty);
        if (!needsAttention && !status.serviceRunning && !hasActiveWork) {
          return const SizedBox.shrink();
        }

        final cs = Theme.of(context).colorScheme;
        final tt = Theme.of(context).textTheme;
        final accent = needsAttention
            ? AppStatusColors.warning(cs)
            : AppStatusColors.success(cs);

        final String message;
        if (status.lastError != null && status.lastError!.isNotEmpty) {
          message = '后台保活服务异常：${status.lastError}';
        } else if (!status.ignoringBatteryOptimizations &&
            !status.notificationGranted) {
          message = '建议开启通知权限并关闭电池优化，防止切后台或锁屏后超分/下载暂停';
        } else if (!status.ignoringBatteryOptimizations) {
          message = '未关闭电池优化，锁屏或切后台后系统可能冻结下载与超分任务';
        } else if (!status.notificationGranted) {
          message = '未开启通知权限，建议授权以在通知栏查看常驻进度与快捷暂停';
        } else if (status.serviceRunning) {
          message = '后台保活运行中 · 切后台/锁屏可继续执行（通知栏支持一键暂停）';
        } else {
          message = '后台保活已就绪 · 电池优化已豁免';
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.lg,
            AppSpacing.xs,
          ),
          child: Container(
            key: const ValueKey('download-center-keep-alive-banner'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: AppStatusColors.fill(accent),
              borderRadius: AppRadius.mdR,
              border: Border.all(color: accent.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      needsAttention
                          ? Icons.shield_outlined
                          : Icons.verified_user_outlined,
                      size: AppIconSize.md,
                      color: accent,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        message,
                        style: tt.bodySmall?.copyWith(color: cs.onSurface),
                      ),
                    ),
                  ],
                ),
                if (needsAttention) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [
                      if (!status.ignoringBatteryOptimizations)
                        FilledButton.tonalIcon(
                          key: const ValueKey('keep-alive-battery-btn'),
                          onPressed: () => unawaited(
                            controller.requestIgnoreBatteryOptimization(),
                          ),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(
                            Icons.battery_saver_rounded,
                            size: AppIconSize.sm,
                          ),
                          label: const Text('关闭电池优化'),
                        ),
                      if (!status.notificationGranted)
                        FilledButton.tonalIcon(
                          key: const ValueKey('keep-alive-notif-btn'),
                          onPressed: () => unawaited(
                            controller.requestNotificationPermission(),
                          ),
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(
                            Icons.notifications_active_outlined,
                            size: AppIconSize.sm,
                          ),
                          label: const Text('开启通知权限'),
                        ),
                      if (status.lastError != null &&
                          status.lastError!.isNotEmpty)
                        OutlinedButton.icon(
                          key: const ValueKey('keep-alive-retry-btn'),
                          onPressed: () => unawaited(controller.onAppResumed()),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: const Icon(
                            Icons.refresh_rounded,
                            size: AppIconSize.sm,
                          ),
                          label: const Text('重新保活'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SrQueueView extends StatefulWidget {
  final SrQueueManager srQueue;

  const _SrQueueView({required this.srQueue});

  @override
  State<_SrQueueView> createState() => _SrQueueViewState();
}

class _SrQueueViewState extends State<_SrQueueView> {
  bool _keepScreenOn = false;

  SrQueueManager get srQueue => widget.srQueue;

  @override
  void dispose() {
    if (_keepScreenOn) {
      unawaited(_setWakelock(false));
    }
    super.dispose();
  }

  Future<void> _setWakelock(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (_) {}
  }

  void _toggleKeepScreenOn(bool value) {
    setState(() => _keepScreenOn = value);
    unawaited(_setWakelock(value));
  }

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
        // 实时吞吐与三阶段耗时诊断条
        ListenableBuilder(
          listenable: SrDiagnostics.instance,
          builder: (context, _) {
            final diag = SrDiagnostics.instance;
            final hasCrumb = diag.previousInterruptedBreadcrumb != null;
            final summary = diag.avgTotalMs > 0
                ? '${diag.pagesPerSecond.toStringAsFixed(2)} 页/秒 · '
                      '解${diag.avgDecodeMs}/GPU${diag.avgGpuMs}/编${diag.avgEncodeMs}ms'
                      '${diag.lastTileSize > 0 ? ' · T${diag.lastTileSize}' : ''}'
                : (hasCrumb ? '检测到上次原生推理中断，点击查看详情' : '超分三阶段流水线就绪，点击查看耗时诊断');
            return Card(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: InkWell(
                key: const ValueKey('sr-queue-diagnostics-card'),
                borderRadius: AppRadius.lgR,
                onTap: () => showSrDiagnosticsSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        hasCrumb
                            ? Icons.warning_amber_rounded
                            : Icons.speed_rounded,
                        size: AppIconSize.md,
                        color: hasCrumb
                            ? AppStatusColors.warning(cs)
                            : cs.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(tt)?.copyWith(
                            color: hasCrumb
                                ? AppStatusColors.warning(cs)
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        '诊断',
                        style: tt.labelMedium?.copyWith(color: cs.primary),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: AppIconSize.md,
                        color: cs.primary,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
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
                SwitchListTile(
                  key: const ValueKey('sr-queue-keep-screen-on-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('停留此页时保持屏幕常亮'),
                  subtitle: const Text('离开队列页后自动恢复熄屏'),
                  value: _keepScreenOn,
                  onChanged: _toggleKeepScreenOn,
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
