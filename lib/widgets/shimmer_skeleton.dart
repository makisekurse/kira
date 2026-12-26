import 'package:flutter/material.dart';

import '../theme/app_spacing.dart';
import '../utils/adaptive_motion.dart';

class _ShimmerPulseScope extends InheritedNotifier<Animation<double>> {
  const _ShimmerPulseScope({required super.notifier, required super.child});
}

/// A pulsing skeleton placeholder that shares a single [AnimationController]
/// across all descendant [ShimmerBox] widgets without offscreen `saveLayer`s.
///
/// Nested [ShimmerShell] widgets automatically reuse an ancestor scope so
/// lists and grids run at most one ticker regardless of item count.
class ShimmerShell extends StatefulWidget {
  final Widget child;
  const ShimmerShell({super.key, required this.child});

  /// Current normalized pulse value in `[0, 1]`, or `1.0` when static.
  static double pulseOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_ShimmerPulseScope>()
          ?.notifier
          ?.value ??
      1.0;

  @override
  State<ShimmerShell> createState() => _ShimmerShellState();
}

class _ShimmerShellState extends State<ShimmerShell>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  bool _ownsController = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hasAncestor =
        context.getElementForInheritedWidgetOfExactType<_ShimmerPulseScope>() !=
        null;
    if (hasAncestor) {
      _ownsController = false;
      _controller?.stop();
      return;
    }

    _ownsController = true;
    final controller = _controller ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    if (prefersReducedMotion(context)) {
      controller.stop();
      controller.value = 1;
    } else if (!controller.isAnimating) {
      controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ownsController || _controller == null) return widget.child;
    return _ShimmerPulseScope(notifier: _controller, child: widget.child);
  }
}

/// A simple rounded-rect placeholder box for skeleton layouts.
///
/// Combine multiple [ShimmerBox] widgets inside a [ShimmerShell] to build
/// complete skeleton screens.
class ShimmerBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;

  const ShimmerBox({super.key, this.width, this.height = 14, this.radius = 4});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pulse = ShimmerShell.pulseOf(context);
    final alpha = 0.10 + 0.14 * pulse;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: cs.onSurfaceVariant.withValues(alpha: alpha),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Pre-built grid skeleton for comic cover cards.
///
/// Shows [count] placeholder cards in a [SliverGrid] layout matching
/// the typical cover-card grid used across the app.
class ComicCoverSkeletonGrid extends StatelessWidget {
  final int count;
  final int crossAxisCount;
  final double childAspectRatio;
  final SliverGridDelegate? gridDelegate;

  const ComicCoverSkeletonGrid({
    super.key,
    this.count = 6,
    this.crossAxisCount = 3,
    this.childAspectRatio = 0.55,
    this.gridDelegate,
  });

  @override
  Widget build(BuildContext context) {
    return ShimmerShell(
      child: SliverGrid(
        gridDelegate:
            gridDelegate ??
            SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              childAspectRatio: childAspectRatio,
              mainAxisSpacing: 12,
              crossAxisSpacing: 8,
            ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: ShimmerBox(
                    width: double.infinity,
                    height: double.infinity,
                    radius: 0,
                  ),
                ),
              ),
              SizedBox(height: 6),
              ShimmerBox(height: 12),
              SizedBox(height: AppSpacing.xs),
              ShimmerBox(width: 60, height: 10),
            ],
          ),
          childCount: count,
        ),
      ),
    );
  }
}
