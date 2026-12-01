import 'package:flutter/material.dart';

import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../theme/app_typography.dart';
import '../utils/sr_diagnostics.dart';
import 'app_sheet.dart';

/// 展示超分三阶段耗时（解码 / GPU / 编码）、引擎元数据与上次原生层异常留痕。
Future<void> showSrDiagnosticsSheet(BuildContext context) {
  return showAppSheet<void>(
    context,
    maxHeightFactor: 0.8,
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.lg,
      AppSpacing.md,
      AppSpacing.lg,
      AppSpacing.lg,
    ),
    child: const _SrDiagnosticsSheetBody(),
  );
}

class _SrDiagnosticsSheetBody extends StatelessWidget {
  const _SrDiagnosticsSheetBody();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final diag = SrDiagnostics.instance;

    return ListenableBuilder(
      listenable: diag,
      builder: (context, _) {
        final records = diag.recentRecords;
        final crumb = diag.previousInterruptedBreadcrumb;
        final avgDecode = diag.avgDecodeMs;
        final avgGpu = diag.avgGpuMs;
        final avgEncode = diag.avgEncodeMs;
        final avgTotal = diag.avgTotalMs;
        final pps = diag.pagesPerSecond;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.speed_rounded,
                  size: AppIconSize.lg,
                  color: cs.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    '超分耗时与诊断',
                    style: tt.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (records.isNotEmpty)
                  TextButton(
                    key: const ValueKey('sr-diag-clear-history-btn'),
                    onPressed: diag.clearHistory,
                    child: const Text('清空记录'),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (crumb != null) ...[
                      _BreadcrumbAlertCard(
                        crumb: crumb,
                        onDismiss: diag.clearPreviousInterruptedBreadcrumb,
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    _EngineMetaCard(
                      backendName: diag.lastBackendName,
                      tileSize: diag.lastTileSize,
                      heapBudgetMb: diag.lastHeapBudgetMb,
                      pagesPerSecond: pps,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    _StageBreakdownCard(
                      avgDecodeMs: avgDecode,
                      avgGpuMs: avgGpu,
                      avgEncodeMs: avgEncode,
                      avgTotalMs: avgTotal,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      '最近处理记录（最多 30 页）',
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    if (records.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: AppRadius.lgR,
                        ),
                        child: Text(
                          '尚未产生新推理记录（命中磁盘缓存直出的页面耗时 0 ms，不计入计算统计）',
                          textAlign: TextAlign.center,
                          style: tt.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (final record in records)
                        _TimingRecordTile(record: record),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BreadcrumbAlertCard extends StatelessWidget {
  final SrNativeBreadcrumb crumb;
  final VoidCallback onDismiss;

  const _BreadcrumbAlertCard({required this.crumb, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final warn = AppStatusColors.warning(cs);
    final t = crumb.startedAt;
    final timeStr =
        '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppStatusColors.fill(warn),
        borderRadius: AppRadius.lgR,
        border: Border.all(color: warn.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: AppIconSize.md,
                color: warn,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '检测到上次原生超分未正常返回',
                  style: tt.titleSmall?.copyWith(
                    color: warn,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: onDismiss,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('清除'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '时间 $timeStr · 阶段 ${crumb.stage} · 配置 ${crumb.profileName}\n'
            '后端 ${crumb.backendName.isEmpty ? '未知' : crumb.backendName} · '
            '输入 ${crumb.width}×${crumb.height} · Tile ${crumb.tileSize > 0 ? '${crumb.tileSize}px' : '自动'}\n'
            '若高频出现，建议将性能档位切至「均衡省电」以减小单次显存占用。',
            style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _EngineMetaCard extends StatelessWidget {
  final String? backendName;
  final int tileSize;
  final int heapBudgetMb;
  final double pagesPerSecond;

  const _EngineMetaCard({
    required this.backendName,
    required this.tileSize,
    required this.heapBudgetMb,
    required this.pagesPerSecond,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    Widget chip(String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: AppRadius.mdR,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppTypography.meta(
                tt,
              )?.copyWith(color: cs.onSurfaceVariant),
            ),
            Text(
              value,
              style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: AppRadius.lgR,
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          chip(
            '计算后端',
            (backendName?.isNotEmpty ?? false) ? backendName! : '待运行',
          ),
          chip('实际 Tile', tileSize > 0 ? '$tileSize px' : '自动'),
          chip('显存预算', heapBudgetMb > 0 ? '$heapBudgetMb MB' : '自动'),
          chip(
            '平均吞吐',
            pagesPerSecond > 0
                ? '${pagesPerSecond.toStringAsFixed(2)} 页/秒'
                : '—',
          ),
        ],
      ),
    );
  }
}

class _StageBreakdownCard extends StatelessWidget {
  final int avgDecodeMs;
  final int avgGpuMs;
  final int avgEncodeMs;
  final int avgTotalMs;

  const _StageBreakdownCard({
    required this.avgDecodeMs,
    required this.avgGpuMs,
    required this.avgEncodeMs,
    required this.avgTotalMs,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final sum = (avgDecodeMs + avgGpuMs + avgEncodeMs).clamp(1, 1 << 30);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: AppRadius.lgR,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '三阶段平均耗时（流水线并行）',
                  style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                avgTotalMs > 0 ? '总计 $avgTotalMs ms/页' : '暂无统计',
                style: tt.labelMedium?.copyWith(color: cs.primary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (avgTotalMs > 0) ...[
            ClipRRect(
              borderRadius: AppRadius.fullR,
              child: SizedBox(
                height: 8,
                child: Row(
                  children: [
                    if (avgDecodeMs > 0)
                      Expanded(
                        flex: avgDecodeMs.clamp(1, sum),
                        child: ColoredBox(color: cs.secondary),
                      ),
                    if (avgGpuMs > 0)
                      Expanded(
                        flex: avgGpuMs.clamp(1, sum),
                        child: ColoredBox(color: cs.primary),
                      ),
                    if (avgEncodeMs > 0)
                      Expanded(
                        flex: avgEncodeMs.clamp(1, sum),
                        child: ColoredBox(color: cs.tertiary),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              _LegendDot(color: cs.secondary, text: '解码 $avgDecodeMs ms'),
              _LegendDot(color: cs.primary, text: 'GPU $avgGpuMs ms'),
              _LegendDot(color: cs.tertiary, text: '编码 $avgEncodeMs ms'),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String text;

  const _LegendDot({required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(text, style: AppTypography.meta(tt)),
      ],
    );
  }
}

class _TimingRecordTile extends StatelessWidget {
  final SrPageTimingRecord record;

  const _TimingRecordTile({required this.record});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final isOk = record.status == 'ok';
    final statusColor = isOk
        ? AppStatusColors.success(cs)
        : (record.status == 'failed'
              ? AppStatusColors.danger(cs)
              : AppStatusColors.warning(cs));

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: AppRadius.mdR,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${record.chapterName.isEmpty ? record.comicName : record.chapterName} · 第 ${record.pageIndex + 1} 页',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                isOk ? '${record.totalMs} ms' : record.status,
                style: tt.labelMedium?.copyWith(
                  color: statusColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${record.profileName} · ${record.inputWidth}×${record.inputHeight}→${record.outputWidth}×${record.outputHeight}'
            '${record.tileSize > 0 ? ' · T${record.tileSize}' : ''}'
            '${record.cacheFormat.isNotEmpty ? ' · ${record.cacheFormat.toUpperCase()}' : ''}'
            ' · 解${record.decodeMs}/GPU${record.gpuMs}/编${record.encodeMs}ms',
            style: AppTypography.meta(tt)?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (record.error != null && record.error!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              record.error!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.meta(tt)?.copyWith(color: cs.error),
            ),
          ],
        ],
      ),
    );
  }
}
