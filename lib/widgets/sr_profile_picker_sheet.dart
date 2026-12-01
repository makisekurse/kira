import 'package:flutter/material.dart';

import '../models/sr_profile.dart';
import '../models/user_manager.dart';
import '../pages/reader/reader_sr_model_manager.dart';
import '../pages/reader/reader_sr_model_sheet.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import 'app_sheet.dart';

class SrProfilePickerResult {
  final SrProfile profile;
  final bool onlyLowRes;

  const SrProfilePickerResult({
    required this.profile,
    required this.onlyLowRes,
  });
}

/// 供漫画详情页与本地漫画页选择批量离线超分方案（L2 离线 2× 或已安装的 L3 AI 2×）的底部弹层。
Future<SrProfilePickerResult?> showSrProfilePickerSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  String confirmLabel = '加入超分队列',
}) {
  return showModalBottomSheet<SrProfilePickerResult>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => _SrProfilePickerSheet(
      title: title,
      subtitle: subtitle,
      confirmLabel: confirmLabel,
    ),
  );
}

class _SrProfilePickerSheet extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String confirmLabel;

  const _SrProfilePickerSheet({
    required this.title,
    this.subtitle,
    required this.confirmLabel,
  });

  @override
  State<_SrProfilePickerSheet> createState() => _SrProfilePickerSheetState();
}

class _SrProfilePickerSheetState extends State<_SrProfilePickerSheet> {
  final _reader = UserManager().reader;
  List<SrProfile> _profiles = const [];
  SrProfile? _selected;
  late bool _onlyLowRes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _onlyLowRes = _reader.srOnlyLowRes;
    _loadProfiles();
  }

  Future<void> _loadProfiles() async {
    final installed = await ReaderSrModelManager.instance.listInstalledModels();
    InstalledSrModel? activeAi;
    if (_reader.aiSrModelId.isNotEmpty) {
      for (final m in installed) {
        if (m.spec.id == _reader.aiSrModelId) {
          activeAi = m;
          break;
        }
      }
    }
    final active = SrProfile.fromReaderSettings(
      _reader,
      installedAiModel: activeAi,
    );
    final profiles = SrProfile.availableBatchProfiles(
      installedModels: installed,
      currentActive: active,
    );
    if (!mounted) return;
    setState(() {
      _profiles = profiles;
      _selected = active ?? (profiles.isNotEmpty ? profiles.first : null);
      _loading = false;
    });
  }

  Future<void> _manageModels() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ReaderSrModelSheet(
        activeModelId: _reader.aiSrModelId,
        manager: ReaderSrModelManager.instance,
        onModelSelected: (id) async {
          await _reader.setAiSrModelId(id);
          await _reader.setAiSrEnabled(true);
        },
        onModelDeleted: (id) async {
          if (_reader.aiSrModelId == id) {
            await _reader.setAiSrEnabled(false);
            await _reader.setAiSrModelId('');
          }
        },
      ),
    );
    await _loadProfiles();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return AppSheet(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg + MediaQuery.paddingOf(context).bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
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
                        widget.title,
                        style: tt.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (widget.subtitle != null &&
                          widget.subtitle!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            widget.subtitle!,
                            style: tt.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _manageModels,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('管理 AI 模型'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final profile in _profiles) ...[
                        Material(
                          color: _selected?.id == profile.id
                              ? cs.secondaryContainer
                              : cs.surfaceContainer,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => setState(() => _selected = profile),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.md,
                                vertical: AppSpacing.sm,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    profile.isAiNcnn
                                        ? Icons.auto_awesome_rounded
                                        : Icons.bolt_rounded,
                                    size: 20,
                                    color: _selected?.id == profile.id
                                        ? cs.onSecondaryContainer
                                        : cs.primary,
                                  ),
                                  const SizedBox(width: AppSpacing.md),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          profile.displayName,
                                          style: tt.bodyMedium?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: _selected?.id == profile.id
                                                ? cs.onSecondaryContainer
                                                : cs.onSurface,
                                          ),
                                        ),
                                        Text(
                                          profile.isAiNcnn
                                              ? 'ncnn AI 深度精修 · 细节还原最佳'
                                              : '内置 Vulkan 快速超分 · 速度更快',
                                          style: tt.bodySmall?.copyWith(
                                            color: _selected?.id == profile.id
                                                ? cs.onSecondaryContainer
                                                      .withValues(alpha: 0.8)
                                                : cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (_selected?.id == profile.id)
                                    Icon(
                                      Icons.check_circle_rounded,
                                      color: cs.primary,
                                      size: 20,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                      ],
                      const SizedBox(height: AppSpacing.xs),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('仅对低清图启用 2× 超分'),
                        subtitle: const Text('短边 ≥ 1200px 的高清原图将自动跳过，节省电量与空间'),
                        value: _onlyLowRes,
                        onChanged: (v) => setState(() => _onlyLowRes = v),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: _selected == null
                        ? null
                        : () => Navigator.pop(
                            context,
                            SrProfilePickerResult(
                              profile: _selected!,
                              onlyLowRes: _onlyLowRes,
                            ),
                          ),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: Text(widget.confirmLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
