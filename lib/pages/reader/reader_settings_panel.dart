part of '../reader_page.dart';

class _ReaderSettingsPanel extends StatefulWidget {
  final VoidCallback onChanged;
  final VoidCallback onAutoScrollVisibilityChanged;
  final VoidCallback onOpenQualityPanel;
  final bool isPicaComic;
  final VoidCallback? onPicaQualityChanged;
  final bool statsIncognito;
  final ValueChanged<bool>? onStatsIncognitoChanged;
  const _ReaderSettingsPanel({
    required this.onChanged,
    required this.onAutoScrollVisibilityChanged,
    required this.onOpenQualityPanel,
    this.isPicaComic = false,
    this.onPicaQualityChanged,
    this.statsIncognito = false,
    this.onStatsIncognitoChanged,
  });

  @override
  State<_ReaderSettingsPanel> createState() => _ReaderSettingsPanelState();
}

class _ReaderSettingsPanelState extends State<_ReaderSettingsPanel> {
  final _user = UserManager();
  final _pica = PicaSettings();
  bool _isDraggingBrightness = false;
  late bool _statsIncognito = widget.statsIncognito;

  @override
  void didUpdateWidget(covariant _ReaderSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.statsIncognito != widget.statsIncognito) {
      _statsIncognito = widget.statsIncognito;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AnimatedOpacity(
      duration: adaptiveDuration(context, const Duration(milliseconds: 200)),
      opacity: _isDraggingBrightness ? 0 : 1.0,
      child: AppSheet(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: SingleChildScrollView(
          child: ComicReaderSettingsBody(
            inReader: true,
            onChanged: widget.onChanged,
            onAutoScrollVisibilityChanged: widget.onAutoScrollVisibilityChanged,
            onDraggingBrightnessChanged: (dragging) =>
                setState(() => _isDraggingBrightness = dragging),
            qualitySection: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isPicaComic) ...[
                  SettingsSection(
                    icon: Icons.hd_outlined,
                    title: l10n.picaQualitySectionTitle,
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<PicaImageQuality>(
                        showSelectedIcon: false,
                        segments: [
                          for (final q in PicaImageQuality.values)
                            ButtonSegment<PicaImageQuality>(
                              value: q,
                              label: Text(picaQualityLabel(l10n, q)),
                            ),
                        ],
                        selected: {_pica.imageQuality},
                        onSelectionChanged: (values) {
                          final next = values.first;
                          if (next == _pica.imageQuality) return;
                          unawaited(_pica.setImageQuality(next));
                          setState(() {});
                          widget.onPicaQualityChanged?.call();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                SettingsSection(
                  key: const ValueKey('reader-quality-card'),
                  child: ListTile(
                    key: const ValueKey('reader-quality-entry-tile'),
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.auto_fix_high_outlined),
                    title: Text(l10n.readerQualitySection),
                    subtitle: Text(_qualitySummaryText(l10n)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(context).pop();
                      widget.onOpenQualityPanel();
                    },
                  ),
                ),
                if (ReadingStats.isEnabled &&
                    widget.onStatsIncognitoChanged != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  SettingsSection(
                    key: const ValueKey('reader-stats-incognito-card'),
                    child: SwitchListTile.adaptive(
                      key: const ValueKey('reader-stats-incognito-switch'),
                      contentPadding: EdgeInsets.zero,
                      secondary: const Icon(Icons.visibility_off_outlined),
                      title: Text(l10n.statsIncognitoTitle),
                      subtitle: Text(l10n.statsIncognitoSubtitle),
                      value: _statsIncognito,
                      onChanged: (value) {
                        setState(() => _statsIncognito = value);
                        widget.onStatsIncognitoChanged!(value);
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _qualitySummaryText(AppLocalizations l10n) {
    final reader = _user.reader;
    if (reader.aiSrEnabled && reader.aiSrModelId.isNotEmpty) {
      final modelName =
          findBuiltInSrModel(reader.aiSrModelId)?.name ?? reader.aiSrModelId;
      return '${l10n.readerAiSrTitle} · $modelName';
    }
    if (reader.fastUpscaleMode != ReaderFastUpscaleMode.off) {
      final modelLabel = switch (reader.fastUpscaleMode) {
        ReaderFastUpscaleMode.artcnnDn => l10n.readerFastUpscaleArtcnnDn,
        ReaderFastUpscaleMode.artcnn => l10n.readerFastUpscaleArtcnn,
        ReaderFastUpscaleMode.anime4kM => l10n.readerFastUpscaleAnime4kM,
        ReaderFastUpscaleMode.anime4kL => l10n.readerFastUpscaleAnime4kL,
        ReaderFastUpscaleMode.off => '',
      };
      return '${l10n.readerOfflineScale2x} · $modelLabel';
    }
    if (reader.restoreMode != ReaderRestoreMode.off) {
      final modeLabel = reader.restoreMode == ReaderRestoreMode.soft
          ? l10n.readerRestoreModeSoft
          : l10n.readerRestoreModeRestore;
      return l10n.readerQualitySummaryRestore(
        modeLabel,
        reader.activeRestoreLevel.label,
      );
    }
    if (reader.sharpness > 0) {
      return l10n.readerQualitySummarySharpness(
        (reader.sharpness * 100).round(),
      );
    }
    return '${l10n.readerQualitySummaryOff} · ${l10n.readerQualityLiveAdjustHint}';
  }
}
