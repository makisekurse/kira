part of '../reader_page.dart';

class _ReaderSettingsPanel extends StatefulWidget {
  final VoidCallback onChanged;
  final VoidCallback onAutoScrollVisibilityChanged;
  final VoidCallback onOpenQualityPanel;
  const _ReaderSettingsPanel({
    required this.onChanged,
    required this.onAutoScrollVisibilityChanged,
    required this.onOpenQualityPanel,
  });

  @override
  State<_ReaderSettingsPanel> createState() => _ReaderSettingsPanelState();
}

class _ReaderSettingsPanelState extends State<_ReaderSettingsPanel> {
  final _user = UserManager();
  bool _isDraggingBrightness = false;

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
            qualitySection: SettingsSection(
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
