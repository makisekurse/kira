part of '../reader_page.dart';

class _ConditionalDoubleTapGestureRecognizer
    extends DoubleTapGestureRecognizer {
  _ConditionalDoubleTapGestureRecognizer({super.debugOwner});

  bool Function(Offset globalPosition)? canDoubleTapAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    final predicate = canDoubleTapAt;
    if (predicate != null && !predicate(event.position)) {
      return false;
    }
    return super.isPointerAllowed(event);
  }
}

class _ReaderImageGesture extends StatefulWidget {
  final Widget child;
  final ValueChanged<Offset>? onSingleTap;
  final ValueChanged<Offset?>? onDoubleTap;

  /// 可选的双击生效区域判定：返回 false 时该触点不进入双击竞技场，
  /// 使翻页模式左右/上下翻页热区的单击在抬手瞬间（0ms）立即响应，无需等待 300ms 双击超时，
  /// 同时快速连点翻页也不会误触发画面放大。
  final bool Function(Offset globalPosition)? canDoubleTapAt;

  const _ReaderImageGesture({
    super.key,
    required this.child,
    this.onDoubleTap,
    this.onSingleTap,
    this.canDoubleTapAt,
  });

  @override
  State<_ReaderImageGesture> createState() => _ReaderImageGestureState();
}

class _ReaderImageGestureState extends State<_ReaderImageGesture> {
  Offset? _lastTapGlobalPosition;

  @override
  Widget build(BuildContext context) {
    final singleTap = widget.onSingleTap;
    final doubleTap = widget.onDoubleTap;
    final gestures = <Type, GestureRecognizerFactory>{};

    if (singleTap != null) {
      gestures[TapGestureRecognizer] =
          GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            () => TapGestureRecognizer(debugOwner: this),
            (instance) {
              instance
                ..onTapDown = (details) {
                  _lastTapGlobalPosition = details.globalPosition;
                }
                ..onTap = () {
                  final position = _lastTapGlobalPosition;
                  if (position != null) singleTap(position);
                };
            },
          );
    }

    if (doubleTap != null) {
      gestures[_ConditionalDoubleTapGestureRecognizer] =
          GestureRecognizerFactoryWithHandlers<
            _ConditionalDoubleTapGestureRecognizer
          >(() => _ConditionalDoubleTapGestureRecognizer(debugOwner: this), (
            instance,
          ) {
            instance
              ..canDoubleTapAt = widget.canDoubleTapAt
              ..onDoubleTapDown = (details) {
                _lastTapGlobalPosition = details.globalPosition;
              }
              ..onDoubleTap = () => doubleTap(_lastTapGlobalPosition);
          });
    }

    return RawGestureDetector(
      behavior: HitTestBehavior.deferToChild,
      gestures: gestures,
      child: widget.child,
    );
  }
}
