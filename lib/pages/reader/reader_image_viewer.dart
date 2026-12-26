import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:gal/gal.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../models/user_manager.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/reader_chrome.dart';
import '../../utils/app_logger.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/network_error.dart';
import '../../utils/reader_image_saver.dart';
import '../../utils/toast.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/settings_section.dart';

/// 计算全屏查看器常态 1× 浏览时的安全解码长边上限（2.0× 视口物理像素，夹紧在 [1600, 3200]）：
/// 常态肉眼与原图完全一致且大幅削减 2×/4× 超分图与跨页拼图内存；当用户捏合/双击缩放 > 1.35× 时，
/// 自动无缝切换为无上限原尺寸解码，确保 5× 细节清晰度 100% 零妥协。
int readerViewerBaseDecodeCap(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 4.0);
  final longEdge = math.max(size.width, size.height);
  return (longEdge * dpr * 2.0).round().clamp(1600, 3200);
}

/// 零像素解码探测编码图像宽高（仅解析文件头，不分配 RGBA 像素缓冲）。
Future<Size?> probeEncodedImageSizeFromBytes(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width <= 0 || descriptor.height <= 0) return null;
    return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
  } catch (_) {
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Future<Size?> probeEncodedImageSizeFromFile(File file) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    if (!await file.exists()) return null;
    buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width <= 0 || descriptor.height <= 0) return null;
    return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
  } catch (_) {
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Full-screen single-image viewer shared by the manga reader and the novel
/// illustration gallery. Accepts a network URL, a downloaded file path, or
/// in-memory bytes (novel illustrations are fetched by the novel API).
///
/// When [enhancedFile] is provided, users can toggle between original and
/// enhanced output and save the enhanced image directly to the gallery.
class ReaderImageViewer extends StatefulWidget {
  final String imageSource;
  final Uint8List? imageBytes;
  final bool isDownloaded;
  final BaseCacheManager? cacheManager;
  final int pageNumber;
  final int pageCount;
  final File? enhancedFile;
  final String? enhancedLabel;
  final FavoriteImageContext? favoriteContext;

  const ReaderImageViewer({
    super.key,
    this.imageSource = '',
    this.imageBytes,
    this.isDownloaded = false,
    this.cacheManager,
    required this.pageNumber,
    required this.pageCount,
    this.enhancedFile,
    this.enhancedLabel,
    this.favoriteContext,
  }) : assert(
         imageBytes != null || isDownloaded || cacheManager != null,
         'Network images need a cache manager',
       );

  @override
  State<ReaderImageViewer> createState() => _ReaderImageViewerState();
}

class _ReaderImageViewerState extends State<ReaderImageViewer> {
  static const _doubleTapScale = 2.5;
  static const _zoomedScaleThreshold = 1.01;
  static const _fullResScaleThreshold = 1.35;

  final _user = UserManager();
  final _favoriteImages = FavoriteImageStore();
  final TransformationController _transformationController =
      TransformationController();
  final _useFullResNotifier = ValueNotifier<bool>(false);
  ImageStream? _imageStream;
  ImageStreamListener? _imageStreamListener;
  bool _sizeProbeStarted = false;
  Size? _imageSize;
  Offset? _lastDoubleTapLocalPosition;
  int _quarterTurns = 0;
  bool _hasManualRotation = false;
  bool _savingImage = false;
  bool _favoritingImage = false;
  late bool _showEnhanced;

  bool get _hasEnhanced => widget.enhancedFile != null;

  FavoriteImageContext? get _effectiveFavoriteContext {
    final base = widget.favoriteContext;
    if (base == null) return null;
    final enhanced = _showEnhanced && _hasEnhanced;
    return base.copyWith(
      isEnhanced: enhanced,
      enhancedLabel: enhanced ? widget.enhancedLabel : null,
      clearEnhancedLabel: !enhanced,
    );
  }

  bool get _isFavorited {
    final ctx = _effectiveFavoriteContext;
    if (ctx == null) return false;
    final existing = _favoriteImages.findByLogicalKey(ctx.logicalIdentityKey);
    if (existing == null) return false;
    // 若已有原图且当前正在查看超分版，允许再次点击原地升级为超分高清版。
    if (!existing.isEnhanced && ctx.isEnhanced) return false;
    return true;
  }

  @override
  void initState() {
    super.initState();
    _showEnhanced = _hasEnhanced;
    _transformationController.addListener(_onTransformChanged);
    if (widget.favoriteContext != null) {
      _favoriteImages.addListener(_onFavoriteImagesChanged);
      unawaited(_favoriteImages.ensureLoaded());
    }
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _onTransformChanged() {
    if (_useFullResNotifier.value) return;
    if (_transformationController.value.getMaxScaleOnAxis() >
        _fullResScaleThreshold) {
      _useFullResNotifier.value = true;
    }
  }

  void _onFavoriteImagesChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_sizeProbeStarted) {
      _sizeProbeStarted = true;
      unawaited(_resolveImageSize());
    }
  }

  @override
  void dispose() {
    if (widget.favoriteContext != null) {
      _favoriteImages.removeListener(_onFavoriteImagesChanged);
    }
    final listener = _imageStreamListener;
    if (listener != null) {
      _imageStream?.removeListener(listener);
    }
    _transformationController
      ..removeListener(_onTransformChanged)
      ..dispose();
    _useFullResNotifier.dispose();
    super.dispose();
  }

  ImageProvider _displayImageProvider({required bool fullRes}) {
    final ImageProvider base;
    if (_showEnhanced && widget.enhancedFile != null) {
      base = FileImage(widget.enhancedFile!);
    } else if (widget.imageBytes != null) {
      base = MemoryImage(widget.imageBytes!);
    } else if (widget.isDownloaded) {
      base = FileImage(File(widget.imageSource));
    } else {
      base = CachedNetworkImageProvider(
        widget.imageSource,
        cacheManager: widget.cacheManager,
      );
    }
    if (fullRes) return base;
    final cap = readerViewerBaseDecodeCap(context);
    return ResizeImage(
      base,
      width: cap,
      height: cap,
      policy: ResizeImagePolicy.fit,
    );
  }

  void _applyResolvedSize(Size nextSize) {
    if (!mounted || _imageSize == nextSize) return;
    setState(() {
      _imageSize = nextSize;
      _applyAutoRotateForCurrentImage();
    });
  }

  Future<void> _resolveImageSize() async {
    // 优先通过编码文件头零像素解码探测当前实际展示图像的宽高，
    // 避免查看超分图时额外把原图全分辨率解码进内存。
    Size? probed;
    if (_showEnhanced && widget.enhancedFile != null) {
      probed = await probeEncodedImageSizeFromFile(widget.enhancedFile!);
    } else if (widget.imageBytes != null) {
      probed = await probeEncodedImageSizeFromBytes(widget.imageBytes!);
    } else if (widget.isDownloaded) {
      probed = await probeEncodedImageSizeFromFile(File(widget.imageSource));
    } else if (widget.cacheManager != null) {
      try {
        final cached = await widget.cacheManager!.getFileFromCache(
          widget.imageSource,
        );
        if (cached != null) {
          probed = await probeEncodedImageSizeFromFile(cached.file);
        }
      } catch (_) {}
    }
    if (!mounted) return;
    if (probed != null) {
      _applyResolvedSize(probed);
      return;
    }

    // 未命中磁盘缓存的网络冷图：订阅与展示一致的解码流，复用同一份纹理缓存不二次解码。
    if (_imageStreamListener != null) return;
    final stream = _displayImageProvider(fullRes: _useFullResNotifier.value)
        .resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener((imageInfo, _) {
      final nextSize = Size(
        imageInfo.image.width.toDouble(),
        imageInfo.image.height.toDouble(),
      );
      imageInfo.dispose();
      _applyResolvedSize(nextSize);
    });
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  bool get _isLandscapeImage {
    final imageSize = _imageSize;
    if (imageSize == null) return false;
    return imageSize.width > imageSize.height;
  }

  int get _autoRotationQuarterTurns {
    if (!_user.imageViewerAutoRotateLandscape || !_isLandscapeImage) return 0;
    return _normalizeQuarterTurns(_user.imageViewerLandscapeRotation);
  }

  int _normalizeQuarterTurns(int turns) {
    final normalized = turns % 4;
    return normalized < 0 ? normalized + 4 : normalized;
  }

  void _applyAutoRotateForCurrentImage({bool force = false}) {
    if (_hasManualRotation && !force) return;
    _quarterTurns = _autoRotationQuarterTurns;
    _transformationController.value = Matrix4.identity();
  }

  void _resetView() {
    setState(() {
      _hasManualRotation = false;
      _applyAutoRotateForCurrentImage(force: true);
      _transformationController.value = Matrix4.identity();
    });
  }

  void _rotate(int delta) {
    setState(() {
      _hasManualRotation = true;
      _quarterTurns = (_quarterTurns + delta) % 4;
      if (_quarterTurns < 0) _quarterTurns += 4;
      _transformationController.value = Matrix4.identity();
    });
  }

  void _handleDoubleTapDown(TapDownDetails details) {
    _lastDoubleTapLocalPosition = details.localPosition;
  }

  void _handleDoubleTap() {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    if (currentScale > _zoomedScaleThreshold) {
      _transformationController.value = Matrix4.identity();
      return;
    }

    final tapPosition = _lastDoubleTapLocalPosition ?? Offset.zero;
    final scenePoint = _transformationController.toScene(tapPosition);
    _transformationController.value = Matrix4.identity()
      ..translateByDouble(
        tapPosition.dx - scenePoint.dx * _doubleTapScale,
        tapPosition.dy - scenePoint.dy * _doubleTapScale,
        0,
        1,
      )
      ..scaleByDouble(_doubleTapScale, _doubleTapScale, _doubleTapScale, 1);
  }

  Size _fittedImageSize(BoxConstraints constraints) {
    final imageSize = _imageSize;
    final isSideways = _quarterTurns.isOdd;
    final availableSize = Size(
      isSideways ? constraints.maxHeight : constraints.maxWidth,
      isSideways ? constraints.maxWidth : constraints.maxHeight,
    );

    if (imageSize == null ||
        imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        availableSize.width <= 0 ||
        availableSize.height <= 0) {
      return availableSize;
    }

    return applyBoxFit(BoxFit.contain, imageSize, availableSize).destination;
  }

  Rect _imageTapRect(BoxConstraints constraints) {
    final fittedSize = _fittedImageSize(constraints);
    final displayedSize = _quarterTurns.isOdd
        ? Size(fittedSize.height, fittedSize.width)
        : fittedSize;
    final left = (constraints.maxWidth - displayedSize.width) / 2;
    final top = (constraints.maxHeight - displayedSize.height) / 2;
    return Offset(left, top) & displayedSize;
  }

  Future<void> _copyImageSource() async {
    await Clipboard.setData(ClipboardData(text: widget.imageSource));
    if (!mounted) return;
    showToast(
      context,
      widget.isDownloaded
          ? AppLocalizations.of(context)!.readerImagePathCopied
          : AppLocalizations.of(context)!.readerImageUrlCopied,
    );
  }

  Future<({Uint8List bytes, bool isEnhanced})>
  _resolveCurrentImageBytes() async {
    final savedEnhanced = _showEnhanced && _hasEnhanced;
    if (savedEnhanced && widget.enhancedFile != null) {
      return (
        bytes: await widget.enhancedFile!.readAsBytes(),
        isEnhanced: true,
      );
    }
    if (widget.imageBytes != null) {
      return (bytes: widget.imageBytes!, isEnhanced: false);
    }
    if (widget.isDownloaded) {
      return (
        bytes: await File(widget.imageSource).readAsBytes(),
        isEnhanced: false,
      );
    }
    final fileInfo = await widget.cacheManager!.getFileFromCache(
      widget.imageSource,
    );
    if (fileInfo != null) {
      return (bytes: await fileInfo.file.readAsBytes(), isEnhanced: false);
    }
    return (bytes: await _downloadImageBytes(), isEnhanced: false);
  }

  Future<void> _toggleFavoriteImage() async {
    final favoriteCtx = _effectiveFavoriteContext;
    if (favoriteCtx == null || _favoritingImage) return;
    setState(() => _favoritingImage = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      await _favoriteImages.ensureLoaded();
      final existing = _favoriteImages.findByLogicalKey(
        favoriteCtx.logicalIdentityKey,
      );
      final shouldUpgrade =
          existing != null && !existing.isEnhanced && favoriteCtx.isEnhanced;
      if (existing != null && !shouldUpgrade) {
        await _favoriteImages.removeById(existing.id);
        if (mounted) {
          showToast(context, l10n.readerFavoriteImageRemoved);
        }
        return;
      }
      final resolved = await _resolveCurrentImageBytes();
      if (!mounted) return;
      final effectiveCtx = favoriteCtx.copyWith(
        isEnhanced: resolved.isEnhanced,
        enhancedLabel: resolved.isEnhanced ? widget.enhancedLabel : null,
        clearEnhancedLabel: !resolved.isEnhanced,
      );
      final outcome = await _favoriteImages.upsertImage(
        bytes: resolved.bytes,
        context: effectiveCtx,
      );
      if (mounted) {
        showToast(
          context,
          outcome.upgradedToEnhanced
              ? l10n.favoriteImagesUpgradedToHd
              : (resolved.isEnhanced
                    ? l10n.readerFavoriteImageAddedEnhanced
                    : l10n.readerFavoriteImageAdded),
        );
      }
    } catch (error, stackTrace) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stackTrace,
          source: 'reader_image_viewer.favorite',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.readerFavoriteImageFailed(
            NetworkError.message(error, l10n: l10n),
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _favoritingImage = false);
    }
  }

  Future<void> _saveImage() async {
    if (_savingImage) return;
    setState(() => _savingImage = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      if (!await ReaderImageSaver.requestAccess()) {
        if (mounted) {
          showToast(
            context,
            l10n.readerSaveImagePermissionDenied,
            isError: true,
          );
        }
        return;
      }
      final resolved = await _resolveCurrentImageBytes();
      if (!mounted) return;
      await ReaderImageSaver.save(resolved.bytes);
      if (mounted) {
        showToast(
          context,
          resolved.isEnhanced
              ? l10n.readerViewerSavedEnhancedToast
              : l10n.readerImageSaved,
        );
      }
    } catch (error, stackTrace) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stackTrace,
          source: 'reader_image_viewer',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.readerSaveImageFailedDetail(
            NetworkError.message(
              error is GalException ? error.platformException : error,
              l10n: l10n,
            ),
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _savingImage = false);
    }
  }

  Future<Uint8List> _downloadImageBytes() async {
    final file = await widget.cacheManager!.getSingleFile(widget.imageSource);
    return file.readAsBytes();
  }

  void _showViewerSettings() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => ReaderViewerRotationSettingsSheet(
        onChanged: () {
          if (!mounted) return;
          setState(() {
            _hasManualRotation = false;
            _applyAutoRotateForCurrentImage(force: true);
          });
        },
      ),
    );
  }

  Widget _buildImage() {
    Widget image = ValueListenableBuilder<bool>(
      valueListenable: _useFullResNotifier,
      builder: (context, fullRes, _) {
        final provider = _displayImageProvider(fullRes: fullRes);
        return Image(
          image: provider,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, synchronous) {
            if (synchronous || frame != null || fullRes) return child;
            return const Center(
              child: ExpressiveLoadingIndicator(color: ReaderChrome.onSurface),
            );
          },
          errorBuilder: (_, _, _) => const _ReaderImageViewerError(),
        );
      },
    );

    if (Theme.of(context).brightness == Brightness.dark &&
        _user.readerDimming > 0) {
      image = Stack(
        children: [
          image,
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: ReaderChrome.dimOverlay(_user.readerDimming),
              ),
            ),
          ),
        ],
      );
    }

    return image;
  }

  Widget _buildViewport() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final imageSize = _fittedImageSize(constraints);
        final imageTapRect = _imageTapRect(constraints);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTapDown: (details) {
            if (imageTapRect.contains(details.localPosition)) {
              _handleDoubleTapDown(details);
            } else {
              _lastDoubleTapLocalPosition = null;
            }
          },
          onDoubleTap: () {
            if (_lastDoubleTapLocalPosition != null) {
              _handleDoubleTap();
            }
          },
          child: InteractiveViewer(
            transformationController: _transformationController,
            minScale: 1,
            maxScale: 5,
            child: SizedBox(
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: Center(
                child: RotatedBox(
                  quarterTurns: _quarterTurns,
                  child: SizedBox(
                    width: imageSize.width,
                    height: imageSize.height,
                    child: _buildImage(),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildIconButton({
    Key? key,
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    Color? color,
  }) {
    return IconButton(
      key: key,
      icon: Icon(icon, color: color ?? ReaderChrome.onSurface, size: 20),
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: ReaderChrome.controlScrim,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _buildTopBar() {
    final l10n = AppLocalizations.of(context)!;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Row(
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                color: ReaderChrome.controlScrim,
                borderRadius: AppRadius.lgR,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  '${widget.pageNumber}/${widget.pageCount}',
                  style: const TextStyle(
                    color: ReaderChrome.onSurface,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (_hasEnhanced) ...[
              const SizedBox(width: AppSpacing.sm),
              InkWell(
                key: const ValueKey('reader-viewer-enhanced-toggle'),
                borderRadius: AppRadius.lgR,
                onTap: () => setState(() => _showEnhanced = !_showEnhanced),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _showEnhanced
                        ? Theme.of(context).colorScheme.primary
                              .withValues(alpha: 0.85)
                        : ReaderChrome.controlScrim,
                    borderRadius: AppRadius.lgR,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _showEnhanced
                              ? Icons.auto_awesome
                              : Icons.image_outlined,
                          size: 14,
                          color: ReaderChrome.onSurface,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _showEnhanced
                              ? (widget.enhancedLabel ??
                                    l10n.readerViewerEnhancedBadge)
                              : l10n.readerRestoreStatusOriginal,
                          style: const TextStyle(
                            color: ReaderChrome.onSurface,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const Spacer(),
            if (_effectiveFavoriteContext != null) ...[
              _buildIconButton(
                key: const ValueKey('reader-viewer-favorite-btn'),
                icon: _isFavorited ? Icons.favorite : Icons.favorite_border,
                color: _isFavorited
                    ? const Color(0xFFFF6B8B)
                    : ReaderChrome.onSurface,
                tooltip: _isFavorited
                    ? l10n.readerFavoriteImageRemove
                    : l10n.readerFavoriteImageAdd,
                onPressed: _favoritingImage ? null : _toggleFavoriteImage,
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            _buildIconButton(
              icon: Icons.save_alt,
              tooltip: l10n.readerSaveImage,
              onPressed: _savingImage ? null : _saveImage,
            ),
            if (widget.imageBytes == null) ...[
              const SizedBox(width: AppSpacing.sm),
              _buildIconButton(
                icon: Icons.copy_all_outlined,
                tooltip: widget.isDownloaded
                    ? l10n.readerCopyImagePath
                    : l10n.readerCopyImageUrl,
                onPressed: _copyImageSource,
              ),
            ],
            const SizedBox(width: AppSpacing.sm),
            _buildIconButton(
              icon: Icons.settings,
              tooltip: l10n.readerImageViewerSettingsTooltip,
              onPressed: _showViewerSettings,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      child: Scaffold(
        backgroundColor: ReaderChrome.surface,
        body: Stack(
          children: [
            Positioned.fill(child: _buildViewport()),
            Align(alignment: Alignment.topCenter, child: _buildTopBar()),
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      _buildIconButton(
                        icon: Icons.center_focus_strong,
                        tooltip: AppLocalizations.of(context)!.resetButton,
                        onPressed: _resetView,
                      ),
                      _buildIconButton(
                        icon: Icons.rotate_left,
                        tooltip: AppLocalizations.of(context)!.readerRotateLeft,
                        onPressed: () => _rotate(-1),
                      ),
                      _buildIconButton(
                        icon: Icons.rotate_right,
                        tooltip: AppLocalizations.of(context)!
                            .readerRotateRight,
                        onPressed: () => _rotate(1),
                      ),
                      _buildIconButton(
                        icon: Icons.close,
                        tooltip: AppLocalizations.of(context)!.closeButton,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReaderImageViewerError extends StatelessWidget {
  const _ReaderImageViewerError();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(
        Icons.broken_image,
        color: ReaderChrome.onSurfaceSubtle,
        size: 56,
      ),
    );
  }
}

/// 单图与双页全屏查看器共用的横图自动旋转设置底部面板。
class ReaderViewerRotationSettingsSheet extends StatefulWidget {
  final VoidCallback onChanged;

  const ReaderViewerRotationSettingsSheet({super.key, required this.onChanged});

  @override
  State<ReaderViewerRotationSettingsSheet> createState() =>
      _ReaderViewerRotationSettingsSheetState();
}

class _ReaderViewerRotationSettingsSheetState
    extends State<ReaderViewerRotationSettingsSheet> {
  final _user = UserManager();

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    return AppSheet(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppLocalizations.of(context)!.readerImageViewerSettingsTitle,
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: AppSpacing.md),
            SettingsSection(
              key: const ValueKey('reader-image-rotation-card'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      AppLocalizations.of(context)!.readerAutoRotateLandscape,
                    ),
                    subtitle: Text(
                      AppLocalizations.of(context)!
                          .readerAutoRotateLandscapeDesc,
                    ),
                    value: _user.imageViewerAutoRotateLandscape,
                    onChanged: (value) {
                      _user.setImageViewerAutoRotateLandscape(value);
                      setState(() {});
                      widget.onChanged();
                    },
                  ),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 180),
                    opacity: _user.imageViewerAutoRotateLandscape ? 1 : 0.45,
                    child: IgnorePointer(
                      ignoring: !_user.imageViewerAutoRotateLandscape,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            AppLocalizations.of(context)!
                                .readerRotationDirection,
                            style: tt.bodyMedium,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<int>(
                              segments: [
                                ButtonSegment(
                                  value: -1,
                                  icon: const Icon(Icons.rotate_left),
                                  label: Text(
                                    AppLocalizations.of(context)!
                                        .readerRotateLeftShort,
                                  ),
                                ),
                                ButtonSegment(
                                  value: 1,
                                  icon: const Icon(Icons.rotate_right),
                                  label: Text(
                                    AppLocalizations.of(context)!
                                        .readerRotateRightShort,
                                  ),
                                ),
                              ],
                              selected: {_user.imageViewerLandscapeRotation},
                              onSelectionChanged: (selection) {
                                _user.setImageViewerLandscapeRotation(
                                  selection.first,
                                );
                                setState(() {});
                                widget.onChanged();
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
