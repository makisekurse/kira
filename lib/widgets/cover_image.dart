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

  int _resolveMemCacheWidth(BuildContext context) {
    if (memCacheWidth != null) return memCacheWidth!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (width != null && width!.isFinite && width! > 0) {
      final px = (width! * dpr).round();
      if (px <= 220) return 240;
      if (px <= 560) return 480;
      return 960;
    }
    final screenPx = (MediaQuery.sizeOf(context).width * dpr).round();
    return screenPx.clamp(480, 1080);
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: CachedNetworkImage(
        imageUrl: url,
        width: width,
        height: height,
        memCacheWidth: _resolveMemCacheWidth(context),
        fit: fit,
        fadeInDuration: adaptiveDuration(context, coverFadeDuration),
        fadeInCurve: Curves.easeOut,
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => placeholder,
        errorWidget: (_, _, _) => errorWidget,
      ),
    );
  }
}
