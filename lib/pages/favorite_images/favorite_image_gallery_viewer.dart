import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../models/favorite_image.dart';
import '../../models/sr_queue_models.dart';
import '../../models/user_manager.dart';
import '../../routing/app_router.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/reader_chrome.dart';
import '../../utils/adaptive_motion.dart';
import '../../utils/app_logger.dart';
import '../../utils/favorite_image_bookmark_importer.dart';
import '../../utils/favorite_image_store.dart';
import '../../utils/network_error.dart';
import '../../utils/reader_image_saver.dart';
import '../../utils/share_origin.dart';
import '../../utils/sr_queue_manager.dart';
import '../../utils/toast.dart';
import '../../utils/volume_key_channel.dart';
import '../../widgets/app_confirm_dialog.dart';
import '../../widgets/app_hero.dart';
import '../reader/reader_image_viewer.dart' show readerViewerBaseDecodeCap;
import 'favorite_album_sheets.dart';

/// 收藏图片的黑底沉浸式全屏画廊欣赏器。
///
/// 支持左右滑动与音量键连看（短按平滑翻页、长按/连点直跳）、单击隐去 UI 纯享画作、
/// 双指缩放与双击 2.5× 放大、横图自动旋转与左右旋转/复位、编辑备注、画册归类、
/// 原图一键 AI 超分原地升级、按作品分相册导出、分享、删除撤销、以及一键跳回原话或作品详情页。
class FavoriteImageGalleryViewer extends StatefulWidget {
  const FavoriteImageGalleryViewer({
    super.key,
    required this.store,
    required this.initialImageIds,
    required this.initialIndex,
  });

  final FavoriteImageStore store;
  final List<String> initialImageIds;
  final int initialIndex;

  @override
  State<FavoriteImageGalleryViewer> createState() =>
      _FavoriteImageGalleryViewerState();
}

class _FavoriteImageGalleryViewerState
    extends State<FavoriteImageGalleryViewer> {
  static const _volumeRapidThreshold = Duration(milliseconds: 220);

  final _user = UserManager();
  late final PageController _pageController;
  late List<String> _imageIds;
  final _currentIndexNotifier = ValueNotifier<int>(0);
  final _showChromeNotifier = ValueNotifier<bool>(true);
  final _currentZoomedNotifier = ValueNotifier<bool>(false);
  final _chromeRevision = ValueNotifier<int>(0);
  int get _currentIndex => _currentIndexNotifier.value;
  set _currentIndex(int value) => _currentIndexNotifier.value = value;
  bool get _showChrome => _showChromeNotifier.value;
  set _showChrome(bool value) => _showChromeNotifier.value = value;
  bool get _currentZoomed => _currentZoomedNotifier.value;
  set _currentZoomed(bool value) => _currentZoomedNotifier.value = value;
  bool _exporting = false;
  bool _upgradingSr = false;
  int _resetSignal = 0;
  final Map<String, int> _manualRotations = {};

  VolumeKeyLease? _volumeKeyLease;
  bool _isCurrentRoute = true;
  bool _volumeRepeatFramePending = false;
  DateTime? _lastVolumeKeyEventAt;
  int? _programmaticTargetIndex;
  int _programmaticTurnSerial = 0;

  @override
  void initState() {
    super.initState();
    _imageIds = List<String>.of(widget.initialImageIds);
    _currentIndex = widget.initialIndex.clamp(
      0,
      _imageIds.isEmpty ? 0 : _imageIds.length - 1,
    );
    _pageController = PageController(initialPage: _currentIndex);
    widget.store.addListener(_onStoreChanged);
    _user.reader.addListener(_onUserSettingsChanged);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _volumeKeyLease = VolumeKeyChannel.instance.acquire(
      onMethodCall: _handleVolumeMethod,
      source: 'favorite_gallery.volume_keys',
      enabled: _shouldInterceptVolume,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _precacheAround(_currentIndex);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    if (_isCurrentRoute != current) {
      _isCurrentRoute = current;
      if (!current) {
        _volumeRepeatFramePending = false;
      }
      _updateVolumeIntercept();
    }
  }

  @override
  void dispose() {
    _releaseVolumeKeyLease();
    _user.reader.removeListener(_onUserSettingsChanged);
    widget.store.removeListener(_onStoreChanged);
    _currentIndexNotifier.dispose();
    _showChromeNotifier.dispose();
    _currentZoomedNotifier.dispose();
    _chromeRevision.dispose();
    _pageController.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _precacheAround(int index) {
    if (!mounted || _imageIds.isEmpty) return;
    final cap = readerViewerBaseDecodeCap(context);
    for (final delta in const [1, -1, 2, -2]) {
      final target = index + delta;
      if (target < 0 || target >= _imageIds.length) continue;
      final img = widget.store.findById(_imageIds[target]);
      if (img == null) continue;
      final file = widget.store.resolveFile(img);
      if (file == null) continue;
      final provider = ResizeImage(
        FileImage(file),
        width: cap,
        height: cap,
        policy: ResizeImagePolicy.fit,
      );
      unawaited(precacheImage(provider, context, onError: (_, _) {}));
    }
  }

  bool get _shouldInterceptVolume =>
      _isCurrentRoute && _user.readerVolumeKey && _imageIds.isNotEmpty;

  void _onUserSettingsChanged() {
    if (!mounted) return;
    _updateVolumeIntercept();
    setState(() {});
  }

  void _updateVolumeIntercept() {
    final should = _shouldInterceptVolume;
    if (!should) {
      _volumeRepeatFramePending = false;
    }
    _volumeKeyLease?.setEnabled(should);
  }

  void _releaseVolumeKeyLease() {
    _volumeRepeatFramePending = false;
    _volumeKeyLease?.dispose();
    _volumeKeyLease = null;
  }

  int _resolvedCurrentIndex() {
    final target = _programmaticTargetIndex;
    if (target != null && target >= 0 && target < _imageIds.length) {
      return target;
    }
    if (_pageController.hasClients) {
      final page = _pageController.page;
      if (page != null && page.isFinite) {
        return page.round().clamp(0, _imageIds.length - 1);
      }
    }
    return _currentIndex.clamp(0, _imageIds.length - 1);
  }

  Future<dynamic> _handleVolumeMethod(MethodCall call) async {
    if (call.method == 'volumeKeyUp') {
      _volumeRepeatFramePending = false;
      return;
    }
    if (call.method != 'volumeUp' && call.method != 'volumeDown') return;
    if (!mounted || !_shouldInterceptVolume || _imageIds.isEmpty) return;
    final args = call.arguments;
    final nativeRepeat = args is Map && args['repeat'] == true;
    final now = DateTime.now();
    final prev = _lastVolumeKeyEventAt;
    _lastVolumeKeyEventAt = now;
    final rapid =
        nativeRepeat ||
        (prev != null && now.difference(prev) < _volumeRapidThreshold);
    if (rapid && nativeRepeat) {
      if (_volumeRepeatFramePending) return;
      _volumeRepeatFramePending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _volumeRepeatFramePending = false;
      });
    }
    final delta = call.method == 'volumeUp' ? -1 : 1;
    _turnByVolumeKey(delta, forceInstant: rapid);
  }

  void _turnByVolumeKey(int delta, {required bool forceInstant}) {
    if (_imageIds.length <= 1 || !_pageController.hasClients) return;
    final current = _resolvedCurrentIndex();
    final target = current + delta;
    if (target < 0 || target >= _imageIds.length) return;
    final alreadyScrolling =
        _programmaticTargetIndex != null ||
        _pageController.position.isScrollingNotifier.value;
    final turnDuration = adaptiveDuration(
      context,
      const Duration(milliseconds: 200),
    );
    if (forceInstant ||
        _user.readerInstantPageTurn ||
        alreadyScrolling ||
        turnDuration <= Duration.zero) {
      _programmaticTargetIndex = null;
      _programmaticTurnSerial++;
      _pageController.jumpToPage(target);
      return;
    }
    _programmaticTargetIndex = target;
    final serial = ++_programmaticTurnSerial;
    unawaited(
      _pageController
          .animateToPage(
            target,
            duration: turnDuration,
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (_programmaticTurnSerial == serial) {
              _programmaticTargetIndex = null;
            }
          }),
    );
  }

  void _onStoreChanged() {
    if (!mounted) return;
    final remaining = _imageIds
        .where((id) => widget.store.findById(id) != null)
        .toList();
    if (remaining.isEmpty) {
      _releaseVolumeKeyLease();
      Navigator.of(context).pop();
      return;
    }
    _programmaticTargetIndex = null;
    _programmaticTurnSerial++;
    setState(() {
      _imageIds = remaining;
      if (_currentIndex >= _imageIds.length) {
        _currentIndex = _imageIds.length - 1;
      }
    });
    _updateVolumeIntercept();
  }

  FavoriteImage? get _currentImage {
    if (_imageIds.isEmpty ||
        _currentIndex < 0 ||
        _currentIndex >= _imageIds.length) {
      return null;
    }
    return widget.store.findById(_imageIds[_currentIndex]);
  }

  int _quarterTurnsFor(FavoriteImage image) {
    final manual = _manualRotations[image.id];
    if (manual != null) return manual;
    if (_user.imageViewerAutoRotateLandscape &&
        image.width > 0 &&
        image.height > 0 &&
        image.width > image.height) {
      final raw = _user.imageViewerLandscapeRotation % 4;
      return raw < 0 ? raw + 4 : raw;
    }
    return 0;
  }

  void _rotateCurrent(int delta) {
    final img = _currentImage;
    if (img == null) return;
    final current = _quarterTurnsFor(img);
    final next = (current + delta) % 4;
    setState(() {
      _manualRotations[img.id] = next < 0 ? next + 4 : next;
    });
  }

  void _resetCurrentTransform() {
    final img = _currentImage;
    if (img == null) return;
    setState(() {
      _manualRotations.remove(img.id);
      _resetSignal++;
    });
  }

  /// 为当前非超分收藏图一键执行原地超分升级（优先命中磁盘超分缓存，否则直接本地推理）。
  Future<void> _upgradeCurrentToHd() async {
    final img = _currentImage;
    if (img == null || img.isEnhanced || _upgradingSr) return;
    final l10n = AppLocalizations.of(context)!;
    final file = widget.store.resolveFile(img);
    if (file == null || !await file.exists()) {
      if (mounted) {
        showToast(context, l10n.favoriteImagesFileMissing, isError: true);
      }
      return;
    }
    setState(() => _upgradingSr = true);
    try {
      final profile =
          await FavoriteImageBookmarkImporter.resolveActiveSrProfile();
      if (!mounted) return;
      if (profile == null) {
        showToast(
          context,
          l10n.favoriteImagesUpgradeSrUnavailable,
          isError: true,
        );
        return;
      }

      final srQueue = SrQueueManager.instance;
      await srQueue.init();

      Uint8List? upgradedBytes;
      String label = profile.shortLabel;

      // 若是普通单页漫画图，优先秒取该话已有的磁盘超分缓存，免去重复推理。
      if (img.sourceKind == FavoriteImageSourceKind.comic &&
          !img.isSpreadStitch &&
          img.canJumpToReader) {
        await srQueue.diskCache.loadChapterAllProfiles(
          img.workPathWord,
          img.chapterOrVolumeId,
        );
        final hit = srQueue.diskCache.peekBestCachedPageSync(
          img.workPathWord,
          img.chapterOrVolumeId,
          img.pageNumber - 1,
          preferredProfileId: profile.id,
        );
        if (hit != null && await hit.file.exists()) {
          upgradedBytes = await hit.file.readAsBytes();
          label = hit.reusedOtherProfile ? hit.profileId : profile.shortLabel;
        }
      }

      if (upgradedBytes == null) {
        final result = await srQueue.requestForegroundPage(
          SrPageSpec(
            comicPathWord: '__favorite_upgrade__',
            comicName: img.displayWorkName,
            chapterUuid: img.id,
            chapterName: img.chapterOrVolumeName,
            pageIndex: 0,
            totalPages: 1,
            imageSource: file.path,
            isDownloaded: true,
            profile: profile,
            onlyLowRes: false,
          ),
        );
        final outFile = result.file;
        if (outFile == null || !await outFile.exists()) {
          throw StateError(
            result.error ?? l10n.favoriteImagesUpgradeSrFailedGeneric,
          );
        }
        upgradedBytes = await outFile.readAsBytes();
      }

      if (!mounted) return;
      await widget.store.replaceImageBytes(
        img.id,
        bytes: upgradedBytes,
        isEnhanced: true,
        enhancedLabel: label,
      );
      if (mounted) {
        showToast(context, l10n.favoriteImagesUpgradedToHd);
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_gallery.upgrade_sr',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.favoriteImagesUpgradeSrFailed(
            NetworkError.message(error, l10n: l10n),
          ),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _upgradingSr = false);
    }
  }

  Future<void> _exportCurrent() async {
    final img = _currentImage;
    if (img == null || _exporting) return;
    final l10n = AppLocalizations.of(context)!;
    final file = widget.store.resolveFile(img);
    if (file == null || !await file.exists()) {
      if (mounted) {
        showToast(context, l10n.favoriteImagesFileMissing, isError: true);
      }
      return;
    }
    setState(() => _exporting = true);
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
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      await ReaderImageSaver.save(
        bytes,
        album: ReaderImageSaver.albumForWork(img.displayWorkName),
        fileBaseName: ReaderImageSaver.exportBaseNameForFavorite(img),
      );
      if (mounted) showToast(context, l10n.readerImageSaved);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_gallery.export',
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
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _shareCurrent() async {
    final img = _currentImage;
    if (img == null) return;
    final l10n = AppLocalizations.of(context)!;
    final file = widget.store.resolveFile(img);
    if (file == null || !await file.exists()) {
      if (mounted) {
        showToast(context, l10n.favoriteImagesFileMissing, isError: true);
      }
      return;
    }
    try {
      if (!mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          sharePositionOrigin: shareOrigin(context),
        ),
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'favorite_gallery.share',
        ),
      );
      if (mounted) {
        showToast(
          context,
          NetworkError.message(error, l10n: l10n),
          isError: true,
        );
      }
    }
  }

  Future<void> _deleteCurrent() async {
    final img = _currentImage;
    if (img == null) return;
    final l10n = AppLocalizations.of(context)!;
    final ok = await showConfirmDialog(
      context,
      title: l10n.favoriteImagesDeleteTitle,
      content: l10n.favoriteImagesDeleteSingleConfirm,
      confirmLabel: l10n.deleteButton,
    );
    if (!ok || !mounted) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
    Uint8List? undoBytes;
    final file = widget.store.resolveFile(img);
    if (file != null && await file.exists()) {
      try {
        undoBytes = await file.readAsBytes();
      } catch (_) {}
    }

    final deletedIndex = _currentIndex;
    await widget.store.removeById(img.id);
    if (messenger == null || undoBytes == null) {
      if (mounted) showToast(context, l10n.favoriteImagesDeletedToast(1));
      return;
    }
    final bytesCopy = undoBytes;
    showActionSnackBar(
      null,
      messenger: messenger,
      message: l10n.favoriteImagesDeletedToast(1),
      actionLabel: l10n.undoButton,
      duration: const Duration(seconds: 4),
      onAction: () {
        unawaited(
          widget.store.restoreImage(snapshot: img, bytes: bytesCopy).then((_) {
            if (!mounted) return;
            if (!_imageIds.contains(img.id)) {
              final insertAt = deletedIndex.clamp(0, _imageIds.length);
              setState(() {
                _imageIds = [..._imageIds]..insert(insertAt, img.id);
              });
            }
          }),
        );
      },
    );
  }

  Future<void> _openWorkDetail(FavoriteImage img) async {
    if (img.workPathWord.trim().isEmpty) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!mounted) return;
    if (img.sourceKind == FavoriteImageSourceKind.novel) {
      await context.pushNamed(
        AppRoutes.novelDetail,
        pathParameters: {'pathWord': img.workPathWord},
      );
    } else {
      await context.pushNamed(
        AppRoutes.comicDetail,
        pathParameters: {'pathWord': img.workPathWord},
      );
    }
    if (mounted) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
  }

  Future<void> _jumpToSource(FavoriteImage img) async {
    if (!img.canJumpToReader) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (!mounted) return;
    if (img.sourceKind == FavoriteImageSourceKind.novel) {
      await context.pushNamed(
        AppRoutes.novelReader,
        pathParameters: {
          'pathWord': img.workPathWord,
          'volumeId': img.chapterOrVolumeId,
        },
        extra: NovelReaderExtra(
          name: img.displayWorkName,
          cover: img.workCover,
          noDetailBelow: true,
        ),
      );
    } else {
      await context.pushNamed(
        AppRoutes.reader,
        pathParameters: {
          'pathWord': img.workPathWord,
          'chapterUuid': img.chapterOrVolumeId,
        },
        extra: ReaderExtra(
          comicName: img.displayWorkName,
          group: img.group.isEmpty ? null : img.group,
          chapterName: img.chapterOrVolumeName,
          initialPage: img.pageNumber,
          noCatalogBelow: true,
        ),
      );
    }
    if (mounted) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final animDuration = adaptiveDuration(
      context,
      const Duration(milliseconds: 200),
    );
    final chromeListenable = Listenable.merge([
      _showChromeNotifier,
      _currentIndexNotifier,
      _chromeRevision,
    ]);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _releaseVolumeKeyLease();
        }
      },
      child: Scaffold(
        backgroundColor: ReaderChrome.surface,
        body: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: ValueListenableBuilder<bool>(
                valueListenable: _currentZoomedNotifier,
                builder: (context, zoomed, _) => PageView.builder(
                  controller: _pageController,
                  allowImplicitScrolling: true,
                  physics: zoomed ? const NeverScrollableScrollPhysics() : null,
                  itemCount: _imageIds.length,
                  onPageChanged: (index) {
                    _currentIndex = index;
                    _currentZoomed = false;
                    _precacheAround(index);
                  },
                  itemBuilder: (context, index) {
                    final img = widget.store.findById(_imageIds[index]);
                    if (img == null) return const SizedBox.shrink();
                    return _ZoomableGallerySlide(
                      key: ValueKey('gallery-slide-${img.id}'),
                      image: img,
                      file: widget.store.resolveFile(img),
                      quarterTurns: _quarterTurnsFor(img),
                      resetSignal: index == _currentIndex ? _resetSignal : 0,
                      onSingleTap: () => _showChrome = !_showChrome,
                      onZoomChanged: (isZoomed) {
                        if (index == _currentIndex &&
                            mounted &&
                            _currentZoomed != isZoomed) {
                          _currentZoomed = isZoomed;
                        }
                      },
                    );
                  },
                ),
              ),
            ),
            // 顶部悬浮栏
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: RepaintBoundary(
                child: ListenableBuilder(
                  listenable: chromeListenable,
                  builder: (context, _) {
                    final showChrome = _showChrome;
                    return IgnorePointer(
                      ignoring: !showChrome,
                      child: AnimatedOpacity(
                        duration: animDuration,
                        opacity: showChrome ? 1 : 0,
                        child: _buildTopBar(context, _currentImage, l10n),
                      ),
                    );
                  },
                ),
              ),
            ),
            // 底部出处信息与操作条
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: RepaintBoundary(
                child: ListenableBuilder(
                  listenable: chromeListenable,
                  builder: (context, _) {
                    final current = _currentImage;
                    if (current == null) return const SizedBox.shrink();
                    final showChrome = _showChrome;
                    return IgnorePointer(
                      ignoring: !showChrome,
                      child: AnimatedOpacity(
                        duration: animDuration,
                        opacity: showChrome ? 1 : 0,
                        child: _buildBottomOverlay(context, current, l10n),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    FavoriteImage? current,
    AppLocalizations l10n,
  ) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Colors.transparent],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.sm,
            AppSpacing.md,
          ),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(
                  Icons.arrow_back,
                  color: ReaderChrome.onSurface,
                ),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.of(context).pop(),
              ),
              Text(
                '${_currentIndex + 1} / ${_imageIds.length}',
                style: const TextStyle(
                  color: ReaderChrome.onSurface,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (current != null && current.isEnhanced) ...[
                const SizedBox(width: AppSpacing.sm),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary
                        .withValues(alpha: 0.85),
                    borderRadius: AppRadius.smR,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      current.enhancedLabel ?? 'HD',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
              const Spacer(),
              if (current != null) ...[
                if (!current.isEnhanced)
                  IconButton(
                    key: const ValueKey('gallery-upgrade-sr-btn'),
                    visualDensity: VisualDensity.compact,
                    icon: _upgradingSr
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: ReaderChrome.onSurface,
                            ),
                          )
                        : const Icon(
                            Icons.auto_awesome,
                            color: ReaderChrome.onSurface,
                          ),
                    tooltip: l10n.favoriteImagesUpgradeSrTooltip,
                    onPressed: _upgradingSr ? null : _upgradeCurrentToHd,
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.center_focus_strong,
                    color: ReaderChrome.onSurface,
                  ),
                  tooltip: l10n.resetButton,
                  onPressed: _resetCurrentTransform,
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.rotate_left,
                    color: ReaderChrome.onSurface,
                  ),
                  tooltip: l10n.readerRotateLeft,
                  onPressed: () => _rotateCurrent(-1),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.rotate_right,
                    color: ReaderChrome.onSurface,
                  ),
                  tooltip: l10n.readerRotateRight,
                  onPressed: () => _rotateCurrent(1),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.info_outline,
                    color: ReaderChrome.onSurface,
                  ),
                  tooltip: l10n.favoriteImagesInfoTitle,
                  onPressed: () => showFavoriteImageInfoSheet(
                    context,
                    image: current,
                    store: widget.store,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomOverlay(
    BuildContext context,
    FavoriteImage img,
    AppLocalizations l10n,
  ) {
    final subtitleParts = <String>[
      if (img.chapterOrVolumeName.isNotEmpty) img.chapterOrVolumeName,
      formatFavoritePageLabel(img, l10n),
    ];
    final albumNameById = <String, String>{
      for (final a in widget.store.albums) a.id: a.name,
    };
    final albumNames = [for (final aid in img.albumIds) ?albumNameById[aid]];
    final canOpenDetail = img.workPathWord.trim().isNotEmpty;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xE6000000), Color(0x99000000), Colors.transparent],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xl,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      key: const ValueKey('gallery-open-work-detail'),
                      borderRadius: AppRadius.smR,
                      onTap: canOpenDetail ? () => _openWorkDetail(img) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    img.displayWorkName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: ReaderChrome.onSurface,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (canOpenDetail) ...[
                                  const SizedBox(width: 2),
                                  const Icon(
                                    Icons.chevron_right,
                                    size: 16,
                                    color: ReaderChrome.onSurfaceMuted,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitleParts.join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ReaderChrome.onSurfaceMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (img.canJumpToReader) ...[
                    const SizedBox(width: AppSpacing.sm),
                    FilledButton.tonalIcon(
                      key: const ValueKey('gallery-jump-to-source'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xs,
                        ),
                      ),
                      icon: const Icon(Icons.menu_book_outlined, size: 16),
                      label: Text(
                        img.sourceKind == FavoriteImageSourceKind.novel
                            ? l10n.favoriteImagesJumpToNovel
                            : l10n.favoriteImagesJumpToReader,
                      ),
                      onPressed: () => _jumpToSource(img),
                    ),
                  ],
                ],
              ),
              if (albumNames.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs + 2),
                Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final name in albumNames)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: AppRadius.smR,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          child: Text(
                            name,
                            style: const TextStyle(
                              color: ReaderChrome.onSurface,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (img.note.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs + 2),
                GestureDetector(
                  onTap: () => showEditFavoriteNoteSheet(
                    context,
                    store: widget.store,
                    image: img,
                  ),
                  child: Text(
                    img.note,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ReaderChrome.onSurface,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _GalleryActionButton(
                    icon: Icons.collections_bookmark_outlined,
                    label: l10n.favoriteImagesManageAlbums,
                    onTap: () => showManageFavoriteAlbumsSheet(
                      context,
                      store: widget.store,
                      singleImage: img,
                    ),
                  ),
                  _GalleryActionButton(
                    icon: Icons.edit_note_outlined,
                    label: l10n.favoriteImagesEditNote,
                    onTap: () => showEditFavoriteNoteSheet(
                      context,
                      store: widget.store,
                      image: img,
                    ),
                  ),
                  _GalleryActionButton(
                    icon: Icons.save_alt,
                    label: l10n.favoriteImagesExportGallery,
                    onTap: _exporting ? null : _exportCurrent,
                  ),
                  _GalleryActionButton(
                    icon: Icons.share_outlined,
                    label: l10n.favoriteImagesShare,
                    onTap: _shareCurrent,
                  ),
                  _GalleryActionButton(
                    icon: Icons.delete_outline,
                    label: l10n.deleteButton,
                    onTap: _deleteCurrent,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GalleryActionButton extends StatelessWidget {
  const _GalleryActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final color = enabled
        ? ReaderChrome.onSurface
        : ReaderChrome.onSurfaceSubtle;
    return InkWell(
      borderRadius: AppRadius.mdR,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs + 2,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 3),
            Text(label, style: TextStyle(color: color, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}

class _ZoomableGallerySlide extends StatefulWidget {
  const _ZoomableGallerySlide({
    super.key,
    required this.image,
    required this.file,
    required this.quarterTurns,
    required this.resetSignal,
    required this.onSingleTap,
    required this.onZoomChanged,
  });

  final FavoriteImage image;
  final File? file;
  final int quarterTurns;
  final int resetSignal;
  final VoidCallback onSingleTap;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableGallerySlide> createState() => _ZoomableGallerySlideState();
}

class _ZoomableGallerySlideState extends State<_ZoomableGallerySlide> {
  static const _doubleTapScale = 2.5;
  static const _fullResScaleThreshold = 1.35;
  final _transform = TransformationController();
  final _useFullResNotifier = ValueNotifier<bool>(false);
  Offset? _doubleTapPosition;
  bool _lastZoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_handleTransformChanged);
  }

  @override
  void didUpdateWidget(covariant _ZoomableGallerySlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.fileName != widget.image.fileName) {
      _useFullResNotifier.value = false;
    }
    if (oldWidget.quarterTurns != widget.quarterTurns ||
        oldWidget.resetSignal != widget.resetSignal) {
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _transform.removeListener(_handleTransformChanged);
    _transform.dispose();
    _useFullResNotifier.dispose();
    super.dispose();
  }

  void _handleTransformChanged() {
    final scale = _transform.value.getMaxScaleOnAxis();
    if (!_useFullResNotifier.value && scale > _fullResScaleThreshold) {
      _useFullResNotifier.value = true;
    }
    final zoomed = scale > 1.02;
    if (zoomed != _lastZoomed) {
      _lastZoomed = zoomed;
      widget.onZoomChanged(zoomed);
    }
  }

  void _handleDoubleTap() {
    if (_transform.value.getMaxScaleOnAxis() > 1.02) {
      _transform.value = Matrix4.identity();
      return;
    }
    final tapPos = _doubleTapPosition ?? Offset.zero;
    final scene = _transform.toScene(tapPos);
    _transform.value = Matrix4.identity()
      ..translateByDouble(
        tapPos.dx - scene.dx * _doubleTapScale,
        tapPos.dy - scene.dy * _doubleTapScale,
        0,
        1,
      )
      ..scaleByDouble(_doubleTapScale, _doubleTapScale, _doubleTapScale, 1);
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final baseCap = readerViewerBaseDecodeCap(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onSingleTap,
          onDoubleTapDown: (d) => _doubleTapPosition = d.localPosition,
          onDoubleTap: _handleDoubleTap,
          child: InteractiveViewer(
            transformationController: _transform,
            minScale: 1,
            maxScale: 5,
            child: SizedBox(
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: Center(
                child: RotatedBox(
                  quarterTurns: widget.quarterTurns,
                  child: file != null
                      ? AppHero(
                          tag: 'favorite-image-${widget.image.id}',
                          child: ValueListenableBuilder<bool>(
                            valueListenable: _useFullResNotifier,
                            builder: (context, fullRes, _) {
                              final ImageProvider provider = fullRes
                                  ? FileImage(file)
                                  : ResizeImage(
                                      FileImage(file),
                                      width: baseCap,
                                      height: baseCap,
                                      policy: ResizeImagePolicy.fit,
                                    );
                              return Image(
                                image: provider,
                                key: ValueKey(
                                  'gallery-file-${widget.image.fileName}',
                                ),
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) => const Icon(
                                  Icons.broken_image_outlined,
                                  color: ReaderChrome.onSurfaceSubtle,
                                  size: 56,
                                ),
                              );
                            },
                          ),
                        )
                      : const Icon(
                          Icons.broken_image_outlined,
                          color: ReaderChrome.onSurfaceSubtle,
                          size: 56,
                        ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
