import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_status_colors.dart';
import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';

/// 圆形阅读目标进度环（纯 [CustomPainter]）。
///
/// - 支持 `0.0..1.0+` 进度，达到或超过 100% 时平滑切换为达标色
///   （默认 [AppStatusColors.success]），超额部分叠加第二圈高亮弧；
/// - 中心文案使用等宽数字 [FontFeature.tabularFigures] 与自适应缩放，
///   在 2x 大字号下不裁切；
/// - 严格遵循 [prefersReducedMotion] / [adaptiveDuration]。
class StatsRingGauge extends StatelessWidget {
  /// 目标完成进度（`0.0` 起，允许大于 `1.0` 表达超额达成）。
  final double progress;

  /// 中心主文案（如 `25m`、`83%`、`4/4`）。
  final String centerText;

  /// 中心副文案（如 `/ 30m`、`今日目标`）。
  final String? subtitleText;

  /// 圆环整体直径。
  final double size;

  /// 圆环描边宽度。
  final double strokeWidth;

  /// 进行中弧线颜色（默认 `cs.primary`）。
  final Color? activeColor;

  /// 达标（`progress >= 1.0`）弧线颜色（默认 `AppStatusColors.success(cs)`）。
  final Color? completedColor;

  /// 底轨颜色（默认 `cs.surfaceContainerHighest`）。
  final Color? trackColor;

  /// 可选无障碍朗读说明。
  final String? semanticsLabel;

  const StatsRingGauge({
    super.key,
    required this.progress,
    required this.centerText,
    this.subtitleText,
    this.size = 88,
    this.strokeWidth = 8,
    this.activeColor,
    this.completedColor,
    this.trackColor,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final safeProgress = progress.isFinite ? math.max(0.0, progress) : 0.0;
    final completed = safeProgress >= 1.0;
    final ringColor = completed
        ? (completedColor ?? AppStatusColors.success(cs))
        : (activeColor ?? cs.primary);
    final track = trackColor ?? cs.surfaceContainerHighest;
    final innerPadding = strokeWidth + 8;

    return Semantics(
      label: semanticsLabel,
      value: subtitleText != null ? '$centerText $subtitleText' : centerText,
      child: SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0, end: safeProgress.clamp(0.0, 2.0)),
          duration: adaptiveDuration(
            context,
            const Duration(milliseconds: 520),
          ),
          curve: adaptiveCurve(context, Curves.easeOutCubic),
          builder: (context, animatedProgress, child) => Stack(
            alignment: Alignment.center,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  size: Size.square(size),
                  painter: StatsRingGaugePainter(
                    progress: animatedProgress,
                    strokeWidth: strokeWidth,
                    activeColor: ringColor,
                    overflowColor: cs.onPrimary.withValues(alpha: 0.45),
                    trackColor: track,
                  ),
                ),
              ),
              child!,
            ],
          ),
          child: Padding(
            padding: EdgeInsets.all(innerPadding),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerText,
                    maxLines: 1,
                    style: tt.titleMedium?.copyWith(
                      color: completed ? ringColor : cs.onSurface,
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (subtitleText case final sub? when sub.isNotEmpty)
                    Text(
                      sub,
                      maxLines: 1,
                      style: AppTypography.meta(tt)?.copyWith(
                        fontSize: 11,
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

@visibleForTesting
class StatsRingGaugePainter extends CustomPainter {
  final double progress;
  final double strokeWidth;
  final Color activeColor;
  final Color overflowColor;
  final Color trackColor;

  const StatsRingGaugePainter({
    required this.progress,
    required this.strokeWidth,
    required this.activeColor,
    required this.overflowColor,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final rect = Rect.fromCircle(center: center, radius: radius);
    const startAngle = -math.pi / 2;
    final firstLap = progress.clamp(0.0, 1.0);
    final activePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = activeColor;
    canvas.drawArc(
      rect,
      startAngle,
      math.pi * 2 * firstLap,
      false,
      activePaint,
    );

    // 超额达成（> 100%）时叠加一层柔和细光弧，克制呈现额外投入。
    if (progress > 1.0) {
      final overflowSweep = (progress - 1.0).clamp(0.0, 1.0) * math.pi * 2;
      final overflowPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (strokeWidth * 0.42).clamp(2.0, strokeWidth)
        ..strokeCap = StrokeCap.round
        ..color = overflowColor;
      canvas.drawArc(rect, startAngle, overflowSweep, false, overflowPaint);
    }
  }

  @override
  bool shouldRepaint(covariant StatsRingGaugePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.overflowColor != overflowColor ||
      oldDelegate.trackColor != trackColor;
}
