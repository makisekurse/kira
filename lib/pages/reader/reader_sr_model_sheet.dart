import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../utils/app_logger.dart';
import '../../utils/network_error.dart';
import '../../utils/toast.dart';
import '../../widgets/app_sheet.dart';
import 'reader_sr_model_manager.dart';
import 'reader_sr_models.dart';

/// AI 超分（ncnn）模型下载、切换、删除与自定义本地导入管理面板。
class ReaderSrModelSheet extends StatefulWidget {
  final String activeModelId;
  final ReaderSrModelManager? manager;
  final Future<void> Function(String modelId) onModelSelected;
  final Future<void> Function(String deletedModelId) onModelDeleted;

  const ReaderSrModelSheet({
    super.key,
    required this.activeModelId,
    this.manager,
    required this.onModelSelected,
    required this.onModelDeleted,
  });

  @override
  State<ReaderSrModelSheet> createState() => _ReaderSrModelSheetState();
}

class _ReaderSrModelSheetState extends State<ReaderSrModelSheet> {
  ReaderSrModelManager get _manager =>
      widget.manager ?? ReaderSrModelManager.instance;

  List<ReaderSrModelSpec> _allModels = kBuiltInSrModels;
  final Map<String, InstalledSrModel> _installed = {};
  final Map<String, double> _downloadProgress = {};
  final Map<String, CancelToken> _cancelTokens = {};
  late String _selectedId;
  bool _loading = true;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.activeModelId;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    for (final token in _cancelTokens.values) {
      if (!token.isCancelled) token.cancel('sheet_disposed');
    }
    _cancelTokens.clear();
    super.dispose();
  }

  Future<void> _refresh() async {
    final all = await _manager.listAllModels();
    final installedList = await _manager.listInstalledModels();
    if (!mounted) return;
    setState(() {
      _allModels = all;
      _installed
        ..clear()
        ..addEntries(installedList.map((m) => MapEntry(m.spec.id, m)));
      _loading = false;
    });
  }

  Future<void> _startDownload(ReaderSrModelSpec spec) async {
    if (_cancelTokens.containsKey(spec.id)) return;
    final token = CancelToken();
    setState(() {
      _cancelTokens[spec.id] = token;
      _downloadProgress[spec.id] = 0.01;
    });
    final l10n = AppLocalizations.of(context)!;
    try {
      final installed = await _manager.downloadModel(
        spec,
        cancelToken: token,
        onProgress: (p) {
          if (!mounted) return;
          setState(() => _downloadProgress[spec.id] = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _installed[spec.id] = installed;
        _selectedId = spec.id;
      });
      await widget.onModelSelected(spec.id);
      if (mounted) {
        showToast(context, l10n.readerSrModelDownloadedToast(spec.name));
      }
    } on DioException catch (e) {
      if (e.type != DioExceptionType.cancel && mounted) {
        showToast(
          context,
          l10n.readerSrModelDownloadFailedToast(
            NetworkError.message(e, l10n: l10n),
          ),
          isError: true,
        );
      }
    } catch (e, st) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: st,
          source: 'reader.sr_model.download',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.readerSrModelDownloadFailedToast('$e'),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _cancelTokens.remove(spec.id);
          _downloadProgress.remove(spec.id);
        });
      }
    }
  }

  void _cancelDownload(String modelId) {
    final token = _cancelTokens.remove(modelId);
    token?.cancel('user_cancelled');
    setState(() => _downloadProgress.remove(modelId));
  }

  Future<void> _selectModel(String modelId) async {
    setState(() => _selectedId = modelId);
    await widget.onModelSelected(modelId);
  }

  Future<void> _deleteModel(ReaderSrModelSpec spec) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.readerSrModelDelete),
        content: Text(l10n.readerSrModelDeleteConfirm(spec.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancelButton),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.deleteButton),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _manager.deleteModel(spec.id);
    await widget.onModelDeleted(spec.id);
    if (_selectedId == spec.id) {
      _selectedId = '';
    }
    await _refresh();
  }

  Future<void> _importCustomModel() async {
    if (_importing) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _importing = true);
    try {
      final paramPick = await FilePicker.pickFile(
        dialogTitle: l10n.readerSrModelImportPickParam,
      );
      final paramPath = paramPick?.path;
      if (!mounted || paramPath == null || paramPath.isEmpty) return;

      final binPick = await FilePicker.pickFile(
        dialogTitle: l10n.readerSrModelImportPickBin,
      );
      final binPath = binPick?.path;
      if (!mounted || binPath == null || binPath.isEmpty) return;

      final installed = await _manager.importCustomModel(
        displayName: '',
        paramFile: File(paramPath),
        binFile: File(binPath),
      );
      if (!mounted) return;
      _selectedId = installed.spec.id;
      await widget.onModelSelected(installed.spec.id);
      await _refresh();
      if (mounted) {
        showToast(
          context,
          l10n.readerSrModelImportedToast(installed.spec.name),
        );
      }
    } catch (e, st) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: st,
          source: 'reader.sr_model.import',
        ),
      );
      if (mounted) {
        showToast(
          context,
          l10n.readerSrModelImportFailedToast('$e'),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  String _formatMb(int bytes) {
    if (bytes <= 0) return '--';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return AppSheet(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.readerSrModelsSheetTitle,
                        style: tt.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.readerSrModelsSheetDesc,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Flexible(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: _allModels.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.sm),
                      itemBuilder: (context, index) {
                        final spec = _allModels[index];
                        final installed = _installed[spec.id];
                        final progress = _downloadProgress[spec.id];
                        final isDownloading = progress != null;
                        final isSelected =
                            installed != null && _selectedId == spec.id;
                        final sizeBytes =
                            installed?.sizeBytes ?? spec.totalBytes;

                        return Container(
                          key: ValueKey('sr-model-card-${spec.id}'),
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? cs.primaryContainer.withValues(alpha: 0.45)
                                : cs.surfaceContainer,
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            border: isSelected
                                ? Border.all(color: cs.primary, width: 1.2)
                                : null,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          spec.name,
                                          style: tt.titleSmall?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (spec.description.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            spec.description,
                                            style: tt.bodySmall?.copyWith(
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 4),
                                        Text(
                                          '${_formatMb(sizeBytes)} · ${spec.license}',
                                          style: tt.labelSmall?.copyWith(
                                            color: cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  if (isDownloading)
                                    TextButton(
                                      onPressed: () => _cancelDownload(spec.id),
                                      child: Text(l10n.readerSrModelCancel),
                                    )
                                  else if (installed == null)
                                    FilledButton.tonal(
                                      key: ValueKey(
                                        'sr-model-download-${spec.id}',
                                      ),
                                      onPressed: () => _startDownload(spec),
                                      child: Text(l10n.readerSrModelDownload),
                                    )
                                  else
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (isSelected)
                                          FilledButton(
                                            key: ValueKey(
                                              'sr-model-active-${spec.id}',
                                            ),
                                            onPressed: null,
                                            child: Text(
                                              l10n.readerSrModelInUse,
                                            ),
                                          )
                                        else
                                          FilledButton.tonal(
                                            key: ValueKey(
                                              'sr-model-use-${spec.id}',
                                            ),
                                            onPressed: () =>
                                                _selectModel(spec.id),
                                            child: Text(l10n.readerSrModelUse),
                                          ),
                                        IconButton(
                                          key: ValueKey(
                                            'sr-model-delete-${spec.id}',
                                          ),
                                          tooltip: l10n.readerSrModelDelete,
                                          onPressed: () => _deleteModel(spec),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 20,
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                              if (isDownloading) ...[
                                const SizedBox(height: AppSpacing.sm),
                                LinearProgressIndicator(value: progress),
                                const SizedBox(height: 4),
                                Text(
                                  l10n.readerSrModelDownloading(
                                    (progress * 100).round().clamp(0, 100),
                                  ),
                                  style: tt.labelSmall?.copyWith(
                                    color: cs.primary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton.icon(
              key: const ValueKey('sr-model-import-btn'),
              onPressed: _importing ? null : _importCustomModel,
              icon: const Icon(Icons.upload_file_outlined),
              label: Text(l10n.readerSrModelImportCustom),
            ),
          ],
        ),
      ),
    );
  }
}
