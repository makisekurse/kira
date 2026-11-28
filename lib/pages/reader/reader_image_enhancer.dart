import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../models/reader_settings.dart';
import '../../utils/app_logger.dart';
import 'reader_ncnn_sr_engine.dart';
import 'reader_restore_engine.dart';
import 'reader_sr_model_manager.dart';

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

/// 承载漫画阅读器的三层画质增强（L3 AI 精修 2× / L2 离线快速 1×·2× / L1 GPU 锐化）。
///
/// 优先级：L3 AI 超分 > L2 离线快速增强（1× 修复或 2× 超分）> L1 GPU 锐化。
/// 关闭增强或处于「原图对比」状态时，直接回退为标准 [Image]，零额外开销；
/// 异步增强均先显示原图并经防抖后无缝替换，不闪屏。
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
  final InstalledSrModel? aiSrModel;
  final ReaderSuperResController? superResController;
  final bool onlyLowRes;
  final bool compareOriginal;
  final bool active;
  final Duration restoreDebounce;
  final ValueChanged<ReaderRestoreStatus>? onRestoreStatus;
  final ValueChanged<ReaderRestoreStatus>? onAiSrStatus;
  final ValueChanged<bool>? onSharpenApplied;
  final VoidCallback? onEnhancedReady;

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
    this.aiSrModel,
    this.superResController,
    this.onlyLowRes = false,
    this.compareOriginal = false,
    this.active = true,
    this.restoreDebounce = const Duration(milliseconds: 150),
    this.onRestoreStatus,
    this.onAiSrStatus,
    this.onSharpenApplied,
    this.onEnhancedReady,
  });

  @override
  State<ReaderEnhancedImage> createState() => _ReaderEnhancedImageState();
}

class _ReaderEnhancedImageState extends State<ReaderEnhancedImage> {
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  ImageInfo? _sourceInfo;

  ui.FragmentProgram? _sharpenProgram;
  ui.Image? _enhancedImage;
  Timer? _debounceTimer;
  int _requestToken = 0;

  bool get _aiSrWanted =>
      !widget.compareOriginal &&
      widget.aiSrModel != null &&
      widget.superResController != null;

  bool get _restoreWanted =>
      !widget.compareOriginal &&
      !_aiSrWanted &&
      widget.restoreSelection.isActive &&
      widget.restoreController != null;

  bool get _sharpenWanted =>
      !widget.compareOriginal &&
      !_aiSrWanted &&
      !widget.restoreSelection.isActive &&
      widget.sharpness > 0;

  bool get _needsImageStream => _aiSrWanted || _restoreWanted || _sharpenWanted;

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
    final configChanged =
        widget.restoreSelection != oldWidget.restoreSelection ||
        widget.restoreController != oldWidget.restoreController ||
        widget.aiSrModel?.spec.id != oldWidget.aiSrModel?.spec.id ||
        widget.superResController != oldWidget.superResController ||
        widget.onlyLowRes != oldWidget.onlyLowRes ||
        widget.active != oldWidget.active ||
        widget.compareOriginal != oldWidget.compareOriginal;

    if (!_needsImageStream) {
      _unsubscribeImageStream();
      _cancelEnhanceWork(clearOutput: true);
      if (widget.restoreSelection.mode == ReaderRestoreMode.off &&
          !widget.restoreSelection.isUpscale2x) {
        _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.original));
      }
      if (widget.aiSrModel == null) {
        _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.original));
      }
      return;
    }

    if (_imageStream == null || providerChanged) {
      _cancelEnhanceWork(clearOutput: true);
      _subscribeImageStream();
    } else if (configChanged) {
      if ((_aiSrWanted || _restoreWanted) && widget.active) {
        _scheduleEnhancement();
      } else {
        _cancelEnhanceWork(clearOutput: !(_aiSrWanted || _restoreWanted));
        if (!widget.restoreSelection.isActive) {
          _reportRestore(
            const ReaderRestoreStatus(ReaderRestoreStage.original),
          );
        }
        if (widget.aiSrModel == null) {
          _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.original));
        }
      }
    }
  }

  @override
  void dispose() {
    _cancelEnhanceWork(clearOutput: true);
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
        if (_aiSrWanted) {
          _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.waiting));
        } else if (_restoreWanted) {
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

    if ((_aiSrWanted || _restoreWanted) && widget.active) {
      _scheduleEnhancement();
    } else if (mounted) {
      setState(() {});
    }
  }

  void _disposeImageSafely(ui.Image? image) {
    if (image == null) return;
    // 延迟到本帧光栅化结束后再释放 ui.Image，避免 RawImage / Impeller 绘制已释放纹理导致闪退。
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }

  void _cancelEnhanceWork({required bool clearOutput}) {
    _requestToken++;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (clearOutput && _enhancedImage != null) {
      final old = _enhancedImage;
      _enhancedImage = null;
      _disposeImageSafely(old);
    }
  }

  void _reportRestore(ReaderRestoreStatus status) {
    if (!widget.active || widget.onRestoreStatus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRestoreStatus?.call(status);
    });
  }

  void _reportAiSr(ReaderRestoreStatus status) {
    if (!widget.active || widget.onAiSrStatus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onAiSrStatus?.call(status);
    });
  }

  void _notifyEnhancedReady() {
    if (!widget.active || widget.onEnhancedReady == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onEnhancedReady?.call();
    });
  }

  void _scheduleEnhancement() {
    if (_aiSrWanted) {
      _scheduleAiSr();
    } else if (_restoreWanted) {
      _scheduleRestore();
    }
  }

  void _scheduleAiSr() {
    _cancelEnhanceWork(clearOutput: true);
    final controller = widget.superResController;
    final model = widget.aiSrModel;
    final info = _sourceInfo;
    if (!_aiSrWanted || !widget.active || controller == null || model == null) {
      if (mounted) setState(() {});
      return;
    }

    if (info == null) {
      _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.waiting));
      if (mounted) setState(() {});
      return;
    }

    final srcImage = info.image;
    if (!isUpscaleImageSizeAllowed(
      srcImage.width,
      srcImage.height,
      scale: model.spec.scale,
    )) {
      _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.tooLarge));
      setState(() {});
      return;
    }
    if (widget.onlyLowRes &&
        !isLowResForUpscale(srcImage.width, srcImage.height)) {
      _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.skippedHighRes));
      setState(() {});
      return;
    }

    final cached = controller.peekCached(
      sourceKey: widget.sourceKey,
      width: srcImage.width,
      height: srcImage.height,
      modelId: model.spec.id,
    );
    if (cached != null) {
      _enhancedImage = cached.image;
      _reportAiSr(
        ReaderRestoreStatus(
          ReaderRestoreStage.ready,
          cacheHit: true,
          detail: cached.backendName,
        ),
      );
      _notifyEnhancedReady();
      setState(() {});
      return;
    }

    if (controller.unavailableReason != null) {
      _reportAiSr(
        ReaderRestoreStatus(
          ReaderRestoreStage.unavailable,
          detail: controller.unavailableReason,
        ),
      );
      setState(() {});
      return;
    }

    _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.processing));
    setState(() {});

    final token = _requestToken;
    Future<void> run() async {
      if (!mounted || token != _requestToken) return;
      final currentInfo = _sourceInfo;
      if (currentInfo == null) return;
      final ownedSrc = currentInfo.image.clone();
      try {
        final output = await controller.upscaleImage(
          sourceKey: widget.sourceKey,
          sourceImage: ownedSrc,
          model: model,
          onlyLowRes: widget.onlyLowRes,
        );
        if (!mounted || token != _requestToken) {
          output.image.dispose();
          return;
        }
        final prev = _enhancedImage;
        _enhancedImage = output.image;
        _disposeImageSafely(prev);
        _reportAiSr(
          ReaderRestoreStatus(
            ReaderRestoreStage.ready,
            elapsedMs: output.elapsedMs,
            cacheHit: output.cacheHit,
            detail: output.backendName,
          ),
        );
        _notifyEnhancedReady();
        setState(() {});
      } on ReaderRestoreCancelledException {
        // 已被更新的请求或翻页取消，不覆盖当前状态。
      } on ReaderRestoreUnavailableException catch (e) {
        if (!mounted || token != _requestToken) return;
        final stage = switch (e.message) {
          'too_large' => ReaderRestoreStage.tooLarge,
          'skipped_high_res' => ReaderRestoreStage.skippedHighRes,
          _ => ReaderRestoreStage.unavailable,
        };
        _reportAiSr(ReaderRestoreStatus(stage, detail: e.message));
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'reader.ai_sr.run',
          ),
        );
        if (!mounted || token != _requestToken) return;
        _reportAiSr(const ReaderRestoreStatus(ReaderRestoreStage.failed));
      } finally {
        ownedSrc.dispose();
      }
    }

    if (widget.restoreDebounce == Duration.zero) {
      unawaited(run());
    } else {
      _debounceTimer = Timer(widget.restoreDebounce, () => unawaited(run()));
    }
  }

  void _scheduleRestore() {
    _cancelEnhanceWork(clearOutput: true);
    final controller = widget.restoreController;
    final info = _sourceInfo;
    if (!_restoreWanted || !widget.active || controller == null) {
      if (mounted) setState(() {});
      return;
    }

    if (info == null) {
      _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.waiting));
      if (mounted) setState(() {});
      return;
    }

    final srcImage = info.image;
    final selection = widget.restoreSelection;
    if (!isRestoreImageSizeAllowed(
      srcImage.width,
      srcImage.height,
      scale: selection.scale,
    )) {
      _reportRestore(const ReaderRestoreStatus(ReaderRestoreStage.tooLarge));
      setState(() {});
      return;
    }
    if (widget.onlyLowRes &&
        selection.isUpscale2x &&
        !isLowResForUpscale(srcImage.width, srcImage.height)) {
      _reportRestore(
        const ReaderRestoreStatus(ReaderRestoreStage.skippedHighRes),
      );
      setState(() {});
      return;
    }

    final cached = controller.peekCached(
      sourceKey: widget.sourceKey,
      width: srcImage.width,
      height: srcImage.height,
      selection: selection,
    );
    if (cached != null) {
      _enhancedImage = cached.image;
      _reportRestore(
        const ReaderRestoreStatus(ReaderRestoreStage.ready, cacheHit: true),
      );
      _notifyEnhancedReady();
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
      final ownedSrc = currentInfo.image.clone();
      try {
        final output = await controller.restoreImage(
          sourceKey: widget.sourceKey,
          sourceImage: ownedSrc,
          selection: selection,
          onlyLowRes: widget.onlyLowRes,
        );
        if (!mounted || token != _requestToken) {
          output.image.dispose();
          return;
        }
        final prev = _enhancedImage;
        _enhancedImage = output.image;
        _disposeImageSafely(prev);
        _reportRestore(
          ReaderRestoreStatus(
            ReaderRestoreStage.ready,
            elapsedMs: output.elapsedMs,
            cacheHit: output.cacheHit,
          ),
        );
        _notifyEnhancedReady();
        setState(() {});
      } on ReaderRestoreCancelledException {
        // 已被更新的请求或翻页取消，不覆盖当前状态。
      } on ReaderRestoreUnavailableException catch (e) {
        if (!mounted || token != _requestToken) return;
        final stage = switch (e.message) {
          'too_large' => ReaderRestoreStage.tooLarge,
          'skipped_high_res' => ReaderRestoreStage.skippedHighRes,
          _ => ReaderRestoreStage.unavailable,
        };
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
      } finally {
        ownedSrc.dispose();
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

    if (_aiSrWanted || _restoreWanted) {
      final enhanced = _enhancedImage;
      if (enhanced != null) {
        return _buildFittedImageWidget(enhanced);
      }
      return _buildPlainImage();
    }

    // L1 GPU 边缘锐化路径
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
