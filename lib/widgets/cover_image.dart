import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../utils/adaptive_motion.dart';
import 'cover_placeholder.dart';

/// 统一的网络封面：固定底色，真实图单向淡入。
///
/// 只在这里定义过渡，所有封面共用，避免各页面各写一套 fade 参数。
/// 内存缓存命中时 OctoImage 直接返回图片、不播动画，不会闪一下占位图。
class CoverImage extends StatelessWidget {
  const CoverImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.memCacheWidth,
    this.fit = BoxFit.cover,
    this.placeholder = const CoverPlaceholder(),
    this.errorWidget = const CoverPlaceholder.error(),
  });

  final String url;
  final double? width;
  final double? height;
  final int? memCacheWidth;
  final BoxFit fit;
  final Widget placeholder;
  final Widget errorWidget;

  static int _quantizeMemCacheWidth(double logicalWidth, double dpr) {
    final px = (logicalWidth * dpr).ceil();
    if (px <= 256) return 256;
    if (px <= 384) return 384;
    if (px <= 512) return 512;
    if (px <= 768) return 768;
    if (px <= 1080) return 1080;
    return px.clamp(1080, 1440);
  }

  int _resolveMemCacheWidth(BuildContext context, [double? layoutMaxWidth]) {
    if (memCacheWidth != null) return memCacheWidth!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final effectiveWidth = (width != null && width!.isFinite && width! > 0)
        ? width
        : (layoutMaxWidth != null &&
              layoutMaxWidth.isFinite &&
              layoutMaxWidth > 0)
        ? layoutMaxWidth
        : null;
    if (effectiveWidth != null) {
      return _quantizeMemCacheWidth(effectiveWidth, dpr);
    }
    final screenPx = (MediaQuery.sizeOf(context).width * dpr).ceil();
    return screenPx.clamp(480, 1080);
  }

  Widget _buildImageBox(BuildContext context, int resolvedMemCacheWidth) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: CachedNetworkImage(
        imageUrl: url,
        width: width,
        height: height,
        memCacheWidth: resolvedMemCacheWidth,
        fit: fit,
        fadeInDuration: adaptiveDuration(context, coverFadeDuration),
        fadeInCurve: Curves.easeOut,
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => errorWidget,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasExplicitSizing =
        memCacheWidth != null ||
        (width != null && width!.isFinite && width! > 0);
    if (hasExplicitSizing) {
      return _buildImageBox(context, _resolveMemCacheWidth(context));
    }
    return LayoutBuilder(
      builder: (context, constraints) => _buildImageBox(
        context,
        _resolveMemCacheWidth(context, constraints.maxWidth),
      ),
    );
  }
}
