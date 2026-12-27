import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';

/// 趋势图展示形态：平滑面积曲线或圆顶堆叠柱状图。
enum StatsTrendChartMode { areaLine, stackedBar }

/// Y 轴刻度取整策略：通用数值（1/2/5 整十倍）或分钟制时长（10/20/30/60m 等整档）。
enum StatsTrendAxisUnit { numeric, minutes }

/// 趋势图单个横轴数据点。
@immutable
class StatsTrendPoint {
  /// 稳定键（如 `yyyy-MM-dd`、`yyyy-Www`、`yyyy-MM`）。
  final String key;

  /// X 轴短标签（如 `10/4`、`一`、`10月`）。
  final String axisLabel;

  /// 选中时顶部摘要条左侧展示的完整日期/周期说明。
  final String detailLabel;

  /// 主序列数值（单域为该域数值；双域融合时代表漫画数值）。
  final double primaryValue;

  /// 次序列数值（双域融合时代表轻小说数值；单域传 0）。
  final double secondaryValue;

  /// 可选预格式化的摘要右侧文本；为空时使用 [StatsTrendChart.valueFormatter]。
  final String? detailText;

  const StatsTrendPoint({
    required this.key,
    required this.axisLabel,
    required this.detailLabel,
    required this.primaryValue,
    this.secondaryValue = 0,
    this.detailText,
  });

  double get totalValue => primaryValue + secondaryValue;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatsTrendPoint &&
          other.key == key &&
          other.axisLabel == axisLabel &&
          other.detailLabel == detailLabel &&
          other.primaryValue == primaryValue &&
          other.secondaryValue == secondaryValue &&
          other.detailText == detailText;

  @override
  int get hashCode => Object.hash(
    key,
    axisLabel,
    detailLabel,
    primaryValue,
    secondaryValue,
    detailText,
  );
}

/// 纯 [CustomPainter] 阅读趋势图（平滑面积曲线 / 单或双域堆叠柱状图）。
///
/// - 自动生成 3 条整洁取整的 Y 轴水平虚线刻度（`0 / mid / max`），杜绝
///   `73 / 37` 等杂乱刻度；
/// - 支持点按及横向拖动游标（Touch Scrubbing）+ 触觉反馈，选中详情固定显示在
///   顶部摘要条内，避免系统 Tooltip 遮挡手指；
/// - 遵守 [prefersReducedMotion] / [adaptiveDuration]，兼容 2x 字号缩放与空态。
class StatsTrendChart extends StatefulWidget {
  final List<StatsTrendPoint> points;
  final StatsTrendChartMode mode;
  final StatsTrendAxisUnit axisUnit;

  /// 顶部摘要条默认数值格式化器。
  final String Function(double value) valueFormatter;

  /// Y 轴紧凑刻度格式化器；缺省时采用紧凑数字或分钟/小时缩写。
  final String Function(double value)? axisValueFormatter;

  /// 主序列颜色（默认 `cs.primary`）。
  final Color? primaryColor;

  /// 次序列颜色（双域融合时默认 `cs.tertiary`）。
  final Color? secondaryColor;

  /// 主序列图例标签（仅在双域同时有值或显式传入时展示明细圆点）。
  final String? primaryLegend;

  /// 次序列图例标签。
  final String? secondaryLegend;

  /// 受控选中下标；传入后由外部主导，未传时组件内部维护选中态。
  final int? selectedIndex;

  /// 游标选中项变更回调（按住拖动或点按触发）。
  final ValueChanged<int?>? onSelectedIndexChanged;

  /// 是否在图表上方展示固定摘要条。
  final bool showHeaderSummary;

  /// 未选中任何点时摘要条的提示文案。
  final String? idleSummaryText;

  /// 数据全空或全零时的柔和提示文案。
  final String? emptyText;

  /// 绘图区高度（不含顶部摘要条）。
  final double height;

  const StatsTrendChart({
    super.key,
    required this.points,
    required this.valueFormatter,
    this.mode = StatsTrendChartMode.areaLine,
    this.axisUnit = StatsTrendAxisUnit.numeric,
    this.axisValueFormatter,
    this.primaryColor,
    this.secondaryColor,
    this.primaryLegend,
    this.secondaryLegend,
    this.selectedIndex,
    this.onSelectedIndexChanged,
    this.showHeaderSummary = true,
    this.idleSummaryText,
    this.emptyText,
    this.height = 168,
  });

  /// 根据原始最大值计算整洁取整的 Y 轴顶值（保证 `max / 2` 同样整齐）。
  @visibleForTesting
  static double computeNiceMax(
    double rawMax, {
    StatsTrendAxisUnit axisUnit = StatsTrendAxisUnit.numeric,
  }) {
    if (!rawMax.isFinite || rawMax <= 0) {
      return axisUnit == StatsTrendAxisUnit.minutes ? 30.0 : 10.0;
    }
    if (axisUnit == StatsTrendAxisUnit.minutes) {
      const minuteSteps = <double>[
        10,
        20,
        30,
        60,
        90,
        120,
        180,
        240,
        300,
        360,
        480,
        600,
        720,
        960,
        1200,
        1440,
      ];
      for (final step in minuteSteps) {
        if (rawMax <= step) return step;
      }
      return (rawMax / 240).ceil() * 240.0;
    }

    // 令 niceMax = halfStep * 2，其中 halfStep 取 {1, 2, 2.5, 5} × 10^k。
    final targetHalf = rawMax / 2.0;
    final exp = (math.log(targetHalf) / math.ln10).floor();
    final magnitude = math.pow(10, exp).toDouble();
    final normalized = targetHalf / magnitude;
    final double niceHalf;
    if (normalized <= 1.0) {
      niceHalf = 1.0 * magnitude;
    } else if (normalized <= 2.0) {
      niceHalf = 2.0 * magnitude;
    } else if (normalized <= 2.5 && magnitude >= 10) {
      niceHalf = 2.5 * magnitude;
    } else if (normalized <= 5.0) {
      niceHalf = 5.0 * magnitude;
    } else {
      niceHalf = 10.0 * magnitude;
    }
    final result = niceHalf * 2.0;
    return result < 2.0 ? 2.0 : result;
  }

  static String defaultAxisLabel(
    double value, {
    required StatsTrendAxisUnit axisUnit,
  }) {
    if (value <= 0) return '0';
    if (axisUnit == StatsTrendAxisUnit.minutes) {
      if (value < 60) return '${value.round()}m';
      final hours = value / 60.0;
      if ((hours - hours.round()).abs() < 0.05) {
        return '${hours.round()}h';
      }
      return '${hours.toStringAsFixed(1)}h';
    }
    if (value >= 10000) {
      final wan = value / 10000.0;
      return (wan - wan.round()).abs() < 0.05
          ? '${wan.round()}w'
          : '${wan.toStringAsFixed(1)}w';
    }
    if (value >= 1000) {
      final k = value / 1000.0;
      return (k - k.round()).abs() < 0.05
          ? '${k.round()}k'
          : '${k.toStringAsFixed(1)}k';
    }
    return '${value.round()}';
  }

  @override
  State<StatsTrendChart> createState() => _StatsTrendChartState();
}

class _StatsTrendChartState extends State<StatsTrendChart> {
  int? _internalSelectedIndex;

  int? get _effectiveSelectedIndex {
    final idx = widget.selectedIndex ?? _internalSelectedIndex;
    if (idx == null || idx < 0 || idx >= widget.points.length) return null;
    return idx;
  }

  @override
  void didUpdateWidget(covariant StatsTrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_internalSelectedIndex != null &&
        _internalSelectedIndex! >= widget.points.length) {
      _internalSelectedIndex = null;
    }
  }

  void _selectIndex(int? next) {
    final current = _effectiveSelectedIndex;
    if (current == next) return;
    if (next != null) {
      HapticFeedback.selectionClick();
    }
    if (widget.selectedIndex == null) {
      setState(() => _internalSelectedIndex = next);
    }
    widget.onSelectedIndexChanged?.call(next);
  }

  int? _hitIndex(double dx, double plotLeft, double plotWidth) {
    final count = widget.points.length;
    if (count == 0 || plotWidth <= 0) return null;
    if (count == 1) return 0;
    final clamped = (dx - plotLeft).clamp(0.0, plotWidth);
    if (widget.mode == StatsTrendChartMode.stackedBar) {
      final slot = plotWidth / count;
      return (clamped / slot).floor().clamp(0, count - 1);
    }
    final step = plotWidth / (count - 1);
    return (clamped / step).round().clamp(0, count - 1);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final primary = widget.primaryColor ?? cs.primary;
    final secondary = widget.secondaryColor ?? cs.tertiary;
    final points = widget.points;

    var rawMax = 0.0;
    var hasSecondary = false;
    for (final p in points) {
      if (p.totalValue > rawMax) rawMax = p.totalValue;
      if (p.secondaryValue > 0) hasSecondary = true;
    }
    final hasData = points.isNotEmpty && rawMax > 0;
    final niceMax = StatsTrendChart.computeNiceMax(
      rawMax,
      axisUnit: widget.axisUnit,
    );
    final midVal = niceMax / 2.0;

    final axisFmt =
        widget.axisValueFormatter ??
        (v) => StatsTrendChart.defaultAxisLabel(v, axisUnit: widget.axisUnit);
    final yTickLabels = <String>[axisFmt(niceMax), axisFmt(midVal), '0'];
    final tickStyle =
        (AppTypography.meta(tt) ?? tt.labelSmall)?.copyWith(
          fontSize: 11,
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ) ??
        TextStyle(
          fontSize: 11,
          color: cs.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        );

    // 动态测量 Y 轴宽度与 X 轴高度，兼容 2x 大字号不截断、不溢出。
    double maxYWidth = 24;
    for (final label in yTickLabels) {
      final tp = TextPainter(
        text: TextSpan(text: label, style: tickStyle),
        textDirection: Directionality.of(context),
        textScaler: textScaler,
      )..layout();
      if (tp.width > maxYWidth) maxYWidth = tp.width;
    }
    final yAxisWidth = maxYWidth + AppSpacing.sm;
    final xAxisHeight = (textScaler.scale(11) * 1.45 + AppSpacing.xs).clamp(
      20.0,
      44.0,
    );
    final topPad = (textScaler.scale(11) * 0.7).clamp(8.0, 18.0);
    const rightPad = 8.0;

    final selectedIdx = _effectiveSelectedIndex;
    final selectedPoint = selectedIdx != null ? points[selectedIdx] : null;
    final animDuration = adaptiveDuration(
      context,
      const Duration(milliseconds: 420),
    );
    final animCurve = adaptiveCurve(context, Curves.easeOutCubic);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.showHeaderSummary) ...[
          _TrendSummaryBar(
            point: selectedPoint,
            valueFormatter: widget.valueFormatter,
            primaryColor: primary,
            secondaryColor: secondary,
            showBreakdown: hasSecondary,
            primaryLegend: widget.primaryLegend,
            secondaryLegend: widget.secondaryLegend,
            idleText: widget.idleSummaryText,
            hasData: hasData,
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final totalWidth = constraints.maxWidth;
            final plotLeft = yAxisWidth;
            final plotWidth = (totalWidth - plotLeft - rightPad).clamp(
              0.0,
              totalWidth,
            );
            return SizedBox(
              height: widget.height,
              child: Stack(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: hasData
                        ? (d) => _selectIndex(
                            _hitIndex(d.localPosition.dx, plotLeft, plotWidth),
                          )
                        : null,
                    onHorizontalDragStart: hasData
                        ? (d) => _selectIndex(
                            _hitIndex(d.localPosition.dx, plotLeft, plotWidth),
                          )
                        : null,
                    onHorizontalDragUpdate: hasData
                        ? (d) => _selectIndex(
                            _hitIndex(d.localPosition.dx, plotLeft, plotWidth),
                          )
                        : null,
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(
                        '${widget.mode.name}-${points.length}-${niceMax.round()}',
                      ),
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: animDuration,
                      curve: animCurve,
                      builder: (context, progress, _) => RepaintBoundary(
                        child: CustomPaint(
                          size: Size(totalWidth, widget.height),
                          painter: StatsTrendChartPainter(
                            points: points,
                            mode: widget.mode,
                            niceMax: niceMax,
                            yTickLabels: yTickLabels,
                            tickStyle: tickStyle,
                            textScaler: textScaler,
                            textDirection: Directionality.of(context),
                            primaryColor: primary,
                            secondaryColor: secondary,
                            gridColor: cs.outlineVariant.withValues(
                              alpha: 0.45,
                            ),
                            surfaceColor: cs.surfaceBright,
                            selectedIndex: selectedIdx,
                            plotLeft: plotLeft,
                            topPad: topPad,
                            rightPad: rightPad,
                            xAxisHeight: xAxisHeight,
                            revealProgress: progress,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!hasData && widget.emptyText != null)
                    Positioned.fill(
                      left: plotLeft,
                      bottom: xAxisHeight,
                      child: Center(
                        child: Text(
                          widget.emptyText!,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurfaceVariant),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _TrendSummaryBar extends StatelessWidget {
  final StatsTrendPoint? point;
  final String Function(double) valueFormatter;
  final Color primaryColor;
  final Color secondaryColor;
  final bool showBreakdown;
  final String? primaryLegend;
  final String? secondaryLegend;
  final String? idleText;
  final bool hasData;

  const _TrendSummaryBar({
    required this.point,
    required this.valueFormatter,
    required this.primaryColor,
    required this.secondaryColor,
    required this.showBreakdown,
    required this.primaryLegend,
    required this.secondaryLegend,
    required this.idleText,
    required this.hasData,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final metaStyle = AppTypography.meta(
      tt,
    )?.copyWith(color: cs.onSurfaceVariant);

    if (point case final p?) {
      final primaryLabel = p.detailText ?? valueFormatter(p.totalValue);
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
          borderRadius: AppRadius.smR,
        ),
        child: Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(p.detailLabel, style: metaStyle),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  primaryLabel,
                  style: tt.labelLarge?.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (showBreakdown &&
                    (p.primaryValue > 0 || p.secondaryValue > 0)) ...[
                  if (p.primaryValue > 0)
                    _MiniLegendChip(
                      color: primaryColor,
                      text: primaryLegend != null
                          ? '$primaryLegend ${valueFormatter(p.primaryValue)}'
                          : valueFormatter(p.primaryValue),
                    ),
                  if (p.secondaryValue > 0)
                    _MiniLegendChip(
                      color: secondaryColor,
                      text: secondaryLegend != null
                          ? '$secondaryLegend ${valueFormatter(p.secondaryValue)}'
                          : valueFormatter(p.secondaryValue),
                    ),
                ],
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Wrap(
        spacing: AppSpacing.md,
        runSpacing: AppSpacing.xs,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (idleText != null && hasData)
            Text(idleText!, style: metaStyle)
          else
            const SizedBox.shrink(),
          if (showBreakdown &&
              (primaryLegend != null || secondaryLegend != null))
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.xs,
              children: [
                if (primaryLegend != null)
                  _MiniLegendChip(color: primaryColor, text: primaryLegend!),
                if (secondaryLegend != null)
                  _MiniLegendChip(
                    color: secondaryColor,
                    text: secondaryLegend!,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _MiniLegendChip extends StatelessWidget {
  final Color color;
  final String text;

  const _MiniLegendChip({required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          text,
          style: AppTypography.meta(tt)?.copyWith(
            color: cs.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

@visibleForTesting
class StatsTrendChartPainter extends CustomPainter {
  final List<StatsTrendPoint> points;
  final StatsTrendChartMode mode;
  final double niceMax;
  final List<String> yTickLabels;
  final TextStyle tickStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final Color primaryColor;
  final Color secondaryColor;
  final Color gridColor;
  final Color surfaceColor;
  final int? selectedIndex;
  final double plotLeft;
  final double topPad;
  final double rightPad;
  final double xAxisHeight;
  final double revealProgress;

  const StatsTrendChartPainter({
    required this.points,
    required this.mode,
    required this.niceMax,
    required this.yTickLabels,
    required this.tickStyle,
    required this.textScaler,
    required this.textDirection,
    required this.primaryColor,
    required this.secondaryColor,
    required this.gridColor,
    required this.surfaceColor,
    required this.selectedIndex,
    required this.plotLeft,
    required this.topPad,
    required this.rightPad,
    required this.xAxisHeight,
    required this.revealProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final plotRight = size.width - rightPad;
    final plotWidth = (plotRight - plotLeft).clamp(0.0, size.width);
    final plotBottom = (size.height - xAxisHeight).clamp(topPad, size.height);
    final plotHeight = (plotBottom - topPad).clamp(0.0, size.height);
    if (plotWidth <= 0 || plotHeight <= 0) return;

    // 1. 水平虚线网格与 Y 轴刻度（顶 / 中 / 0）
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    final yPositions = <double>[topPad, topPad + plotHeight / 2, plotBottom];
    for (var i = 0; i < yPositions.length; i++) {
      final y = yPositions[i];
      if (i == 2) {
        canvas.drawLine(Offset(plotLeft, y), Offset(plotRight, y), gridPaint);
      } else {
        _drawDashedLine(
          canvas,
          Offset(plotLeft, y),
          Offset(plotRight, y),
          gridPaint,
        );
      }
      if (i < yTickLabels.length) {
        final tp = TextPainter(
          text: TextSpan(text: yTickLabels[i], style: tickStyle),
          textDirection: textDirection,
          textScaler: textScaler,
        )..layout();
        tp.paint(
          canvas,
          Offset(
            (plotLeft - AppSpacing.sm - tp.width).clamp(0.0, plotLeft),
            y - tp.height / 2,
          ),
        );
      }
    }

    if (points.isEmpty) return;

    // 2. X 轴标签（根据实测宽度自动抽稀，杜绝重叠）
    final xCenters = _computeXCenters(plotLeft, plotWidth);
    _paintXAxisLabels(canvas, xCenters, plotLeft, plotRight, plotBottom);

    // 3. 数据系列绘制
    final hasAnyData = points.any((p) => p.totalValue > 0);
    if (!hasAnyData) return;

    if (mode == StatsTrendChartMode.stackedBar) {
      _paintStackedBars(canvas, plotLeft, plotWidth, plotBottom, plotHeight);
    } else {
      _paintAreaLines(canvas, xCenters, plotBottom, plotHeight);
    }

    // 4. 选中游标线与高亮点
    if (selectedIndex case final idx? when idx >= 0 && idx < points.length) {
      final cx = xCenters[idx];
      final scrubberPaint = Paint()
        ..color = primaryColor.withValues(alpha: 0.55)
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      _drawDashedLine(
        canvas,
        Offset(cx, topPad),
        Offset(cx, plotBottom),
        scrubberPaint,
        dash: 3,
        gap: 3,
      );
      if (mode == StatsTrendChartMode.areaLine) {
        final ratio = (points[idx].totalValue / niceMax).clamp(0.0, 1.0);
        final cy = plotBottom - plotHeight * ratio * revealProgress;
        canvas.drawCircle(
          Offset(cx, cy),
          8,
          Paint()..color = primaryColor.withValues(alpha: 0.2),
        );
        canvas.drawCircle(Offset(cx, cy), 4.5, Paint()..color = surfaceColor);
        canvas.drawCircle(Offset(cx, cy), 3.0, Paint()..color = primaryColor);
      }
    }
  }

  List<double> _computeXCenters(double plotLeft, double plotWidth) {
    final count = points.length;
    if (count == 1) return [plotLeft + plotWidth / 2];
    if (mode == StatsTrendChartMode.stackedBar) {
      final slot = plotWidth / count;
      return List<double>.generate(count, (i) => plotLeft + slot * (i + 0.5));
    }
    final step = plotWidth / (count - 1);
    return List<double>.generate(count, (i) => plotLeft + step * i);
  }

  void _paintXAxisLabels(
    Canvas canvas,
    List<double> xCenters,
    double plotLeft,
    double plotRight,
    double plotBottom,
  ) {
    final count = points.length;
    if (count == 0) return;

    double maxLabelW = 16;
    for (final p in points) {
      if (p.axisLabel.isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(text: p.axisLabel, style: tickStyle),
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      if (tp.width > maxLabelW) maxLabelW = tp.width;
    }
    final minSpacing = maxLabelW + AppSpacing.xs;
    final slotWidth = count > 1
        ? (plotRight - plotLeft) / (count - 1)
        : (plotRight - plotLeft);
    final step = slotWidth <= 0
        ? count
        : (minSpacing / slotWidth).ceil().clamp(1, count);

    double? lastRight;
    for (var i = 0; i < count; i += step) {
      final label = points[i].axisLabel;
      if (label.isEmpty) continue;
      final isSelected = selectedIndex == i;
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: isSelected
              ? tickStyle.copyWith(
                  color: primaryColor,
                  fontWeight: FontWeight.w600,
                )
              : tickStyle,
        ),
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      final x = (xCenters[i] - tp.width / 2).clamp(
        plotLeft,
        (plotRight - tp.width).clamp(plotLeft, plotRight),
      );
      if (lastRight != null && x < lastRight + 4) continue;
      tp.paint(canvas, Offset(x, plotBottom + AppSpacing.xs));
      lastRight = x + tp.width;
    }
  }

  void _paintStackedBars(
    Canvas canvas,
    double plotLeft,
    double plotWidth,
    double plotBottom,
    double plotHeight,
  ) {
    final count = points.length;
    final slot = plotWidth / count;
    final gap = (slot * 0.28).clamp(2.0, 10.0);
    final barW = (slot - gap).clamp(2.5, 24.0);
    final corner = Radius.circular((barW / 2).clamp(2.0, 6.0));
    final paint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < count; i++) {
      final p = points[i];
      final total = p.totalValue;
      if (total <= 0) continue;
      final dimmed = selectedIndex != null && selectedIndex != i;
      final alphaMul = dimmed ? 0.35 : 1.0;

      final left = plotLeft + slot * i + (slot - barW) / 2;
      final totalH =
          ((total / niceMax).clamp(0.0, 1.0) * plotHeight * revealProgress)
              .clamp(2.5, plotHeight);

      final hasPrimary = p.primaryValue > 0;
      final hasSecondary = p.secondaryValue > 0;

      if (hasPrimary && hasSecondary) {
        final primaryRatio = p.primaryValue / total;
        final segGap = totalH > 8 ? 1.5 : 0.0;
        final usableH = (totalH - segGap).clamp(2.0, plotHeight);
        final primaryH = (usableH * primaryRatio).clamp(1.5, usableH);
        final secondaryH = (usableH - primaryH).clamp(1.5, usableH);

        paint.color = primaryColor.withValues(alpha: alphaMul);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(left, plotBottom - primaryH, barW, primaryH),
            topLeft: const Radius.circular(2),
            topRight: const Radius.circular(2),
          ),
          paint,
        );
        paint.color = secondaryColor.withValues(alpha: alphaMul);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(
              left,
              plotBottom - primaryH - segGap - secondaryH,
              barW,
              secondaryH,
            ),
            topLeft: corner,
            topRight: corner,
          ),
          paint,
        );
      } else {
        paint.color = (hasPrimary ? primaryColor : secondaryColor).withValues(
          alpha: alphaMul,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(left, plotBottom - totalH, barW, totalH),
            topLeft: corner,
            topRight: corner,
          ),
          paint,
        );
      }
    }
  }

  void _paintAreaLines(
    Canvas canvas,
    List<double> xCenters,
    double plotBottom,
    double plotHeight,
  ) {
    final totalOffsets = <Offset>[];
    final hasSecondary = points.any((p) => p.secondaryValue > 0);
    final secondaryOffsets = <Offset>[];

    for (var i = 0; i < points.length; i++) {
      final totalRatio = (points[i].totalValue / niceMax).clamp(0.0, 1.0);
      totalOffsets.add(
        Offset(
          xCenters[i],
          plotBottom - plotHeight * totalRatio * revealProgress,
        ),
      );
      if (hasSecondary) {
        final secRatio = (points[i].secondaryValue / niceMax).clamp(0.0, 1.0);
        secondaryOffsets.add(
          Offset(
            xCenters[i],
            plotBottom - plotHeight * secRatio * revealProgress,
          ),
        );
      }
    }

    _drawSmoothSeries(
      canvas,
      offsets: totalOffsets,
      color: primaryColor,
      plotBottom: plotBottom,
      fillTopAlpha: 0.26,
      strokeWidth: 2.4,
      drawDots: points.length <= 16,
    );

    if (hasSecondary) {
      _drawSmoothSeries(
        canvas,
        offsets: secondaryOffsets,
        color: secondaryColor,
        plotBottom: plotBottom,
        fillTopAlpha: 0.16,
        strokeWidth: 1.8,
        drawDots: false,
      );
    }
  }

  void _drawSmoothSeries(
    Canvas canvas, {
    required List<Offset> offsets,
    required Color color,
    required double plotBottom,
    required double fillTopAlpha,
    required double strokeWidth,
    required bool drawDots,
  }) {
    if (offsets.isEmpty) return;
    if (offsets.length == 1) {
      canvas.drawCircle(offsets.first, 4, Paint()..color = color);
      return;
    }

    final linePath = _buildMonotonePath(offsets);
    final fillPath = Path.from(linePath)
      ..lineTo(offsets.last.dx, plotBottom)
      ..lineTo(offsets.first.dx, plotBottom)
      ..close();

    final fillRect = Rect.fromLTRB(
      offsets.first.dx,
      topPad,
      offsets.last.dx,
      plotBottom,
    );
    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withValues(alpha: fillTopAlpha),
          color.withValues(alpha: 0.01),
        ],
      ).createShader(fillRect);
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    canvas.drawPath(linePath, strokePaint);

    if (drawDots) {
      final ringPaint = Paint()..color = surfaceColor;
      final dotPaint = Paint()..color = color;
      for (var i = 0; i < offsets.length; i++) {
        if (points[i].totalValue <= 0) continue;
        canvas.drawCircle(offsets[i], 3.4, ringPaint);
        canvas.drawCircle(offsets[i], 2.2, dotPaint);
      }
    }
  }

  /// Fritsch-Carlson 单调三次贝塞尔路径：平滑且绝不在零值处向下过冲。
  Path _buildMonotonePath(List<Offset> pts) {
    final n = pts.length;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    if (n == 2) {
      path.lineTo(pts.last.dx, pts.last.dy);
      return path;
    }

    final dx = List<double>.filled(n - 1, 0);
    final dy = List<double>.filled(n - 1, 0);
    final slope = List<double>.filled(n - 1, 0);
    for (var i = 0; i < n - 1; i++) {
      dx[i] = pts[i + 1].dx - pts[i].dx;
      dy[i] = pts[i + 1].dy - pts[i].dy;
      slope[i] = dx[i] == 0 ? 0 : dy[i] / dx[i];
    }

    final tangent = List<double>.filled(n, 0);
    tangent[0] = slope[0];
    tangent[n - 1] = slope[n - 2];
    for (var i = 1; i < n - 1; i++) {
      if (slope[i - 1] * slope[i] <= 0) {
        tangent[i] = 0;
      } else {
        tangent[i] = (slope[i - 1] + slope[i]) / 2;
      }
    }

    for (var i = 0; i < n - 1; i++) {
      if (slope[i] == 0) {
        tangent[i] = 0;
        tangent[i + 1] = 0;
      } else {
        final a = tangent[i] / slope[i];
        final b = tangent[i + 1] / slope[i];
        final mag = a * a + b * b;
        if (mag > 9) {
          final tau = 3 / math.sqrt(mag);
          tangent[i] = tau * a * slope[i];
          tangent[i + 1] = tau * b * slope[i];
        }
      }
    }

    for (var i = 0; i < n - 1; i++) {
      final h = dx[i] / 3;
      path.cubicTo(
        pts[i].dx + h,
        pts[i].dy + h * tangent[i],
        pts[i + 1].dx - h,
        pts[i + 1].dy - h * tangent[i + 1],
        pts[i + 1].dx,
        pts[i + 1].dy,
      );
    }
    return path;
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    double dash = 4,
    double gap = 4,
  }) {
    final total = (end - start).distance;
    if (total <= 0) return;
    final dir = (end - start) / total;
    var cursor = 0.0;
    while (cursor < total) {
      final next = math.min(cursor + dash, total);
      canvas.drawLine(start + dir * cursor, start + dir * next, paint);
      cursor += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant StatsTrendChartPainter oldDelegate) =>
      oldDelegate.mode != mode ||
      oldDelegate.niceMax != niceMax ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.revealProgress != revealProgress ||
      oldDelegate.plotLeft != plotLeft ||
      !listEquals(oldDelegate.points, points);
}
