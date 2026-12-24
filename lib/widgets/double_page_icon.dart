import 'package:flutter/material.dart';

/// 标准 24×24 双页对开拼图矢量图标（Material Outlined 视觉线宽）。
///
/// 两页紧贴中缝书脊，一眼明确区别于三栏（`view_week`）与目录书本图标。
class DoublePageIcon extends StatelessWidget {
  final double? size;
  final Color? color;

  const DoublePageIcon({super.key, this.size, this.color});

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final resolvedSize = size ?? iconTheme.size ?? 24.0;
    final resolvedColor = color ?? iconTheme.color ?? Colors.white;
    return SizedBox.square(
      dimension: resolvedSize,
      child: CustomPaint(painter: _DoublePageIconPainter(color: resolvedColor)),
    );
  }
}

class _DoublePageIconPainter extends CustomPainter {
  final Color color;

  const _DoublePageIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24.0;
    final stroke = (1.9 * scale).clamp(1.2, 3.0);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // 外框：宽幅对开双页（左右留白与 Material 24dp 光学网格对齐）
    final outerRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(2.5 * scale, 4.5 * scale, 19.0 * scale, 15.0 * scale),
      Radius.circular(2.2 * scale),
    );
    canvas.drawRRect(outerRect, paint);

    // 中缝分界线：将画面清晰划分为左右两页
    canvas.drawLine(
      Offset(12.0 * scale, 4.5 * scale),
      Offset(12.0 * scale, 19.5 * scale),
      paint,
    );

    // 轻微内页装订示意点线，强化“左右两张漫画页并排”的辨识度
    final subtlePaint = Paint()
      ..color = color.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = (1.35 * scale).clamp(1.0, 2.2)
      ..strokeCap = StrokeCap.round;

    // 左页两条克制横线
    canvas.drawLine(
      Offset(5.5 * scale, 9.2 * scale),
      Offset(9.2 * scale, 9.2 * scale),
      subtlePaint,
    );
    canvas.drawLine(
      Offset(5.5 * scale, 13.0 * scale),
      Offset(8.6 * scale, 13.0 * scale),
      subtlePaint,
    );

    // 右页两条克制横线
    canvas.drawLine(
      Offset(14.8 * scale, 9.2 * scale),
      Offset(18.5 * scale, 9.2 * scale),
      subtlePaint,
    );
    canvas.drawLine(
      Offset(15.4 * scale, 13.0 * scale),
      Offset(18.5 * scale, 13.0 * scale),
      subtlePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _DoublePageIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
