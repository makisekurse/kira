import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../../l10n/app_localizations.dart';
import '../../models/chapter.dart';
import '../../models/user_manager.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/reader_chrome.dart';
import '../../utils/favorite_image_store.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/double_page_icon.dart';
import '../../widgets/settings_section.dart';
import 'reader_spread.dart';

/// 零等待全屏双页拼图查看器。
///
/// 与阅读器双页翻页采用完全一致的双图并排实时渲染，直接复用现有缓存与超分文件，
/// 打开瞬间直出，无需后台重新解码与合成 PNG；仅在用户主动「收藏」或「保存到相册」时
/// 才按需触发一次无缝像素拼接。
class ReaderSpreadViewer extends StatefulWidget {
  final ChapterDetail chapter;
  final int initialLeftLocalIndex;
  final int initialRightLocalIndex;
  final BaseCacheManager? cacheManager;
  final File? Function(int localIndex)? resolveEnhancedFile;
  final String? Function(int localIndex)? resolveEnhancedLabel;
  final bool Function(int leftLocalIndex, int rightLocalIndex)?
  isSpreadFavorited;
  final Future<void> Function(int leftLocalIndex, int rightLocalIndex)?
  onFavoriteSpread;
  final Future<void> Function(int leftLocalIndex, int rightLocalIndex)?
  onSaveSpread;
  final void Function(int leftLocalIndex, int rightLocalIndex)?
  onApplyReadingPair;

  const ReaderSpreadViewer({
    super.key,
    required this.chapter,
    required this.initialLeftLocalIndex,
    required this.initialRightLocalIndex,
    this.cacheManager,
    this.resolveEnhancedFile,
    this.resolveEnhancedLabel,
    this.isSpreadFavorited,
    this.onFavoriteSpread,
    this.onSaveSpread,
    this.onApplyReadingPair,
  });

  @override
  State<ReaderSpreadViewer> createState() => _ReaderSpreadViewerState();
}

class _ReaderSpreadViewerState extends State<ReaderSpreadViewer> {
  static const _doubleTapScale = 2.5;
  static const _zoomedScaleThreshold = 1.01;

  final _user = UserManager();
  final _favoriteImages = FavoriteImageStore();
  final _transformationController = TransformationController();

  late int _leftLocalIndex;
  late int _rightLocalIndex;

  ImageStream? _leftStream;
  ImageStreamListener? _leftListener;
  ImageStream? _rightStream;
  ImageStreamListener? _rightListener;
  Size? _leftSize;
  Size? _rightSize;

  Offset? _lastDoubleTapLocalPosition;
  int _quarterTurns = 0;
  bool _hasManualRotation = false;
  bool _showEnhanced = true;
  bool _savingImage = false;
  bool _favoritingImage = false;
  bool _showChrome = true;

  int get _pageCount => widget.chapter.contents.length;

  bool get _hasDistinctPages => _leftLocalIndex != _rightLocalIndex;

  bool get _isAdjacentPair => (_leftLocalIndex - _rightLocalIndex).abs() == 1;

  bool get _canShiftPrev => _leftLocalIndex > 0 && _rightLocalIndex > 0;

  bool get _canShiftNext =>
      _leftLocalIndex + 1 < _pageCount && _rightLocalIndex + 1 < _pageCount;

  File? get _leftEnhancedFile =>
      widget.resolveEnhancedFile?.call(_leftLocalIndex);

  File? get _rightEnhancedFile =>
      widget.resolveEnhancedFile?.call(_rightLocalIndex);

  bool get _hasEnhanced =>
      _leftEnhancedFile != null || _rightEnhancedFile != null;

  String? get _enhancedLabel =>
      widget.resolveEnhancedLabel?.call(_leftLocalIndex) ??
      widget.resolveEnhancedLabel?.call(_rightLocalIndex);

  bool get _isFavorited =>
      widget.isSpreadFavorited?.call(_leftLocalIndex, _rightLocalIndex) ??
      false;

  /// 计算左右两页等高贴合后的整体逻辑比例（与实际拼接画布比例一致）。
  Size? get _combinedSpreadSize {
    final l = _leftSize;
    final r = _rightSize;
    if (l != null &&
        r != null &&
        l.width > 0 &&
        l.height > 0 &&
        r.width > 0 &&
        r.height > 0) {
      final h = l.height >= r.height ? l.height : r.height;
      final lw = l.width * (h / l.height);
      final rw = r.width * (h / r.height);
      return Size(lw + rw, h);
    }
    if (l != null && l.width > 0 && l.height > 0) {
      return Size(l.width * 2, l.height);
    }
    if (r != null && r.width > 0 && r.height > 0) {
      return Size(r.width * 2, r.height);
    }
    // 两张竖漫拼合天然呈横向比例，首帧未解码完先按典型双页宽图估算，避免自动旋转跳变。
    return const Size(1400, 1000);
  }

  @override
  void initState() {
    super.initState();
    final maxIdx = _pageCount > 0 ? _pageCount - 1 : 0;
    _leftLocalIndex = widget.initialLeftLocalIndex.clamp(0, maxIdx);
    _rightLocalIndex = widget.initialRightLocalIndex.clamp(0, maxIdx);
    _showEnhanced = _hasEnhanced;
    _favoriteImages.addListener(_onFavoriteImagesChanged);
    unawaited(_favoriteImages.ensureLoaded());
    _applyAutoRotateForCurrentSpread(force: true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rebindImageStreams();
  }

  @override
  void dispose() {
    _favoriteImages.removeListener(_onFavoriteImagesChanged);
    _clearStreams();
    _transformationController.dispose();
    super.dispose();
  }

  void _onFavoriteImagesChanged() {
    if (mounted) setState(() {});
  }

  void _clearStreams() {
    if (_leftListener != null) {
      _leftStream?.removeListener(_leftListener!);
      _leftListener = null;
      _leftStream = null;
    }
    if (_rightListener != null) {
      _rightStream?.removeListener(_rightListener!);
      _rightListener = null;
      _rightStream = null;
    }
  }

  ImageProvider? _providerFor(int localIndex) {
    if (localIndex < 0 || localIndex >= _pageCount) return null;
    final enhanced = _showEnhanced
        ? widget.resolveEnhancedFile?.call(localIndex)
        : null;
    if (enhanced != null) return FileImage(enhanced);
    final source = widget.chapter.contents[localIndex];
    if (source.isEmpty) return null;
    if (widget.chapter.isDownloaded) return FileImage(File(source));
    return CachedNetworkImageProvider(
      source,
      cacheManager: widget.cacheManager,
    );
  }

  void _rebindImageStreams() {
    _clearStreams();
    final config = createLocalImageConfiguration(context);

    final leftProvider = _providerFor(_leftLocalIndex);
    if (leftProvider != null) {
      final stream = leftProvider.resolve(config);
      final listener = ImageStreamListener((info, _) {
        final next = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (!mounted || _leftSize == next) return;
        setState(() {
          _leftSize = next;
          _applyAutoRotateForCurrentSpread();
        });
      });
      _leftStream = stream;
      _leftListener = listener;
      stream.addListener(listener);
    }

    final rightProvider = _providerFor(_rightLocalIndex);
    if (rightProvider != null) {
      final stream = rightProvider.resolve(config);
      final listener = ImageStreamListener((info, _) {
        final next = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (!mounted || _rightSize == next) return;
        setState(() {
          _rightSize = next;
          _applyAutoRotateForCurrentSpread();
        });
      });
      _rightStream = stream;
      _rightListener = listener;
      stream.addListener(listener);
    }
  }

  bool get _isLandscapeSpread {
    final size = _combinedSpreadSize;
    return size != null && size.width > size.height;
  }

  int get _autoRotationQuarterTurns {
    if (!_user.imageViewerAutoRotateLandscape || !_isLandscapeSpread) return 0;
    final raw = _user.imageViewerLandscapeRotation % 4;
    return raw < 0 ? raw + 4 : raw;
  }

  void _applyAutoRotateForCurrentSpread({bool force = false}) {
    if (_hasManualRotation && !force) return;
    _quarterTurns = _autoRotationQuarterTurns;
    _transformationController.value = Matrix4.identity();
  }

  void _resetView() {
    setState(() {
      _hasManualRotation = false;
      _applyAutoRotateForCurrentSpread(force: true);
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

  void _updatePair(int nextLeft, int nextRight) {
    if (nextLeft < 0 ||
        nextLeft >= _pageCount ||
        nextRight < 0 ||
        nextRight >= _pageCount) {
      return;
    }
    setState(() {
      _leftLocalIndex = nextLeft;
      _rightLocalIndex = nextRight;
      _leftSize = null;
      _rightSize = null;
      _transformationController.value = Matrix4.identity();
    });
    _rebindImageStreams();
  }

  void _shiftBoth(int delta) {
    _updatePair(_leftLocalIndex + delta, _rightLocalIndex + delta);
  }

  void _swapSides() {
    _updatePair(_rightLocalIndex, _leftLocalIndex);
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

  Future<void> _handleFavorite() async {
    final cb = widget.onFavoriteSpread;
    if (cb == null || !_hasDistinctPages || _favoritingImage) return;
    setState(() => _favoritingImage = true);
    try {
      await cb(_leftLocalIndex, _rightLocalIndex);
    } finally {
      if (mounted) setState(() => _favoritingImage = false);
    }
  }

  Future<void> _handleSave() async {
    final cb = widget.onSaveSpread;
    if (cb == null || !_hasDistinctPages || _savingImage) return;
    setState(() => _savingImage = true);
    try {
      await cb(_leftLocalIndex, _rightLocalIndex);
    } finally {
      if (mounted) setState(() => _savingImage = false);
    }
  }

  void _handleApplyReadingPair() {
    final cb = widget.onApplyReadingPair;
    if (cb == null || !_isAdjacentPair) return;
    Navigator.of(context).pop((
      leftLocal: _leftLocalIndex,
      rightLocal: _rightLocalIndex,
      appliedReadingPair: true,
    ));
    cb(_leftLocalIndex, _rightLocalIndex);
  }

  void _closeViewer() {
    Navigator.of(context).pop((
      leftLocal: _leftLocalIndex,
      rightLocal: _rightLocalIndex,
      appliedReadingPair: false,
    ));
  }

  void _showViewerSettings() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _SpreadViewerSettingsSheet(
        onChanged: () {
          if (!mounted) return;
          setState(() {
            _hasManualRotation = false;
            _applyAutoRotateForCurrentSpread(force: true);
          });
        },
      ),
    );
  }

  Widget _buildLeaf(int localIndex, Alignment alignment) {
    if (localIndex < 0 || localIndex >= _pageCount) {
      return const SizedBox.shrink();
    }
    final enhanced = _showEnhanced
        ? widget.resolveEnhancedFile?.call(localIndex)
        : null;
    Widget image;
    if (enhanced != null) {
      image = Image.file(
        enhanced,
        key: ValueKey('spread-viewer-sr-${widget.chapter.uuid}-$localIndex'),
        fit: BoxFit.contain,
        alignment: alignment,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const _SpreadLeafError(),
      );
    } else {
      final source = widget.chapter.contents[localIndex];
      if (source.isEmpty) {
        image = const _SpreadLeafError();
      } else if (widget.chapter.isDownloaded) {
        image = Image.file(
          File(source),
          key: ValueKey(
            'spread-viewer-file-${widget.chapter.uuid}-$localIndex',
          ),
          fit: BoxFit.contain,
          alignment: alignment,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const _SpreadLeafError(),
        );
      } else {
        image = CachedNetworkImage(
          key: ValueKey('spread-viewer-net-${widget.chapter.uuid}-$localIndex'),
          imageUrl: source,
          cacheManager: widget.cacheManager,
          fit: BoxFit.contain,
          alignment: alignment,
          placeholder: (_, _) => const Center(
            child: ExpressiveLoadingIndicator(color: ReaderChrome.onSurface),
          ),
          errorWidget: (_, _, _) => const _SpreadLeafError(),
        );
      }
    }

    if (Theme.of(context).brightness == Brightness.dark &&
        _user.readerDimming > 0) {
      image = Stack(
        fit: StackFit.expand,
        children: [
          image,
          IgnorePointer(
            child: ColoredBox(
              color: ReaderChrome.dimOverlay(_user.readerDimming),
            ),
          ),
        ],
      );
    }
    return image;
  }

  Widget _buildSpreadSurface(BoxConstraints constraints) {
    final isSideways = _quarterTurns.isOdd;
    final availableSize = Size(
      isSideways ? constraints.maxHeight : constraints.maxWidth,
      isSideways ? constraints.maxWidth : constraints.maxHeight,
    );
    final spreadSize = _combinedSpreadSize;
    final fitted =
        spreadSize != null &&
            spreadSize.width > 0 &&
            spreadSize.height > 0 &&
            availableSize.width > 0 &&
            availableSize.height > 0
        ? applyBoxFit(BoxFit.contain, spreadSize, availableSize).destination
        : availableSize;

    // 精确按两张图高度一致后的宽度比分配左右列宽，消除高宽差异带来的中缝错位。
    var leftFlex = 1000;
    var rightFlex = 1000;
    final l = _leftSize;
    final r = _rightSize;
    if (l != null &&
        r != null &&
        l.height > 0 &&
        r.height > 0 &&
        l.width > 0 &&
        r.width > 0) {
      final h = l.height >= r.height ? l.height : r.height;
      leftFlex = (l.width * (h / l.height)).round().clamp(1, 100000);
      rightFlex = (r.width * (h / r.height)).round().clamp(1, 100000);
    }

    return RotatedBox(
      quarterTurns: _quarterTurns,
      child: SizedBox(
        width: fitted.width,
        height: fitted.height,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: leftFlex,
                child: _buildLeaf(
                  _leftLocalIndex,
                  readerSpreadImageAlignment(leafCount: 2, visualIndex: 0),
                ),
              ),
              Expanded(
                flex: rightFlex,
                child: _buildLeaf(
                  _rightLocalIndex,
                  readerSpreadImageAlignment(leafCount: 2, visualIndex: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIconButton({
    Key? key,
    required Widget icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      key: key,
      icon: icon,
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: ReaderChrome.controlScrim,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _buildTopBar(AppLocalizations l10n) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: ReaderChrome.controlScrim,
                borderRadius: AppRadius.lgR,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  key: const ValueKey('spread-viewer-page-label'),
                  '${l10n.readerCustomSpreadLeftBadge(_leftLocalIndex + 1)} · ${l10n.readerCustomSpreadRightBadge(_rightLocalIndex + 1)}',
                  style: const TextStyle(
                    color: ReaderChrome.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            if (_hasEnhanced) ...[
              const SizedBox(width: AppSpacing.sm),
              InkWell(
                key: const ValueKey('spread-viewer-enhanced-toggle'),
                borderRadius: AppRadius.lgR,
                onTap: () {
                  setState(() => _showEnhanced = !_showEnhanced);
                  _rebindImageStreams();
                },
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _showEnhanced
                        ? Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: 0.85)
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
                              ? (_enhancedLabel ??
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
            if (widget.onFavoriteSpread != null) ...[
              _buildIconButton(
                key: const ValueKey('spread-viewer-favorite-btn'),
                icon: _favoritingImage
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: ReaderChrome.onSurface,
                        ),
                      )
                    : Icon(
                        _isFavorited ? Icons.favorite : Icons.favorite_border,
                        color: _isFavorited
                            ? const Color(0xFFFF6B8B)
                            : ReaderChrome.onSurface,
                        size: 20,
                      ),
                tooltip: _isFavorited
                    ? l10n.readerFavoriteImageRemove
                    : l10n.readerCustomSpreadFavoriteStitched,
                onPressed: _favoritingImage || !_hasDistinctPages
                    ? null
                    : _handleFavorite,
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            if (widget.onSaveSpread != null) ...[
              _buildIconButton(
                key: const ValueKey('spread-viewer-save-btn'),
                icon: _savingImage
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: ReaderChrome.onSurface,
                        ),
                      )
                    : const Icon(
                        Icons.save_alt,
                        color: ReaderChrome.onSurface,
                        size: 20,
                      ),
                tooltip: l10n.readerSaveImage,
                onPressed: _savingImage || !_hasDistinctPages
                    ? null
                    : _handleSave,
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            _buildIconButton(
              icon: const Icon(
                Icons.settings,
                color: ReaderChrome.onSurface,
                size: 20,
              ),
              tooltip: l10n.readerImageViewerSettingsTooltip,
              onPressed: _showViewerSettings,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(AppLocalizations l10n) {
    return SafeArea(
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
                key: const ValueKey('spread-viewer-shift-prev'),
                icon: const Icon(
                  Icons.chevron_left,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.readerCustomSpreadShiftPrev,
                onPressed: _canShiftPrev ? () => _shiftBoth(-1) : null,
              ),
              _buildIconButton(
                key: const ValueKey('spread-viewer-swap'),
                icon: const Icon(
                  Icons.swap_horiz,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.readerCustomSpreadSwap,
                onPressed: _hasDistinctPages ? _swapSides : null,
              ),
              _buildIconButton(
                key: const ValueKey('spread-viewer-shift-next'),
                icon: const Icon(
                  Icons.chevron_right,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.readerCustomSpreadShiftNext,
                onPressed: _canShiftNext ? () => _shiftBoth(1) : null,
              ),
              if (widget.onApplyReadingPair != null && _isAdjacentPair)
                _buildIconButton(
                  key: const ValueKey('spread-viewer-apply-reading'),
                  icon: const DoublePageIcon(
                    size: AppIconSize.lg,
                    color: ReaderChrome.onSurface,
                  ),
                  tooltip: l10n.readerCustomSpreadApplyReading,
                  onPressed: _handleApplyReadingPair,
                ),
              _buildIconButton(
                icon: const Icon(
                  Icons.center_focus_strong,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.resetButton,
                onPressed: _resetView,
              ),
              _buildIconButton(
                icon: const Icon(
                  Icons.rotate_left,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.readerRotateLeft,
                onPressed: () => _rotate(-1),
              ),
              _buildIconButton(
                icon: const Icon(
                  Icons.rotate_right,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.readerRotateRight,
                onPressed: () => _rotate(1),
              ),
              _buildIconButton(
                key: const ValueKey('spread-viewer-close'),
                icon: const Icon(
                  Icons.close,
                  color: ReaderChrome.onSurface,
                  size: 20,
                ),
                tooltip: l10n.closeButton,
                onPressed: _closeViewer,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeViewer();
      },
      child: Scaffold(
        key: const ValueKey('reader-spread-viewer-page'),
        backgroundColor: ReaderChrome.surface,
        body: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _showChrome = !_showChrome),
                    onDoubleTapDown: _handleDoubleTapDown,
                    onDoubleTap: _handleDoubleTap,
                    child: InteractiveViewer(
                      transformationController: _transformationController,
                      minScale: 1,
                      maxScale: 5,
                      child: SizedBox(
                        width: constraints.maxWidth,
                        height: constraints.maxHeight,
                        child: Center(child: _buildSpreadSurface(constraints)),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_showChrome) ...[
              Align(alignment: Alignment.topCenter, child: _buildTopBar(l10n)),
              _buildBottomBar(l10n),
            ],
          ],
        ),
      ),
    );
  }
}

class _SpreadLeafError extends StatelessWidget {
  const _SpreadLeafError();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(
        Icons.broken_image_outlined,
        color: ReaderChrome.onSurfaceSubtle,
        size: 48,
      ),
    );
  }
}

class _SpreadViewerSettingsSheet extends StatefulWidget {
  final VoidCallback onChanged;

  const _SpreadViewerSettingsSheet({required this.onChanged});

  @override
  State<_SpreadViewerSettingsSheet> createState() =>
      _SpreadViewerSettingsSheetState();
}

class _SpreadViewerSettingsSheetState
    extends State<_SpreadViewerSettingsSheet> {
  final _user = UserManager();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tt = Theme.of(context).textTheme;
    return AppSheet(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.readerImageViewerSettingsTitle,
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: AppSpacing.md),
            SettingsSection(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.readerAutoRotateLandscape),
                    subtitle: Text(l10n.readerAutoRotateLandscapeDesc),
                    value: _user.imageViewerAutoRotateLandscape,
                    onChanged: (v) {
                      _user.setImageViewerAutoRotateLandscape(v);
                      setState(() {});
                      widget.onChanged();
                    },
                  ),
                  if (_user.imageViewerAutoRotateLandscape) ...[
                    const SizedBox(height: AppSpacing.sm),
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: -1,
                          icon: const Icon(Icons.rotate_left),
                          label: Text(l10n.readerRotateLeftShort),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: const Icon(Icons.rotate_right),
                          label: Text(l10n.readerRotateRightShort),
                        ),
                      ],
                      selected: {_user.imageViewerLandscapeRotation},
                      onSelectionChanged: (v) {
                        _user.setImageViewerLandscapeRotation(v.first);
                        setState(() {});
                        widget.onChanged();
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
