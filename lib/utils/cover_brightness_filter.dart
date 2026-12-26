import 'package:flutter/material.dart';

import '../models/user_manager.dart';

class CoverBrightnessFilter extends StatelessWidget {
  final Widget child;
  final bool enabled;
  final double? brightness;
  final BorderRadiusGeometry? borderRadius;

  const CoverBrightnessFilter({
    super.key,
    required this.child,
    this.enabled = true,
    this.brightness,
    this.borderRadius,
  });

  static double? _cachedBrightness;
  static BorderRadiusGeometry? _cachedBorderRadius;
  static BoxDecoration? _cachedDecoration;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final explicitBrightness = brightness;
    if (explicitBrightness != null) {
      return _buildFiltered(context, explicitBrightness, child);
    }

    return ValueListenableBuilder<double>(
      valueListenable: UserManager().theme.darkModeCoverBrightnessListenable,
      child: child,
      builder: (context, value, child) {
        return _buildFiltered(context, value, child!);
      },
    );
  }

  Widget _buildFiltered(
    BuildContext context,
    double effectiveBrightness,
    Widget child,
  ) {
    if (Theme.of(context).brightness != Brightness.dark ||
        effectiveBrightness >= 0.999) {
      return child;
    }

    // 对不透明封面而言，前置黑色透明叠层 srcOver(0, 0, 0, 1 - v) 与对角
    // RGB 乘矩阵 [v, 0, 0, ..., 1] 像素级数学等价，且无需 GPU 离屏 saveLayer。
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _decorationFor(effectiveBrightness, borderRadius),
      child: child,
    );
  }

  static BoxDecoration _decorationFor(
    double value,
    BorderRadiusGeometry? borderRadius,
  ) {
    if (_cachedBrightness == value &&
        _cachedBorderRadius == borderRadius &&
        _cachedDecoration != null) {
      return _cachedDecoration!;
    }
    final scrimAlpha = (1.0 - value).clamp(0.0, 1.0);
    final decoration = BoxDecoration(
      color: Colors.black.withValues(alpha: scrimAlpha),
      borderRadius: borderRadius,
    );
    _cachedBrightness = value;
    _cachedBorderRadius = borderRadius;
    _cachedDecoration = decoration;
    return decoration;
  }
}
