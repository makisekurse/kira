import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';

/// 雷达图单个维度条目。
@immutable
class StatsRadarEntry {
  final String label;
  final double value;
  final String? valueText;

  const StatsRadarEntry({
    required this.label,
    required this.value,
    this.valueText,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatsRadarEntry &&
          other.label == label &&
          other.value == value &&
          other.valueText == valueText;

  @override
  int get hashCode => Object.hash(label, value, valueText);
}

/// 3–6 维题材偏好雷达图（纯 [CustomPainter]）。
///
/// - 多边形层级网格 + 半透明动态主题色填充 + 顶点描边圆点；
/// - 标签布局根据实测字号与容器边缘自动钳制、最多两行省略，
///   在 2x 大字号及窄屏下不溢出、不截断顶点；
/// - 遵守 [prefersReducedMotion] / [adaptiveDuration]，支持点击顶点下钻。
class StatsRadarChart extends StatelessWidget {
  /// 维度数据列表（推荐 3..6 项；不足 3 项或全零时呈现柔和占位）。
  final List<StatsRadarEntry> entries;

  /// 多边形填充主色（默认 `cs.primary`）。
  final Color? fillColor;

  /// 多边形轮廓与顶点主色（默认跟随 [fillColor] / `cs.primary`）。
  final Color? strokeColor;

  /// 期望画布高度（宽度自适应父级约束）。
  final double height;

  /// 同心多边形参考层数（默认 4）。
  final int levels;

  /// 当前高亮维度下标。
  final int? selectedIndex;

  /// 点击任意维度顶点或标签回调。
  final ValueChanged<int>? onVertexTap;

  /// 维度不足或数据为空时的占位文案。
  final String? emptyText;

  const StatsRadarChart({
    super.key,
    required this.entries,
    this.fillColor,
    this.strokeColor,
    this.height = 236,
    this.levels = 4,
    this.selectedIndex,
    this.onVertexTap,
    this.emptyText,
  }) : assert(levels >= 2);

  int? _hitVertex(Offset localPos, Size canvasSize, int count, double radius) {
    if (count < 3) return null;
    final center = Offset(canvasSize.width / 2, canvasSize.height / 2);
    var bestIdx = -1;
    var bestDist = double.infinity;
    final hitRadius = (radius * 0.55).clamp(28.0, 64.0);
    for (var i = 0; i < count; i++) {
      final angle = -math.pi / 2 + (i / count) * math.pi * 2;
      final vertexPos = Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      );
      final dist = (localPos - vertexPos).distance;
      if (dist < bestDist && dist <= hitRadius) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx >= 0 ? bestIdx : null;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final fill = fillColor ?? cs.primary;
    final stroke = strokeColor ?? fill;

    final items = entries.take(6).toList(growable: false);
    final maxValue = items.fold<double>(
      0,
      (prev, e) => e.value > prev ? e.value : prev,
    );
    if (items.length < 3 || maxValue <= 0) {
      return SizedBox(
        height: height * 0.55,
        child: Center(
          child: Text(
            emptyText ?? '',
            style: AppTypography.meta(tt)?.copyWith(color: cs.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final labelStyle =
        (AppTypography.meta(tt) ?? tt.labelSmall)?.copyWith(
          fontSize: 12,
          color: cs.onSurface,
        ) ??
        TextStyle(fontSize: 12, color: cs.onSurface);
    final valueStyle =
        (AppTypography.meta(tt) ?? tt.labelSmall)?.copyWith(
          fontSize: 10,
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ) ??
        TextStyle(
          fontSize: 10,
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : height;
        final canvasSize = Size(width, height);
        final vMargin = (textScaler.scale(12) * 3.0).clamp(30.0, 56.0);
        final hMargin = (textScaler.scale(12) * 4.5).clamp(48.0, width * 0.3);
        final radius = math
            .min(width / 2 - hMargin, height / 2 - vMargin)
            .clamp(34.0, height * 0.36);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onVertexTap == null
              ? null
              : (d) {
                  final idx = _hitVertex(
                    d.localPosition,
                    canvasSize,
                    items.length,
                    radius,
                  );
                  if (idx != null) {
                    HapticFeedback.selectionClick();
                    onVertexTap!(idx);
                  }
                },
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: adaptiveDuration(
              context,
              const Duration(milliseconds: 480),
            ),
            curve: adaptiveCurve(context, Curves.easeOutCubic),
            builder: (context, progress, _) => RepaintBoundary(
              child: CustomPaint(
                size: canvasSize,
                painter: StatsRadarChartPainter(
                  entries: items,
                  maxValue: maxValue,
                  levels: levels,
                  radius: radius,
                  fillColor: fill,
                  strokeColor: stroke,
                  gridColor: cs.outlineVariant.withValues(alpha: 0.45),
                  surfaceColor: cs.surfaceBright,
                  labelStyle: labelStyle,
                  valueStyle: valueStyle,
                  textScaler: textScaler,
                  textDirection: Directionality.of(context),
                  selectedIndex: selectedIndex,
                  revealProgress: progress,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

@visibleForTesting
class StatsRadarChartPainter extends CustomPainter {
  final List<StatsRadarEntry> entries;
  final double maxValue;
  final int levels;
  final double radius;
  final Color fillColor;
  final Color strokeColor;
  final Color gridColor;
  final Color surfaceColor;
  final TextStyle labelStyle;
  final TextStyle valueStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final int? selectedIndex;
  final double revealProgress;

  const StatsRadarChartPainter({
    required this.entries,
    required this.maxValue,
    required this.levels,
    required this.radius,
    required this.fillColor,
    required this.strokeColor,
    required this.gridColor,
    required this.surfaceColor,
    required this.labelStyle,
    required this.valueStyle,
    required this.textScaler,
    required this.textDirection,
    required this.selectedIndex,
    required this.revealProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = entries.length;
    if (count < 3 || maxValue <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final angles = List<double>.generate(
      count,
      (i) => -math.pi / 2 + (i / count) * math.pi * 2,
    );

    // 1. 多边形参考网格与轴线
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = gridColor;

    for (var lv = 1; lv <= levels; lv++) {
      final r = radius * (lv / levels);
      final path = Path();
      for (var i = 0; i < count; i++) {
        final pt = Offset(
          center.dx + math.cos(angles[i]) * r,
          center.dy + math.sin(angles[i]) * r,
        );
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      path.close();
      canvas.drawPath(path, gridPaint);
    }

    for (final angle in angles) {
      canvas.drawLine(
        center,
        Offset(
          center.dx + math.cos(angle) * radius,
          center.dy + math.sin(angle) * radius,
        ),
        gridPaint,
      );
    }

    // 2. 数据多边形填充与描边
    final dataPoints = <Offset>[];
    final dataPath = Path();
    for (var i = 0; i < count; i++) {
      // 保留 12% 视觉下限，避免极小占比标签在中心塌缩成针刺。
      final norm = (entries[i].value / maxValue).clamp(0.0, 1.0);
      final r = radius * (0.12 + norm * 0.88) * revealProgress;
      final pt = Offset(
        center.dx + math.cos(angles[i]) * r,
        center.dy + math.sin(angles[i]) * r,
      );
      dataPoints.add(pt);
      if (i == 0) {
        dataPath.moveTo(pt.dx, pt.dy);
      } else {
        dataPath.lineTo(pt.dx, pt.dy);
      }
    }
    dataPath.close();

    canvas.drawPath(
      dataPath,
      Paint()
        ..style = PaintingStyle.fill
        ..color = fillColor.withValues(alpha: 0.22),
    );
    canvas.drawPath(
      dataPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round
        ..color = strokeColor,
    );

    // 3. 顶点圆点
    final ringPaint = Paint()..color = surfaceColor;
    final dotPaint = Paint()..color = strokeColor;
    for (var i = 0; i < dataPoints.length; i++) {
      final isSel = selectedIndex == i;
      if (isSel) {
        canvas.drawCircle(
          dataPoints[i],
          8,
          Paint()..color = strokeColor.withValues(alpha: 0.2),
        );
      }
      canvas.drawCircle(dataPoints[i], isSel ? 4.8 : 3.8, ringPaint);
      canvas.drawCircle(dataPoints[i], isSel ? 3.2 : 2.4, dotPaint);
    }

    // 4. 防溢出标签排布
    const labelGap = 10.0;
    for (var i = 0; i < count; i++) {
      final angle = angles[i];
      final cosA = math.cos(angle);
      final sinA = math.sin(angle);
      final isSel = selectedIndex == i;
      final entry = entries[i];

      final anchor = Offset(
        center.dx + cosA * (radius + labelGap),
        center.dy + sinA * (radius + labelGap),
      );

      final isHorizontalCenter = cosA.abs() < 0.22;
      final maxLabelW = isHorizontalCenter
          ? (size.width * 0.42).clamp(64.0, 140.0)
          : (cosA > 0 ? size.width - anchor.dx - 4 : anchor.dx - 4).clamp(
              44.0,
              116.0,
            );

      final span = TextSpan(
        text: entry.label,
        style: isSel
            ? labelStyle.copyWith(
                color: strokeColor,
                fontWeight: FontWeight.w600,
              )
            : labelStyle,
        children: [
          if (entry.valueText case final vt? when vt.isNotEmpty)
            TextSpan(text: '\n$vt', style: valueStyle),
        ],
      );

      final tp = TextPainter(
        text: span,
        textAlign: isHorizontalCenter
            ? TextAlign.center
            : (cosA > 0 ? TextAlign.left : TextAlign.right),
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: maxLabelW);

      double dx;
      if (isHorizontalCenter) {
        dx = anchor.dx - tp.width / 2;
      } else if (cosA > 0) {
        dx = anchor.dx;
      } else {
        dx = anchor.dx - tp.width;
      }

      double dy;
      if (sinA < -0.6) {
        dy = anchor.dy - tp.height;
      } else if (sinA > 0.6) {
        dy = anchor.dy;
      } else {
        dy = anchor.dy - tp.height / 2;
      }

      dx = dx.clamp(2.0, math.max(2.0, size.width - tp.width - 2.0));
      dy = dy.clamp(2.0, math.max(2.0, size.height - tp.height - 2.0));
      tp.paint(canvas, Offset(dx, dy));
    }
  }

  @override
  bool shouldRepaint(covariant StatsRadarChartPainter oldDelegate) =>
      oldDelegate.maxValue != maxValue ||
      oldDelegate.levels != levels ||
      oldDelegate.radius != radius ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.revealProgress != revealProgress ||
      !listEquals(oldDelegate.entries, entries);
}
