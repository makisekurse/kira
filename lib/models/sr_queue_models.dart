import 'dart:io';

import 'sr_profile.dart';

/// 全局超分单通道调度器三档优先级。
enum SrPriority {
  /// P0：当前视口正在观看的未命中页（最高优）。
  p0Foreground,

  /// P1：自动无缝预热的当前页后继近邻页（含接近章尾跨章预热）。
  p1Prefetch,

  /// P2：用户主动触发或顺延入队的多话后台批量任务。
  p2Batch,
}

/// 单页超分调度最终结果。
enum SrPageOutcomeStatus {
  cacheHit,
  computed,
  skippedHighRes,
  tooLarge,
  unavailable,
  cancelled,
  failed,
}

class SrPageResult {
  final SrPageOutcomeStatus status;
  final File? file;
  final int elapsedMs;
  final String? backendName;
  final String? error;

  const SrPageResult({
    required this.status,
    this.file,
    this.elapsedMs = 0,
    this.backendName,
    this.error,
  });

  bool get isReady =>
      (status == SrPageOutcomeStatus.cacheHit ||
          status == SrPageOutcomeStatus.computed) &&
      file != null;
}

/// 单页超分任务输入描述（与屏幕尺寸和渲染路径解耦）。
class SrPageSpec {
  final String comicPathWord;
  final String comicName;
  final String chapterUuid;
  final String chapterName;
  final int pageIndex;
  final int totalPages;
  final String imageSource;
  final bool isDownloaded;
  final SrProfile profile;
  final bool onlyLowRes;

  const SrPageSpec({
    required this.comicPathWord,
    required this.comicName,
    required this.chapterUuid,
    required this.chapterName,
    required this.pageIndex,
    required this.totalPages,
    required this.imageSource,
    required this.isDownloaded,
    required this.profile,
    required this.onlyLowRes,
  });

  String get pageKey => '$comicPathWord|$chapterUuid|${profile.id}|$pageIndex';
  String get chapterScopeKey => '$comicPathWord|$chapterUuid';
}

/// P2 章节批量超分任务状态。
enum SrChapterTaskStatus {
  waitingDownload('waiting_download'),
  queued('queued'),
  running('running'),
  paused('paused'),
  completed('completed'),
  failed('failed');

  final String storageValue;
  const SrChapterTaskStatus(this.storageValue);

  static SrChapterTaskStatus fromStorage(String? value) => switch (value) {
    'waiting_download' => SrChapterTaskStatus.waitingDownload,
    'running' => SrChapterTaskStatus.queued, // 冷启动重启时自动回落为排队待续算
    'paused' => SrChapterTaskStatus.paused,
    'completed' => SrChapterTaskStatus.completed,
    'failed' => SrChapterTaskStatus.failed,
    _ => SrChapterTaskStatus.queued,
  };
}

/// 后台批量超分设备保护暂停原因（仅约束 P2，绝不阻塞 P0/P1）。
enum SrGuardPauseReason { none, notCharging, lowBattery }

/// 入队 P2 章节任务时的基础章节描述。
class SrChapterTarget {
  final String comicPathWord;
  final String comicName;
  final String chapterUuid;
  final String chapterName;

  const SrChapterTarget({
    required this.comicPathWord,
    required this.comicName,
    required this.chapterUuid,
    required this.chapterName,
  });
}

/// 持久化的多话批量超分任务条目（真实计数，严禁将取消/失败计入已完成）。
class SrChapterTask {
  final String taskId;
  final String comicPathWord;
  final String comicName;
  final String chapterUuid;
  final String chapterName;
  final SrProfile profile;
  final bool onlyLowRes;
  final bool preferDownloaded;
  SrChapterTaskStatus status;

  int totalPages;
  int computedPages;
  int cacheHitPages;
  int skippedHighResPages;
  int failedPages;
  String? lastError;
  final int createdAtMs;
  int updatedAtMs;

  /// 已尝试过且确定跳过或失败的页码集合（支持逐页断点续算）。
  final Set<int> skippedPageIndices;
  final Set<int> failedPageIndices;

  SrChapterTask({
    required this.taskId,
    required this.comicPathWord,
    required this.comicName,
    required this.chapterUuid,
    required this.chapterName,
    required this.profile,
    required this.onlyLowRes,
    this.preferDownloaded = true,
    required this.status,
    this.totalPages = 0,
    this.computedPages = 0,
    this.cacheHitPages = 0,
    this.skippedHighResPages = 0,
    this.failedPages = 0,
    this.lastError,
    required this.createdAtMs,
    required this.updatedAtMs,
    Set<int>? skippedPageIndices,
    Set<int>? failedPageIndices,
  }) : skippedPageIndices = skippedPageIndices ?? <int>{},
       failedPageIndices = failedPageIndices ?? <int>{};

  static String idFor(
    String comicPathWord,
    String chapterUuid,
    String profileId,
  ) => '$comicPathWord|$chapterUuid|$profileId';

  String get chapterScopeKey => '$comicPathWord|$chapterUuid';

  /// 实际已处理页数 = 新算落盘 + 缓存命中 + 跳过高清/超限 + 失败。
  int get processedPages =>
      computedPages + cacheHitPages + skippedHighResPages + failedPages;

  /// 已具备可直出 WebP 的页数。
  int get readyPages => computedPages + cacheHitPages;

  double get progress =>
      totalPages > 0 ? (processedPages / totalPages).clamp(0.0, 1.0) : 0.0;

  bool get isRunnable =>
      status == SrChapterTaskStatus.queued ||
      status == SrChapterTaskStatus.running;

  bool get isFinished =>
      status == SrChapterTaskStatus.completed ||
      status == SrChapterTaskStatus.failed;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'taskId': taskId,
    'comicPathWord': comicPathWord,
    'comicName': comicName,
    'chapterUuid': chapterUuid,
    'chapterName': chapterName,
    'profile': profile.toJson(),
    'onlyLowRes': onlyLowRes,
    'preferDownloaded': preferDownloaded,
    'status': status.storageValue,
    'totalPages': totalPages,
    'computedPages': computedPages,
    'cacheHitPages': cacheHitPages,
    'skippedHighResPages': skippedHighResPages,
    'failedPages': failedPages,
    'lastError': lastError,
    'createdAtMs': createdAtMs,
    'updatedAtMs': updatedAtMs,
    'skippedPageIndices': skippedPageIndices.toList()..sort(),
    'failedPageIndices': failedPageIndices.toList()..sort(),
  };

  static SrChapterTask? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final profile = SrProfile.fromJson(
      json['profile'] is Map<String, dynamic>
          ? json['profile'] as Map<String, dynamic>
          : null,
    );
    final comicPathWord = (json['comicPathWord'] as String? ?? '').trim();
    final chapterUuid = (json['chapterUuid'] as String? ?? '').trim();
    if (profile == null || comicPathWord.isEmpty || chapterUuid.isEmpty) {
      return null;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return SrChapterTask(
      taskId:
          (json['taskId'] as String?)?.trim() ??
          idFor(comicPathWord, chapterUuid, profile.id),
      comicPathWord: comicPathWord,
      comicName: (json['comicName'] as String? ?? comicPathWord).trim(),
      chapterUuid: chapterUuid,
      chapterName: (json['chapterName'] as String? ?? chapterUuid).trim(),
      profile: profile,
      onlyLowRes: json['onlyLowRes'] as bool? ?? true,
      preferDownloaded: json['preferDownloaded'] as bool? ?? true,
      status: SrChapterTaskStatus.fromStorage(json['status'] as String?),
      totalPages: (json['totalPages'] as num?)?.toInt() ?? 0,
      computedPages: (json['computedPages'] as num?)?.toInt() ?? 0,
      cacheHitPages: (json['cacheHitPages'] as num?)?.toInt() ?? 0,
      skippedHighResPages: (json['skippedHighResPages'] as num?)?.toInt() ?? 0,
      failedPages: (json['failedPages'] as num?)?.toInt() ?? 0,
      lastError: json['lastError'] as String?,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? now,
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? now,
      skippedPageIndices: {
        for (final item in (json['skippedPageIndices'] as List<dynamic>? ?? []))
          if (item is num) item.toInt(),
      },
      failedPageIndices: {
        for (final item in (json['failedPageIndices'] as List<dynamic>? ?? []))
          if (item is num) item.toInt(),
      },
    );
  }
}
