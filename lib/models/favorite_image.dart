import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../utils/json_helpers.dart';

/// 收藏图片的来源域。
enum FavoriteImageSourceKind {
  comic,
  novel;

  static FavoriteImageSourceKind fromWire(String raw) {
    return raw == 'novel'
        ? FavoriteImageSourceKind.novel
        : FavoriteImageSourceKind.comic;
  }
}

/// 用户自定义的收藏画册（如「神分镜」「彩页壁纸」）。
///
/// 一张收藏图片可同时归属多个画册；删除画册仅解除关联，不删除图片文件。
@immutable
class FavoriteImageAlbum {
  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FavoriteImageAlbum({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
  });

  FavoriteImageAlbum copyWith({String? name, DateTime? updatedAt}) {
    return FavoriteImageAlbum(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory FavoriteImageAlbum.fromJson(Map<String, dynamic> json) {
    final created =
        DateTime.tryParse(jsonString(json, 'createdAt')) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final updated = DateTime.tryParse(jsonString(json, 'updatedAt')) ?? created;
    return FavoriteImageAlbum(
      id: jsonString(json, 'id'),
      name: jsonString(json, 'name'),
      createdAt: created,
      updatedAt: updated,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };
}

/// 收藏单张图片时由阅读器或查看器传入的来源上下文。
@immutable
class FavoriteImageContext {
  final FavoriteImageSourceKind sourceKind;
  final String workPathWord;
  final String workName;
  final String workCover;
  final String group;
  final String chapterOrVolumeId;
  final String chapterOrVolumeName;
  final int pageNumber;
  final int? spreadEndPageNumber;

  /// 跨页拼图的视觉左右顺序标记（如 `'2-1'` 表示左第2页、右第1页；单页或历史记录为空串）。
  final String spreadVisualOrder;
  final String sourceIdentity;
  final bool isEnhanced;
  final String? enhancedLabel;

  const FavoriteImageContext({
    required this.sourceKind,
    required this.workPathWord,
    required this.workName,
    this.workCover = '',
    this.group = '',
    required this.chapterOrVolumeId,
    required this.chapterOrVolumeName,
    required this.pageNumber,
    this.spreadEndPageNumber,
    this.spreadVisualOrder = '',
    this.sourceIdentity = '',
    this.isEnhanced = false,
    this.enhancedLabel,
  });

  bool get isSpreadStitch =>
      spreadEndPageNumber != null && spreadEndPageNumber != pageNumber;

  /// 跨画质（原图 / 超分）共享的逻辑内容标识键，用于同页原图平滑升级为超分版而不留双份副本。
  String get logicalIdentityKey {
    if (sourceKind == FavoriteImageSourceKind.novel) {
      final identity = sourceIdentity.trim().isNotEmpty
          ? sha256
                .convert(utf8.encode(sourceIdentity.trim()))
                .toString()
                .substring(0, 16)
          : '$pageNumber';
      return 'novel:$workPathWord:$chapterOrVolumeId:$identity';
    }
    if (isSpreadStitch) {
      final a = pageNumber;
      final b = spreadEndPageNumber!;
      final first = a <= b ? a : b;
      final second = a <= b ? b : a;
      return 'comic:$chapterOrVolumeId:$first+$second:spread';
    }
    return 'comic:$chapterOrVolumeId:$pageNumber';
  }

  /// 为当前上下文生成稳定的去重键，避免同图反复落盘冗余副本。
  String get sourceKey {
    final quality = isEnhanced ? 'sr' : 'orig';
    return '$logicalIdentityKey:$quality';
  }

  FavoriteImageContext copyWith({
    String? workName,
    String? workCover,
    String? group,
    String? chapterOrVolumeName,
    int? spreadEndPageNumber,
    String? spreadVisualOrder,
    bool? isEnhanced,
    String? enhancedLabel,
    bool clearEnhancedLabel = false,
  }) {
    return FavoriteImageContext(
      sourceKind: sourceKind,
      workPathWord: workPathWord,
      workName: workName ?? this.workName,
      workCover: workCover ?? this.workCover,
      group: group ?? this.group,
      chapterOrVolumeId: chapterOrVolumeId,
      chapterOrVolumeName: chapterOrVolumeName ?? this.chapterOrVolumeName,
      pageNumber: pageNumber,
      spreadEndPageNumber: spreadEndPageNumber ?? this.spreadEndPageNumber,
      spreadVisualOrder: spreadVisualOrder ?? this.spreadVisualOrder,
      sourceIdentity: sourceIdentity,
      isEnhanced: isEnhanced ?? this.isEnhanced,
      enhancedLabel: clearEnhancedLabel
          ? null
          : (enhancedLabel ?? this.enhancedLabel),
    );
  }
}

/// 一条已持久化到本地私有目录的收藏图片记录。
@immutable
class FavoriteImage {
  final String id;
  final FavoriteImageSourceKind sourceKind;
  final String sourceKey;

  /// 相对于 `favorite_images/files/` 的文件名（如 `img_xxx.png`），不存绝对路径。
  final String fileName;
  final int fileSize;
  final int width;
  final int height;
  final bool isEnhanced;
  final String? enhancedLabel;
  final String workPathWord;
  final String workName;
  final String workCover;
  final String group;
  final String chapterOrVolumeId;
  final String chapterOrVolumeName;
  final int pageNumber;
  final int? spreadEndPageNumber;

  /// 跨页拼图的视觉左右顺序标记（如 `'2-1'` 表示左第2页、右第1页；单页或历史记录为空串）。
  final String spreadVisualOrder;
  final List<String> albumIds;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;

  const FavoriteImage({
    required this.id,
    required this.sourceKind,
    required this.sourceKey,
    required this.fileName,
    required this.fileSize,
    required this.width,
    required this.height,
    this.isEnhanced = false,
    this.enhancedLabel,
    required this.workPathWord,
    required this.workName,
    this.workCover = '',
    this.group = '',
    required this.chapterOrVolumeId,
    required this.chapterOrVolumeName,
    required this.pageNumber,
    this.spreadEndPageNumber,
    this.spreadVisualOrder = '',
    this.albumIds = const [],
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isSpreadStitch =>
      spreadEndPageNumber != null && spreadEndPageNumber != pageNumber;

  /// 去除末尾画质后缀（`:orig` / `:sr`）后的逻辑身份键，用于原图与超分图去重合并。
  String get logicalIdentityKey {
    if (sourceKey.endsWith(':sr')) {
      return sourceKey.substring(0, sourceKey.length - 3);
    }
    if (sourceKey.endsWith(':orig')) {
      return sourceKey.substring(0, sourceKey.length - 5);
    }
    if (sourceKind == FavoriteImageSourceKind.comic) {
      if (isSpreadStitch) {
        final a = pageNumber;
        final b = spreadEndPageNumber!;
        final first = a <= b ? a : b;
        final second = a <= b ? b : a;
        return 'comic:$chapterOrVolumeId:$first+$second:spread';
      }
      return 'comic:$chapterOrVolumeId:$pageNumber';
    }
    return sourceKey;
  }

  double get aspectRatio {
    if (width > 0 && height > 0) return width / height;
    return 0.72;
  }

  /// 是否具备跳回原阅读器重温上下文的完整定位信息。
  bool get canJumpToReader =>
      workPathWord.trim().isNotEmpty && chapterOrVolumeId.trim().isNotEmpty;

  /// 用于「按作品归类」的稳定作品键。
  String get workGroupKey =>
      '${sourceKind.name}:${workPathWord.isNotEmpty ? workPathWord : workName}';

  String get displayWorkName =>
      workName.trim().isNotEmpty ? workName.trim() : workPathWord;

  FavoriteImage copyWith({
    String? sourceKey,
    String? fileName,
    int? fileSize,
    int? width,
    int? height,
    bool? isEnhanced,
    String? enhancedLabel,
    bool clearEnhancedLabel = false,
    String? workName,
    String? workCover,
    String? spreadVisualOrder,
    List<String>? albumIds,
    String? note,
    DateTime? updatedAt,
  }) {
    return FavoriteImage(
      id: id,
      sourceKind: sourceKind,
      sourceKey: sourceKey ?? this.sourceKey,
      fileName: fileName ?? this.fileName,
      fileSize: fileSize ?? this.fileSize,
      width: width ?? this.width,
      height: height ?? this.height,
      isEnhanced: isEnhanced ?? this.isEnhanced,
      enhancedLabel: clearEnhancedLabel
          ? null
          : (enhancedLabel ?? this.enhancedLabel),
      workPathWord: workPathWord,
      workName: workName ?? this.workName,
      workCover: workCover ?? this.workCover,
      group: group,
      chapterOrVolumeId: chapterOrVolumeId,
      chapterOrVolumeName: chapterOrVolumeName,
      pageNumber: pageNumber,
      spreadEndPageNumber: spreadEndPageNumber,
      spreadVisualOrder: spreadVisualOrder ?? this.spreadVisualOrder,
      albumIds: albumIds != null
          ? List<String>.unmodifiable(albumIds)
          : this.albumIds,
      note: note ?? this.note,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory FavoriteImage.fromJson(Map<String, dynamic> json) {
    final created =
        DateTime.tryParse(jsonString(json, 'createdAt')) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final updated = DateTime.tryParse(jsonString(json, 'updatedAt')) ?? created;
    final rawAlbums = jsonList(json, 'albumIds');
    final albumIds = <String>[
      for (final item in rawAlbums)
        if (item != null && item.toString().isNotEmpty) item.toString(),
    ];
    final spreadEnd = json['spreadEndPageNumber'] == null
        ? null
        : jsonInt(json, 'spreadEndPageNumber');
    return FavoriteImage(
      id: jsonString(json, 'id'),
      sourceKind: FavoriteImageSourceKind.fromWire(
        jsonString(json, 'sourceKind', fallback: 'comic'),
      ),
      sourceKey: jsonString(json, 'sourceKey'),
      fileName: jsonString(json, 'fileName'),
      fileSize: jsonInt(json, 'fileSize'),
      width: jsonInt(json, 'width'),
      height: jsonInt(json, 'height'),
      isEnhanced: jsonBool(json, 'isEnhanced'),
      enhancedLabel: jsonString(json, 'enhancedLabel').nullIfEmpty(),
      workPathWord: jsonString(json, 'workPathWord'),
      workName: jsonString(json, 'workName'),
      workCover: jsonString(json, 'workCover'),
      group: jsonString(json, 'group'),
      chapterOrVolumeId: jsonString(json, 'chapterOrVolumeId'),
      chapterOrVolumeName: jsonString(json, 'chapterOrVolumeName'),
      pageNumber: jsonInt(json, 'pageNumber', fallback: 1),
      spreadEndPageNumber: spreadEnd != null && spreadEnd > 0
          ? spreadEnd
          : null,
      spreadVisualOrder: jsonString(json, 'spreadVisualOrder'),
      albumIds: List<String>.unmodifiable(albumIds),
      note: jsonString(json, 'note'),
      createdAt: created,
      updatedAt: updated,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceKind': sourceKind.name,
    'sourceKey': sourceKey,
    'fileName': fileName,
    'fileSize': fileSize,
    'width': width,
    'height': height,
    if (isEnhanced) 'isEnhanced': true,
    if (enhancedLabel != null && enhancedLabel!.isNotEmpty)
      'enhancedLabel': enhancedLabel,
    'workPathWord': workPathWord,
    'workName': workName,
    if (workCover.isNotEmpty) 'workCover': workCover,
    if (group.isNotEmpty) 'group': group,
    'chapterOrVolumeId': chapterOrVolumeId,
    'chapterOrVolumeName': chapterOrVolumeName,
    'pageNumber': pageNumber,
    if (spreadEndPageNumber != null) 'spreadEndPageNumber': spreadEndPageNumber,
    if (spreadVisualOrder.isNotEmpty) 'spreadVisualOrder': spreadVisualOrder,
    if (albumIds.isNotEmpty) 'albumIds': albumIds,
    if (note.isNotEmpty) 'note': note,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };
}
