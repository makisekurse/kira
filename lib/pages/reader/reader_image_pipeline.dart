part of '../reader_page.dart';

extension _ReaderImagePipeline on _ReaderPageState {
  CacheManager get _readerImageCacheManager {
    final seconds = _user.imageLoadTimeout;
    if (_ReaderPageState._cachedImageManager == null ||
        _ReaderPageState._cachedImageManagerTimeout != seconds) {
      _ReaderPageState._cachedImageManager = SharedReaderImageCache.obtain(
        timeoutSeconds: seconds,
        onLoadCompleted: (url, elapsed) {
          ImageLoadStats().record(elapsed);
          final owner = _statsImageOwnerByUrl[url];
          if (owner != null) {
            final meta = _statsComicMetaByPath[owner.pathWord];
            unawaited(
              ReadingStats.recordImageLoad(
                pathWord: owner.pathWord,
                chapterUuid: owner.chapterUuid,
                comicName: meta?.name,
                tags: meta?.tags,
              ),
            );
          }
        },
      );
      _ReaderPageState._cachedImageManagerTimeout = seconds;
    }
    return _ReaderPageState._cachedImageManager!;
  }

  ImageProvider _srDirectImageProvider(File srFile) {
    return buildCappedSrImageProvider(
      srFile,
      screenSize: MediaQuery.sizeOf(context),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      isPageMode: _isPageMode,
      isHorizontalScrollMode: _isHorizontalScrollMode,
      horizontalImageScale: _user.readerHorizontalImageScale,
    );
  }

  ({File file, String profileId, bool reusedOtherProfile})? _peekDirectSrHit(
    String chapterUuid,
    int pageIndex,
  ) {
    if (_qualityCompareOriginal) return null;
    final profile = _activeSrProfile;
    if (profile == null && !_user.reader.srReuseAnyProfile) return null;
    return _srQueue.peekBestCachedPageSync(
      widget.pathWord,
      chapterUuid,
      pageIndex,
      preferredProfileId: profile?.id,
    );
  }

  ({int? width, int? height}) _readerDisplayMemCacheDims() {
    final screenSize = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (_isHorizontalScrollMode) {
      final scale = _user.readerHorizontalImageScale.clamp(0.4, 1.5);
      return (width: null, height: (screenSize.height * scale * dpr).round());
    }
    final widthScale = _isPageMode
        ? 1.0
        : _user.reader.verticalWidthRatio.clamp(0.3, 1.0);
    return (width: (screenSize.width * widthScale * dpr).round(), height: null);
  }

  ImageProvider _wrapDisplayResize(
    ImageProvider base,
    ({int? width, int? height}) dims,
  ) => ResizeImage.resizeIfNeeded(dims.width, dims.height, base);

  ImageProvider _networkPreloadProvider(
    String url,
    ({int? width, int? height}) dims,
  ) {
    final base = CachedNetworkImageProvider(
      url,
      cacheManager: _readerImageCacheManager,
    );
    return _wrapDisplayResize(base, dims);
  }

  ImageProvider _downloadedPreloadProvider(
    String filePath,
    ({int? width, int? height}) dims,
  ) => _wrapDisplayResize(FileImage(File(filePath)), dims);

  // ── 智能预加载（方向感知 + memCache 尺寸键 100% 对齐 + 离线/在线全覆盖 + 交互滑动自动中断）──

  List<int> _preloadOffsets(int range, {required bool backward}) {
    final offsets = <int>[];
    if (backward) {
      for (int step = 1; step <= range; step++) {
        offsets.add(-step);
      }
      if (range >= 1) offsets.add(1);
    } else {
      for (int step = 1; step <= range; step++) {
        offsets.add(step);
      }
      if (range >= 1) offsets.add(-1);
    }
    return offsets;
  }

  void _runStaggeredPreload(List<ImageProvider> providers) {
    if (providers.isEmpty || !mounted) return;
    final gen = ++_preloadGeneration;
    unawaited(() async {
      for (final provider in providers) {
        if (!mounted || gen != _preloadGeneration || _pageTurnInteracting) {
          return;
        }
        try {
          await precacheImage(provider, context, onError: (_, _) {});
        } catch (_) {}
      }
    }());
  }

  int _resolvePreloadRange(int? explicitRange) {
    final desired = explicitRange ?? _user.reader.preloadCount;
    return _activeSrProfile != null && desired > 2 ? 2 : desired.clamp(1, 8);
  }

  void _preloadImages(int centerIndex, {int? range}) {
    final detail = _detail;
    if (detail == null) return;
    final count = detail.contents.length;
    final backward = centerIndex < _lastPreloadAnchor;
    _lastPreloadAnchor = centerIndex;
    final effectiveRange = _resolvePreloadRange(range);
    final dims = _readerDisplayMemCacheDims();
    final providers = <ImageProvider>[];
    for (final offset in _preloadOffsets(effectiveRange, backward: backward)) {
      final i = centerIndex + offset;
      if (i < 0 || i >= count) continue;
      final source = detail.contents[i];
      if (source.isEmpty) continue;
      final srHit = _peekDirectSrHit(detail.uuid, i);
      if (srHit != null) {
        providers.add(_srDirectImageProvider(srHit.file));
        continue;
      }
      if (detail.isDownloaded) {
        providers.add(_downloadedPreloadProvider(source, dims));
        continue;
      }
      providers.add(_networkPreloadProvider(source, dims));
    }
    _runStaggeredPreload(providers);
    _scheduleNextPageEnhancementPrefetch();
  }

  /// 连续阅读预加载：以 (章节索引, 章节内索引) 为中心，按当前阅读方向优先串行预加载相邻图片（跨章）。
  void _preloadChainImages(int chapterIndex, int localIndex, {int? range}) {
    if (_chain.isEmpty) return;
    final globalAnchor = _chainChapterStart(chapterIndex) + localIndex;
    final backward = globalAnchor < _lastPreloadAnchor;
    _lastPreloadAnchor = globalAnchor;
    final effectiveRange = _resolvePreloadRange(range);
    final dims = _readerDisplayMemCacheDims();
    final providers = <ImageProvider>[];
    for (final offset in _preloadOffsets(effectiveRange, backward: backward)) {
      var ci = chapterIndex;
      var li = localIndex + offset;
      // 处理跨章回溯/前进
      while (li < 0 && ci > 0) {
        ci--;
        li += _chain[ci].contents.length;
      }
      while (li >= _chain[ci].contents.length && ci < _chain.length - 1) {
        li -= _chain[ci].contents.length;
        ci++;
      }
      if (li < 0 || li >= _chain[ci].contents.length) continue;
      final chap = _chain[ci];
      final source = chap.contents[li];
      if (source.isEmpty) continue;
      final srHit = _peekDirectSrHit(chap.uuid, li);
      if (srHit != null) {
        providers.add(_srDirectImageProvider(srHit.file));
        continue;
      }
      if (chap.isDownloaded) {
        providers.add(_downloadedPreloadProvider(source, dims));
        continue;
      }
      providers.add(_networkPreloadProvider(source, dims));
    }
    _runStaggeredPreload(providers);
    _scheduleNextPageEnhancementPrefetch();
  }

  // ── 公共图片组件 ──
  //
  // 为支持连续阅读拼接多章图片，图片构建方法以 (chapter, localIndex) 定位图片，
  // 以稳定的 `${chapter.uuid}:$localIndex` 作为重试/版本状态键，
  // 链首裁剪时不会因全局索引重编号而破坏既有图片组件的 ValueKey。

  String _imageRetryKey(ChapterDetail chapter, int localIndex) =>
      '${chapter.uuid}:$localIndex';

  void _retryImage(ChapterDetail chapter, int localIndex, String retryKey) {
    _setState(() {
      _imageRetryCounts.remove(retryKey);
      _imageRetryTokens.remove(retryKey);
      _imageReloadVersions[retryKey] =
          (_imageReloadVersions[retryKey] ?? 0) + 1;
    });
  }

  void _clearImageRetryState(String retryKey) {
    if (!_imageRetryCounts.containsKey(retryKey) &&
        !_imageRetryTokens.containsKey(retryKey)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _setState(() {
        _imageRetryCounts.remove(retryKey);
        _imageRetryTokens.remove(retryKey);
      });
    });
  }

  /// 记录单张图片的原始尺寸，供占位符/错误 Widget 估算高度及双页横图判定。
  void _recordImageNaturalSize(String source, Size size) {
    if (size.isEmpty) return;
    final hadSize = _imageNaturalSizes.containsKey(source);
    final wasWide = isWideMangaImage(_imageNaturalSizes[source]);
    // 重新插入可刷新插入序，避免活跃图片被 LRU 误淘汰。
    _imageNaturalSizes.remove(source);
    _imageNaturalSizes[source] = size;
    _typicalAspectRatioDirty = true;
    _failedImageSources.remove(source);
    if (_imageNaturalSizes.length > _ReaderPageState._maxImageNaturalSizes) {
      final activeSources = <String>{for (final ch in _chain) ...ch.contents};
      while (_imageNaturalSizes.length >
          _ReaderPageState._maxImageNaturalSizes) {
        String? evictKey;
        for (final key in _imageNaturalSizes.keys) {
          if (!activeSources.contains(key)) {
            evictKey = key;
            break;
          }
        }
        evictKey ??= _imageNaturalSizes.keys.first;
        _imageNaturalSizes.remove(evictKey);
      }
    }
    final isWide = isWideMangaImage(size);
    if (_isPageMode && _lastSpreadActive) {
      if (wasWide != isWide) {
        _scheduleSpreadRelayout();
      } else if (!hadSize) {
        // 竖图首次拿到自然尺寸后刷新一帧，让 `pairingReady` 立刻解除加载遮罩。
        _scheduleSpreadVisibilityRefresh();
      }
    }
  }

  /// 解析并缓存图片原始尺寸，完成后释放 ImageInfo / listener；同一 source 在途去重。
  void _resolveAndCacheImageSize(ImageProvider provider, String source) {
    if (_imageNaturalSizes.containsKey(source)) return;
    if (!_resolvingImageSizes.add(source)) return;
    late final ImageStreamListener listener;
    final stream = provider.resolve(ImageConfiguration.empty);
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        _resolvingImageSizes.remove(source);
        final size = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        info.dispose();
        if (!mounted) return;
        _recordImageNaturalSize(source, size);
      },
      onError: (_, _) {
        stream.removeListener(listener);
        _resolvingImageSizes.remove(source);
        if (!mounted) return;
        if (_failedImageSources.add(source) &&
            _isPageMode &&
            _lastSpreadActive) {
          _scheduleSpreadRelayout();
        }
      },
    );
    stream.addListener(listener);
  }

  /// 从已加载的图片中统计出最常见的宽高比（频率最高的桶），懒缓存避免滚动高频重算。
  /// 返回 null 表示尚无数据。
  double? get _typicalImageAspectRatio {
    if (!_typicalAspectRatioDirty) return _cachedTypicalAspectRatio;
    _typicalAspectRatioDirty = false;
    if (_imageNaturalSizes.isEmpty) {
      _cachedTypicalAspectRatio = null;
      return null;
    }
    // 按宽高比分桶（精度 0.01），取出现次数最多的桶的均值。
    const bucketStep = 0.01;
    final buckets = <int, List<double>>{};
    for (final size in _imageNaturalSizes.values) {
      if (size.width <= 0) continue;
      final ratio = size.height / size.width;
      final bucket = (ratio / bucketStep).round();
      buckets.putIfAbsent(bucket, () => []).add(ratio);
    }
    if (buckets.isEmpty) {
      _cachedTypicalAspectRatio = null;
      return null;
    }
    int maxCount = 0;
    int? maxBucket;
    for (final entry in buckets.entries) {
      if (entry.value.length > maxCount) {
        maxCount = entry.value.length;
        maxBucket = entry.key;
      }
    }
    if (maxBucket == null) {
      _cachedTypicalAspectRatio = null;
      return null;
    }
    final ratios = buckets[maxBucket]!;
    _cachedTypicalAspectRatio =
        ratios.fold(0.0, (sum, r) => sum + r) / ratios.length;
    return _cachedTypicalAspectRatio;
  }

  /// 在竖向滚动模式下，为指定图片源返回占位符的预估高度。
  /// 如果该图片自身已有缓存尺寸直接用；否则用当前最常见宽高比估算；
  /// 最后兜底返回屏幕高度 × 1.35（典型竖图比例）。
  double _estimatedPlaceholderHeight(String imageSource) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final cached = _imageNaturalSizes[imageSource];
    if (cached != null && cached.width > 0) {
      return screenWidth * (cached.height / cached.width);
    }
    final typicalRatio = _typicalImageAspectRatio;
    if (typicalRatio != null && typicalRatio > 0) {
      return screenWidth * typicalRatio;
    }
    // 兜底：典型竖图宽高比约 1.35
    return screenWidth * 1.35;
  }

  /// 在横向滚动模式下，为指定图片源返回占位符的预估宽度。
  /// 高度由外层 SizedBox 约束为视口高度 × 横向图片大小（scale），宽度
  /// 无约束——占位符会塌缩成加载指示器的宽度，图片加载完成后宽度突变
  /// 导致页面跳动。预估必须与实际渲染高度同基准（乘上 scale）：scale < 1
  /// 时若仍按整屏高度估算，每个 item 都偏大 (1/scale - 1) 倍，回滑已读
  /// 区时图片加载完成后逐一塌缩，列表会一顿一顿地反向跳动。
  /// 与竖向模式同理：优先用该图缓存尺寸，其次用最常见宽高比估算，
  /// 兜底为渲染高度 ÷ 1.35（典型竖图比例）。
  double _estimatedPlaceholderWidth(String imageSource) {
    final renderedHeight =
        MediaQuery.sizeOf(context).height * _user.readerHorizontalImageScale;
    final cached = _imageNaturalSizes[imageSource];
    if (cached != null && cached.height > 0) {
      return renderedHeight * (cached.width / cached.height);
    }
    final typicalRatio = _typicalImageAspectRatio;
    if (typicalRatio != null && typicalRatio > 0) {
      return renderedHeight / typicalRatio;
    }
    // 兜底：典型竖图宽高比约 1.35
    return renderedHeight / 1.35;
  }

  void _scheduleImageRetry(String retryKey) {
    final attempts = _imageRetryCounts[retryKey] ?? 0;
    final retryLimit = _user.imageRetryCount;
    if (attempts >= retryLimit) return;

    final version = _imageReloadVersions[retryKey] ?? 0;
    final token = '$version-$attempts';
    if (_imageRetryTokens[retryKey] == token) return;
    _imageRetryTokens[retryKey] = token;

    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      final currentVersion = _imageReloadVersions[retryKey] ?? 0;
      if (currentVersion != version) return;

      _setState(() {
        _imageRetryCounts[retryKey] = attempts + 1;
        _imageRetryTokens.remove(retryKey);
        _imageReloadVersions[retryKey] = currentVersion + 1;
      });
    });
  }

  Future<void> _copyImageUrl(ChapterDetail chapter, int localIndex) async {
    final imageSource = localIndex < chapter.contents.length
        ? chapter.contents[localIndex]
        : null;
    if (imageSource == null || imageSource.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: imageSource));
    if (!mounted) return;
    showToast(
      context,
      chapter.isDownloaded
          ? AppLocalizations.of(context)!.readerImagePathCopied
          : AppLocalizations.of(context)!.readerImageUrlCopied,
    );
  }

  Future<FavoriteImageContext> _buildFavoriteContextForPage(
    ChapterDetail chapter,
    int localIndex, {
    int? spreadEndPageNumber,
    String spreadVisualOrder = '',
    bool isEnhanced = false,
    String? enhancedLabel,
  }) async {
    final meta = await _comicMetaFromCache();
    final comicName = widget.comicName?.trim().isNotEmpty == true
        ? widget.comicName!.trim()
        : (meta.comicName.isNotEmpty ? meta.comicName : widget.pathWord);
    final chapterName = chapter.name.isNotEmpty
        ? chapter.name
        : widget.chapterName;
    return FavoriteImageContext(
      sourceKind: FavoriteImageSourceKind.comic,
      workPathWord: widget.pathWord,
      workName: comicName,
      workCover: meta.cover,
      group: meta.group,
      chapterOrVolumeId: chapter.uuid,
      chapterOrVolumeName: chapterName,
      pageNumber: localIndex + 1,
      spreadEndPageNumber: spreadEndPageNumber,
      spreadVisualOrder: spreadVisualOrder,
      sourceIdentity: localIndex < chapter.contents.length
          ? chapter.contents[localIndex]
          : '',
      isEnhanced: isEnhanced,
      enhancedLabel: enhancedLabel,
    );
  }

  Future<void> _openImageViewer(ChapterDetail chapter, int localIndex) async {
    if (localIndex < 0 || localIndex >= chapter.contents.length) return;

    final imageSource = chapter.contents[localIndex];
    File? enhancedFile;
    String? enhancedLabel;
    final directHit = _peekDirectSrHit(chapter.uuid, localIndex);
    if (directHit != null && await directHit.file.exists()) {
      enhancedFile = directHit.file;
      enhancedLabel = directHit.reusedOtherProfile
          ? SrProfile.labelForProfileId(directHit.profileId)
          : (_activeSrProfile?.shortLabel ??
                SrProfile.labelForProfileId(directHit.profileId));
    }
    final favoriteContext = await _buildFavoriteContextForPage(
      chapter,
      localIndex,
      isEnhanced: enhancedFile != null,
      enhancedLabel: enhancedLabel,
    );
    if (!mounted) return;

    // 打开图片查看器期间暂停自动滚动，与设置面板/评论面板保持一致
    _pauseAutoScrollForOverlay();
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => ReaderImageViewer(
          imageSource: imageSource,
          isDownloaded: chapter.isDownloaded,
          cacheManager: _readerImageCacheManager,
          pageNumber: localIndex + 1,
          pageCount: chapter.contents.length,
          enhancedFile: enhancedFile,
          enhancedLabel: enhancedLabel,
          favoriteContext: favoriteContext,
        ),
      ),
    );
    if (!mounted) return;
    _resumeAutoScrollAfterOverlay();
    _systemUi.setToolbarVisible(_showToolbar, force: true);
  }

  /// 获取指定漫画页的最佳画质字节（用于收藏或跨页拼接）：
  /// 1. 优先命中已完成的 L3 AI 磁盘缓存或 L2 会话超分文件；
  /// 2. 开启超分且未对比原图时，复用在途推理队列等待本页超分完成后直接取高清图；
  /// 3. 其余情况（未开超分/高分辨率跳过/失败）回退到本地下载文件、阅读器图片缓存或网络原图。
  Future<({Uint8List bytes, bool isEnhanced, String? enhancedLabel})>
  _resolvePageBytesForFavorite(ChapterDetail chapter, int localIndex) async {
    if (localIndex < 0 || localIndex >= chapter.contents.length) {
      throw RangeError.index(localIndex, chapter.contents, 'localIndex');
    }

    final directHit = _peekDirectSrHit(chapter.uuid, localIndex);
    if (directHit != null && await directHit.file.exists()) {
      final label = directHit.reusedOtherProfile
          ? SrProfile.labelForProfileId(directHit.profileId)
          : (_activeSrProfile?.shortLabel ??
                SrProfile.labelForProfileId(directHit.profileId));
      return (
        bytes: await directHit.file.readAsBytes(),
        isEnhanced: true,
        enhancedLabel: label,
      );
    }

    final profile = _qualityCompareOriginal ? null : _activeSrProfile;
    if (profile != null) {
      try {
        final srResult = await _srQueue.requestForegroundPage(
          _pageSpecFor(chapter, localIndex, profile),
        );
        final srFile = srResult.file;
        if (srFile != null && await srFile.exists()) {
          return (
            bytes: await srFile.readAsBytes(),
            isEnhanced: true,
            enhancedLabel: profile.shortLabel,
          );
        }
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'reader.favorite_image.sr_wait',
          ),
        );
      }
    }

    final imageSource = chapter.contents[localIndex];
    if (chapter.isDownloaded) {
      return (
        bytes: await File(imageSource).readAsBytes(),
        isEnhanced: false,
        enhancedLabel: null,
      );
    }
    final cached = await _readerImageCacheManager.getFileFromCache(imageSource);
    if (cached != null && await cached.file.exists()) {
      return (
        bytes: await cached.file.readAsBytes(),
        isEnhanced: false,
        enhancedLabel: null,
      );
    }
    final fetched = await _readerImageCacheManager.getSingleFile(imageSource);
    return (
      bytes: await fetched.readAsBytes(),
      isEnhanced: false,
      enhancedLabel: null,
    );
  }

  ({ChapterDetail leftChap, int leftLi, ChapterDetail rightChap, int rightLi})?
  _currentPairedSpread() {
    if (!_isPageMode || !_lastSpreadActive || _spreads.isEmpty) return null;
    final spreadIdx = _currentSpreadIndex;
    if (spreadIdx < 0 || spreadIdx >= _spreads.length) return null;
    final spread = _spreads[spreadIdx];
    if (!spread.isPaired) return null;
    final isRtl = _user.readerScrollDirection == 1;
    final visualGlobals = spread.visualGlobalIndices(rtl: isRtl);
    final (leftCi, leftLi) = _resolveChainImage(visualGlobals[0]);
    final (rightCi, rightLi) = _resolveChainImage(visualGlobals[1]);
    return (
      leftChap: _chain[leftCi],
      leftLi: leftLi,
      rightChap: _chain[rightCi],
      rightLi: rightLi,
    );
  }

  /// 当前视图是否包含已收藏的图片（双页配对时任一单页或跨页拼图已收即高亮）。
  bool get _isCurrentPageImageFavorited {
    final detail = _detail;
    if (detail == null || detail.contents.isEmpty) return false;
    if (_isPageMode && _activeChapterEndUuid != null) return false;
    final pair = _currentPairedSpread();
    if (pair != null) {
      if (_favoriteImages.isComicPageCollected(
            pair.leftChap.uuid,
            pair.leftLi + 1,
          ) ||
          _favoriteImages.isComicPageCollected(
            pair.rightChap.uuid,
            pair.rightLi + 1,
          )) {
        return true;
      }
      return pair.leftChap.uuid == pair.rightChap.uuid &&
          _favoriteImages.findComicSpread(
                pair.leftChap.uuid,
                pair.leftLi + 1,
                pair.rightLi + 1,
              ) !=
              null;
    }
    return _favoriteImages.isComicPageCollected(_currentUuid, _currentPage);
  }

  /// 收藏成功后的快捷反馈条：附带「归入画册」直达动作，一步归类无需跳离阅读页。
  void _showFavoriteAddedFeedback(FavoriteImage record, String message) {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      showToast(context, message);
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          content: Text(message),
          action: SnackBarAction(
            label: l10n.favoriteImagesManageAlbums,
            onPressed: () {
              if (!mounted) return;
              final latest = _favoriteImages.findById(record.id) ?? record;
              unawaited(
                showManageFavoriteAlbumsSheet(
                  context,
                  store: _favoriteImages,
                  singleImage: latest,
                ),
              );
            },
          ),
        ),
      );
  }

  /// 带撤销缓冲与防误触保护的取消收藏：
  /// - 已写备注或已归属画册（或显式长按触发）时弹出轻菜单，防止误点红心连带丢失备注与画册；
  /// - 普通未分类收藏直接取消，并在 4 秒内支持一键「撤销」原样恢复。
  Future<void> _removeFavoriteWithGuard(
    FavoriteImage existing, {
    bool openQuickMenu = false,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final hasMetadata =
        existing.note.isNotEmpty || existing.albumIds.isNotEmpty;
    if (openQuickMenu || hasMetadata) {
      final action = await showAppSheet<String>(
        context,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.readerFavoriteManageTitle,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: AppSpacing.xs),
            ListTile(
              key: const ValueKey('reader-fav-quick-albums'),
              leading: const Icon(Icons.collections_bookmark_outlined),
              title: Text(l10n.favoriteImagesManageAlbums),
              onTap: () => Navigator.of(context).pop('albums'),
            ),
            ListTile(
              key: const ValueKey('reader-fav-quick-note'),
              leading: const Icon(Icons.edit_note_outlined),
              title: Text(l10n.favoriteImagesEditNote),
              subtitle: existing.note.isNotEmpty
                  ? Text(
                      existing.note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              onTap: () => Navigator.of(context).pop('note'),
            ),
            ListTile(
              key: const ValueKey('reader-fav-quick-remove'),
              leading: Icon(
                Icons.heart_broken_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                l10n.readerFavoriteImageRemove,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              onTap: () => Navigator.of(context).pop('remove'),
            ),
          ],
        ),
      );
      if (!mounted || action == null) return;
      final latest = _favoriteImages.findById(existing.id) ?? existing;
      if (action == 'albums') {
        await showManageFavoriteAlbumsSheet(
          context,
          store: _favoriteImages,
          singleImage: latest,
        );
        return;
      }
      if (action == 'note') {
        await showEditFavoriteNoteSheet(
          context,
          store: _favoriteImages,
          image: latest,
        );
        return;
      }
      if (action != 'remove') return;
    }

    Uint8List? undoBytes;
    final file = _favoriteImages.resolveFile(existing);
    if (file != null && await file.exists()) {
      try {
        undoBytes = await file.readAsBytes();
      } catch (_) {}
    }
    await _favoriteImages.removeById(existing.id);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null || undoBytes == null) {
      showToast(context, l10n.readerFavoriteImageRemoved);
      return;
    }
    final bytesCopy = undoBytes;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(l10n.readerFavoriteImageRemoved),
          action: SnackBarAction(
            label: l10n.undoButton,
            onPressed: () {
              unawaited(
                _favoriteImages.restoreImage(
                  snapshot: existing,
                  bytes: bytesCopy,
                ),
              );
            },
          ),
        ),
      );
  }

  /// 长按阅读页红心：已收藏时直接打开画册/备注快捷管理；未收藏时一键收藏并立即打开画册归类。
  Future<void> _longPressFavoriteCurrentPage() async {
    if (_detail == null || _activeChapterEndUuid != null || _favoritingImage) {
      return;
    }
    await _favoriteImages.ensureLoaded();
    if (!mounted) return;
    final pair = _currentPairedSpread();
    if (pair != null) {
      await _toggleFavoriteCurrentPage();
      return;
    }
    final chapter = _detail!;
    final localIndex = (_currentPage - 1).clamp(0, chapter.contents.length - 1);
    final existing = _favoriteImages.findComicPage(
      chapter.uuid,
      localIndex + 1,
    );
    if (existing != null) {
      await _removeFavoriteWithGuard(existing, openQuickMenu: true);
      return;
    }
    final added = await _toggleFavoriteSinglePage(
      chapter,
      localIndex,
      showFeedback: false,
    );
    if (!mounted || added == null) return;
    await showManageFavoriteAlbumsSheet(
      context,
      store: _favoriteImages,
      singleImage: added,
    );
  }

  Future<FavoriteImage?> _toggleFavoriteSinglePage(
    ChapterDetail chapter,
    int localIndex, {
    bool showFeedback = true,
  }) async {
    if (_favoritingImage) return null;
    _setState(() => _favoritingImage = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      await _favoriteImages.ensureLoaded();
      final existing = _favoriteImages.findComicPage(
        chapter.uuid,
        localIndex + 1,
      );
      if (existing != null) {
        _setState(() => _favoritingImage = false);
        await _removeFavoriteWithGuard(existing);
        return null;
      }
      final resolved = await _resolvePageBytesForFavorite(chapter, localIndex);
      if (!mounted) return null;
      final favoriteCtx = await _buildFavoriteContextForPage(
        chapter,
        localIndex,
        isEnhanced: resolved.isEnhanced,
        enhancedLabel: resolved.enhancedLabel,
      );
      final outcome = await _favoriteImages.upsertImage(
        bytes: resolved.bytes,
        context: favoriteCtx,
      );
      if (mounted && showFeedback) {
        final msg = outcome.upgradedToEnhanced
            ? l10n.favoriteImagesUpgradedToHd
            : (resolved.isEnhanced
                  ? l10n.readerFavoriteImageAddedEnhanced
                  : l10n.readerFavoriteImageAdded);
        _showFavoriteAddedFeedback(outcome.image, msg);
      }
      return outcome.image;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.favorite_image.single',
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
      return null;
    } finally {
      if (mounted) _setState(() => _favoritingImage = false);
    }
  }

  Future<void> _toggleFavoriteStitchedSpread({
    required ChapterDetail leftChapter,
    required int leftLocalIndex,
    required ChapterDetail rightChapter,
    required int rightLocalIndex,
  }) async {
    if (_favoritingImage) return;
    _setState(() => _favoritingImage = true);
    final l10n = AppLocalizations.of(context)!;
    try {
      await _favoriteImages.ensureLoaded();
      final primaryChapter = leftChapter;
      final pageA = leftLocalIndex + 1;
      final pageB = rightLocalIndex + 1;
      final visualOrder = '$pageA-$pageB';
      final existing = _favoriteImages.findComicSpread(
        primaryChapter.uuid,
        pageA,
        pageB,
      );
      final sameOrder =
          existing != null &&
          (existing.spreadVisualOrder.isEmpty ||
              existing.spreadVisualOrder == visualOrder);
      if (existing != null && sameOrder) {
        _setState(() => _favoritingImage = false);
        await _removeFavoriteWithGuard(existing);
        return;
      }
      final leftResolved = await _resolvePageBytesForFavorite(
        leftChapter,
        leftLocalIndex,
      );
      if (!mounted) return;
      final rightResolved = await _resolvePageBytesForFavorite(
        rightChapter,
        rightLocalIndex,
      );
      if (!mounted) return;
      final stitchedBytes = await FavoriteImageStitcher.stitchSpreadImages(
        leftBytes: leftResolved.bytes,
        rightBytes: rightResolved.bytes,
      );
      if (!mounted) return;
      final enhanced = leftResolved.isEnhanced || rightResolved.isEnhanced;
      final label = leftResolved.enhancedLabel ?? rightResolved.enhancedLabel;
      final startPage = pageA <= pageB ? pageA : pageB;
      final endPage = pageA <= pageB ? pageB : pageA;
      final favoriteCtx = await _buildFavoriteContextForPage(
        primaryChapter,
        startPage - 1,
        spreadEndPageNumber: endPage,
        spreadVisualOrder: visualOrder,
        isEnhanced: enhanced,
        enhancedLabel: label,
      );
      final outcome = await _favoriteImages.upsertImage(
        bytes: stitchedBytes,
        context: favoriteCtx,
      );
      if (mounted) {
        final msg = outcome.replacedSpreadOrder
            ? l10n.readerFavoriteSpreadOrderUpdated
            : (enhanced
                  ? l10n.readerFavoriteImageAddedSpreadEnhanced
                  : l10n.readerFavoriteImageAddedSpread);
        _showFavoriteAddedFeedback(outcome.image, msg);
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.favorite_image.spread_stitch',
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
      if (mounted) _setState(() => _favoritingImage = false);
    }
  }

  /// 按需将指定左右两页无缝拼合成单张宽图后保存到系统相册（仅在用户主动点保存时触发拼接）。
  Future<void> _saveStitchedSpreadToGallery({
    required ChapterDetail chapter,
    required int leftLocalIndex,
    required int rightLocalIndex,
  }) async {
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
      final leftResolved = await _resolvePageBytesForFavorite(
        chapter,
        leftLocalIndex,
      );
      if (!mounted) return;
      final rightResolved = await _resolvePageBytesForFavorite(
        chapter,
        rightLocalIndex,
      );
      if (!mounted) return;
      final stitchedBytes = await FavoriteImageStitcher.stitchSpreadImages(
        leftBytes: leftResolved.bytes,
        rightBytes: rightResolved.bytes,
      );
      if (!mounted) return;
      final meta = await _comicMetaFromCache();
      final comicName = widget.comicName?.trim().isNotEmpty == true
          ? widget.comicName!.trim()
          : (meta.comicName.isNotEmpty ? meta.comicName : widget.pathWord);
      final pA = leftLocalIndex + 1;
      final pB = rightLocalIndex + 1;
      final lo = pA <= pB ? pA : pB;
      final hi = pA <= pB ? pB : pA;
      final chapterName = chapter.name.isNotEmpty
          ? chapter.name
          : widget.chapterName;
      await ReaderImageSaver.save(
        stitchedBytes,
        album: ReaderImageSaver.albumForWork(comicName),
        fileBaseName: '${comicName}_${chapterName}_P$lo-$hi',
      );
      if (mounted) {
        final enhanced = leftResolved.isEnhanced || rightResolved.isEnhanced;
        showToast(
          context,
          enhanced
              ? l10n.readerViewerSavedEnhancedToast
              : l10n.readerImageSaved,
        );
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.custom_spread.save_stitched',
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
    }
  }

  Future<void> _toggleFavoriteCurrentPage() async {
    if (_detail == null || _activeChapterEndUuid != null || _favoritingImage) {
      return;
    }
    final pair = _currentPairedSpread();
    if (pair != null) {
      await _favoriteImages.ensureLoaded();
      if (!mounted) return;
      final spreadCollected =
          _favoriteImages.findComicSpread(
            pair.leftChap.uuid,
            pair.leftLi + 1,
            pair.rightLi + 1,
          ) !=
          null;
      final leftCollected = _favoriteImages.isComicPageCollected(
        pair.leftChap.uuid,
        pair.leftLi + 1,
      );
      final rightCollected = _favoriteImages.isComicPageCollected(
        pair.rightChap.uuid,
        pair.rightLi + 1,
      );
      final l10n = AppLocalizations.of(context)!;
      final picked = await showModalBottomSheet<int>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => AppSheet(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.readerFavoritePickSpreadTitle,
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: AppSpacing.md),
              ListTile(
                key: const ValueKey('reader-favorite-pick-stitch'),
                leading: Icon(
                  spreadCollected
                      ? Icons.favorite
                      : Icons.panorama_horizontal_outlined,
                  color: spreadCollected ? const Color(0xFFFF6B8B) : null,
                ),
                title: Text(l10n.readerFavoriteSpreadStitch),
                subtitle: Text(
                  spreadCollected
                      ? l10n.readerFavoriteSpreadStitchedAlready
                      : l10n.readerFavoriteSpreadStitchSubtitle,
                ),
                onTap: () => Navigator.of(sheetContext).pop(2),
              ),
              ListTile(
                key: const ValueKey('reader-favorite-pick-custom-spread'),
                leading: const Icon(Icons.tune),
                title: Text(l10n.readerFavoriteSpreadCustom),
                subtitle: Text(l10n.readerFavoriteSpreadCustomSubtitle),
                onTap: () => Navigator.of(sheetContext).pop(3),
              ),
              ListTile(
                key: const ValueKey('reader-favorite-pick-left'),
                leading: Icon(
                  leftCollected ? Icons.favorite : Icons.west,
                  color: leftCollected ? const Color(0xFFFF6B8B) : null,
                ),
                title: Text(l10n.readerFavoriteSpreadLeftPage(pair.leftLi + 1)),
                subtitle: leftCollected
                    ? Text(l10n.readerFavoriteSpreadPageCollected)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(0),
              ),
              ListTile(
                key: const ValueKey('reader-favorite-pick-right'),
                leading: Icon(
                  rightCollected ? Icons.favorite : Icons.east,
                  color: rightCollected ? const Color(0xFFFF6B8B) : null,
                ),
                title: Text(
                  l10n.readerFavoriteSpreadRightPage(pair.rightLi + 1),
                ),
                subtitle: rightCollected
                    ? Text(l10n.readerFavoriteSpreadPageCollected)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(1),
              ),
            ],
          ),
        ),
      );
      if (!mounted || picked == null) return;
      if (picked == 3) {
        await _openCustomSpreadSheet();
      } else if (picked == 2) {
        await _toggleFavoriteStitchedSpread(
          leftChapter: pair.leftChap,
          leftLocalIndex: pair.leftLi,
          rightChapter: pair.rightChap,
          rightLocalIndex: pair.rightLi,
        );
      } else if (picked == 0) {
        await _toggleFavoriteSinglePage(pair.leftChap, pair.leftLi);
      } else {
        await _toggleFavoriteSinglePage(pair.rightChap, pair.rightLi);
      }
      return;
    }
    final localIndex = (_currentPage - 1).clamp(
      0,
      _detail!.contents.length - 1,
    );
    await _toggleFavoriteSinglePage(_detail!, localIndex);
  }

  /// 零等待全屏双页查看：直接并排渲染两张已缓存原图/超分图，无需后台预拼图等待。
  Future<SpreadViewerResult?> _openSpreadViewer({
    required ChapterDetail chapter,
    required int leftLocalIndex,
    required int rightLocalIndex,
  }) async {
    if (leftLocalIndex < 0 ||
        leftLocalIndex >= chapter.contents.length ||
        rightLocalIndex < 0 ||
        rightLocalIndex >= chapter.contents.length ||
        leftLocalIndex == rightLocalIndex) {
      return null;
    }
    final result = await Navigator.of(context).push<SpreadViewerResult>(
      PageRouteBuilder<SpreadViewerResult>(
        pageBuilder: (_, _, _) => ReaderSpreadViewer(
          chapter: chapter,
          initialLeftLocalIndex: leftLocalIndex,
          initialRightLocalIndex: rightLocalIndex,
          cacheManager: _readerImageCacheManager,
          resolveEnhancedFile: (localIdx) {
            final hit = _peekDirectSrHit(chapter.uuid, localIdx);
            if (hit == null) return null;
            return hit.file;
          },
          resolveEnhancedLabel: (localIdx) {
            final hit = _peekDirectSrHit(chapter.uuid, localIdx);
            if (hit == null) return null;
            return hit.reusedOtherProfile
                ? SrProfile.labelForProfileId(hit.profileId)
                : (_activeSrProfile?.shortLabel ??
                      SrProfile.labelForProfileId(hit.profileId));
          },
          isSpreadFavorited: (l, r) {
            final existing = _favoriteImages.findComicSpread(
              chapter.uuid,
              l + 1,
              r + 1,
            );
            if (existing == null) return false;
            return existing.spreadVisualOrder.isEmpty ||
                existing.spreadVisualOrder == '${l + 1}-${r + 1}';
          },
          onFavoriteSpread: (l, r) => _toggleFavoriteStitchedSpread(
            leftChapter: chapter,
            leftLocalIndex: l,
            rightChapter: chapter,
            rightLocalIndex: r,
          ),
          onSaveSpread: (l, r) => _saveStitchedSpreadToGallery(
            chapter: chapter,
            leftLocalIndex: l,
            rightLocalIndex: r,
          ),
          onApplyReadingPair: _applyCustomReadingPair,
        ),
      ),
    );
    if (!mounted) return result;
    _systemUi.setToolbarVisible(_showToolbar, force: true);
    return result;
  }

  /// 打开「自定义双页拼图与配对」底部弹层：
  /// - 非双页阅读态下默认按「从右到左（日漫）」顺序初始化（右=前页、左=后页）；
  /// - 点击预览窗口或「大图查看」零延迟秒开全屏双页查看器。
  Future<void> _openCustomSpreadSheet() async {
    final detail = _detail;
    if (detail == null || detail.contents.length < 2) return;
    if (_isPageMode && _activeChapterEndUuid != null) return;

    final pageCount = detail.contents.length;
    final pair = _currentPairedSpread();
    int initialLeft;
    int initialRight;
    if (pair != null &&
        pair.leftChap.uuid == detail.uuid &&
        pair.rightChap.uuid == detail.uuid) {
      initialLeft = pair.leftLi;
      initialRight = pair.rightLi;
    } else {
      final cur = (_currentPage - 1).clamp(0, pageCount - 1);
      final firstLocal = cur + 1 < pageCount ? cur : cur - 1;
      final secondLocal = firstLocal + 1;
      // 默认从右到左（日漫跨页顺序）：右图放前页、左图放后页。
      initialLeft = secondLocal;
      initialRight = firstLocal;
    }

    _pauseAutoScrollForOverlay();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ReaderCustomSpreadSheet(
        chapter: detail,
        initialLeftLocalIndex: initialLeft,
        initialRightLocalIndex: initialRight,
        hasCustomChapterPairing: _hasCustomPairingForCurrentChapter,
        cacheManager: _readerImageCacheManager,
        onApplyReadingPair: _applyCustomReadingPair,
        onOpenSpreadViewer: (leftLocal, rightLocal) => _openSpreadViewer(
          chapter: detail,
          leftLocalIndex: leftLocal,
          rightLocalIndex: rightLocal,
        ),
        onFavoriteStitched: (leftLocal, rightLocal) =>
            _toggleFavoriteStitchedSpread(
              leftChapter: detail,
              leftLocalIndex: leftLocal,
              rightChapter: detail,
              rightLocalIndex: rightLocal,
            ),
        onResetChapterPairing: _hasCustomPairingForCurrentChapter
            ? _resetChapterCustomPairing
            : null,
      ),
    );
    if (!mounted) return;
    _resumeAutoScrollAfterOverlay();
  }

  Future<void> _openCurrentImageViewer() async {
    if (_detail == null || _activeChapterEndUuid != null) return;
    final pair = _currentPairedSpread();
    if (pair != null) {
      final l10n = AppLocalizations.of(context)!;
      final picked = await showModalBottomSheet<int>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => AppSheet(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.readerPickSpreadPageForViewer,
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: AppSpacing.md),
              ListTile(
                key: const ValueKey('reader-viewer-pick-left'),
                leading: const Icon(Icons.west),
                title: Text(l10n.readerSpreadLeftPage(pair.leftLi + 1)),
                onTap: () => Navigator.of(sheetContext).pop(0),
              ),
              ListTile(
                key: const ValueKey('reader-viewer-pick-right'),
                leading: const Icon(Icons.east),
                title: Text(l10n.readerSpreadRightPage(pair.rightLi + 1)),
                onTap: () => Navigator.of(sheetContext).pop(1),
              ),
            ],
          ),
        ),
      );
      if (!mounted || picked == null) return;
      if (picked == 0) {
        await _openImageViewer(pair.leftChap, pair.leftLi);
      } else {
        await _openImageViewer(pair.rightChap, pair.rightLi);
      }
      return;
    }
    final localIndex = (_currentPage - 1).clamp(
      0,
      _detail!.contents.length - 1,
    );
    await _openImageViewer(_detail!, localIndex);
  }

  Widget _buildReaderImageGesture(
    ChapterDetail chapter,
    int localIndex, {
    bool zoomActive = true,
    bool enhanceActive = true,
    Alignment alignment = Alignment.center,
    PinchZoomController? zoomController,
  }) {
    Widget image = _buildImage(
      chapter,
      localIndex,
      alignment: alignment,
      enhanceActive: enhanceActive,
    );
    if (_isPageMode) {
      // 翻页模式：捏合缩放当前页单图；滚动模式由 _buildScrollMode 的
      // 整视图缩放负责。双击进查看器的手势在更外层，不受缩放影响。
      image = PinchZoomable(
        controller: zoomController,
        active: zoomActive,
        onZoomChanged: _handlePageZoomChanged,
        child: image,
      );
    }
    final imageGesture = _ReaderImageGesture(
      key: ValueKey('reader-image-${chapter.uuid}-$localIndex'),
      canDoubleTapAt: _isPageMode ? _canPageModeDoubleTapAt : null,
      onSingleTap: _isPageMode
          ? _handlePageModeTapAt
          : (_) => _handleReadingSurfaceTap(),
      onDoubleTap: (pos) {
        final zoomCtrl = _isPageMode
            ? _activePageZoomController
            : _scrollZoomController;
        if (zoomCtrl.zoomed) {
          zoomCtrl.animateReset(
            duration: adaptiveDuration(
              context,
              _ReaderPageState._doubleTapZoomDuration,
            ),
          );
          return;
        }
        if (_doubleTapImageViewerEnabled) {
          _openImageViewer(chapter, localIndex);
          return;
        }
        _handleReaderDoubleTapZoom(pos);
      },
      child: image,
    );
    if (readerLongPressZoomTargetForMode(isPageMode: _isPageMode) !=
        ReaderLongPressZoomTarget.page) {
      return imageGesture;
    }
    return _buildLongPressZoomSurface(
      imageGesture,
      active: zoomActive && !_pageImageZoomed && !_qualityPanelOpen,
    );
  }

  int get _currentChapterSrCachedCount {
    final detail = _detail;
    final profile = _activeSrProfile;
    if (detail == null || profile == null) return 0;
    return _srQueue.diskCache.cachedPageCountSync(
      widget.pathWord,
      detail.uuid,
      profile.id,
    );
  }

  bool get _isCurrentChapterInSrQueue {
    final detail = _detail;
    final profile = _activeSrProfile;
    if (detail == null || profile == null) return false;
    final taskId = SrChapterTask.idFor(
      widget.pathWord,
      detail.uuid,
      profile.id,
    );
    for (final task in _srQueue.batchTasks) {
      if (task.taskId == taskId &&
          (task.isRunnable ||
              task.status == SrChapterTaskStatus.waitingDownload)) {
        return true;
      }
    }
    return false;
  }

  SrPageSpec _pageSpecFor(
    ChapterDetail chapter,
    int localIndex,
    SrProfile profile,
  ) => SrPageSpec(
    comicPathWord: widget.pathWord,
    comicName: widget.comicName?.trim().isNotEmpty == true
        ? widget.comicName!.trim()
        : widget.pathWord,
    chapterUuid: chapter.uuid,
    chapterName: chapter.name.isNotEmpty ? chapter.name : widget.chapterName,
    pageIndex: localIndex,
    totalPages: chapter.contents.length,
    imageSource: chapter.contents[localIndex],
    isDownloaded: chapter.isDownloaded,
    profile: profile,
    onlyLowRes: _user.reader.srOnlyLowRes,
  );

  /// 扫描阅读链内所有章节的磁盘超分索引（含跨模型已导入缓存），并更新 LRU 保护范围。
  Future<void> _syncSrChapterIndices() async {
    if (!mounted || _chain.isEmpty) return;
    final profile = _activeSrProfile;
    _srQueue.setActiveReadingChapters([
      for (final ch in _chain)
        SrDiskCache.chapterScopeKey(widget.pathWord, ch.uuid),
    ]);
    final reuseAny = _user.reader.srReuseAnyProfile;
    if (profile == null && !reuseAny) {
      _srQueue.setPrefetchPages(const []);
      return;
    }
    await _srQueue.init();
    for (final ch in List<ChapterDetail>.of(_chain)) {
      if (reuseAny) {
        await _srQueue.diskCache.loadChapterAllProfiles(
          widget.pathWord,
          ch.uuid,
        );
      } else if (profile != null) {
        await _srQueue.diskCache.loadChapterIndex(
          widget.pathWord,
          ch.uuid,
          profile.id,
        );
      }
    }
    final detail = _detail;
    if (detail != null) {
      unawaited(
        _srQueue.diskCache.touchChapter(
          widget.pathWord,
          detail.uuid,
          chapterName: detail.name,
          totalPages: detail.contents.length,
        ),
      );
    }
    if (!mounted) return;
    _setState(() {});
    _scheduleNextPageEnhancementPrefetch();
  }

  /// P1 自动无缝预热：顺序将当前页后继 1..N 页（接近章尾时自动跨入下一话）投递至全局调度器。
  void _scheduleNextPageEnhancementPrefetch() {
    final prefetchCount = _user.reader.srPrefetchCount;
    final profile = _activeSrProfile;
    if (!mounted ||
        prefetchCount <= 0 ||
        _qualityCompareOriginal ||
        profile == null ||
        _chain.isEmpty) {
      _srQueue.setPrefetchPages(const []);
      return;
    }

    final specs = <SrPageSpec>[];
    var ci = _chainIndex.clamp(0, _chain.length - 1);
    var li = _currentPage; // _currentPage 为 1-based，正好指向下一页 0-based 索引
    for (var step = 0; step < prefetchCount; step++) {
      while (ci < _chain.length && li >= _chain[ci].contents.length) {
        li -= _chain[ci].contents.length;
        ci++;
      }
      if (ci < 0 ||
          ci >= _chain.length ||
          li < 0 ||
          li >= _chain[ci].contents.length) {
        break;
      }
      final ch = _chain[ci];
      specs.add(_pageSpecFor(ch, li, profile));
      li++;
    }
    _srQueue.setPrefetchPages(specs);
  }

  /// 将当前正在观看的一话投递至全局 P2 后台超分队列（退出阅读器后仍继续完成）。
  Future<void> _enqueueCurrentChapterToSrQueue() async {
    final detail = _detail;
    final profile = _activeSrProfile;
    if (!mounted || detail == null || profile == null) return;
    final comicName = widget.comicName?.trim().isNotEmpty == true
        ? widget.comicName!.trim()
        : widget.pathWord;
    final added = await _srQueue.enqueueChapters(
      targets: [
        SrChapterTarget(
          comicPathWord: widget.pathWord,
          comicName: comicName,
          chapterUuid: detail.uuid,
          chapterName: detail.name.isNotEmpty
              ? detail.name
              : widget.chapterName,
        ),
      ],
      profile: profile,
      onlyLowRes: _user.reader.srOnlyLowRes,
      preferDownloaded: detail.isDownloaded,
    );
    if (!mounted) return;
    showToast(context, added > 0 ? '已将本话加入后台超分队列' : '本话已在超分队列中');
  }

  /// 进入阅读时按「顺延超分后续 N 话」设置自动将后续话投递至 P2 后台队列。
  Future<void> _enqueueAutoChainChapters() async {
    if (_localTestSrQueue != null) return;
    final count = _user.reader.srAutoQueueChapters;
    final detail = _detail;
    final profile = _activeSrProfile;
    if (!mounted || count <= 0 || detail == null || profile == null) return;
    if (!profile.isAiNcnn && !_user.reader.srPersistVulkanCache) return;

    final dedupKey = '${detail.uuid}|${profile.id}|$count';
    if (!_autoChainedFromChapters.add(dedupKey)) return;

    final comicName = widget.comicName?.trim().isNotEmpty == true
        ? widget.comicName!.trim()
        : widget.pathWord;
    final targets = <SrChapterTarget>[];

    // 1. 优先从本地漫画详情缓存中按当前话顺序向后取 N 话。
    try {
      final cached = await ComicDetailRepository(
        widget.pathWord,
      ).loadFromCache();
      final chapters = cached?.chapters;
      if (chapters != null && chapters.isNotEmpty) {
        final ordered = List<Chapter>.of(chapters)
          ..sort(DownloadManager.chapterDownloadOrder);
        final idx = ordered.indexWhere((c) => c.uuid == detail.uuid);
        if (idx >= 0) {
          for (
            var i = idx + 1;
            i < ordered.length && targets.length < count;
            i++
          ) {
            final ch = ordered[i];
            targets.add(
              SrChapterTarget(
                comicPathWord: widget.pathWord,
                comicName: comicName,
                chapterUuid: ch.uuid,
                chapterName: ch.name.isNotEmpty ? ch.name : ch.uuid,
              ),
            );
          }
        }
      }
    } catch (_) {}

    // 2. 离线漫画无详情缓存时，从已下载章节列表顺序向后取 N 话。
    if (targets.isEmpty) {
      await _downloads.init();
      final downloaded = _downloads.downloadedChapters(widget.pathWord);
      final idx = downloaded.indexWhere((c) => c.chapterUuid == detail.uuid);
      if (idx >= 0) {
        for (
          var i = idx + 1;
          i < downloaded.length && targets.length < count;
          i++
        ) {
          final ch = downloaded[i];
          targets.add(
            SrChapterTarget(
              comicPathWord: widget.pathWord,
              comicName: comicName,
              chapterUuid: ch.chapterUuid,
              chapterName: ch.chapterName.isNotEmpty
                  ? ch.chapterName
                  : ch.chapterUuid,
            ),
          );
        }
      }
    }

    // 3. 兜底至少把当前话已知的 `detail.next` 入队。
    if (targets.isEmpty && detail.next != null && detail.next!.isNotEmpty) {
      targets.add(
        SrChapterTarget(
          comicPathWord: widget.pathWord,
          comicName: comicName,
          chapterUuid: detail.next!,
          chapterName: '下一话',
        ),
      );
    }

    if (targets.isEmpty) return;
    await _srQueue.enqueueChapters(
      targets: targets,
      profile: profile,
      onlyLowRes: _user.reader.srOnlyLowRes,
      preferDownloaded: detail.isDownloaded,
    );
  }

  Widget _buildEnhancedOrPlainImage({
    required ChapterDetail chapter,
    required int localIndex,
    required ImageProvider imageProvider,
    required BoxFit fit,
    required Alignment alignment,
    required double? width,
    required double? height,
    required bool enhanceActive,
  }) {
    final reader = _user.reader;
    final profile = _activeSrProfile;
    if (_qualityCompareOriginal || (profile == null && reader.sharpness <= 0)) {
      return Image(
        image: imageProvider,
        fit: fit,
        alignment: alignment,
        width: width,
        height: height,
        gaplessPlayback: true,
      );
    }
    return ReaderEnhancedImage(
      imageProvider: imageProvider,
      srPageSpec: profile != null
          ? _pageSpecFor(chapter, localIndex, profile)
          : null,
      srQueue: profile != null ? _srQueue : null,
      fit: fit,
      alignment: alignment,
      width: width,
      height: height,
      isPageMode: _isPageMode,
      horizontalImageScale: _user.readerHorizontalImageScale,
      sharpness: reader.sharpness,
      compareOriginal: _qualityCompareOriginal,
      active: enhanceActive,
      onRestoreStatus: _handleRestoreStatusChanged,
      onAiSrStatus: _handleAiSrStatusChanged,
      onSharpenApplied: _handleSharpenAppliedChanged,
      onEnhancedReady: _scheduleNextPageEnhancementPrefetch,
      onDispose: () =>
          _mountedOriginalPageKeys.remove('${chapter.uuid}|$localIndex'),
    );
  }

  Widget _buildDirectSrCachedImage({
    required File srFile,
    required String profileId,
    required bool reusedOtherProfile,
    required SrProfile? activeProfile,
    required ChapterDetail chapter,
    required int localIndex,
    required String retryKey,
    required String imageSource,
    required BoxFit imageFit,
    required Alignment alignment,
    required bool useFullViewport,
    required double? estimatedPlaceholderW,
    required double? estimatedPlaceholderH,
    required bool enhanceActive,
  }) {
    _clearImageRetryState(retryKey);
    if (enhanceActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final label = reusedOtherProfile
            ? '已复用缓存 (${SrProfile.labelForProfileId(profileId)})'
            : '磁盘缓存直出';
        final status = ReaderRestoreStatus(
          ReaderRestoreStage.ready,
          cacheHit: true,
          detail: label,
        );
        final isAi =
            activeProfile?.isAiNcnn ?? profileId.toLowerCase().contains('ncnn');
        if (isAi) {
          _handleAiSrStatusChanged(status);
        } else {
          _handleRestoreStatusChanged(status);
        }
      });
    }
    final provider = _srDirectImageProvider(srFile);
    return Image(
      key: ValueKey('reader-sr-direct-${srFile.path}'),
      image: provider,
      fit: imageFit,
      alignment: alignment,
      width: _isHorizontalScrollMode ? null : double.infinity,
      height: useFullViewport ? double.infinity : null,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == 0 && !_imageNaturalSizes.containsKey(imageSource)) {
          _resolveAndCacheImageSize(provider, imageSource);
        }
        if (frame == null) {
          return Container(
            width: _isHorizontalScrollMode
                ? estimatedPlaceholderW
                : double.infinity,
            height: useFullViewport
                ? double.infinity
                : (estimatedPlaceholderH ?? 400),
            color: ReaderChrome.surface,
          );
        }
        return child;
      },
      errorBuilder: (_, _, _) {
        // 缓存文件意外丢失时刷新索引并触发重建回退原图。
        unawaited(_syncSrChapterIndices());
        return Container(
          width: estimatedPlaceholderW,
          height: estimatedPlaceholderH ?? 400,
          color: ReaderChrome.surface,
        );
      },
    );
  }

  Widget _buildImage(
    ChapterDetail chapter,
    int localIndex, {
    Alignment alignment = Alignment.center,
    bool enhanceActive = true,
  }) {
    final cs = Theme.of(context).colorScheme;
    final key = _imageRetryKey(chapter, localIndex);
    final imageSource = chapter.contents[localIndex];
    final useFullViewport = _isPageMode || _isHorizontalScrollMode;
    final imageFit = _isHorizontalScrollMode
        ? BoxFit.fitHeight
        : (useFullViewport ? BoxFit.contain : BoxFit.fitWidth);
    final memCacheDims = _readerDisplayMemCacheDims();

    final estimatedPlaceholderH = !useFullViewport
        ? _estimatedPlaceholderHeight(imageSource)
        : null;
    final estimatedPlaceholderW = _isHorizontalScrollMode
        ? _estimatedPlaceholderWidth(imageSource)
        : null;

    Widget image;

    // 命中结构化磁盘超分缓存（含跨模型已导入缓存）且非「原图对比」时：直接首帧直出（0ms 零重算、零闪烁）。
    // 若该页首帧是以原图 + ReaderEnhancedImage 挂载的，后续算完落盘继续由 ReaderEnhancedImage 原地
    // 预解码无闪切换，不再整棵销毁替换为 _buildDirectSrCachedImage，彻底消除闪一下的现象。
    final activeProfile = _qualityCompareOriginal ? null : _activeSrProfile;
    final pageMountKey = '${chapter.uuid}|$localIndex';
    final stayInEnhancer = _mountedOriginalPageKeys.contains(pageMountKey);
    final directHit = stayInEnhancer
        ? null
        : _peekDirectSrHit(chapter.uuid, localIndex);
    final willMountEnhancer =
        directHit == null &&
        !_qualityCompareOriginal &&
        (activeProfile != null || _user.reader.sharpness > 0);
    if (willMountEnhancer) {
      _mountedOriginalPageKeys.add(pageMountKey);
    }

    if (directHit != null) {
      image = _buildDirectSrCachedImage(
        srFile: directHit.file,
        profileId: directHit.profileId,
        reusedOtherProfile: directHit.reusedOtherProfile,
        activeProfile: activeProfile,
        chapter: chapter,
        localIndex: localIndex,
        retryKey: key,
        imageSource: imageSource,
        imageFit: imageFit,
        alignment: alignment,
        useFullViewport: useFullViewport,
        estimatedPlaceholderW: estimatedPlaceholderW,
        estimatedPlaceholderH: estimatedPlaceholderH,
        enhanceActive: enhanceActive,
      );
    } else if (chapter.isDownloaded) {
      _clearImageRetryState(key);
      final fileProvider = _downloadedPreloadProvider(
        imageSource,
        memCacheDims,
      );
      image = Image(
        image: fileProvider,
        fit: imageFit,
        alignment: alignment,
        width: _isHorizontalScrollMode ? null : double.infinity,
        height: useFullViewport ? double.infinity : null,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          // 图片首帧渲染后，直接复用已解码的 fileProvider 解析宽高比，避免二次全尺寸解码原图。
          if (frame == 0 && !_imageNaturalSizes.containsKey(imageSource)) {
            _resolveAndCacheImageSize(fileProvider, imageSource);
          }
          // 解码是异步的：首帧前 Image.file 尺寸为 0，而 0 尺寸 item 不会
          // 消耗列表的缓存预算，整章 item 会被一次性构建并解码，滚动位置的
          // 估算随之失真，快速滑动时被连续修正推到远超手势距离的页码。
          // 与网络图占位同理，首帧前用预估尺寸占位。
          if (frame == null) {
            return Container(
              width: _isHorizontalScrollMode
                  ? estimatedPlaceholderW
                  : double.infinity,
              height: useFullViewport
                  ? double.infinity
                  : (estimatedPlaceholderH ?? 400),
              // 与背景同色即视觉隐形；保留 ColoredBox 是为了让加载区域
              // 维持点击热区（透明时点击会穿透到列表手势）。
              color: ReaderChrome.surface,
            );
          }
          if (!_hasAnyImageEnhancement || _qualityCompareOriginal) {
            return child;
          }
          return _buildEnhancedOrPlainImage(
            chapter: chapter,
            localIndex: localIndex,
            imageProvider: fileProvider,
            fit: imageFit,
            alignment: alignment,
            width: _isHorizontalScrollMode ? null : double.infinity,
            height: useFullViewport ? double.infinity : null,
            enhanceActive: enhanceActive,
          );
        },
        errorBuilder: (_, _, _) {
          if (_failedImageSources.add(imageSource) &&
              _isPageMode &&
              _lastSpreadActive) {
            _scheduleSpreadRelayout();
          }
          return Container(
            width: estimatedPlaceholderW,
            height: estimatedPlaceholderH ?? 400,
            color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image,
                    color: cs.onSurfaceVariant,
                    size: 48,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    AppLocalizations.of(context)!.readerLocalImageMissing,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton.tonalIcon(
                    onPressed: () => _copyImageUrl(chapter, localIndex),
                    icon: const Icon(Icons.copy_all_outlined, size: 18),
                    label: Text(
                      AppLocalizations.of(context)!.readerCopyImagePath,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } else {
      image = CachedNetworkImage(
        key: ValueKey(
          '${chapter.uuid}-$localIndex-${_imageReloadVersions[key] ?? 0}',
        ),
        imageUrl: imageSource,
        cacheManager: _readerImageCacheManager,
        fit: imageFit,
        alignment: alignment,
        memCacheWidth: memCacheDims.width,
        memCacheHeight: memCacheDims.height,
        width: _isHorizontalScrollMode ? null : double.infinity,
        height: useFullViewport ? double.infinity : null,
        // 翻页模式下已预解码页命中同步渲染不淡入，冷加载页仅做极短淡入且不叠加载圈交叉淡出，减少合成层开销；
        // 滚动模式维持 250ms 配合过渡撑块让真图贴住已读侧边缘，尺寸纠正只落在未读侧。
        fadeInDuration: _isPageMode
            ? const Duration(milliseconds: 120)
            : _ReaderPageState._imageTransitionDuration,
        fadeOutDuration: _isPageMode
            ? Duration.zero
            : _ReaderPageState._imageTransitionDuration,
        imageBuilder: (_, rawImageProvider) {
          _clearImageRetryState(key);
          // CachedNetworkImage 的 imageBuilder 回调传入的是未包裹 ResizeImage 的原始 provider，
          // 必须补齐与 OctoImage / precacheImage 完全一致的显示尺寸缩放包裹，确保 100% 命中已预解码纹理，
          // 彻底消除翻页瞬间二次全分辨率解码引发的掉帧与闪空白。
          final displayProvider = _wrapDisplayResize(
            rawImageProvider,
            memCacheDims,
          );
          _resolveAndCacheImageSize(displayProvider, imageSource);
          final loadedImage = _buildEnhancedOrPlainImage(
            chapter: chapter,
            localIndex: localIndex,
            imageProvider: displayProvider,
            fit: imageFit,
            alignment: alignment,
            width: _isHorizontalScrollMode ? null : double.infinity,
            height: useFullViewport ? double.infinity : null,
            enhanceActive: enhanceActive,
          );
          // 翻页模式图片占满视口、尺寸恒定，无需过渡撑块。
          if (estimatedPlaceholderW == null && estimatedPlaceholderH == null) {
            return loadedImage;
          }
          return ImageRevealHold(
            alignment: _imageRevealAlignment,
            holdWidth: estimatedPlaceholderW,
            holdHeight: estimatedPlaceholderH,
            holdDuration: _ReaderPageState._imageTransitionDuration,
            child: loadedImage,
          );
        },
        placeholder: (_, _) => Container(
          width: estimatedPlaceholderW,
          height: estimatedPlaceholderH ?? 400,
          // 与背景同色即视觉隐形；保留 ColoredBox 是为了让加载区域
          // 维持点击热区（透明时点击会穿透到列表手势）。
          color: ReaderChrome.surface,
          child: const Center(child: ExpressiveLoadingIndicator()),
        ),
        errorWidget: (_, _, error) {
          if (_failedImageSources.add(imageSource) &&
              _isPageMode &&
              _lastSpreadActive) {
            _scheduleSpreadRelayout();
          }
          final attempts = _imageRetryCounts[key] ?? 0;
          final retryLimit = _user.imageRetryCount;
          final canAutoRetry = attempts < retryLimit;
          if (canAutoRetry) {
            _scheduleImageRetry(key);
          }
          final pageLabel = '${chapter.name} · ${localIndex + 1}';
          final failedLabel =
              '${AppLocalizations.of(context)!.loadingFailed}：'
              '${NetworkError.message(error)}\n$pageLabel';

          return Container(
            width: estimatedPlaceholderW,
            height: estimatedPlaceholderH ?? 400,
            color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image,
                    color: cs.onSurfaceVariant,
                    size: 48,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    canAutoRetry
                        ? AppLocalizations.of(
                            context,
                          )!.readerImageRetrying(attempts + 1, retryLimit)
                        : failedLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                  if (!canAutoRetry) ...[
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.tonalIcon(
                      onPressed: () => _retryImage(chapter, localIndex, key),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: Text(
                        AppLocalizations.of(context)!.readerReloadImage,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    FilledButton.tonalIcon(
                      onPressed: () => _copyImageUrl(chapter, localIndex),
                      icon: const Icon(Icons.copy_all_outlined, size: 18),
                      label: Text(
                        AppLocalizations.of(context)!.readerCopyImageUrl,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
    }
    // 深色模式亮度遮罩
    if (_isDarkMode && _user.readerDimming > 0) {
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
}
