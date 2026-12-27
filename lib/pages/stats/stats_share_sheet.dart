part of '../stats_page.dart';

enum _PosterThemeStyle { monet, midnight, paper }

enum _PosterBackgroundMode { gradient, topCover, favoriteImage }

extension _StatsShareSheet on _StatsPageState {
  void _showShareSheet(StatsViewData currentView) {
    final snap = _snapshot;
    if (snap == null) return;
    showAppSheet<void>(
      context,
      heightFactor: 0.92,
      child: _StatsShareSheetContent(
        snapshot: snap,
        domain: _domain,
        range: _range,
        offlineBundle: _offlineBundle,
        forceHidePica: _pica.hideEntry,
      ),
    );
  }
}

class _StatsShareSheetContent extends StatefulWidget {
  final ReadingStatsSnapshot snapshot;
  final StatsDomain domain;
  final StatsRange range;
  final OfflineStatsBundle offlineBundle;
  final bool forceHidePica;

  const _StatsShareSheetContent({
    required this.snapshot,
    required this.domain,
    required this.range,
    required this.offlineBundle,
    required this.forceHidePica,
  });

  @override
  State<_StatsShareSheetContent> createState() =>
      _StatsShareSheetContentState();
}

class _StatsShareSheetContentState extends State<_StatsShareSheetContent> {
  final _posterKey = GlobalKey();

  _PosterThemeStyle _themeStyle = _PosterThemeStyle.monet;
  _PosterBackgroundMode _bgMode = _PosterBackgroundMode.gradient;
  late bool _excludePica = true;
  bool _hideWorks = false;
  final Set<String> _excludedWorkPathWords = <String>{};

  HitokotoSentence? _hitokoto;
  bool _loadingQuote = false;
  bool _exporting = false;

  /// 离屏同步预解码完成的背景与封面 Provider，避免截白或淡入残影。
  ImageProvider? _resolvedBgProvider;
  final Map<String, ImageProvider> _resolvedCoverProviders = {};

  @override
  void initState() {
    super.initState();
    _excludePica = true;
    unawaited(_refreshQuote());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_preloadPosterImages());
    });
  }

  StatsViewData _buildPosterView() {
    final effectiveHidePica = widget.forceHidePica || _excludePica;
    final privacy = StatsPrivacyContext.fromSettings(
      safeMode: effectiveHidePica,
      picaPrivacyMode: effectiveHidePica
          ? PicaPrivacyMode.full
          : PicaPrivacyMode.fromWire(widget.snapshot.config.picaPrivacyMode),
    );
    return StatsViewData.compute(
      snapshot: widget.snapshot,
      domain: widget.domain,
      range: widget.range,
      privacy: privacy,
      safeFavoriteImageCount: widget.offlineBundle.safeFavoriteCount,
      offlineCompletedWorksCount:
          widget.offlineBundle.comicDigest.completedCount +
          widget.offlineBundle.novelDigest.completedCount,
    );
  }

  List<TopWorkStat> _visiblePosterWorks(StatsViewData view) {
    if (_hideWorks) return const [];
    return [
      for (final w in view.topWorks)
        if (!_excludedWorkPathWords.contains(w.pathWord) &&
            (!(widget.forceHidePica || _excludePica) ||
                !PicaId.isPica(w.pathWord)))
          w,
    ].take(3).toList(growable: false);
  }

  Future<void> _refreshQuote() async {
    if (_loadingQuote) return;
    setState(() => _loadingQuote = true);
    final sentence = await HitokotoApi().fetchSentence();
    if (!mounted) return;
    setState(() {
      if (sentence != null) _hitokoto = sentence;
      _loadingQuote = false;
    });
  }

  Future<void> _preloadPosterImages() async {
    final view = _buildPosterView();
    final works = _visiblePosterWorks(view);
    final nextCovers = <String, ImageProvider>{};

    for (final w in works) {
      final lookup = widget.offlineBundle.coverLookup[w.pathWord];
      final provider = await resolveOfflineCoverProvider(
        localFilePath: lookup?.localPath,
        cacheUrl: lookup?.cacheUrl,
        cacheWidth: 240,
      );
      if (provider != null && mounted) {
        try {
          await precacheImage(provider, context);
          nextCovers[w.pathWord] = provider;
        } catch (error, stack) {
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'stats_share.precache_cover',
            ),
          );
        }
      }
    }

    ImageProvider? nextBg;
    if (_bgMode == _PosterBackgroundMode.topCover && works.isNotEmpty) {
      final firstLookup =
          widget.offlineBundle.coverLookup[works.first.pathWord];
      nextBg = await resolveOfflineCoverProvider(
        localFilePath: firstLookup?.localPath,
        cacheUrl: firstLookup?.cacheUrl,
        cacheWidth: 640,
      );
    } else if (_bgMode == _PosterBackgroundMode.favoriteImage &&
        widget.offlineBundle.safeFavoriteImagePaths.isNotEmpty) {
      nextBg = await resolveOfflineCoverProvider(
        localFilePath: widget.offlineBundle.safeFavoriteImagePaths.first,
        cacheWidth: 640,
      );
    }
    if (nextBg != null && mounted) {
      try {
        await precacheImage(nextBg, context);
      } catch (error, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            error,
            stackTrace: stack,
            source: 'stats_share.precache_bg',
          ),
        );
        nextBg = null;
      }
    }

    if (!mounted) return;
    setState(() {
      _resolvedCoverProviders
        ..clear()
        ..addAll(nextCovers);
      _resolvedBgProvider = nextBg;
    });
  }

  Future<Uint8List?> _capturePosterPngBytes() async {
    await _preloadPosterImages();
    if (!mounted) return null;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return null;

    final boundaryContext = _posterKey.currentContext;
    final renderObj = boundaryContext?.findRenderObject();
    if (renderObj is! RenderRepaintBoundary) return null;

    final logicalWidth = renderObj.size.width;
    final pixelRatio = logicalWidth > 0
        ? (1080.0 / logicalWidth).clamp(1.5, 3.0)
        : 2.5;
    final ui.Image image = await renderObj.toImage(pixelRatio: pixelRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      return byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
    } finally {
      image.dispose();
    }
  }

  Future<void> _savePoster() async {
    if (_exporting) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _exporting = true);
    try {
      final bytes = await _capturePosterPngBytes();
      if (bytes == null) throw StateError('PNG encode returned empty');
      final stamp = _statsFormatDate(DateTime.now());
      final fileBase = 'kira_reading_report_$stamp';

      if (AppPlatform.isAndroid || AppPlatform.isIOS) {
        final granted = await ReaderImageSaver.requestAccess();
        if (!granted) {
          if (mounted) {
            showToast(context, l10n.statsSharePermissionDenied, isError: true);
          }
          return;
        }
        await ReaderImageSaver.save(bytes, fileBaseName: fileBase);
        if (mounted) showToast(context, l10n.statsShareSavedToast);
      } else {
        final savedPath = await FilePicker.saveFile(
          fileName: '$fileBase.png',
          bytes: bytes,
          mimeType: 'image/png',
        );
        if (savedPath != null && mounted) {
          showToast(context, l10n.statsShareSavedToast);
        }
      }
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'stats_share.save',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.statsShareExportFailed('$error'),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _sharePoster(BuildContext buttonCtx) async {
    if (_exporting) return;
    final l10n = AppLocalizations.of(context)!;
    final origin = shareOrigin(buttonCtx);
    setState(() => _exporting = true);
    try {
      final bytes = await _capturePosterPngBytes();
      if (bytes == null) throw StateError('PNG encode returned empty');
      final tempDir = await getTemporaryDirectory();
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}kira_stats_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: l10n.statsSharePosterWatermark,
          sharePositionOrigin: origin,
        ),
      );
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'stats_share.system_share',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.statsShareExportFailed('$error'),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _copyPrompt(StatsViewData view) async {
    final l10n = AppLocalizations.of(context)!;
    final digest = widget.offlineBundle.digestFor(widget.domain);
    final prompt = buildSanitizedAiPrompt(
      viewData: view,
      excludedWorkPathWords: _excludedWorkPathWords,
      includeWorks: !_hideWorks,
      offlineUnreadCount: digest.unreadCount,
      abandonedCount: widget.offlineBundle.abandonedHistoryWorks.length,
    );
    await Clipboard.setData(ClipboardData(text: prompt));
    if (mounted) {
      showToast(context, l10n.statsSharePromptCopied);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final view = _buildPosterView();
    final visibleWorks = _visiblePosterWorks(view);
    final candidateWorks = view.topWorks.take(8).toList(growable: false);
    final hasFavBg = widget.offlineBundle.safeFavoriteImagePaths.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.statsShareTitle,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              TextButton.icon(
                onPressed: _loadingQuote ? null : _refreshQuote,
                icon: const Icon(Icons.refresh_rounded, size: AppIconSize.sm),
                label: Text(l10n.statsShareQuoteRefresh),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 实时海报预览（离屏截图目标）
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: RepaintBoundary(
                      key: _posterKey,
                      child: _StatsSharePosterCard(
                        view: view,
                        visibleWorks: visibleWorks,
                        themeStyle: _themeStyle,
                        backgroundProvider:
                            _bgMode == _PosterBackgroundMode.gradient
                            ? null
                            : _resolvedBgProvider,
                        coverProviders: _resolvedCoverProviders,
                        quoteText:
                            _hitokoto?.text ?? l10n.statsShareQuoteFallback,
                        quoteFrom: _hitokoto?.from,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                // 风格选择
                Text(
                  l10n.statsShareThemeSection,
                  style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.xs),
                SegmentedButton<_PosterThemeStyle>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: _PosterThemeStyle.monet,
                      label: Text(l10n.statsShareThemeMonet),
                    ),
                    ButtonSegment(
                      value: _PosterThemeStyle.midnight,
                      label: Text(l10n.statsShareThemeMidnight),
                    ),
                    ButtonSegment(
                      value: _PosterThemeStyle.paper,
                      label: Text(l10n.statsShareThemePaper),
                    ),
                  ],
                  selected: {_themeStyle},
                  onSelectionChanged: (sel) =>
                      setState(() => _themeStyle = sel.single),
                ),
                const SizedBox(height: AppSpacing.md),
                // 背景选择
                Text(
                  l10n.statsShareBgSection,
                  style: tt.labelLarge?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpacing.xs),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    ChoiceChip(
                      label: Text(l10n.statsShareBgGradient),
                      selected: _bgMode == _PosterBackgroundMode.gradient,
                      onSelected: (_) {
                        setState(
                          () => _bgMode = _PosterBackgroundMode.gradient,
                        );
                        unawaited(_preloadPosterImages());
                      },
                    ),
                    ChoiceChip(
                      label: Text(l10n.statsShareBgTopCover),
                      selected: _bgMode == _PosterBackgroundMode.topCover,
                      onSelected: _hideWorks || visibleWorks.isEmpty
                          ? null
                          : (_) {
                              setState(
                                () => _bgMode = _PosterBackgroundMode.topCover,
                              );
                              unawaited(_preloadPosterImages());
                            },
                    ),
                    if (hasFavBg)
                      ChoiceChip(
                        label: Text(l10n.statsShareBgFavorite),
                        selected:
                            _bgMode == _PosterBackgroundMode.favoriteImage,
                        onSelected: (_) {
                          setState(
                            () => _bgMode = _PosterBackgroundMode.favoriteImage,
                          );
                          unawaited(_preloadPosterImages());
                        },
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                // 导出前隐私脱敏确认区
                SettingsSection(
                  icon: Icons.verified_user_outlined,
                  title: l10n.statsSharePrivacySection,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('stats-share-exclude-pica'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(l10n.statsShareExcludePica),
                        value: widget.forceHidePica || _excludePica,
                        onChanged: widget.forceHidePica
                            ? null
                            : (v) {
                                setState(() => _excludePica = v);
                                unawaited(_preloadPosterImages());
                              },
                      ),
                      SwitchListTile(
                        key: const ValueKey('stats-share-hide-works'),
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(l10n.statsShareHideWorks),
                        value: _hideWorks,
                        onChanged: (v) {
                          setState(() {
                            _hideWorks = v;
                            if (v &&
                                _bgMode == _PosterBackgroundMode.topCover) {
                              _bgMode = _PosterBackgroundMode.gradient;
                            }
                          });
                          unawaited(_preloadPosterImages());
                        },
                      ),
                      if (!_hideWorks && candidateWorks.isNotEmpty) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          l10n.statsSharePickWorksHint,
                          style: AppTypography.meta(
                            tt,
                          )?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Wrap(
                          spacing: AppSpacing.xs,
                          runSpacing: AppSpacing.xs,
                          children: [
                            for (final w in candidateWorks)
                              FilterChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  w.name.isNotEmpty ? w.name : w.pathWord,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                selected: _excludedWorkPathWords.contains(
                                  w.pathWord,
                                ),
                                onSelected: (excluded) {
                                  setState(() {
                                    if (excluded) {
                                      _excludedWorkPathWords.add(w.pathWord);
                                    } else {
                                      _excludedWorkPathWords.remove(w.pathWord);
                                    }
                                  });
                                  unawaited(_preloadPosterImages());
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                // 一键复制脱敏阅读档案 Prompt
                OutlinedButton.icon(
                  key: const ValueKey('stats-share-copy-prompt'),
                  onPressed: () => _copyPrompt(view),
                  icon: const Icon(
                    Icons.auto_awesome_outlined,
                    size: AppIconSize.lg,
                  ),
                  label: Text(l10n.statsShareCopyPrompt),
                ),
              ],
            ),
          ),
        ),
        // 底部保存 / 分享动作栏
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _exporting ? null : _savePoster,
                  icon: const Icon(Icons.save_alt_rounded),
                  label: Text(l10n.statsShareSaveImage),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Builder(
                  builder: (btnCtx) => FilledButton.icon(
                    onPressed: _exporting ? null : () => _sharePoster(btnCtx),
                    icon: const Icon(Icons.share_rounded),
                    label: Text(l10n.statsShareSystemShare),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatsSharePosterCard extends StatelessWidget {
  final StatsViewData view;
  final List<TopWorkStat> visibleWorks;
  final _PosterThemeStyle themeStyle;
  final ImageProvider? backgroundProvider;
  final Map<String, ImageProvider> coverProviders;
  final String quoteText;
  final String? quoteFrom;

  const _StatsSharePosterCard({
    required this.view,
    required this.visibleWorks,
    required this.themeStyle,
    required this.backgroundProvider,
    required this.coverProviders,
    required this.quoteText,
    required this.quoteFrom,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    final palette = _resolvePalette(cs);
    final rangeLabel = switch (view.range) {
      StatsRange.days7 => l10n.statsRangeDays7,
      StatsRange.days30 => l10n.statsRangeDays30,
      StatsRange.year => l10n.statsRangeYear,
      StatsRange.all => l10n.statsRangeAll,
    };
    final topTags = view.topTagsByDuration.isNotEmpty
        ? view.topTagsByDuration.take(5).toList(growable: false)
        : view.topTagsByCount.take(5).toList(growable: false);

    return ClipRRect(
      borderRadius: AppRadius.lgR,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [palette.bgStart, palette.bgEnd],
          ),
        ),
        child: Stack(
          children: [
            if (backgroundProvider case final bg?)
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Opacity(
                    opacity: 0.22,
                    child: Image(
                      image: bg,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: palette.chipBg,
                          borderRadius: AppRadius.fullR,
                        ),
                        child: Text(
                          rangeLabel,
                          style: AppTypography.meta(tt)?.copyWith(
                            color: palette.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        _statsFormatDate(view.computedAt),
                        style: AppTypography.meta(tt)?.copyWith(
                          color: palette.subText,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    view.persona.title,
                    style: tt.headlineSmall?.copyWith(
                      color: palette.text,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    view.persona.scheduleBadge,
                    style: AppTypography.meta(
                      tt,
                    )?.copyWith(color: palette.accent),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  // 核心指标面板
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: palette.panelBg,
                      borderRadius: AppRadius.mdR,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.statsReadingDuration,
                                style: AppTypography.meta(
                                  tt,
                                )?.copyWith(color: palette.subText),
                              ),
                              const SizedBox(height: 2),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  _statsFormatDuration(
                                    l10n,
                                    view.totalDurationSeconds,
                                  ),
                                  style: tt.headlineMedium?.copyWith(
                                    color: palette.text,
                                    fontWeight: FontWeight.bold,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              l10n.statsStreakLabel(view.currentStreakDays),
                              style: tt.titleSmall?.copyWith(
                                color: palette.accent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              l10n.statsActiveDays(view.activeDaysCount),
                              style: AppTypography.meta(
                                tt,
                              )?.copyWith(color: palette.subText),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  // 迷你 13 周热力图
                  HeatmapGrid(
                    dailyCounts: view.heatmapDurationDaily,
                    thresholds: const [600, 1800, 3600],
                    weeks: 13,
                    cellSize: 10,
                    cellGap: 2.5,
                    activeColor: palette.accent,
                    emptyColor: palette.panelBg,
                    showTooltipOnTap: false,
                    expandToFit: true,
                  ),
                  if (topTags.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: AppSpacing.xs,
                      children: [
                        for (final t in topTags)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: palette.chipBg,
                              borderRadius: AppRadius.fullR,
                            ),
                            child: Text(
                              '#${t.name}',
                              style: AppTypography.meta(
                                tt,
                              )?.copyWith(color: palette.text),
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (visibleWorks.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        for (var i = 0; i < visibleWorks.length; i++) ...[
                          if (i > 0) const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Column(
                              children: [
                                AspectRatio(
                                  aspectRatio: 0.72,
                                  child: OfflineCoverThumbnail(
                                    preResolvedProvider:
                                        coverProviders[visibleWorks[i]
                                            .pathWord],
                                    disableFade: true,
                                    borderRadius: AppRadius.smR,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs),
                                Text(
                                  visibleWorks[i].name.isNotEmpty
                                      ? visibleWorks[i].name
                                      : visibleWorks[i].pathWord,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: AppTypography.meta(
                                    tt,
                                  )?.copyWith(color: palette.text),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: palette.panelBg,
                      borderRadius: AppRadius.mdR,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '「$quoteText」',
                          style: tt.bodySmall?.copyWith(color: palette.text),
                        ),
                        if (quoteFrom != null && quoteFrom!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              '—— $quoteFrom',
                              style: AppTypography.meta(
                                tt,
                              )?.copyWith(color: palette.subText),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Icon(
                        Icons.auto_stories_rounded,
                        size: AppIconSize.sm,
                        color: palette.accent,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        l10n.statsSharePosterWatermark,
                        style: AppTypography.meta(
                          tt,
                        )?.copyWith(color: palette.subText),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  ({
    Color bgStart,
    Color bgEnd,
    Color panelBg,
    Color chipBg,
    Color text,
    Color subText,
    Color accent,
  })
  _resolvePalette(ColorScheme cs) => switch (themeStyle) {
    _PosterThemeStyle.monet => (
      bgStart: cs.primaryContainer.withValues(alpha: 0.72),
      bgEnd: cs.surfaceBright,
      panelBg: cs.surfaceBright.withValues(alpha: 0.72),
      chipBg: cs.primary.withValues(alpha: 0.14),
      text: cs.onSurface,
      subText: cs.onSurfaceVariant,
      accent: cs.primary,
    ),
    _PosterThemeStyle.midnight => (
      bgStart: const Color(0xFF141824),
      bgEnd: const Color(0xFF232030),
      panelBg: const Color(0xFFFFFFFF).withValues(alpha: 0.08),
      chipBg: const Color(0xFFE7C17A).withValues(alpha: 0.18),
      text: const Color(0xFFF6F1E7),
      subText: const Color(0xFFC2BCCB),
      accent: const Color(0xFFE7C17A),
    ),
    _PosterThemeStyle.paper => (
      bgStart: const Color(0xFFFBF6EC),
      bgEnd: const Color(0xFFF3E8D6),
      panelBg: const Color(0xFFFFFFFF).withValues(alpha: 0.72),
      chipBg: const Color(0xFF8C5A3C).withValues(alpha: 0.12),
      text: const Color(0xFF2B2118),
      subText: const Color(0xFF6B5B4E),
      accent: const Color(0xFF8C5A3C),
    ),
  };
}
