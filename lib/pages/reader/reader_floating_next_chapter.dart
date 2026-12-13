import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';

/// 阅读器末页可拖拽磁吸「下一话」悬浮按钮。
///
/// 读到章节最后 2 页时柔和淡入；长按可拖动到任意拇指顺手位置，靠近默认锚点时
/// 显示虚线归位框并磁吸回位，松手后持久化相对坐标。
class ReaderFloatingNextChapter extends StatefulWidget {
  const ReaderFloatingNextChapter({
    super.key,
    required this.visible,
    required this.position,
    required this.onNextChapter,
    required this.onPositionCommitted,
  });

  static const FractionalOffset defaultPosition = FractionalOffset(0.94, 0.86);

  final bool visible;
  final FractionalOffset position;
  final VoidCallback onNextChapter;
  final ValueChanged<FractionalOffset> onPositionCommitted;

  @override
  State<ReaderFloatingNextChapter> createState() =>
      _ReaderFloatingNextChapterState();
}

class _ReaderFloatingNextChapterState extends State<ReaderFloatingNextChapter> {
  static const double _buttonSize = 52.0;
  static const double _snapRadius = 24.0;

  late FractionalOffset _position = widget.position;
  FractionalOffset? _dragStartPosition;

  @override
  void didUpdateWidget(covariant ReaderFloatingNextChapter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragStartPosition == null && oldWidget.position != widget.position) {
      _position = widget.position;
    }
  }

  void _moveButton(Offset offsetFromOrigin, Size area) {
    final start = _dragStartPosition;
    if (start == null) return;
    final width = math.max(0.0, area.width - _buttonSize);
    final height = math.max(0.0, area.height - _buttonSize);
    final next = FractionalOffset(
      width > 0
          ? (start.dx + offsetFromOrigin.dx / width).clamp(0.0, 1.0)
          : start.dx,
      height > 0
          ? (start.dy + offsetFromOrigin.dy / height).clamp(0.0, 1.0)
          : start.dy,
    );
    const home = ReaderFloatingNextChapter.defaultPosition;
    final distance = Offset(
      (home.dx - next.dx) * width,
      (home.dy - next.dy) * height,
    ).distance;
    setState(() {
      _position = distance <= _snapRadius ? home : next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final safePadding = MediaQuery.paddingOf(context);
    final show = widget.visible;

    final fab = AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: show ? 1.0 : 0.0,
      child: AnimatedScale(
        duration: const Duration(milliseconds: 180),
        scale: show ? 1.0 : 0.0,
        child: Tooltip(
          message: l10n.readerFloatingNextChapterTooltip,
          child: SizedBox.square(
            dimension: _buttonSize,
            child: FloatingActionButton(
              key: const ValueKey('reader-floating-next-chapter-fab'),
              heroTag: null,
              elevation: 3,
              backgroundColor: cs.primaryContainer.withValues(alpha: 0.92),
              foregroundColor: cs.onPrimaryContainer,
              onPressed: show ? widget.onNextChapter : null,
              child: const Icon(Icons.skip_next_rounded),
            ),
          ),
        ),
      ),
    );

    return Positioned.fill(
      child: Padding(
        padding: safePadding + const EdgeInsets.all(AppSpacing.lg),
        child: IgnorePointer(
          ignoring: !show,
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              fit: StackFit.expand,
              children: [
                if (show && _dragStartPosition != null)
                  IgnorePointer(
                    child: Align(
                      alignment: ReaderFloatingNextChapter.defaultPosition,
                      child: Transform.scale(
                        scale: 1.1,
                        child: CustomPaint(
                          size: const Size.square(_buttonSize),
                          painter: _DashedHomeOutlinePainter(cs.primary),
                        ),
                      ),
                    ),
                  ),
                Align(
                  alignment: _position,
                  child: GestureDetector(
                    onLongPressStart: (_) {
                      HapticFeedback.lightImpact();
                      setState(() => _dragStartPosition = _position);
                    },
                    onLongPressMoveUpdate: (details) => _moveButton(
                      details.offsetFromOrigin,
                      constraints.biggest,
                    ),
                    onLongPressEnd: (_) {
                      final committed = _position;
                      final changed = committed != _dragStartPosition;
                      setState(() => _dragStartPosition = null);
                      if (changed) {
                        widget.onPositionCommitted(committed);
                      }
                    },
                    onLongPressCancel: () {
                      final start = _dragStartPosition;
                      if (start == null) return;
                      setState(() {
                        _position = start;
                        _dragStartPosition = null;
                      });
                    },
                    child: fab,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedHomeOutlinePainter extends CustomPainter {
  const _DashedHomeOutlinePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(AppRadius.lg),
        ),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final metric in outline.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += 10) {
        canvas.drawPath(
          metric.extractPath(start, math.min(start + 6, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DashedHomeOutlinePainter oldDelegate) =>
      oldDelegate.color != color;
}
