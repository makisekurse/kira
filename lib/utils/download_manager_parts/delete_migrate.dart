part of '../download_manager.dart';

extension DownloadManagerDeleteMigratePart on DownloadManager {
  /// 批量移除多个章节的队列/活动任务与本地文件，只做一次队列与清单落盘。
  Future<void> _bulkDeleteChaptersForComic(
    String pathWord,
    Set<String> chapterUuids, {
    required bool deletingWholeComic,
    bool waitDeleteTail = true,
  }) async {
    if (chapterUuids.isEmpty) return;
    final keys = {for (final uuid in chapterUuids) _taskKey(pathWord, uuid)};
    final activeToWait = <_ChapterRun>[];

    for (final key in keys) {
      _pausedTaskKeys.remove(key);
      final run = _activeRuns[key];
      if (run != null) {
        _cancelledTaskKeys.add(key);
        run.cancelled = true;
        final removedJobs = _imageJobs
            .where((job) => identical(job.run, run))
            .length;
        if (removedJobs > 0) {
          _imageJobs.removeWhere((job) => identical(job.run, run));
          run.remaining -= removedJobs;
          if (run.remaining < 0) run.remaining = 0;
        }
        if (run.imageJobsDispatched && run.remaining <= 0 && !run.finalizing) {
          _completeCancelledRun(run);
        }
        if (!run.terminated) activeToWait.add(run);
      } else {
        _queuedKeys.remove(key);
      }
    }

    _queue.removeWhere(
      (task) => keys.contains(_taskKey(task.pathWord, task.chapter.uuid)),
    );
    _batchFailures = _batchFailures
        .where(
          (f) => !keys.contains(_taskKey(f.task.pathWord, f.task.chapter.uuid)),
        )
        .toList();
    _batchRunFailures = _batchRunFailures
        .where(
          (f) => !keys.contains(_taskKey(f.task.pathWord, f.task.chapter.uuid)),
        )
        .toList();
    final summary = _lastBatchSummary;
    if (summary != null &&
        summary.failures.any(
          (f) => f.pathWord == pathWord && chapterUuids.contains(f.chapterUuid),
        )) {
      final remaining = summary.failures
          .where(
            (f) =>
                !(f.pathWord == pathWord &&
                    chapterUuids.contains(f.chapterUuid)),
          )
          .toList();
      _lastBatchSummary = remaining.isEmpty
          ? null
          : DownloadBatchSummary(
              succeeded: summary.succeeded,
              finishedAt: summary.finishedAt,
              failures: remaining,
            );
    }

    if (activeToWait.isNotEmpty) {
      await _persistQueueState();
      await Future.wait([for (final run in activeToWait) run.done]);
    }
    if (waitDeleteTail) {
      await _deleteWriteTail;
    }

    final comicChapters = _manifest[pathWord];
    if (comicChapters != null) {
      for (final uuid in chapterUuids) {
        comicChapters.remove(uuid);
      }
      if (comicChapters.isEmpty) {
        _manifest.remove(pathWord);
      } else if (!deletingWholeComic) {
        await _touchLocalComic(pathWord);
      }
    }

    if (!deletingWholeComic) {
      const batchSize = 8;
      final list = chapterUuids.toList(growable: false);
      for (var i = 0; i < list.length; i += batchSize) {
        final end = (i + batchSize < list.length) ? i + batchSize : list.length;
        await Future.wait([
          for (var j = i; j < end; j++)
            () async {
              try {
                final dir = _chapterDirectory(pathWord, list[j]);
                if (await dir.exists()) await dir.delete(recursive: true);
              } catch (e, st) {
                unawaited(
                  AppLogger.instance.recordWarning(
                    e,
                    stackTrace: st,
                    source: 'download_manager.bulk_delete_dir',
                  ),
                );
              }
            }(),
        ]);
      }
    }
  }

  Future<void> deleteChapters(
    String pathWord,
    Iterable<String> chapterUuids,
  ) async {
    await init();
    final targets = chapterUuids.toSet();
    if (targets.isEmpty) return;
    await _bulkDeleteChaptersForComic(
      pathWord,
      targets,
      deletingWholeComic: false,
    );
    if ((_manifest[pathWord]?.isEmpty ?? true) &&
        !_hasQueuedOrActiveTaskForComic(pathWord)) {
      final prepare = _comicPrepares[pathWord];
      if (prepare != null) {
        try {
          await prepare;
        } catch (e, st) {
          unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
        }
      }
      if ((_manifest[pathWord]?.isEmpty ?? true) &&
          !_hasQueuedOrActiveTaskForComic(pathWord)) {
        await _removeLocalComic(pathWord);
      }
    }
    _bumpCompletedRevision();
    await _persistManifest();
    await _persistQueueState();
    _notifyListeners();
    _signalScheduler();
    _wakeImageWorkers();
  }

  Future<void> deleteLocalComics(Iterable<String> pathWords) async {
    await init();
    for (final pathWord in pathWords.toSet()) {
      final chapterUuids = <String>{
        ...?_manifest[pathWord]?.keys,
        ..._queue
            .where((task) => task.pathWord == pathWord)
            .map((task) => task.chapter.uuid),
        ..._activeRuns.values
            .where((run) => run.task.pathWord == pathWord)
            .map((run) => run.task.chapter.uuid),
        ..._batchFailures
            .where((failure) => failure.task.pathWord == pathWord)
            .map((failure) => failure.task.chapter.uuid),
        ..._batchRunFailures
            .where((failure) => failure.task.pathWord == pathWord)
            .map((failure) => failure.task.chapter.uuid),
      };
      await _bulkDeleteChaptersForComic(
        pathWord,
        chapterUuids,
        deletingWholeComic: true,
      );
      _manifest.remove(pathWord);
      _pausedTaskKeys.removeWhere(
        (key) => _decodeTaskKey(key).pathWord == pathWord,
      );
      final prepare = _comicPrepares[pathWord];
      if (prepare != null) {
        try {
          await prepare;
        } catch (e, st) {
          unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
        }
      }
      await _removeLocalComic(pathWord);
    }
    _bumpCompletedRevision();
    await _persistManifest();
    await _persistQueueState();
    _notifyListeners();
    _signalScheduler();
    _wakeImageWorkers();
  }

  /// 变更下载根目录，并把已下载内容迁移过去。
  ///
  /// [path] 传 null 表示恢复默认内部目录。要求队列为空（无下载任务进行中）；
  /// 迁移逐漫画进行并通过 [onProgress] 上报。任一漫画迁移失败会尽力回滚
  /// 已迁移的部分并保持原设置不变（抛出原异常）。
  Future<void> setSaveDirectory(
    String? path, {
    void Function(DownloadMigrationProgress progress)? onProgress,
  }) async {
    if (!AppPlatform.supportsCustomDownloadDirectory &&
        DownloadManager.normalizeDirectoryPath(path) != null) {
      throw UnsupportedError('iOS downloads use the application directory');
    }
    await init();
    if (isBusy) {
      throw StateError('Download queue is busy');
    }
    await _flushDirtyComicTouches();
    await _waitForManifestWrites();
    await _waitForQueueStateWrites();
    final newCustom = DownloadManager.normalizeDirectoryPath(path);
    if ((newCustom ?? '') == (_customSaveDirectory ?? '')) return;

    final oldRoot = _rootDirectory;
    if (oldRoot == null) throw StateError('DownloadManager not initialized');

    final newRoot = await DownloadManager.resolveRootDirectory(
      customPath: newCustom,
      defaultParentPath: (await getApplicationDocumentsDirectory()).path,
    );
    final oldPath = DownloadManager.normalizeDirectoryPath(oldRoot.path)!;
    final newPath = DownloadManager.normalizeDirectoryPath(newRoot.path)!;
    if (newPath == oldPath) {
      // 目标与当前实际目录一致，仅更新设置（含清理失效的旧自定义值）。
      await _persistSaveDirectory(newCustom);
      _notifyListeners();
      return;
    }
    // 互为父子会导致目录搬进自身，直接拒绝。
    if (newPath.startsWith('$oldPath/') ||
        newPath.startsWith('$oldPath\\') ||
        oldPath.startsWith('$newPath/') ||
        oldPath.startsWith('$newPath\\')) {
      throw ArgumentError('New download directory overlaps the current one');
    }

    try {
      await _migrateRoot(oldRoot, newRoot, onProgress: onProgress);
    } catch (_) {
      // 失败时不落盘新设置，目录解析在下次启动仍会回到旧根。
      rethrow;
    }
    await _persistSaveDirectory(newCustom);
    _rootDirectory = newRoot;
    _comicPreloadGeneration++;
    _comicInfoCache.clear();
    _lastComicTouchAt.clear();
    _dirtyComicTouches.clear();
    _bumpCompletedRevision();
    _notifyListeners();
    unawaited(_preloadComicInfos());
    // 最后清理旧根的 manifest（尽力而为）：此时新设置已生效，中途崩溃
    // 最坏情况是旧根残留一个不再被读取的 manifest.json。
    final oldManifest = File(
      DownloadManager._joinPath([
        oldRoot.path,
        DownloadManager._manifestFileName,
      ]),
    );
    try {
      if (await oldManifest.exists()) await oldManifest.delete();
    } catch (e, st) {
      unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
    }
  }

  Future<void> _migrateRoot(
    Directory oldRoot,
    Directory newRoot, {
    void Function(DownloadMigrationProgress progress)? onProgress,
  }) async {
    await newRoot.create(recursive: true);

    final pathWords = _manifest.keys.toList();
    final total = pathWords.length;
    var moved = 0;

    for (final pathWord in pathWords) {
      final fromDir = Directory(
        DownloadManager._joinPath([
          oldRoot.path,
          DownloadManager._safePathSegment(pathWord),
        ]),
      );
      final toDir = Directory(
        DownloadManager._joinPath([
          newRoot.path,
          DownloadManager._safePathSegment(pathWord),
        ]),
      );
      try {
        await DownloadManager.moveDirectory(fromDir, toDir);
        await DownloadManager.rewriteStoredPaths(
          toDir,
          fromRoot: oldRoot.path,
          toRoot: newRoot.path,
        );
      } catch (e, st) {
        unawaited(
          AppLogger.instance.recordWarning(
            'Download migration failed at $pathWord: $e',
            stackTrace: st,
          ),
        );
        await _rollbackMigration(oldRoot, newRoot, pathWords.take(moved));
        rethrow;
      }
      moved++;
      onProgress?.call(
        DownloadMigrationProgress(
          current: moved,
          total: total,
          pathWord: pathWord,
        ),
      );
    }

    // manifest 只含相对标识（pathWord/uuid），整体写入新根即可。
    await File(
      DownloadManager._joinPath([
        newRoot.path,
        DownloadManager._manifestFileName,
      ]),
    ).writeAsString(jsonEncode(_manifestPayload()));
  }

  Future<void> _rollbackMigration(
    Directory oldRoot,
    Directory newRoot,
    Iterable<String> pathWords,
  ) async {
    for (final pathWord in pathWords) {
      try {
        final fromDir = Directory(
          DownloadManager._joinPath([
            newRoot.path,
            DownloadManager._safePathSegment(pathWord),
          ]),
        );
        final toDir = Directory(
          DownloadManager._joinPath([
            oldRoot.path,
            DownloadManager._safePathSegment(pathWord),
          ]),
        );
        await DownloadManager.moveDirectory(fromDir, toDir);
        await DownloadManager.rewriteStoredPaths(
          toDir,
          fromRoot: newRoot.path,
          toRoot: oldRoot.path,
        );
      } catch (e, st) {
        unawaited(
          AppLogger.instance.recordWarning(
            'Download migration rollback failed at $pathWord: $e',
            stackTrace: st,
          ),
        );
      }
    }
  }

  Future<void> _persistSaveDirectory(String? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(DownloadManager._keySaveDirectory);
    } else {
      await prefs.setString(DownloadManager._keySaveDirectory, value);
    }
    _customSaveDirectory = value;
  }
}
