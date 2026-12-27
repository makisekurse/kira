import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../theme/app_radius.dart';
import '../utils/adaptive_motion.dart';
import '../utils/app_logger.dart';
import 'cover_placeholder.dart';

/// 解析本地优先的 100% 离线封面 [ImageProvider]（严禁发起任何网络请求）。
///
/// 解析顺序：
/// 1. 若 [localFilePath] 非空且本地文件存在，直接返回 [FileImage]；
/// 2. 否则若 [cacheUrl] 非空，仅通过 [BaseCacheManager.getFileFromCache] 读取
///    本地已有磁盘缓存（不下载、不续期），命中且文件存在时返回 [FileImage]；
/// 3. 均未命中返回 `null`，调用方优雅降级为 [CoverPlaceholder]。
///
/// 当提供 [cacheWidth] 时使用 [ResizeImage.resizeIfNeeded] 限制解码尺寸，
/// 同时适用于统计页缩略图与 Phase 3 分享海报 `RepaintBoundary.toImage` 前的
/// 同步预解码（配合 `precacheImage` 实现零淡入防截白）。
Future<ImageProvider?> resolveOfflineCoverProvider({
  String? localFilePath,
  String? cacheUrl,
  BaseCacheManager? cacheManager,
  int? cacheWidth,
}) async {
  File? resolvedFile;

  final path = localFilePath?.trim() ?? '';
  if (path.isNotEmpty) {
    try {
      final candidate = File(path);
      if (await candidate.exists()) {
        resolvedFile = candidate;
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'offline_cover_thumbnail.local_file',
        ),
      );
    }
  }

  final url = cacheUrl?.trim() ?? '';
  if (resolvedFile == null && url.isNotEmpty) {
    try {
      final manager = cacheManager ?? DefaultCacheManager();
      final info = await manager.getFileFromCache(url);
      if (info != null && await info.file.exists()) {
        resolvedFile = info.file;
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'offline_cover_thumbnail.cache_lookup',
        ),
      );
    }
  }

  if (resolvedFile == null) return null;
  return ResizeImage.resizeIfNeeded(cacheWidth, null, FileImage(resolvedFile));
}

/// 100% 离线安全的封面缩略图组件（绝不触发网络请求）。
///
/// - 优先渲染 [preResolvedProvider]（用于分享海报离屏截图，同步无淡入防截白）；
/// - 其次依次探测 [localFilePath] 与 [networkUrl] 的本地磁盘缓存；
/// - 未命中或解码失败时优雅降级为项目既有的 [CoverPlaceholder]。
class OfflineCoverThumbnail extends StatefulWidget {
  final String? localFilePath;
  final String? networkUrl;
  final ImageProvider? preResolvedProvider;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final BoxFit fit;
  final Widget placeholder;
  final BaseCacheManager? cacheManager;

  /// 是否关闭首帧淡入（分享海报 `RepaintBoundary` 导出场景设为 `true`）。
  final bool disableFade;

  const OfflineCoverThumbnail({
    super.key,
    this.localFilePath,
    this.networkUrl,
    this.preResolvedProvider,
    this.width,
    this.height,
    this.borderRadius,
    this.fit = BoxFit.cover,
    this.placeholder = const CoverPlaceholder(),
    this.cacheManager,
    this.disableFade = false,
  });

  @override
  State<OfflineCoverThumbnail> createState() => _OfflineCoverThumbnailState();
}

class _OfflineCoverThumbnailState extends State<OfflineCoverThumbnail> {
  ImageProvider? _resolvedProvider;
  int _resolveToken = 0;

  @override
  void initState() {
    super.initState();
    _syncProvider();
  }

  @override
  void didUpdateWidget(covariant OfflineCoverThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preResolvedProvider != widget.preResolvedProvider ||
        oldWidget.localFilePath != widget.localFilePath ||
        oldWidget.networkUrl != widget.networkUrl ||
        oldWidget.cacheManager != widget.cacheManager ||
        oldWidget.width != widget.width) {
      _syncProvider();
    }
  }

  void _syncProvider() {
    final token = ++_resolveToken;
    if (widget.preResolvedProvider case final preset?) {
      _resolvedProvider = preset;
      return;
    }

    final hasLocal = (widget.localFilePath?.trim() ?? '').isNotEmpty;
    final hasUrl = (widget.networkUrl?.trim() ?? '').isNotEmpty;
    if (!hasLocal && !hasUrl) {
      _resolvedProvider = null;
      return;
    }

    _resolvedProvider = null;
    final decodeWidth = _targetCacheWidth();
    unawaited(
      resolveOfflineCoverProvider(
        localFilePath: widget.localFilePath,
        cacheUrl: widget.networkUrl,
        cacheManager: widget.cacheManager,
        cacheWidth: decodeWidth,
      ).then((provider) {
        if (!mounted || token != _resolveToken) return;
        if (provider == _resolvedProvider) return;
        setState(() => _resolvedProvider = provider);
      }),
    );
  }

  int? _targetCacheWidth() {
    final w = widget.width;
    if (w == null || !w.isFinite || w <= 0) return null;
    // 统一按 3x DPR 预留清晰度并封顶，避免读 MediaQuery 阻塞 initState。
    return (w * 3).ceil().clamp(128, 720);
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.preResolvedProvider ?? _resolvedProvider;
    final radius = widget.borderRadius ?? AppRadius.smR;
    final skipFade = widget.disableFade || prefersReducedMotion(context);

    Widget content;
    if (provider == null) {
      content = widget.placeholder;
    } else {
      content = Image(
        image: provider,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        frameBuilder: skipFade
            ? null
            : (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) {
                  return child;
                }
                return widget.placeholder;
              },
        errorBuilder: (_, _, _) => widget.placeholder,
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: content,
      ),
    );
  }
}
