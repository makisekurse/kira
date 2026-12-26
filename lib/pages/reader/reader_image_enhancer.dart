import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../models/sr_profile.dart';
import '../../models/sr_queue_models.dart';
import '../../utils/app_logger.dart';
import '../../utils/sr_disk_cache.dart';
import '../../utils/sr_queue_manager.dart';
import 'reader_restore_engine.dart';

/// 加载并缓存全局 `shaders/reader_sharpen.frag` 着色器程序。
class ReaderSharpenProgram {
  static ui.FragmentProgram? _program;
  static bool _failed = false;
  static Future<ui.FragmentProgram?>? _loading;

  static ui.FragmentProgram? get cached => _program;
  static bool get failed => _failed;

  static Future<ui.FragmentProgram?> ensureLoaded() {
    if (_program != null) return Future.value(_program);
    if (_failed) return Future.value();
    return _loading ??= _load();
  }

  static Future<ui.FragmentProgram?> _load() async {
    try {
      final loaded = await ui.FragmentProgram.fromAsset(
        'shaders/reader_sharpen.frag',
      );
      _program = loaded;
      return loaded;
    } catch (error, stack) {
      _failed = true;
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.sharpen.shader',
        ),
      );
      return null;
    } finally {
      _loading = null;
    }
  }
}

/// 根据阅读模式与屏幕物理尺寸计算超分图的安全解码像素上限与等比适配策略。
///
/// - 翻页模式（`BoxFit.contain`）：双轴同时按 `1.25×` 视口物理像素等比封顶（`ResizeImagePolicy.fit`），
///   避免平板横屏或 2K 手机单张解压到 26~47 MiB 撑爆 `ImageCache`；
/// - 竖向滚动模式（`BoxFit.fitWidth`）：仅限宽不限高，保护长条漫垂直清晰度；
/// - 横向滚动模式（`BoxFit.fitHeight`）：仅限高（含横向图片缩放系数）。
({int? width, int? height, ResizeImagePolicy policy}) computeSrDecodeBounds({
  required Size screenSize,
  required double devicePixelRatio,
  required bool isPageMode,
  required bool isHorizontalScrollMode,
  double horizontalImageScale = 1.0,
  double headroom = 1.25,
}) {
  final safeDpr = devicePixelRatio > 0 ? devicePixelRatio : 1.0;
  if (isHorizontalScrollMode) {
    final scale = horizontalImageScale.clamp(0.4, 1.5);
    final maxH = (screenSize.height * safeDpr * scale * headroom).round().clamp(
      1280,
      2400,
    );
    return (width: null, height: maxH, policy: ResizeImagePolicy.fit);
  }
  if (isPageMode) {
    final maxW = (screenSize.width * safeDpr * headroom).round().clamp(
      1280,
      2600,
    );
    final maxH = (screenSize.height * safeDpr * headroom).round().clamp(
      1280,
      2600,
    );
    return (width: maxW, height: maxH, policy: ResizeImagePolicy.fit);
  }
  final maxW = (screenSize.width * safeDpr * headroom).round().clamp(
    1280,
    2400,
  );
  return (width: maxW, height: null, policy: ResizeImagePolicy.fit);
}

/// 构造统一缓存键的落盘超分图 [ImageProvider]，供直出渲染、翻页预加载与
/// [ReaderEnhancedImage] 共用，确保 `ImageCache` 100% 命中零重复解码。
ImageProvider buildCappedSrImageProvider(
  File file, {
  required Size screenSize,
  required double devicePixelRatio,
  required bool isPageMode,
  required bool isHorizontalScrollMode,
  double horizontalImageScale = 1.0,
}) {
  final bounds = computeSrDecodeBounds(
    screenSize: screenSize,
    devicePixelRatio: devicePixelRatio,
    isPageMode: isPageMode,
    isHorizontalScrollMode: isHorizontalScrollMode,
    horizontalImageScale: horizontalImageScale,
  );
  final provider = ResizeImage(
    FileImage(file),
    width: bounds.width,
    height: bounds.height,
    policy: bounds.policy,
  );
  SrDiskCache.registerRenderedImageProvider(file.path, provider);
  return provider;
}

/// 承载漫画阅读器的三层画质增强（L3 AI 精修 2× / L2 离线快速 1×·2× / L1 GPU 锐化）。
///
/// - 命中结构化磁盘超分缓存时，首帧直接走统一封顶 `FileImage` 渲染（0ms 零闪烁、单纹理内存）；
/// - 未命中时先显示原图并向全局 [SrQueueManager] 投递 P0（自动在途去重复用），
///   落盘完成后预解码并单帧原地切换至高清图（交互翻页途中自动延后至停稳再切入，不抢占动画帧）；
/// - L2/L3 全链路脱离 UI 线程像素拷贝，彻底消灭 `ui.Image` 手动 LRU 销毁竞态。
class ReaderEnhancedImage extends StatefulWidget {
  final ImageProvider imageProvider;
  final SrPageSpec? srPageSpec;
  final SrQueueManager? srQueue;
  final BoxFit fit;
  final Alignment alignment;
  final double? width;
  final double? height;
  final bool isPageMode;
  final double horizontalImageScale;
  final double sharpness;
  final bool compareOriginal;
  final bool active;
  final ValueChanged<ReaderRestoreStatus>? onRestoreStatus;
  final ValueChanged<ReaderRestoreStatus>? onAiSrStatus;
  final ValueChanged<bool>? onSharpenApplied;
  final VoidCallback? onEnhancedReady;
  final VoidCallback? onDispose;

  const ReaderEnhancedImage({
    super.key,
    required this.imageProvider,
    this.srPageSpec,
    this.srQueue,
    required this.fit,
    this.alignment = Alignment.center,
    this.width,
    this.height,
    this.isPageMode = false,
    this.horizontalImageScale = 1.0,
    required this.sharpness,
    this.compareOriginal = false,
    this.active = true,
    this.onRestoreStatus,
    this.onAiSrStatus,
    this.onSharpenApplied,
    this.onEnhancedReady,
    this.onDispose,
  });

  @override
  State<ReaderEnhancedImage> createState() => _ReaderEnhancedImageState();
}

class _ReaderEnhancedImageState extends State<ReaderEnhancedImage> {
  ImageStream? _sharpenStream;
  ImageStreamListener? _sharpenStreamListener;
  ImageInfo? _sharpenSourceInfo;
  ui.FragmentProgram? _sharpenProgram;
  ui.FragmentShader? _sharpenShader;
  bool? _lastReportedSharpenApplied;

  File? _srFile;
  ImageProvider? _srProvider;
  int _requestToken = 0;

  File? _deferredPromoteFile;
  int _deferredPromoteToken = 0;
  VoidCallback? _deferredPromoteCallback;

  bool get _srWanted =>
      !widget.compareOriginal &&
      widget.srPageSpec != null &&
      widget.srQueue != null;

  bool get _sharpenWanted =>
      !widget.compareOriginal && !_srWanted && widget.sharpness > 0;

  @override
  void initState() {
    super.initState();
    widget.srQueue?.diskCache.addListener(_onDiskCacheChanged);
    widget.srQueue?.ephemeralRevision.addListener(_onDiskCacheChanged);
    widget.srQueue?.uiInteractionActive.addListener(_onUiInteractionChanged);
    _sharpenProgram = ReaderSharpenProgram.cached;
    if (_srWanted) {
      _syncSrState(initialSync: true);
    } else if (_sharpenWanted) {
      if (_sharpenProgram == null) unawaited(_loadSharpenProgram());
      _subscribeSharpenStream();
    }
  }

  @override
  void didUpdateWidget(covariant ReaderEnhancedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.srQueue?.diskCache != widget.srQueue?.diskCache) {
      oldWidget.srQueue?.diskCache.removeListener(_onDiskCacheChanged);
      widget.srQueue?.diskCache.addListener(_onDiskCacheChanged);
    }
    if (oldWidget.srQueue?.ephemeralRevision !=
        widget.srQueue?.ephemeralRevision) {
      oldWidget.srQueue?.ephemeralRevision.removeListener(_onDiskCacheChanged);
      widget.srQueue?.ephemeralRevision.addListener(_onDiskCacheChanged);
    }
    if (oldWidget.srQueue?.uiInteractionActive !=
        widget.srQueue?.uiInteractionActive) {
      oldWidget.srQueue?.uiInteractionActive.removeListener(
        _onUiInteractionChanged,
      );
      widget.srQueue?.uiInteractionActive.addListener(_onUiInteractionChanged);
    }

    if (oldWidget.isPageMode != widget.isPageMode ||
        oldWidget.horizontalImageScale != widget.horizontalImageScale ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height) {
      _srProvider = null;
    }

    if (_sharpenWanted &&
        _sharpenProgram == null &&
        !ReaderSharpenProgram.failed) {
      unawaited(_loadSharpenProgram());
    }

    final pageChanged =
        widget.srPageSpec?.pageKey != oldWidget.srPageSpec?.pageKey ||
        widget.srPageSpec?.onlyLowRes != oldWidget.srPageSpec?.onlyLowRes ||
        widget.srQueue != oldWidget.srQueue ||
        widget.compareOriginal != oldWidget.compareOriginal;
    final activeChanged = widget.active != oldWidget.active;
    if (activeChanged) _lastReportedSharpenApplied = null;

    if (_srWanted) {
      _unsubscribeSharpenStream();
      if (pageChanged || activeChanged) {
        _syncSrState(initialSync: pageChanged);
      }
      return;
    }

    // 退回非 SR 模式（关闭增强或对比原图或仅 L1 锐化）
    _requestToken++;
    _clearDeferredPromote();
    _srFile = null;
    _srProvider = null;

    if (oldWidget.srPageSpec != null && widget.srPageSpec == null) {
      _reportStatus(
        oldWidget.srPageSpec!.profile,
        const ReaderRestoreStatus(ReaderRestoreStage.original),
      );
    }

    if (_sharpenWanted) {
      if (_sharpenStream == null ||
          widget.imageProvider != oldWidget.imageProvider) {
        _subscribeSharpenStream();
      }
    } else {
      _unsubscribeSharpenStream();
    }
  }

  @override
  void dispose() {
    _requestToken++;
    _clearDeferredPromote();
    widget.srQueue?.diskCache.removeListener(_onDiskCacheChanged);
    widget.srQueue?.ephemeralRevision.removeListener(_onDiskCacheChanged);
    widget.srQueue?.uiInteractionActive.removeListener(_onUiInteractionChanged);
    _unsubscribeSharpenStream();
    _disposeSharpenShader();
    widget.onDispose?.call();
    super.dispose();
  }

  void _disposeSharpenShader() {
    _sharpenShader?.dispose();
    _sharpenShader = null;
  }

  ui.FragmentShader _obtainSharpenShader(ui.FragmentProgram program) {
    return _sharpenShader ??= program.fragmentShader();
  }

  void _reportSharpenApplied(bool applied) {
    if (!widget.active || widget.onSharpenApplied == null) return;
    if (_lastReportedSharpenApplied == applied) return;
    _lastReportedSharpenApplied = applied;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSharpenApplied?.call(applied);
    });
  }

  void _clearDeferredPromote() {
    _deferredPromoteFile = null;
    _deferredPromoteToken = 0;
    _deferredPromoteCallback = null;
  }

  void _onUiInteractionChanged() {
    if (!mounted || !_srWanted) return;
    if (widget.srQueue?.uiInteractionActive.value == true) return;
    final file = _deferredPromoteFile;
    final token = _deferredPromoteToken;
    final callback = _deferredPromoteCallback;
    _clearDeferredPromote();
    if (file != null && token == _requestToken) {
      _promoteSrFile(file, token, onPromoted: callback);
    }
  }

  /// 为落盘超分图附加与预加载/直出完全一致的视口等比解码上限，确保 `ImageCache` 命中。
  ImageProvider _cappedSrProvider(File file) {
    final screenSize = MediaQuery.maybeSizeOf(context);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context);
    if (screenSize == null || dpr == null) return FileImage(file);
    final isHorizontal = widget.width == null && widget.height != null;
    return buildCappedSrImageProvider(
      file,
      screenSize: screenSize,
      devicePixelRatio: dpr,
      isPageMode: widget.isPageMode,
      isHorizontalScrollMode: isHorizontal,
      horizontalImageScale: widget.horizontalImageScale,
    );
  }

  /// 预解码超分图后再切入展示，配合单一 Image(gaplessPlayback: true) 实现 0 帧黑闪无缝变清晰。
  void _promoteSrFile(File file, int token, {VoidCallback? onPromoted}) {
    if (!mounted) return;
    if (_srFile?.path == file.path && _srProvider != null) {
      onPromoted?.call();
      return;
    }
    if (widget.srQueue?.uiInteractionActive.value == true) {
      _deferredPromoteFile = file;
      _deferredPromoteToken = token;
      _deferredPromoteCallback = onPromoted;
      return;
    }
    _clearDeferredPromote();
    final provider = _cappedSrProvider(file);
    unawaited(() async {
      try {
        await precacheImage(provider, context);
      } catch (_) {
        // 解码异常时静默保留原图，不闪烁报错。
        return;
      }
      if (!mounted || token != _requestToken || !_srWanted) return;
      if (widget.srQueue?.uiInteractionActive.value == true) {
        _deferredPromoteFile = file;
        _deferredPromoteToken = token;
        _deferredPromoteCallback = onPromoted;
        return;
      }
      setState(() {
        _srFile = file;
        _srProvider = provider;
      });
      onPromoted?.call();
    }());
  }

  void _onDiskCacheChanged() {
    if (!mounted || !_srWanted) return;
    final spec = widget.srPageSpec!;
    final hit = widget.srQueue!.peekCachedPageSync(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.profile.id,
      spec.pageIndex,
    );
    if (hit == null && _srFile != null) {
      // 外部清理了该页缓存：退回原图并按需重新调度。
      _clearDeferredPromote();
      setState(() {
        _srFile = null;
        _srProvider = null;
      });
      if (widget.active) {
        _syncSrState(initialSync: false);
      }
      return;
    }
    if (hit != null && _srFile?.path != hit.path) {
      final token = ++_requestToken;
      final hitLabel = widget.srQueue!.isEphemeralFile(hit)
          ? '临时预热直出'
          : '磁盘缓存直出';
      _promoteSrFile(
        hit,
        token,
        onPromoted: () {
          if (widget.active) {
            _reportStatus(
              spec.profile,
              ReaderRestoreStatus(
                ReaderRestoreStage.ready,
                cacheHit: true,
                detail: hitLabel,
              ),
            );
            _notifyEnhancedReady();
          }
        },
      );
    }
  }

  void _syncSrState({required bool initialSync}) {
    final spec = widget.srPageSpec;
    final queue = widget.srQueue;
    if (spec == null || queue == null || !_srWanted) return;

    final hit = queue.peekCachedPageSync(
      spec.comicPathWord,
      spec.chapterUuid,
      spec.profile.id,
      spec.pageIndex,
    );
    if (hit != null) {
      final token = ++_requestToken;
      final hitLabel = queue.isEphemeralFile(hit) ? '临时预热直出' : '磁盘缓存直出';
      if (initialSync) {
        // 首次挂载已命中缓存：直接走 SR provider（initState 时 MediaQuery 尚不可用，由 build 兜底）。
        _srFile = hit;
        _srProvider = null;
        if (widget.active) {
          _reportStatus(
            spec.profile,
            ReaderRestoreStatus(
              ReaderRestoreStage.ready,
              cacheHit: true,
              detail: hitLabel,
            ),
          );
          _notifyEnhancedReady();
        }
      } else {
        _promoteSrFile(
          hit,
          token,
          onPromoted: () {
            if (widget.active) {
              _reportStatus(
                spec.profile,
                ReaderRestoreStatus(
                  ReaderRestoreStage.ready,
                  cacheHit: true,
                  detail: hitLabel,
                ),
              );
              _notifyEnhancedReady();
            }
          },
        );
      }
      return;
    }

    if (initialSync) {
      _srFile = null;
      _srProvider = null;
    }

    if (!widget.active) return;

    final unavailable = spec.profile.isAiNcnn
        ? queue.aiSrUnavailableReason
        : queue.restoreUnavailableReason;
    if (unavailable != null) {
      _reportStatus(
        spec.profile,
        ReaderRestoreStatus(
          ReaderRestoreStage.unavailable,
          detail: unavailable,
        ),
      );
      return;
    }

    _reportStatus(
      spec.profile,
      const ReaderRestoreStatus(ReaderRestoreStage.processing),
    );

    final token = ++_requestToken;
    unawaited(() async {
      final result = await queue.requestForegroundPage(spec);
      if (!mounted || token != _requestToken) return;
      switch (result.status) {
        case SrPageOutcomeStatus.cacheHit:
        case SrPageOutcomeStatus.computed:
          if (result.file != null) {
            final isLiveCompute = result.status == SrPageOutcomeStatus.computed;
            _promoteSrFile(
              result.file!,
              token,
              onPromoted: () {
                _reportStatus(
                  spec.profile,
                  ReaderRestoreStatus(
                    ReaderRestoreStage.ready,
                    elapsedMs: result.elapsedMs,
                    cacheHit: !isLiveCompute,
                    detail: isLiveCompute
                        ? (result.backendName ?? '现场推理')
                        : '磁盘缓存直出',
                  ),
                );
                _notifyEnhancedReady();
              },
            );
          }
        case SrPageOutcomeStatus.skippedHighRes:
          _reportStatus(
            spec.profile,
            const ReaderRestoreStatus(ReaderRestoreStage.skippedHighRes),
          );
          _notifyEnhancedReady();
        case SrPageOutcomeStatus.tooLarge:
          _reportStatus(
            spec.profile,
            const ReaderRestoreStatus(ReaderRestoreStage.tooLarge),
          );
        case SrPageOutcomeStatus.unavailable:
          _reportStatus(
            spec.profile,
            ReaderRestoreStatus(
              ReaderRestoreStage.unavailable,
              detail: result.error,
            ),
          );
        case SrPageOutcomeStatus.cancelled:
          break;
        case SrPageOutcomeStatus.failed:
          _reportStatus(
            spec.profile,
            ReaderRestoreStatus(
              ReaderRestoreStage.failed,
              detail: result.error,
            ),
          );
      }
    }());
  }

  void _reportStatus(SrProfile profile, ReaderRestoreStatus status) {
    if (!widget.active) return;
    final callback = profile.isAiNcnn
        ? widget.onAiSrStatus
        : widget.onRestoreStatus;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(status);
    });
  }

  void _notifyEnhancedReady() {
    if (!widget.active || widget.onEnhancedReady == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onEnhancedReady?.call();
    });
  }

  // ── L1 GPU 锐化流 ──

  Future<void> _loadSharpenProgram() async {
    final program = await ReaderSharpenProgram.ensureLoaded();
    if (!mounted) return;
    if (program != null) {
      _disposeSharpenShader();
      setState(() => _sharpenProgram = program);
    } else {
      _reportSharpenApplied(false);
    }
  }

  void _subscribeSharpenStream() {
    _unsubscribeSharpenStream();
    final stream = widget.imageProvider.resolve(ImageConfiguration.empty);
    _sharpenStream = stream;
    _sharpenStreamListener = ImageStreamListener((info, _) {
      if (!mounted) {
        info.dispose();
        return;
      }
      final old = _sharpenSourceInfo;
      _sharpenSourceInfo = info;
      old?.dispose();
      setState(() {});
    }, onError: (_, _) {});
    stream.addListener(_sharpenStreamListener!);
  }

  void _unsubscribeSharpenStream() {
    if (_sharpenStream != null && _sharpenStreamListener != null) {
      _sharpenStream!.removeListener(_sharpenStreamListener!);
    }
    _sharpenStream = null;
    _sharpenStreamListener = null;
    _sharpenSourceInfo?.dispose();
    _sharpenSourceInfo = null;
    _lastReportedSharpenApplied = null;
  }

  Widget _buildPlainImage({Key? key}) {
    return Image(
      key: key,
      image: widget.imageProvider,
      fit: widget.fit,
      alignment: widget.alignment,
      width: widget.width,
      height: widget.height,
      gaplessPlayback: true,
    );
  }

  Widget _buildSharpenedWidget(ui.Image image, ui.FragmentProgram program) {
    final shader = _obtainSharpenShader(program);
    return LayoutBuilder(
      builder: (context, constraints) {
        final aspect = image.height > 0 ? image.width / image.height : 1.0;
        double? paintW = widget.width;
        double? paintH = widget.height;
        if (paintW == double.infinity && constraints.hasBoundedWidth) {
          paintW = constraints.maxWidth;
        }
        if (paintH == double.infinity && constraints.hasBoundedHeight) {
          paintH = constraints.maxHeight;
        }
        if (paintW != null && paintH == null && aspect > 0) {
          paintH = paintW / aspect;
        } else if (paintH != null && paintW == null && aspect > 0) {
          paintW = paintH * aspect;
        }
        final resolvedSize = Size(
          paintW ??
              (constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : image.width.toDouble()),
          paintH ??
              (constraints.hasBoundedHeight
                  ? constraints.maxHeight
                  : image.height.toDouble()),
        );
        return RepaintBoundary(
          child: SizedBox(
            width: resolvedSize.width,
            height: resolvedSize.height,
            child: CustomPaint(
              painter: _SharpenedImagePainter(
                image: image,
                shader: shader,
                strength: widget.sharpness,
                fit: widget.fit,
                alignment: widget.alignment,
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_srWanted) {
      final srFile = _srFile;
      final activeProvider = srFile != null
          ? (_srProvider ??= _cappedSrProvider(srFile))
          : widget.imageProvider;
      // 始终复用同一 Image 实例 + gaplessPlayback: true，原图到超分图单帧原地变清晰、绝不黑闪。
      return Image(
        image: activeProvider,
        fit: widget.fit,
        alignment: widget.alignment,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        errorBuilder: srFile != null ? (_, _, _) => _buildPlainImage() : null,
      );
    }

    if (!_sharpenWanted) {
      return _buildPlainImage();
    }

    final srcImage = _sharpenSourceInfo?.image;
    final program = _sharpenProgram;
    if (srcImage == null) return _buildPlainImage();
    final allowed = isSharpenImageSizeAllowed(srcImage.width, srcImage.height);
    if (!allowed || program == null) {
      _reportSharpenApplied(false);
      return _buildPlainImage();
    }
    _reportSharpenApplied(true);
    return _buildSharpenedWidget(srcImage, program);
  }
}

class _SharpenedImagePainter extends CustomPainter {
  static final Paint _sharedPaint = Paint();

  final ui.Image image;
  final ui.FragmentShader shader;
  final double strength;
  final BoxFit fit;
  final Alignment alignment;

  const _SharpenedImagePainter({
    required this.image,
    required this.shader,
    required this.strength,
    required this.fit,
    required this.alignment,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || image.width <= 0 || image.height <= 0) return;
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(fit, imageSize, size);
    final bounds = Offset.zero & size;
    final dstRect = alignment.inscribe(fitted.destination, bounds);
    if (dstRect.isEmpty) return;

    shader.setFloat(0, dstRect.left);
    shader.setFloat(1, dstRect.top);
    shader.setFloat(2, dstRect.width);
    shader.setFloat(3, dstRect.height);
    shader.setFloat(4, image.width.toDouble());
    shader.setFloat(5, image.height.toDouble());
    shader.setFloat(6, strength);
    shader.setImageSampler(0, image, filterQuality: FilterQuality.medium);

    _sharedPaint.shader = shader;
    final overflows =
        dstRect.left < -0.5 ||
        dstRect.top < -0.5 ||
        dstRect.right > size.width + 0.5 ||
        dstRect.bottom > size.height + 0.5;
    if (overflows) {
      canvas.save();
      canvas.clipRect(bounds);
      canvas.drawRect(dstRect, _sharedPaint);
      canvas.restore();
    } else {
      canvas.drawRect(dstRect, _sharedPaint);
    }
    _sharedPaint.shader = null;
  }

  @override
  bool shouldRepaint(covariant _SharpenedImagePainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.shader != shader ||
      oldDelegate.strength != strength ||
      oldDelegate.fit != fit ||
      oldDelegate.alignment != alignment;
}
