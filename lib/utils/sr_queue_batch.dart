part of 'sr_queue_manager.dart';

/// P2 多话后台批量超分队列、下载联动、护机电量监听与持久化。
extension SrQueueManagerBatchOps on SrQueueManager {
  /// 返回某部漫画当前仍未完成的 P2 任务数（排队/运行/待下载）。
  int activeTaskCountForComic(String comicPathWord) => _p2Tasks
      .where(
        (t) =>
            t.comicPathWord == comicPathWord &&
            (t.isRunnable ||
                t.status == SrChapterTaskStatus.waitingDownload ||
                t.status == SrChapterTaskStatus.paused),
      )
      .length;

  /// 将一批章节加入 P2 离线/后台超分队列；返回实际新增或重新激活的任务数。
  Future<int> enqueueChapters({
    required Iterable<SrChapterTarget> targets,
    required SrProfile profile,
    bool? onlyLowRes,
    bool preferDownloaded = true,
  }) async {
    await init();
    final lowRes = onlyLowRes ?? _readerSettings.srOnlyLowRes;
    final now = DateTime.now().millisecondsSinceEpoch;
    var added = 0;

    for (final target in targets) {
      if (target.comicPathWord.isEmpty || target.chapterUuid.isEmpty) continue;
      final taskId = SrChapterTask.idFor(
        target.comicPathWord,
        target.chapterUuid,
        profile.id,
      );
      final existingIdx = _p2Tasks.indexWhere((t) => t.taskId == taskId);
      if (existingIdx >= 0) {
        final existing = _p2Tasks[existingIdx];
        if (existing.isRunnable ||
            existing.status == SrChapterTaskStatus.waitingDownload) {
          continue;
        }
        // 已暂停或失败或已完成后重新点击入队：重置尝试集并重新排队（保留已落盘 WebP 断点续算）。
        existing.status = SrChapterTaskStatus.queued;
        existing.lastError = null;
        existing.failedPages = 0;
        existing.failedPageIndices.clear();
        existing.updatedAtMs = now;
        added++;
        continue;
      }

      _p2Tasks.add(
        SrChapterTask(
          taskId: taskId,
          comicPathWord: target.comicPathWord,
          comicName: target.comicName,
          chapterUuid: target.chapterUuid,
          chapterName: target.chapterName,
          profile: profile,
          onlyLowRes: lowRes,
          preferDownloaded: preferDownloaded,
          status: SrChapterTaskStatus.queued,
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      added++;
    }

    if (added > 0) {
      _notifyAndPersist();
      await _refreshBatteryGuard(force: true);
      _schedulePump();
    }
    return added;
  }

  /// 一键「下载并超分」：未下载章节先调用 [DownloadManager] 入队并标记 `waitingDownload`，
  /// 每完成一话下载自动无缝转入 P2 超分；已下载章节直接入 P2 排队。
  Future<({int downloadAdded, int srAdded})> enqueueDownloadAndSr({
    required String pathWord,
    required Comic comic,
    required Iterable<Chapter> chapters,
    required SrProfile profile,
    String group = 'default',
    bool? onlyLowRes,
  }) async {
    await init();
    await _downloadManager.init();
    final ordered = chapters.toList()
      ..sort(DownloadManager.chapterDownloadOrder);
    final needDownload = <Chapter>[
      for (final ch in ordered)
        if (!_downloadManager.isDownloaded(pathWord, ch.uuid)) ch,
    ];
    final downloadAdded = needDownload.isEmpty
        ? 0
        : await _downloadManager.enqueueChapters(
            pathWord: pathWord,
            comic: comic,
            chapters: needDownload,
            group: group,
          );

    final lowRes = onlyLowRes ?? _readerSettings.srOnlyLowRes;
    final now = DateTime.now().millisecondsSinceEpoch;
    var srAdded = 0;

    for (final ch in ordered) {
      if (ch.uuid.isEmpty) continue;
      final isDownloaded = _downloadManager.isDownloaded(pathWord, ch.uuid);
      final targetStatus = isDownloaded
          ? SrChapterTaskStatus.queued
          : SrChapterTaskStatus.waitingDownload;
      final taskId = SrChapterTask.idFor(pathWord, ch.uuid, profile.id);
      final existingIdx = _p2Tasks.indexWhere((t) => t.taskId == taskId);
      if (existingIdx >= 0) {
        final existing = _p2Tasks[existingIdx];
        if (existing.isRunnable ||
            existing.status == SrChapterTaskStatus.waitingDownload) {
          continue;
        }
        existing.status = targetStatus;
        existing.lastError = null;
        existing.failedPages = 0;
        existing.failedPageIndices.clear();
        existing.updatedAtMs = now;
        srAdded++;
        continue;
      }
      _p2Tasks.add(
        SrChapterTask(
          taskId: taskId,
          comicPathWord: pathWord,
          comicName: comic.name.isNotEmpty ? comic.name : pathWord,
          chapterUuid: ch.uuid,
          chapterName: ch.name.isNotEmpty ? ch.name : ch.uuid,
          profile: profile,
          onlyLowRes: lowRes,
          status: targetStatus,
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      srAdded++;
    }

    if (srAdded > 0) {
      _notifyAndPersist();
      await _refreshBatteryGuard(force: true);
      _schedulePump();
    }
    return (downloadAdded: downloadAdded, srAdded: srAdded);
  }

  void pauseAll() {
    if (_globalPaused) return;
    _globalPaused = true;
    if (_inFlightPriority == SrPriority.p2Batch) {
      _bumpGeneration();
    }
    for (final task in _p2Tasks) {
      if (task.status == SrChapterTaskStatus.running) {
        task.status = SrChapterTaskStatus.queued;
      }
    }
    _notifyAndPersist(immediate: true);
  }

  Future<void> resumeAll() async {
    _globalPaused = false;
    await _refreshBatteryGuard(force: true);
    _notifyAndPersist(immediate: true);
    _schedulePump();
  }

  void pauseTask(String taskId) {
    final task = _findTask(taskId);
    if (task == null || task.isFinished) return;
    final wasRunning = task.status == SrChapterTaskStatus.running;
    task.status = SrChapterTaskStatus.paused;
    task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (wasRunning && _inFlightPriority == SrPriority.p2Batch) {
      _bumpGeneration();
    }
    _notifyAndPersist(immediate: true);
  }

  Future<void> resumeTask(String taskId) async {
    final task = _findTask(taskId);
    if (task == null || task.status != SrChapterTaskStatus.paused) return;
    task.status = SrChapterTaskStatus.queued;
    task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    _globalPaused = false;
    await _refreshBatteryGuard(force: true);
    _notifyAndPersist(immediate: true);
    _schedulePump();
  }

  Future<void> retryTask(String taskId) async {
    final task = _findTask(taskId);
    if (task == null) return;
    task.status = SrChapterTaskStatus.queued;
    task.lastError = null;
    task.failedPages = 0;
    task.failedPageIndices.clear();
    task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    _globalPaused = false;
    await _refreshBatteryGuard(force: true);
    _notifyAndPersist(immediate: true);
    _schedulePump();
  }

  void cancelTask(String taskId) {
    final idx = _p2Tasks.indexWhere((t) => t.taskId == taskId);
    if (idx < 0) return;
    final removed = _p2Tasks.removeAt(idx);
    _chapterDetailCache.remove(removed.chapterScopeKey);
    if (removed.status == SrChapterTaskStatus.running &&
        _inFlightPriority == SrPriority.p2Batch) {
      _bumpGeneration();
    }
    _notifyAndPersist(immediate: true);
  }

  void clearCompleted() {
    final before = _p2Tasks.length;
    _p2Tasks.removeWhere((t) => t.status == SrChapterTaskStatus.completed);
    if (_p2Tasks.length != before) {
      _notifyAndPersist(immediate: true);
    }
  }

  void clearAllBatch() {
    if (_p2Tasks.isEmpty) return;
    _p2Tasks.clear();
    _chapterDetailCache.clear();
    if (_inFlightPriority == SrPriority.p2Batch) {
      _bumpGeneration();
    }
    _notifyAndPersist(immediate: true);
  }

  SrChapterTask? _findTask(String taskId) {
    for (final task in _p2Tasks) {
      if (task.taskId == taskId) return task;
    }
    return null;
  }

  Future<SrChapterTask?> _pickNextRunnableP2Task() async {
    if (_globalPaused) return null;
    _promoteDownloadedWaitingTasks();
    final hasAny = _p2Tasks.any((t) => t.isRunnable);
    if (!hasAny) return null;
    await _refreshBatteryGuard();
    if (_guardPauseReason != SrGuardPauseReason.none) {
      for (final t in _p2Tasks) {
        if (t.status == SrChapterTaskStatus.running) {
          t.status = SrChapterTaskStatus.queued;
        }
      }
      return null;
    }
    for (final task in _p2Tasks) {
      if (task.status == SrChapterTaskStatus.running) return task;
    }
    for (final task in _p2Tasks) {
      if (task.status == SrChapterTaskStatus.queued) return task;
    }
    return null;
  }

  Future<void> _runOneP2Step(SrChapterTask task) async {
    if (task.status != SrChapterTaskStatus.running) {
      task.status = SrChapterTaskStatus.running;
      task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
      _notifyAndPersist();
    }

    final detail = await _resolveChapterDetailForTask(task);
    if (_disposed || !_p2Tasks.contains(task)) return;
    if (task.status != SrChapterTaskStatus.running) return;

    if (detail == null || detail.contents.isEmpty) {
      task.status = SrChapterTaskStatus.failed;
      task.lastError = '无法获取章节图片清单';
      task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
      _notifyAndPersist();
      return;
    }

    task.totalPages = detail.contents.length;
    final cachedPages =
        diskCache.hasChapterIndexLoaded(
          task.comicPathWord,
          task.chapterUuid,
          task.profile.id,
        )
        ? diskCache.cachedPageIndicesSync(
            task.comicPathWord,
            task.chapterUuid,
            task.profile.id,
          )
        : await diskCache.loadChapterIndex(
            task.comicPathWord,
            task.chapterUuid,
            task.profile.id,
          );

    // 用真实磁盘集合、在途编码集合与跳过/失败记录重新校准进度，支持任意时刻精确断点续算。
    var hitCount = 0;
    int? nextPageIndex;
    int? followingPageIndex;
    for (var i = 0; i < detail.contents.length; i++) {
      final pageKey =
          '${task.comicPathWord}|${task.chapterUuid}|$i|${task.profile.id}';
      if (cachedPages.contains(i) || _encodingPageKeys.contains(pageKey)) {
        hitCount++;
        continue;
      }
      if (task.skippedPageIndices.contains(i) ||
          task.failedPageIndices.contains(i)) {
        continue;
      }
      if (nextPageIndex == null) {
        nextPageIndex = i;
      } else {
        followingPageIndex ??= i;
      }
    }

    // 同步当前已有缓存计数（区分本轮新算 vs 既已存在）。
    final totalReadyOnDisk = hitCount;
    if (task.computedPages > totalReadyOnDisk) {
      task.computedPages = totalReadyOnDisk;
    }
    task.cacheHitPages = (totalReadyOnDisk - task.computedPages).clamp(
      0,
      task.totalPages,
    );
    task.skippedHighResPages = task.skippedPageIndices.length;
    task.failedPages = task.failedPageIndices.length;

    if (nextPageIndex == null) {
      // 等待本话最后 1~2 页异步编码全部落盘后再标记完成。
      await _drainPendingEncodes();
      if (_disposed || !_p2Tasks.contains(task)) return;
      _chapterDetailCache.remove(task.chapterScopeKey);
      task.status =
          (task.failedPages > 0 &&
              task.readyPages == 0 &&
              task.skippedHighResPages == 0)
          ? SrChapterTaskStatus.failed
          : SrChapterTaskStatus.completed;
      if (task.status == SrChapterTaskStatus.completed &&
          task.failedPages == 0 &&
          task.readyPages > 0) {
        await diskCache.markChapterBatchCompleted(
          comicPathWord: task.comicPathWord,
          chapterUuid: task.chapterUuid,
          chapterName: task.chapterName,
          totalPages: task.totalPages,
        );
      }
      task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
      _notifyAndPersist();
      return;
    }

    SrPageSpec buildSpec(int pageIndex) => SrPageSpec(
      comicPathWord: task.comicPathWord,
      comicName: task.comicName,
      chapterUuid: task.chapterUuid,
      chapterName: task.chapterName,
      pageIndex: pageIndex,
      totalPages: detail.contents.length,
      imageSource: detail.contents[pageIndex],
      isDownloaded: detail.isDownloaded,
      profile: task.profile,
      onlyLowRes: task.onlyLowRes,
    );

    final pageSpec = buildSpec(nextPageIndex);
    final nextHint = followingPageIndex != null
        ? buildSpec(followingPageIndex)
        : null;
    final pageIdx = nextPageIndex;

    final outcome = await _computePage(
      pageSpec,
      SrPriority.p2Batch,
      nextHint: nextHint,
      asyncEncode: true,
      onAsyncEncodeDone: (ok, error) {
        if (_disposed || !_p2Tasks.contains(task)) return;
        if (!ok) {
          if (task.computedPages > 0) task.computedPages--;
          task.failedPageIndices.add(pageIdx);
          task.failedPages = task.failedPageIndices.length;
          task.lastError = error ?? '超分图编码落盘失败';
          _notifyAndPersist();
        }
      },
    );
    if (_disposed || !_p2Tasks.contains(task)) return;

    task.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    switch (outcome.status) {
      case SrPageOutcomeStatus.computed:
        task.computedPages++;
        task.lastError = null;
      case SrPageOutcomeStatus.cacheHit:
        task.cacheHitPages++;
      case SrPageOutcomeStatus.skippedHighRes:
      case SrPageOutcomeStatus.tooLarge:
        task.skippedPageIndices.add(nextPageIndex);
        task.skippedHighResPages = task.skippedPageIndices.length;
      case SrPageOutcomeStatus.cancelled:
        // 被 P0/P1 前台抢占或主动暂停：绝不计入已完成或失败，回到排队等待恢复。
        if (task.status == SrChapterTaskStatus.running) {
          task.status = SrChapterTaskStatus.queued;
        }
      case SrPageOutcomeStatus.unavailable:
        task.status = SrChapterTaskStatus.failed;
        task.lastError = outcome.error ?? '当前设备不支持所选超分引擎';
      case SrPageOutcomeStatus.failed:
        task.failedPageIndices.add(nextPageIndex);
        task.failedPages = task.failedPageIndices.length;
        task.lastError = outcome.error ?? '单页超分失败';
    }

    if (task.status == SrChapterTaskStatus.running &&
        task.processedPages >= task.totalPages) {
      await _drainPendingEncodes();
      if (_disposed || !_p2Tasks.contains(task)) return;
      _chapterDetailCache.remove(task.chapterScopeKey);
      task.status =
          (task.failedPages > 0 &&
              task.readyPages == 0 &&
              task.skippedHighResPages == 0)
          ? SrChapterTaskStatus.failed
          : SrChapterTaskStatus.completed;
      if (task.status == SrChapterTaskStatus.completed &&
          task.failedPages == 0 &&
          task.readyPages > 0) {
        await diskCache.markChapterBatchCompleted(
          comicPathWord: task.comicPathWord,
          chapterUuid: task.chapterUuid,
          chapterName: task.chapterName,
          totalPages: task.totalPages,
        );
      }
    }

    _notifyAndPersist();
  }

  Future<ChapterDetail?> _resolveChapterDetailForTask(
    SrChapterTask task,
  ) async {
    final cached = _chapterDetailCache[task.chapterScopeKey];
    if (cached != null) return cached;

    if (_chapterDetailResolver != null) {
      final resolved = await _chapterDetailResolver(
        task.comicPathWord,
        task.chapterUuid,
      );
      if (resolved != null) {
        _chapterDetailCache[task.chapterScopeKey] = resolved;
      }
      return resolved;
    }

    try {
      await _downloadManager.init();
      final downloaded = await _downloadManager.getDownloadedChapterDetail(
        task.comicPathWord,
        task.chapterUuid,
      );
      if (downloaded != null) {
        _chapterDetailCache[task.chapterScopeKey] = downloaded;
        return downloaded;
      }
    } catch (_) {}

    try {
      final online = await ApiClient().manga.getChapterDetail(
        task.comicPathWord,
        task.chapterUuid,
      );
      _chapterDetailCache[task.chapterScopeKey] = online;
      return online;
    } catch (_) {
      return null;
    }
  }

  void _onDownloadManagerChanged() {
    if (_disposed) return;
    if (_promoteDownloadedWaitingTasks()) {
      _notifyAndPersist();
      _schedulePump();
    }
  }

  bool _promoteDownloadedWaitingTasks() {
    var changed = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final task in _p2Tasks) {
      if (task.status != SrChapterTaskStatus.waitingDownload) continue;
      if (_downloadManager.isDownloaded(task.comicPathWord, task.chapterUuid)) {
        task.status = SrChapterTaskStatus.queued;
        task.updatedAtMs = now;
        _chapterDetailCache.remove(task.chapterScopeKey);
        changed = true;
      }
    }
    return changed;
  }

  void _onReaderSettingsChanged() {
    if (_disposed) return;
    unawaited(() async {
      await _refreshBatteryGuard(force: true);
      if (_guardPauseReason != SrGuardPauseReason.none &&
          _inFlightPriority == SrPriority.p2Batch) {
        _bumpGeneration();
      }
      _schedulePump();
    }());
  }

  void _attachBatteryWatcher() {
    if (_batteryReader != null || !Platform.isAndroid) return;
    try {
      _battery = Battery();
      _batterySub = _battery!.onBatteryStateChanged.listen((_) {
        unawaited(() async {
          await _refreshBatteryGuard(force: true);
          if (_guardPauseReason != SrGuardPauseReason.none &&
              _inFlightPriority == SrPriority.p2Batch) {
            _bumpGeneration();
          }
          _schedulePump();
        }());
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> _refreshBatteryGuard({bool force = false}) async {
    final chargingOnly = _readerSettings.srBgChargingOnly;
    final pauseLowBattery = _readerSettings.srBgPauseLowBattery;
    if (!chargingOnly && !pauseLowBattery) {
      if (_guardPauseReason != SrGuardPauseReason.none) {
        _guardPauseReason = SrGuardPauseReason.none;
        _notifyChanged();
      }
      return;
    }
    final now = DateTime.now();
    if (!force &&
        now.difference(_lastBatteryCheckAt) < const Duration(seconds: 30)) {
      return;
    }
    _lastBatteryCheckAt = now;

    int level = 100;
    bool charging = true;
    try {
      if (_batteryReader != null) {
        final reading = await _batteryReader();
        level = reading.level;
        charging = reading.charging;
      } else if (_battery != null) {
        level = await _battery!.batteryLevel;
        final state = await _battery!.batteryState;
        charging =
            state == BatteryState.charging ||
            state == BatteryState.full ||
            state == BatteryState.connectedNotCharging;
      }
    } catch (_) {
      // 无电池传感器（桌面/模拟器）默认放行。
      level = 100;
      charging = true;
    }

    final nextReason = chargingOnly && !charging
        ? SrGuardPauseReason.notCharging
        : (pauseLowBattery && !charging && level > 0 && level < 20
              ? SrGuardPauseReason.lowBattery
              : SrGuardPauseReason.none);
    if (nextReason != _guardPauseReason) {
      _guardPauseReason = nextReason;
      _notifyChanged();
    }
  }

  void _notifyAndPersist({bool immediate = false}) {
    if (_disposed) return;
    _notifyChanged();
    if (!_enablePersistence) return;
    if (immediate) {
      unawaited(_flushPersistQueue());
      return;
    }
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = Timer(const Duration(milliseconds: 500), () {
      _persistDebounceTimer = null;
      if (!_disposed && _enablePersistence) {
        unawaited(_enqueuePersistWrite());
      }
    });
  }

  Future<void> _flushPersistQueue() async {
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = null;
    if (!_enablePersistence) return;
    await _enqueuePersistWrite();
  }

  Future<void> _enqueuePersistWrite() {
    final snapshot = jsonEncode(<String, dynamic>{
      'version': SrQueueManager._queueStateVersion,
      'globalPaused': _globalPaused,
      'tasks': [for (final t in _p2Tasks) t.toJson()],
    });
    final next = _persistTail.catchError((_) {}).then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(SrQueueManager._keyQueueState, snapshot);
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'sr_queue.persist',
          ),
        );
      }
    });
    _persistTail = next;
    return next;
  }

  Future<void> _loadPersistedQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(SrQueueManager._keyQueueState);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      if ((decoded['version'] as num?)?.toInt() !=
          SrQueueManager._queueStateVersion) {
        return;
      }
      _globalPaused = decoded['globalPaused'] as bool? ?? false;
      final list = decoded['tasks'] as List<dynamic>? ?? const [];
      _p2Tasks.clear();
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          final task = SrChapterTask.fromJson(item);
          if (task != null) _p2Tasks.add(task);
        }
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'sr_queue.load_persisted',
        ),
      );
    }
  }
}
