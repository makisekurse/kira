part of '../reader_page.dart';

class _ReaderImageGesture extends StatelessWidget {
  final Widget child;
  final ValueChanged<Offset>? onSingleTap;
  final ValueChanged<Offset?>? onDoubleTap;

  const _ReaderImageGesture({
    super.key,
    required this.child,
    this.onDoubleTap,
    this.onSingleTap,
  });

  @override
  Widget build(BuildContext context) {
    Offset? lastTapGlobalPosition;
    final doubleTap = onDoubleTap;
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onTapDown: (details) => lastTapGlobalPosition = details.globalPosition,
      onDoubleTapDown: doubleTap == null
          ? null
          : (details) => lastTapGlobalPosition = details.globalPosition,
      onTap: () {
        final position = lastTapGlobalPosition;
        if (position != null) onSingleTap?.call(position);
      },
      onDoubleTap: doubleTap == null
          ? null
          : () => doubleTap(lastTapGlobalPosition),
      child: child,
    );
  }
}
