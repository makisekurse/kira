import 'package:flutter/material.dart';

import '../models/user_manager.dart';

class CoverBrightnessFilter extends StatelessWidget {
  final Widget child;
  final bool enabled;
  final double? brightness;

  const CoverBrightnessFilter({
    super.key,
    required this.child,
    this.enabled = true,
    this.brightness,
  });

  static double? _cachedBrightness;
  static ColorFilter? _cachedFilter;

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

    return ColorFiltered(
      colorFilter: _colorFilterFor(effectiveBrightness),
      child: child,
    );
  }

  static ColorFilter _colorFilterFor(double value) {
    if (_cachedBrightness == value && _cachedFilter != null) {
      return _cachedFilter!;
    }
    final filter = ColorFilter.matrix(_brightnessMatrix(value));
    _cachedBrightness = value;
    _cachedFilter = filter;
    return filter;
  }

  static List<double> _brightnessMatrix(double value) {
    return <double>[
      value,
      0,
      0,
      0,
      0,
      0,
      value,
      0,
      0,
      0,
      0,
      0,
      value,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ];
  }
}
