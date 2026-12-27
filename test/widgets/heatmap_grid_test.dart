import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/widgets/heatmap_grid.dart';

import '../test_helpers.dart';

HeatmapCellsPainter _painter(WidgetTester tester) {
  final customPaint = find.descendant(
    of: find.byType(HeatmapGrid),
    matching: find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is HeatmapCellsPainter,
    ),
  );
  expect(customPaint, findsOneWidget);
  return tester.widget<CustomPaint>(customPaint).painter!
      as HeatmapCellsPainter;
}

Color _cellColor(WidgetTester tester, String tooltipMessage) {
  final cells = _painter(
    tester,
  ).cells.where((c) => c.tooltipMessage == tooltipMessage).toList();
  expect(cells, hasLength(1));
  return cells.single.color;
}

void main() {
  setUp(setupSecureCredentialStoreForTest);
  tearDown(teardownSecureCredentialStoreForTest);

  testWidgets('uses fixed page-count thresholds for cell colors', (
    tester,
  ) async {
    const primary = Color(0xFF336699);
    const empty = Color(0xFFE0E0E0);
    final dailyCounts = <String, int>{
      '2020-01-06': 1,
      '2020-01-07': 50,
      '2020-01-08': 51,
      '2020-01-09': 150,
      '2020-01-10': 151,
      '2020-01-11': 300,
      '2020-01-12': 301,
    };

    await tester.pumpWidget(
      wrapWithApp(
        HeatmapGrid(
          dailyCounts: dailyCounts,
          weeks: 2,
          end: DateTime(2020, 1, 12),
          emptyColor: empty,
        ),
        theme: ThemeData(
          colorScheme: const ColorScheme.light(primary: primary),
        ),
      ),
    );

    expect(_cellColor(tester, '2020-01-05 · 0 页'), empty);
    expect(
      _cellColor(tester, '2020-01-06 · 1 页'),
      primary.withValues(alpha: 0.35),
    );
    expect(
      _cellColor(tester, '2020-01-07 · 50 页'),
      primary.withValues(alpha: 0.35),
    );
    expect(
      _cellColor(tester, '2020-01-08 · 51 页'),
      primary.withValues(alpha: 0.55),
    );
    expect(
      _cellColor(tester, '2020-01-09 · 150 页'),
      primary.withValues(alpha: 0.55),
    );
    expect(
      _cellColor(tester, '2020-01-10 · 151 页'),
      primary.withValues(alpha: 0.75),
    );
    expect(
      _cellColor(tester, '2020-01-11 · 300 页'),
      primary.withValues(alpha: 0.75),
    );
    expect(_cellColor(tester, '2020-01-12 · 301 页'), primary);

    // 验证单击单元格仍会弹出包含当日页数的 Tooltip。
    final paintFinder = find.descendant(
      of: find.byType(HeatmapGrid),
      matching: find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is HeatmapCellsPainter,
      ),
    );
    final painter = _painter(tester);
    final targetCell = painter.cells.firstWhere(
      (c) => c.tooltipMessage == '2020-01-12 · 301 页',
    );
    final stride = painter.cellSize + painter.cellGap;
    final topLeft = tester.getTopLeft(paintFinder);
    await tester.tapAt(
      topLeft +
          Offset(
            targetCell.week * stride + painter.cellSize / 2,
            targetCell.row * stride + painter.cellSize / 2,
          ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('2020-01-12 · 301 页'), findsOneWidget);
  });

  testWidgets(
    'supports selectedDateKey highlight, activeColor, and onDateSelected',
    (tester) async {
      const customAccent = Color(0xFF9C27B0);
      String? picked;

      await tester.pumpWidget(
        wrapWithApp(
          HeatmapGrid(
            dailyCounts: const {'2020-01-12': 320},
            weeks: 2,
            end: DateTime(2020, 1, 12),
            activeColor: customAccent,
            selectedDateKey: '2020-01-12',
            onDateSelected: (key) => picked = key,
          ),
        ),
      );

      final painter = _painter(tester);
      final selected = painter.cells.firstWhere(
        (c) => c.dateKey == '2020-01-12',
      );
      expect(selected.isSelected, isTrue);
      expect(selected.color, customAccent);

      final zeroCell = painter.cells.firstWhere(
        (c) => c.dateKey == '2020-01-11',
      );
      expect(zeroCell.isSelected, isFalse);

      final paintFinder = find.descendant(
        of: find.byType(HeatmapGrid),
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is HeatmapCellsPainter,
        ),
      );
      final stride = painter.cellSize + painter.cellGap;
      final topLeft = tester.getTopLeft(paintFinder);

      // 点按无数据格（含外侧 1px 缝隙）仍可回调对应日期，且不弹默认 Tooltip。
      await tester.tapAt(
        topLeft +
            Offset(
              zeroCell.week * stride + painter.cellSize + 1,
              zeroCell.row * stride + painter.cellSize / 2,
            ),
      );
      await tester.pump();
      expect(picked, '2020-01-11');
      expect(find.text('2020-01-11 · 0 页'), findsNothing);
    },
  );
}
