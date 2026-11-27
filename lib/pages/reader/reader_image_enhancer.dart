import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../models/reader_settings.dart';
import '../../utils/app_logger.dart';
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

/// 承载漫画阅读器的两层画质增强（Anime4K Vulkan 修复 / GPU 防光晕锐化）。
///
/// - 关闭增强或处于「原图对比」状态时，直接回退为标准 [Image]，零额外开销；
/// - 修复开启时自动暂停锐化，先显示原图并经 150ms 防抖后异步替换，不闪屏；
/// - 修复与锐化均在超像素预算或硬件不支持时平滑回退原图并回调状态。
class ReaderEnhancedImage extends StatefulWidget {
  final ImageProvider imageProvider;
  final String sourceKey;
  final BoxFit fit;
  final Alignment alignment;
  final double? width;
  final double? height;
  final double sharpness;
  final ReaderRestoreSelection restoreSelection;
  final ReaderRestoreController? restoreController;
  final bool compareOriginal;
  final bool active;
  final Duration restoreDebounce;
  final ValueChanged<ReaderRestoreStatus>? onRestoreStatus;
  final ValueChanged<bool>? onSharpenApplied;

  const ReaderEnhancedImage({
    super.key,
    required this.imageProvider,
    required this.sourceKey,
    required this.fit,
    this.alignment = Alignment.center,
    this.width,
    this.height,
    required this.sharpness,
    required this.restoreSelection,
    required this.restoreController,
    this.compareOriginal = false,
    this.active = true,
    this.restoreDebounce = const Duration(milliseconds: 150),
    this.onRestoreStatus,
    this.onSharpenApplied,
  });

  @override
  State<ReaderEnhancedImage> createState() => _ReaderEnhancedImageState();
}

class _ReaderEnhancedImageState extends State<ReaderEnhancedImage> {
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  ImageInfo? _sourceInfo;

  ui.FragmentProgram? _sharpenProgram;
  ui.Image? _restoredImage;
  Timer? _debounceTimer;
  int _requestToken = 0;

  bool get _restoreWanted =>
      !widget.compareOriginal &&
      widget.restoreSelection.isActive &&
      widget.restoreController != null;

  bool get _sharpenWanted =>
      !widget.compareOriginal &&
      !widget.restoreSelection.isActive &&
      widget.sharpness > 0;

  bool get _needsImageStream => _restoreWanted || _sharpenWanted;

  @override
  void initState() {
    super.initState();
    _sharpenProgram = ReaderSharpenProgram.cached;
    if (_sharpenWanted && _sharpenProgram == null) {
      unawaited(_loadSharpenProgram());
    }
    if (_needsImageStream) {
      _subscribeImageStream();
    }
  }

  @override
  void didUpdateWidget(covariant ReaderEnhancedImage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (_sharpenWanted &&
        _sharpenProgram == null &&
        !ReaderSharpenProgram.failed) {
      unawaited(_loadSharpenProgram());
    }

    final providerChanged =
        widget.imageProvider != oldWidget.imageProvider ||
        widget.sourceKey != oldWidget.sourceKey;
    final restoreConfigChanged =
        widget.restoreSelection != oldWidget.restoreSelection ||
        widget.restoreController != oldWidget.restoreController ||
        widget.active != oldWidget.active ||
        widget.compareOriginal != oldWidget.compareOriginal;

    if (!_needsImageStream) {
      _unsubscribeImageStream();
      _cancelRestoreWork(clearOutput: true);
      if (widget.restoreSelection.mode == ReaderRestoreMode.off) {
        _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.original));
      }
      return;
    }

    if (_imageStream == null || providerChanged) {
      _cancelRestoreWork(clearOutput: true);
      _subscribeImageStream();
    } else if (restoreConfigChanged) {
      if (_restoreWanted && widget.active) {
        _scheduleRestore();
      } else {
        _cancelRestoreWork(clearOutput: !_restoreWanted);
        if (!widget.restoreSelection.isActive) {
          _reportRestore(
            const ReaderRestoreStatus(ReaderRestoreStage.original),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    _cancelRestoreWork(clearOutput: true);
    _unsubscribeImageStream();
    super.dispose();
  }

  Future<void> _loadSharpenProgram() async {
    final program = await ReaderSharpenProgram.ensureLoaded();
    if (!mounted) return;
    if (program != null) {
      setState(() => _sharpenProgram = program);
    } else {
      widget.onSharpenApplied?.call(false);
    }
  }

  void _subscribeImageStream() {
    _unsubscribeImageStream();
    final stream = widget.imageProvider.resolve(ImageConfiguration.empty);
    _imageStream = stream;
    _streamListener = ImageStreamListener(
      _onImageResolved,
      onError: (_, _) {
        if (!mounted) return;
        if (_restoreWanted) {
          _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.waiting));
        }
      },
    );
    stream.addListener(_streamListener!);
  }

  void _unsubscribeImageStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
    _sourceInfo?.dispose();
    _sourceInfo = null;
  }

  void _onImageResolved(ImageInfo info, bool synchronousCall) {
    if (!mounted) {
      info.dispose();
      return;
    }
    final oldInfo = _sourceInfo;
    _sourceInfo = info;
    oldInfo?.dispose();

    if (_restoreWanted && widget.active) {
      _scheduleRestore();
    } else if (mounted) {
      setState(() {});
    }
  }

  void _cancelRestoreWork({required bool clearOutput}) {
    _requestToken++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (clearOutput && _restoredImage != null) {
      _restoredImage!.dispose();
      _restoredImage = null;
    }
  }

  void _reportRestore(ReaderRestoreStatus status) {
    if (!widget.active || widget.onRestoreStatus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRestoreStatus?.call(status);
    });
  }

  void _scheduleRestore() {
    _cancelRestoreWork(clearOutput: true);
    final controller = widget.restoreController;
    final info = _sourceInfo;
    if (!_restoreWanted || !widget.active || controller == null) return;

    if (info == null) {
      _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.waiting));
      return;
    }

    final srcImage = info.image;
    if (!isRestoreImageSizeAllowed(srcImage.width, srcImage.height)) {
      _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.tooLarge));
      setState(() {});
      return;
    }

    final selection = widget.restoreSelection;
    final cached = controller.peekCached(
      sourceKey: widget.sourceKey,
      width: srcImage.width,
      height: srcImage.height,
      selection: selection,
    );
    if (cached != null) {
      _restoredImage = cached.image;
      _reportRestore(
        const ReaderRestoreStatus(ReaderRestoreStage.ready, cacheHit: true),
      );
      setState(() {});
      return;
    }

    if (controller.unavailableReason != null) {
      _reportRestore(
        ReaderRestoreStatus(
          ReaderRestoreStage.unavailable,
          detail: controller.unavailableReason,
        ),
      );
      setState(() {});
      return;
    }

    _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.processing));
    setState(() {});

    final token = _requestToken;
    Future<void> run() async {
      if (!mounted || token != _requestToken) return;
      final currentInfo = _sourceInfo;
      if (currentInfo == null) return;
      try {
        final output = await controller.restoreImage(
          sourceKey: widget.sourceKey,
          sourceImage: currentInfo.image,
          selection: selection,
        );
        if (!mounted || token != _requestToken) {
          output.image.dispose();
          return;
        }
        _restoredImage?.dispose();
        _restoredImage = output.image;
        _reportRestore(
          ReaderRestoreStatus(
            ReaderRestoreStage.ready,
            elapsedMs: output.elapsedMs,
            cacheHit: output.cacheHit,
          ),
        );
        setState(() {});
      } on ReaderRestoreCancelledException {
        // 已被更新的请求或翻页取消，不覆盖当前状态。
      } on ReaderRestoreUnavailableException catch (e) {
        if (!mounted || token != _requestToken) return;
        final stage = e.message == 'too_large'
            ? ReaderRestoreStage.tooLarge
            : ReaderRestoreStage.unavailable;
        _reportRestore(ReaderRestoreStatus(stage, detail: e.message));
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'reader.restore.run',
          ),
        );
        if (!mounted || token != _requestToken) return;
        _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.failed));
      }
    }

    if (widget.restoreDebounce == Duration.zero) {
      unawaited(run());
    } else {
      _debounceTimer = Timer(widget.restoreDebounce, () => unawaited(run()));
    }
  }

  Widget _buildPlainImage() {
    return Image(
      image: widget.imageProvider,
      fit: widget.fit,
      alignment: widget.alignment,
      width: widget.width,
      height: widget.height,
    );
  }

  Widget _buildFittedImageWidget(ui.Image image, {ui.FragmentProgram? shader}) {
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

        if (shader == null) {
          return RawImage(
            image: image,
            fit: widget.fit,
            alignment: widget.alignment,
            width: resolvedSize.width,
            height: resolvedSize.height,
          );
        }

        return SizedBox(
          width: resolvedSize.width,
          height: resolvedSize.height,
          child: CustomPaint(
            painter: _SharpenedImagePainter(
              image: image,
              program: shader,
              strength: widget.sharpness,
              fit: widget.fit,
              alignment: widget.alignment,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_needsImageStream) {
      return _buildPlainImage();
    }

    if (_restoreWanted) {
      final restored = _restoredImage;
      if (restored != null) {
        return _buildFittedImageWidget(restored);
      }
      return _buildPlainImage();
    }

    // GPU 边缘锐化路径
    final srcImage = _sourceInfo?.image;
    final program = _sharpenProgram;
    if (srcImage == null) {
      return _buildPlainImage();
    }
    final allowed = isSharpenImageSizeAllowed(srcImage.width, srcImage.height);
    if (!allowed || program == null) {
      if (widget.active && widget.onSharpenApplied != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onSharpenApplied?.call(false);
        });
      }
      return _buildPlainImage();
    }

    if (widget.active && widget.onSharpenApplied != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSharpenApplied?.call(true);
      });
    }
    return _buildFittedImageWidget(srcImage, shader: program);
  }
}

class _SharpenedImagePainter extends CustomPainter {
  final ui.Image image;
  final ui.FragmentProgram program;
  final double strength;
  final BoxFit fit;
  final Alignment alignment;

  const _SharpenedImagePainter({
    required this.image,
    required this.program,
    required this.strength,
    required this.fit,
    required this.alignment,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || image.width <= 0 || image.height <= 0) return;
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final fitted = applyBoxFit(fit, imageSize, size);
    final dstRect = alignment.inscribe(fitted.destination, Offset.zero & size);
    if (dstRect.isEmpty) return;

    final shader = program.fragmentShader();
    try {
      shader.setFloat(0, dstRect.left);
      shader.setFloat(1, dstRect.top);
      shader.setFloat(2, dstRect.width);
      shader.setFloat(3, dstRect.height);
      shader.setFloat(4, image.width.toDouble());
      shader.setFloat(5, image.height.toDouble());
      shader.setFloat(6, strength);
      shader.setImageSampler(0, image, filterQuality: FilterQuality.medium);

      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.drawRect(dstRect, Paint()..shader = shader);
      canvas.restore();
    } finally {
      shader.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _SharpenedImagePainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.strength != strength ||
      oldDelegate.fit != fit ||
      oldDelegate.alignment != alignment;
}
