import '../pages/reader/reader_restore_engine.dart';
import '../pages/reader/reader_sr_model_manager.dart';
import '../pages/reader/reader_sr_models.dart';
import 'reader_settings.dart';

/// 超分/画质增强方案类型。
enum SrProfileKind {
  /// L3 ncnn AI 2× 模型（需已下载或导入）。
  ncnnAi2x('ncnn_ai_2x'),

  /// L2 内置离线 Vulkan 2× 快速超分（ArtCNN / Anime4K 2×）。
  vkOffline2x('vk_offline_2x'),

  /// L2 内置离线 Vulkan 1× 同尺寸画质修复（Anime4K Restore / Soft）。
  vkOffline1x('vk_offline_1x');

  final String storageValue;
  const SrProfileKind(this.storageValue);

  static SrProfileKind fromStorage(String? value) => switch (value) {
    'ncnn_ai_2x' => SrProfileKind.ncnnAi2x,
    'vk_offline_2x' => SrProfileKind.vkOffline2x,
    _ => SrProfileKind.vkOffline1x,
  };
}

/// 唯一标识一组超分/画质增强配置，用作持久化 WebP 缓存目录与全局队列配置。
class SrProfile {
  final String id;
  final SrProfileKind kind;
  final int scale;
  final String shortLabel;
  final String displayName;
  final ReaderRestoreSelection? restoreSelection;
  final String? aiModelId;

  const SrProfile({
    required this.id,
    required this.kind,
    required this.scale,
    required this.shortLabel,
    required this.displayName,
    this.restoreSelection,
    this.aiModelId,
  });

  bool get isUpscale2x => scale >= 2;
  bool get isAiNcnn => kind == SrProfileKind.ncnnAi2x;

  factory SrProfile.fromAiModel(ReaderSrModelSpec spec) => SrProfile(
    id: 'ncnn_${spec.id}',
    kind: SrProfileKind.ncnnAi2x,
    scale: spec.scale,
    shortLabel: spec.name,
    displayName: 'AI ${spec.scale}× · ${spec.name}',
    aiModelId: spec.id,
  );

  factory SrProfile.fromFastUpscale(ReaderFastUpscaleMode mode) {
    final label = fastUpscaleLabel(mode);
    return SrProfile(
      id: 'vk_${mode.storageValue}',
      kind: SrProfileKind.vkOffline2x,
      scale: 2,
      shortLabel: label,
      displayName: '离线 2× · $label',
      restoreSelection: ReaderRestoreSelection(
        mode: ReaderRestoreMode.off,
        level: ReaderRestoreLevel.m,
        fastUpscaleMode: mode,
      ),
    );
  }

  factory SrProfile.fromRestore1x(
    ReaderRestoreMode mode,
    ReaderRestoreLevel level,
  ) {
    final modeLabel = mode == ReaderRestoreMode.soft ? '柔和修复' : '标准修复';
    return SrProfile(
      id: 'vk_x1_${mode.name}_${level.name}',
      kind: SrProfileKind.vkOffline1x,
      scale: 1,
      shortLabel: '$modeLabel ${level.label}',
      displayName: '1× $modeLabel · ${level.label}',
      restoreSelection: ReaderRestoreSelection(mode: mode, level: level),
    );
  }

  /// 根据当前阅读设置与已安装 AI 模型解析生效的增强方案；未开启增强时返回 `null`。
  static SrProfile? fromReaderSettings(
    ReaderSettings reader, {
    InstalledSrModel? installedAiModel,
  }) {
    if (reader.aiSrEnabled && installedAiModel != null) {
      return SrProfile.fromAiModel(installedAiModel.spec);
    }
    if (reader.fastUpscaleMode != ReaderFastUpscaleMode.off) {
      return SrProfile.fromFastUpscale(reader.fastUpscaleMode);
    }
    if (reader.restoreMode != ReaderRestoreMode.off) {
      return SrProfile.fromRestore1x(
        reader.restoreMode,
        reader.activeRestoreLevel,
      );
    }
    return null;
  }

  /// 供「下载并超分 / 批量离线超分」弹窗展示的可用 2× 方案列表（以及当前选中的 1× 方案）。
  static List<SrProfile> availableBatchProfiles({
    required List<InstalledSrModel> installedModels,
    SrProfile? currentActive,
  }) {
    final list = <SrProfile>[
      for (final model in installedModels) SrProfile.fromAiModel(model.spec),
      SrProfile.fromFastUpscale(ReaderFastUpscaleMode.artcnnDn),
      SrProfile.fromFastUpscale(ReaderFastUpscaleMode.artcnn),
      SrProfile.fromFastUpscale(ReaderFastUpscaleMode.anime4kM),
      SrProfile.fromFastUpscale(ReaderFastUpscaleMode.anime4kL),
    ];
    if (currentActive != null && !list.any((p) => p.id == currentActive.id)) {
      list.insert(0, currentActive);
    }
    return list;
  }

  static String fastUpscaleLabel(ReaderFastUpscaleMode mode) => switch (mode) {
    ReaderFastUpscaleMode.artcnnDn => 'ArtCNN 去噪 2×',
    ReaderFastUpscaleMode.artcnn => 'ArtCNN 2×',
    ReaderFastUpscaleMode.anime4kM => 'Anime4K 2× M',
    ReaderFastUpscaleMode.anime4kL => 'Anime4K 2× L',
    ReaderFastUpscaleMode.off => '关闭',
  };

  /// 根据磁盘目录中的 `profileId` 推导人类可读名称（即使原自定义模型已删除也能友好展示）。
  static String labelForProfileId(String profileId) {
    if (profileId.startsWith('ncnn_')) {
      final modelId = profileId.substring('ncnn_'.length);
      final builtIn = findBuiltInSrModel(modelId);
      if (builtIn != null) return 'AI ${builtIn.scale}× · ${builtIn.name}';
      return 'AI 模型 · $modelId';
    }
    if (profileId.startsWith('vk_x1_')) {
      final parts = profileId.split('_');
      if (parts.length >= 4) {
        final mode = ReaderRestoreMode.fromStorage(parts[2]);
        final level = ReaderRestoreLevel.fromStorage(parts[3].toUpperCase());
        return SrProfile.fromRestore1x(mode, level).displayName;
      }
    }
    if (profileId.startsWith('vk_')) {
      final raw = profileId.substring('vk_'.length);
      final mode = ReaderFastUpscaleMode.fromStorage(raw);
      if (mode != ReaderFastUpscaleMode.off) {
        return SrProfile.fromFastUpscale(mode).displayName;
      }
    }
    return profileId;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'kind': kind.storageValue,
    'scale': scale,
    'shortLabel': shortLabel,
    'displayName': displayName,
    if (aiModelId != null) 'aiModelId': aiModelId,
    if (restoreSelection != null) ...<String, dynamic>{
      'restoreMode': restoreSelection!.mode.storageValue,
      'restoreLevel': restoreSelection!.level.label,
      'fastUpscaleMode': restoreSelection!.fastUpscaleMode.storageValue,
    },
  };

  static SrProfile? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final id = (json['id'] as String? ?? '').trim();
    if (id.isEmpty) return null;
    final kind = SrProfileKind.fromStorage(json['kind'] as String?);
    final scale = ((json['scale'] as num?)?.toInt() ?? 2).clamp(1, 4);
    final shortLabel = (json['shortLabel'] as String? ?? id).trim();
    final displayName = (json['displayName'] as String? ?? shortLabel).trim();
    final aiModelId = (json['aiModelId'] as String?)?.trim();
    ReaderRestoreSelection? selection;
    if (kind != SrProfileKind.ncnnAi2x) {
      selection = ReaderRestoreSelection(
        mode: ReaderRestoreMode.fromStorage(json['restoreMode'] as String?),
        level: ReaderRestoreLevel.fromStorage(json['restoreLevel'] as String?),
        fastUpscaleMode: ReaderFastUpscaleMode.fromStorage(
          json['fastUpscaleMode'] as String?,
        ),
      );
    }
    return SrProfile(
      id: id,
      kind: kind,
      scale: scale,
      shortLabel: shortLabel,
      displayName: displayName,
      restoreSelection: selection,
      aiModelId: aiModelId,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SrProfile &&
      other.id == id &&
      other.kind == kind &&
      other.scale == scale &&
      other.aiModelId == aiModelId &&
      other.restoreSelection == restoreSelection;

  @override
  int get hashCode => Object.hash(id, kind, scale, aiModelId, restoreSelection);
}
