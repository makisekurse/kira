import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_spacing.dart';

/// 单个热力图格子的绘制与提示快照（供渲染层与测试共用）。
@visibleForTesting
class HeatmapCellInfo {
  final int week;
  final int row;
  final Color color;
  final bool isFuture;
  final String? _dateKey;
  final int _count;
  final String Function(int)? _labelFormatter;

  const HeatmapCellInfo({
    required this.week,
    required this.row,
    required this.color,
    required this.isFuture,
    String? dateKey,
    int count = 0,
    String Function(int)? labelFormatter,
  }) : _dateKey = dateKey,
       _count = count,
       _labelFormatter = labelFormatter;

  String? get tooltipMessage {
    final key = _dateKey;
    final fmt = _labelFormatter;
    if (key == null || fmt == null) return null;
    return '$key · ${fmt(_count)}';
  }
}

/// GitHub 风格的阅读活跃度热力图。
///
/// 显示最近 [weeks] 周（默认 53）× 7 天的网格，每格颜色深浅对应当日阅读
/// 页数。颜色用 [ColorScheme.primary] 的不同透明度分 5 级，跟随主题色。
/// 左侧星期标签（一/三/五），顶部月份标签。网格由单层 [CustomPaint] 绘制，
/// 单击单元格按坐标 O(1) 命中并按需弹出单个 [Tooltip] 气泡显示当日详情，
/// 避免一次性挂载数百个 [Tooltip] StatefulWidget 导致首帧卡顿。
///
/// 打开时默认滚动到最右（最近的日期），让用户立刻看到今天而非一年前。
///
/// 纯 widget 手写，零新依赖。
class HeatmapGrid extends StatefulWidget {
  /// 按 yyyy-MM-dd 索引的每日阅读量。
  final Map<String, int> dailyCounts;

  /// 阅读量格式化，默认使用漫画页数。
  final String Function(int)? countLabel;

  /// 四级深浅颜色的三个上界，默认对应漫画页数。
  final List<int> thresholds;

  /// 显示的周数。默认 53（约一年）。
  final int weeks;

  /// 终止日期（含）。默认今天。
  final DateTime? end;

  /// 格子圆角。
  final double cellRadius;

  /// 格子大小。
  final double cellSize;

  /// 格子间距。
  final double cellGap;

  /// 空格子的底色。
  final Color? emptyColor;

  const HeatmapGrid({
    super.key,
    required this.dailyCounts,
    this.countLabel,
    this.thresholds = const [50, 150, 300],
    this.weeks = 53,
    this.end,
    this.cellRadius = 2,
    this.cellSize = 12,
    this.cellGap = 3,
    this.emptyColor,
  }) : assert(thresholds.length == 3);

  @override
  State<HeatmapGrid> createState() => _HeatmapGridState();
}

class _HeatmapGridState extends State<HeatmapGrid> {
  final _scrollController = ScrollController();
  final _tooltipKey = GlobalKey<TooltipState>();
  int _scrollRetries = 0;

  int? _activeWeek;
  int? _activeRow;
  String? _activeMessage;

  @override
  void initState() {
    super.initState();
    // 默认滚动到最右（最近日期），打开即看到今天而非一年前。
    // 水平 SingleChildScrollView 在 sliver 内，attach 可能在首帧后才完成，
    // 因此轮询等待 hasClients 再跳转（最多重试几帧，防无限循环）。
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
  }

  void _scrollToEnd() {
    if (!mounted) return;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      return;
    }
    if (_scrollRetries++ < 10) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _handleGridTap(
    Offset localPosition, {
    required DateTime startSunday,
    required DateTime endDate,
    required int weeks,
    required double cellSize,
    required double cellGap,
    required AppLocalizations l10n,
  }) {
    final stride = cellSize + cellGap;
    final week = (localPosition.dx / stride).floor();
    final row = (localPosition.dy / stride).floor();
    if (week < 0 || week >= weeks || row < 0 || row >= 7) return;
    final offsetInCellX = localPosition.dx - week * stride;
    final offsetInCellY = localPosition.dy - row * stride;
    if (offsetInCellX > cellSize || offsetInCellY > cellSize) return;

    final date = startSunday.add(Duration(days: week * 7 + row));
    if (date.isAfter(endDate)) return;
    final key = _dayKey(date);
    final count = widget.dailyCounts[key] ?? 0;
    final label = (widget.countLabel ?? l10n.statsPagesOnDate)(count);
    final message = '$key · $label';
    setState(() {
      _activeWeek = week;
      _activeRow = row;
      _activeMessage = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tooltipKey.currentState?.ensureTooltipVisible();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context)!;
    final t0 = widget.thresholds[0];
    final t1 = widget.thresholds[1];
    final t2 = widget.thresholds[2];
    assert(t0 > 0);
    assert(t0 < t1);
    assert(t1 < t2);
    final weeks = widget.weeks;
    final labelSize = MediaQuery.textScalerOf(
      context,
    ).scale(tt.labelSmall?.fontSize ?? 11);
    final cellSize = widget.cellSize.clamp(labelSize, double.infinity);
    final cellGap = widget.cellGap;
    final cellRadius = widget.cellRadius;
    final stride = cellSize + cellGap;

    // 计算网格起止：end 当周的周日为最后一列（单次计算，避免 371 次重复构造 DateTime）。
    final today = widget.end ?? DateTime.now();
    final endDate = DateTime(today.year, today.month, today.day);
    final endSunday = _floorToSunday(endDate);
    final startSunday = endSunday.subtract(Duration(days: 7 * (weeks - 1)));

    // 预计算 5 级色板与未来格颜色，避免每格重复查 Theme.of(context) 与 withValues。
    final cellEmpty = widget.emptyColor ?? cs.surfaceContainerHighest;
    final cellFuture = cs.surfaceContainerLow;
    final primary = cs.primary;
    final levelColors = <Color>[
      cellEmpty,
      primary.withValues(alpha: 0.35),
      primary.withValues(alpha: 0.55),
      primary.withValues(alpha: 0.75),
      primary,
    ];

    final monthLabels = <_MonthLabel>[];
    final cells = <HeatmapCellInfo>[];
    final counts = widget.dailyCounts;
    final labelFormatter = widget.countLabel ?? l10n.statsPagesOnDate;
    final totalCells = weeks * 7;

    var prevColMonth = startSunday.subtract(const Duration(days: 7)).month;
    for (var idx = 0; idx < totalCells; idx++) {
      final w = idx ~/ 7;
      final r = idx % 7;
      final date = startSunday.add(Duration(days: idx));
      if (r == 0) {
        if (date.month != prevColMonth) {
          monthLabels.add(_MonthLabel(weekIndex: w, month: date.month));
        }
        prevColMonth = date.month;
      }
      if (date.isAfter(endDate)) {
        cells.add(
          HeatmapCellInfo(week: w, row: r, color: cellFuture, isFuture: true),
        );
        continue;
      }
      final key = _dayKey(date);
      final count = counts[key] ?? 0;
      final level = count <= 0
          ? 0
          : count <= t0
          ? 1
          : count <= t1
          ? 2
          : count <= t2
          ? 3
          : 4;
      cells.add(
        HeatmapCellInfo(
          week: w,
          row: r,
          color: levelColors[level],
          isFuture: false,
          dateKey: key,
          count: count,
          labelFormatter: labelFormatter,
        ),
      );
    }

    // 星期标签行（一/三/五 对应 row 1/3/5，row 0=周日）。
    final weekdayLabels = <String>[
      l10n.statsHeatmapWeekdayMon,
      l10n.statsHeatmapWeekdayWed,
      l10n.statsHeatmapWeekdayFri,
    ];

    // 固定格子尺寸，清晰可读；窄屏横向滚动（与 GitHub 移动端一致）。
    final labelWidth = (labelSize + AppSpacing.xs).clamp(20.0, double.infinity);
    final gridWidth = stride * weeks - cellGap;
    final gridHeight = stride * 7 - cellGap;

    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: gridWidth + labelWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 月份标签行
            SizedBox(
              height: (labelSize * 1.5).clamp(16.0, double.infinity),
              child: Padding(
                padding: EdgeInsets.only(left: labelWidth),
                child: Stack(
                  children: [
                    for (final m in monthLabels)
                      Positioned(
                        left: m.weekIndex * stride,
                        child: Text(
                          '${m.month}',
                          style: tt.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 星期标签列
                SizedBox(
                  width: labelWidth,
                  height: gridHeight,
                  child: Stack(
                    children: [
                      for (var i = 0; i < weekdayLabels.length; i++)
                        Positioned(
                          top: (i * 2 + 1) * stride - 2,
                          left: 0,
                          child: Text(
                            weekdayLabels[i],
                            style: tt.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // 网格：单层 CustomPaint + 按需触发的单个 Tooltip
                SizedBox(
                  width: gridWidth,
                  height: gridHeight,
                  child: Stack(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (details) => _handleGridTap(
                          details.localPosition,
                          startSunday: startSunday,
                          endDate: endDate,
                          weeks: weeks,
                          cellSize: cellSize,
                          cellGap: cellGap,
                          l10n: l10n,
                        ),
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: Size(gridWidth, gridHeight),
                            painter: HeatmapCellsPainter(
                              cells: cells,
                              cellSize: cellSize,
                              cellGap: cellGap,
                              cellRadius: cellRadius,
                            ),
                          ),
                        ),
                      ),
                      if (_activeWeek != null &&
                          _activeRow != null &&
                          _activeMessage != null)
                        Positioned(
                          left: _activeWeek! * stride,
                          top: _activeRow! * stride,
                          child: IgnorePointer(
                            child: Tooltip(
                              key: _tooltipKey,
                              message: _activeMessage!,
                              triggerMode: TooltipTriggerMode.manual,
                              child: SizedBox(
                                width: cellSize,
                                height: cellSize,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static DateTime _floorToSunday(DateTime d) =>
      d.subtract(Duration(days: d.weekday % 7));

  static String _dayKey(DateTime t) {
    final y = t.year;
    final m = t.month;
    final d = t.day;
    final mStr = m < 10 ? '0$m' : '$m';
    final dStr = d < 10 ? '0$d' : '$d';
    return '$y-$mStr-$dStr';
  }
}

/// 批量绘制所有热力图圆角方块，将 371 个 Widget 合并为单次 Canvas 绘制。
@visibleForTesting
class HeatmapCellsPainter extends CustomPainter {
  final List<HeatmapCellInfo> cells;
  final double cellSize;
  final double cellGap;
  final double cellRadius;

  const HeatmapCellsPainter({
    required this.cells,
    required this.cellSize,
    required this.cellGap,
    required this.cellRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stride = cellSize + cellGap;
    final radius = Radius.circular(cellRadius);
    final paint = Paint()..style = PaintingStyle.fill;
    for (final cell in cells) {
      paint.color = cell.color;
      final rect = Rect.fromLTWH(
        cell.week * stride,
        cell.row * stride,
        cellSize,
        cellSize,
      );
      if (cellRadius > 0) {
        canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
      } else {
        canvas.drawRect(rect, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant HeatmapCellsPainter oldDelegate) =>
      oldDelegate.cellSize != cellSize ||
      oldDelegate.cellGap != cellGap ||
      oldDelegate.cellRadius != cellRadius ||
      !listEquals(oldDelegate.cells, cells);
}

class _MonthLabel {
  final int weekIndex;
  final int month;
  const _MonthLabel({required this.weekIndex, required this.month});
}

/// 热力图图例（少 → 多），与 [HeatmapGrid] 配套使用。
class HeatmapLegend extends StatelessWidget {
  final Color? emptyColor;
  final Color? baseColor;
  const HeatmapLegend({super.key, this.emptyColor, this.baseColor});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context)!;
    final empty = emptyColor ?? cs.surfaceContainerHighest;
    final base = baseColor ?? cs.primary;
    final levels = [
      empty,
      base.withValues(alpha: 0.35),
      base.withValues(alpha: 0.55),
      base.withValues(alpha: 0.75),
      base.withValues(alpha: 1.0),
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.statsHeatmapLess,
          style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(width: AppSpacing.xs),
        for (final c in levels)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c,
                borderRadius: BorderRadius.circular(2),
              ),
              child: const SizedBox(width: 12, height: 12),
            ),
          ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          l10n.statsHeatmapMore,
          style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }
}
