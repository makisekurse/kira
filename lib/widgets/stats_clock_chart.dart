import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/adaptive_motion.dart';

/// 24 小时极坐标环形阅读作息钟（纯 [CustomPainter]）。
///
/// - 将长度 24 的 [hourlySeconds]（及可选双域 [secondaryHourlySeconds]）绘制为
///   从内环向外辐射的 24 根圆顶柱，顶部 `00`、右侧 `06`、底部 `12`、左侧 `18`；
/// - 支持点按或沿钟盘拖动查看每小时累计时长，带触觉反馈与下方固定明细胶囊；
/// - 严格遵循 [prefersReducedMotion] / [adaptiveDuration]。
class StatsClockChart extends StatefulWidget {
  /// 24 小时主序列累计秒数（长度 24，下标 0 = 00:00–01:00）。
  final List<int> hourlySeconds;

  /// 可选第二序列累计秒数（双域融合时传小说 24h 秒数，叠在外段）。
  final List<int>? secondaryHourlySeconds;

  /// 主序列颜色（默认 `cs.primary`）。
  final Color? primaryColor;

  /// 次序列颜色（默认 `cs.tertiary`）。
  final Color? secondaryColor;

  /// 选中某小时后的底部详情文本生成器（默认格式化 `HH:00–HH:00 · X 分钟`）。
  final String Function(int hour, int primarySec, int secondarySec)?
  detailBuilder;

  /// 未选中小时时的提示文案。
  final String? idleHintText;

  /// 全零时的柔和占位文案。
  final String? emptyText;

  /// 受控选中小时（0..23）。
  final int? selectedHour;

  /// 选中小时变化回调。
  final ValueChanged<int?>? onHourSelected;

  /// 钟盘正方形直径。
  final double size;

  const StatsClockChart({
    super.key,
    required this.hourlySeconds,
    this.secondaryHourlySeconds,
    this.primaryColor,
    this.secondaryColor,
    this.detailBuilder,
    this.idleHintText,
    this.emptyText,
    this.selectedHour,
    this.onHourSelected,
    this.size = 208,
  });

  @override
  State<StatsClockChart> createState() => _StatsClockChartState();
}

class _StatsClockChartState extends State<StatsClockChart> {
  int? _internalHour;

  int? get _effectiveHour {
    final h = widget.selectedHour ?? _internalHour;
    if (h == null || h < 0 || h >= 24) return null;
    return h;
  }

  void _selectHour(int? next) {
    if (_effectiveHour == next) return;
    if (next != null) {
      HapticFeedback.selectionClick();
    }
    if (widget.selectedHour == null) {
      setState(() => _internalHour = next);
    }
    widget.onHourSelected?.call(next);
  }

  int? _hourFromLocalOffset(Offset pos, double diameter) {
    final center = Offset(diameter / 2, diameter / 2);
    final delta = pos - center;
    final dist = delta.distance;
    if (dist < diameter * 0.1 || dist > diameter * 0.52) return null;
    // 00 点位于正上方 (-pi/2)，顺时针递增。
    var angle = math.atan2(delta.dy, delta.dx) + math.pi / 2;
    if (angle < 0) angle += math.pi * 2;
    final hour = ((angle / (math.pi * 2)) * 24).round() % 24;
    return hour;
  }

  static List<int> _normalize24(List<int>? raw) {
    if (raw == null || raw.isEmpty) return const [];
    return List<int>.generate(
      24,
      (i) => i < raw.length && raw[i] > 0 ? raw[i] : 0,
    );
  }

  static String _defaultDetail(
    AppLocalizations l10n,
    int hour,
    int totalSeconds,
  ) {
    final start = hour.toString().padLeft(2, '0');
    final end = ((hour + 1) % 24).toString().padLeft(2, '0');
    final duration = _formatDuration(l10n, totalSeconds);
    return '$start:00–$end:00 · $duration';
  }

  static String _formatDuration(AppLocalizations l10n, int seconds) {
    if (seconds <= 0) return l10n.statsDurationMinutes(0);
    if (seconds < 60) return l10n.statsDurationLessThanMinute;
    final mins = seconds ~/ 60;
    if (mins < 60) return l10n.statsDurationMinutes(mins);
    final hours = mins ~/ 60;
    final rem = mins % 60;
    return rem == 0
        ? l10n.statsDurationHours(hours)
        : l10n.statsDurationHoursMinutes(hours, rem);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context)!;
    final textScaler = MediaQuery.textScalerOf(context);
    final primary = widget.primaryColor ?? cs.primary;
    final secondary = widget.secondaryColor ?? cs.tertiary;

    final primaryHours = _normalize24(widget.hourlySeconds);
    final secondaryHours = _normalize24(widget.secondaryHourlySeconds);
    final hasSecondary = secondaryHours.any((v) => v > 0);

    var maxTotal = 0;
    var peakHour = -1;
    for (var h = 0; h < 24; h++) {
      final p = h < primaryHours.length ? primaryHours[h] : 0;
      final s = h < secondaryHours.length ? secondaryHours[h] : 0;
      final total = p + s;
      if (total > maxTotal) {
        maxTotal = total;
        peakHour = h;
      }
    }
    final hasData = maxTotal > 0;
    final activeHour = _effectiveHour;
    final displayHour = activeHour ?? (peakHour >= 0 ? peakHour : null);

    final activePrimarySec =
        displayHour != null && displayHour < primaryHours.length
        ? primaryHours[displayHour]
        : 0;
    final activeSecondarySec =
        displayHour != null && displayHour < secondaryHours.length
        ? secondaryHours[displayHour]
        : 0;

    final captionText = activeHour != null
        ? (widget.detailBuilder?.call(
                activeHour,
                activePrimarySec,
                activeSecondarySec,
              ) ??
              _defaultDetail(
                l10n,
                activeHour,
                activePrimarySec + activeSecondarySec,
              ))
        : (hasData
              ? (widget.idleHintText ??
                    _defaultDetail(
                      l10n,
                      peakHour,
                      activePrimarySec + activeSecondarySec,
                    ))
              : widget.emptyText);

    final labelStyle =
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

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final diameter = constraints.hasBoundedWidth
                ? math.min(widget.size, constraints.maxWidth)
                : widget.size;
            return Center(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: hasData
                    ? (d) => _selectHour(
                        _hourFromLocalOffset(d.localPosition, diameter),
                      )
                    : null,
                onPanUpdate: hasData
                    ? (d) => _selectHour(
                        _hourFromLocalOffset(d.localPosition, diameter),
                      )
                    : null,
                child: SizedBox.square(
                  dimension: diameter,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: adaptiveDuration(
                      context,
                      const Duration(milliseconds: 520),
                    ),
                    curve: adaptiveCurve(context, Curves.easeOutCubic),
                    builder: (context, progress, _) => Stack(
                      alignment: Alignment.center,
                      children: [
                        RepaintBoundary(
                          child: CustomPaint(
                            size: Size.square(diameter),
                            painter: StatsClockChartPainter(
                              primaryHours: primaryHours,
                              secondaryHours: hasSecondary
                                  ? secondaryHours
                                  : const [],
                              maxTotal: maxTotal,
                              peakHour: peakHour,
                              selectedHour: activeHour,
                              primaryColor: primary,
                              secondaryColor: secondary,
                              guideColor: cs.outlineVariant.withValues(
                                alpha: 0.45,
                              ),
                              labelStyle: labelStyle,
                              textScaler: textScaler,
                              textDirection: Directionality.of(context),
                              revealProgress: progress,
                            ),
                          ),
                        ),
                        if (displayHour != null && hasData)
                          SizedBox(
                            width: diameter * 0.36,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${displayHour.toString().padLeft(2, '0')}:00',
                                    style: tt.titleSmall?.copyWith(
                                      color: activeHour != null
                                          ? primary
                                          : cs.onSurface,
                                      fontWeight: FontWeight.bold,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        if (captionText != null && captionText.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs + 2,
            ),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: AppRadius.fullR,
            ),
            child: Text(
              captionText,
              textAlign: TextAlign.center,
              style: AppTypography.meta(tt)?.copyWith(
                color: activeHour != null ? cs.onSurface : cs.onSurfaceVariant,
                fontWeight: activeHour != null ? FontWeight.w600 : null,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

@visibleForTesting
class StatsClockChartPainter extends CustomPainter {
  final List<int> primaryHours;
  final List<int> secondaryHours;
  final int maxTotal;
  final int peakHour;
  final int? selectedHour;
  final Color primaryColor;
  final Color secondaryColor;
  final Color guideColor;
  final TextStyle labelStyle;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final double revealProgress;

  const StatsClockChartPainter({
    required this.primaryHours,
    required this.secondaryHours,
    required this.maxTotal,
    required this.peakHour,
    required this.selectedHour,
    required this.primaryColor,
    required this.secondaryColor,
    required this.guideColor,
    required this.labelStyle,
    required this.textScaler,
    required this.textDirection,
    required this.revealProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final labelMargin = (textScaler.scale(11) * 1.9).clamp(18.0, 32.0);
    final outerRadius = (math.min(size.width, size.height) / 2 - labelMargin)
        .clamp(24.0, size.width / 2);
    final innerRadius = outerRadius * 0.42;
    final maxBarLen = (outerRadius - innerRadius - 4).clamp(8.0, outerRadius);

    // 1. 同心参考圆环
    final guidePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = guideColor;
    canvas.drawCircle(center, innerRadius, guidePaint);
    canvas.drawCircle(center, innerRadius + maxBarLen * 0.5, guidePaint);
    canvas.drawCircle(center, outerRadius, guidePaint);

    // 2. 四方位时刻标注（00 / 06 / 12 / 18）
    const cardinals = <(int, String)>[
      (0, '00'),
      (6, '06'),
      (12, '12'),
      (18, '18'),
    ];
    final labelR = outerRadius + labelMargin * 0.55;
    for (final (hour, text) in cardinals) {
      final angle = -math.pi / 2 + (hour / 24.0) * math.pi * 2;
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: textDirection,
        textScaler: textScaler,
      )..layout();
      final pos = Offset(
        center.dx + math.cos(angle) * labelR - tp.width / 2,
        center.dy + math.sin(angle) * labelR - tp.height / 2,
      );
      tp.paint(canvas, pos);
    }

    // 3. 24 根极坐标辐射柱
    final barStroke = (outerRadius * 0.082).clamp(3.2, 6.8);
    final tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.4
      ..color = guideColor;

    for (var h = 0; h < 24; h++) {
      final angle = -math.pi / 2 + (h / 24.0) * math.pi * 2;
      final dir = Offset(math.cos(angle), math.sin(angle));

      final pVal = h < primaryHours.length ? primaryHours[h] : 0;
      final sVal = h < secondaryHours.length ? secondaryHours[h] : 0;
      final total = pVal + sVal;

      if (selectedHour == h) {
        final highlightPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = barStroke + 4
          ..strokeCap = StrokeCap.round
          ..color = primaryColor.withValues(alpha: 0.16);
        canvas.drawLine(
          center + dir * innerRadius,
          center + dir * outerRadius,
          highlightPaint,
        );
      }

      if (total <= 0 || maxTotal <= 0) {
        canvas.drawLine(
          center + dir * (innerRadius + 1),
          center + dir * (innerRadius + 3.5),
          tickPaint,
        );
        continue;
      }

      final isFocus = selectedHour == null
          ? (h == peakHour)
          : (selectedHour == h);
      final alpha = selectedHour == null
          ? (isFocus ? 1.0 : 0.72)
          : (isFocus ? 1.0 : 0.32);

      final totalLen = ((total / maxTotal) * maxBarLen * revealProgress).clamp(
        4.0,
        maxBarLen,
      );

      if (pVal > 0 && sVal > 0) {
        final pLen = (totalLen * (pVal / total)).clamp(2.0, totalLen);
        final pPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = barStroke
          ..color = primaryColor.withValues(alpha: alpha);
        canvas.drawLine(
          center + dir * (innerRadius + 2),
          center + dir * (innerRadius + 2 + pLen),
          pPaint,
        );
        final sPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = barStroke
          ..color = secondaryColor.withValues(alpha: alpha);
        canvas.drawLine(
          center + dir * (innerRadius + 2 + pLen),
          center + dir * (innerRadius + 2 + totalLen),
          sPaint,
        );
      } else {
        final barColor = pVal > 0 ? primaryColor : secondaryColor;
        final barPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = barStroke
          ..color = barColor.withValues(alpha: alpha);
        canvas.drawLine(
          center + dir * (innerRadius + 2),
          center + dir * (innerRadius + 2 + totalLen),
          barPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant StatsClockChartPainter oldDelegate) =>
      oldDelegate.maxTotal != maxTotal ||
      oldDelegate.peakHour != peakHour ||
      oldDelegate.selectedHour != selectedHour ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor ||
      oldDelegate.guideColor != guideColor ||
      oldDelegate.revealProgress != revealProgress ||
      !listEquals(oldDelegate.primaryHours, primaryHours) ||
      !listEquals(oldDelegate.secondaryHours, secondaryHours);
}

/// 周一至周日 7 柱节律条，自动突出峰值日并支持点击查值。
class StatsWeekdayBars extends StatelessWidget {
  /// 长度 7，下标 0 = 周一 .. 6 = 周日，单位秒。
  final List<int> weekdaySeconds;

  /// 自定义星期短标签（长度 7）；缺省时使用本地化 `一..日`。
  final List<String>? weekdayLabels;

  /// 峰值或选中柱上方展示的紧凑格式化器（缺省按分钟/小时缩写）。
  final String Function(int seconds)? valueFormatter;

  /// 常规柱颜色（默认 `cs.primary`）。
  final Color? activeColor;

  /// 峰值柱高亮色（默认 `cs.primary` 全不透明，其余柱用柔化透明度）。
  final Color? peakColor;

  /// 柱区高度（不含顶部数值行与底部星期标签行）。
  final double barAreaHeight;

  /// 当前选中下标（0..6）。
  final int? selectedIndex;

  /// 点击某日柱体回调。
  final ValueChanged<int>? onDaySelected;

  const StatsWeekdayBars({
    super.key,
    required this.weekdaySeconds,
    this.weekdayLabels,
    this.valueFormatter,
    this.activeColor,
    this.peakColor,
    this.barAreaHeight = 76,
    this.selectedIndex,
    this.onDaySelected,
  });

  static String _compactSeconds(int seconds) {
    if (seconds <= 0) return '';
    if (seconds < 60) return '<1m';
    final mins = seconds ~/ 60;
    if (mins < 60) return '${mins}m';
    final h = mins / 60.0;
    return (h - h.round()).abs() < 0.05
        ? '${h.round()}h'
        : '${h.toStringAsFixed(1)}h';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context)!;
    final labels =
        weekdayLabels ??
        <String>[
          l10n.statsHeatmapWeekdayMon,
          l10n.statsBarChartWeekdayTue,
          l10n.statsHeatmapWeekdayWed,
          l10n.statsBarChartWeekdayThu,
          l10n.statsHeatmapWeekdayFri,
          l10n.statsBarChartWeekdaySat,
          l10n.statsBarChartWeekdaySun,
        ];
    final values = List<int>.generate(
      7,
      (i) => i < weekdaySeconds.length && weekdaySeconds[i] > 0
          ? weekdaySeconds[i]
          : 0,
    );
    var maxVal = 0;
    var peakIdx = -1;
    for (var i = 0; i < 7; i++) {
      if (values[i] > maxVal) {
        maxVal = values[i];
        peakIdx = i;
      }
    }
    final baseColor = activeColor ?? cs.primary;
    final highlightColor = peakColor ?? baseColor;
    final fmt = valueFormatter ?? _compactSeconds;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: adaptiveDuration(context, const Duration(milliseconds: 420)),
      curve: adaptiveCurve(context, Curves.easeOutCubic),
      builder: (context, progress, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDaySelected == null
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        onDaySelected!(i);
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 18,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            (selectedIndex == i ||
                                        (selectedIndex == null &&
                                            i == peakIdx)) &&
                                    values[i] > 0
                                ? fmt(values[i])
                                : '',
                            style: AppTypography.meta(tt)?.copyWith(
                              fontSize: 11,
                              color: highlightColor,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      SizedBox(
                        height: barAreaHeight,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: _WeekdayBarColumn(
                            ratio: maxVal > 0
                                ? (values[i] / maxVal) * progress
                                : 0,
                            maxHeight: barAreaHeight,
                            color: values[i] <= 0
                                ? cs.surfaceContainerHighest
                                : (selectedIndex == i ||
                                      (selectedIndex == null && i == peakIdx))
                                ? highlightColor
                                : baseColor.withValues(alpha: 0.45),
                            hasValue: values[i] > 0,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        labels[i],
                        maxLines: 1,
                        style: AppTypography.meta(tt)?.copyWith(
                          color:
                              (selectedIndex == i ||
                                  (selectedIndex == null && i == peakIdx))
                              ? cs.onSurface
                              : cs.onSurfaceVariant,
                          fontWeight:
                              (selectedIndex == i ||
                                  (selectedIndex == null && i == peakIdx))
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _WeekdayBarColumn extends StatelessWidget {
  final double ratio;
  final double maxHeight;
  final Color color;
  final bool hasValue;

  const _WeekdayBarColumn({
    required this.ratio,
    required this.maxHeight,
    required this.color,
    required this.hasValue,
  });

  @override
  Widget build(BuildContext context) {
    final h = hasValue ? (maxHeight * ratio).clamp(4.0, maxHeight) : 4.0;
    return Container(
      width: 18,
      height: h,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.vertical(
          top: const Radius.circular(AppRadius.sm),
          bottom: Radius.circular(hasValue ? AppRadius.xs : AppRadius.sm),
        ),
      ),
    );
  }
}
