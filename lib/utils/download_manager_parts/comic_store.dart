part of '../download_manager.dart';

extension DownloadManagerComicStorePart on DownloadManager {
  Map<String, dynamic> _manifestPayload() => {
    'version': DownloadManager._manifestVersion,
    'comics': _manifest.map(
      (pathWord, chapters) => MapEntry(
        pathWord,
        chapters.map(
          (chapterUuid, summary) => MapEntry(chapterUuid, summary.toJson()),
        ),
      ),
    ),
  };

  Future<void> _persistManifest({bool immediate = true}) {
    if (!immediate) {
      _manifestDirty = true;
      final waiter = _manifestNextWaiter ??= Completer<void>();
      _manifestDebounceTimer ??= Timer(
        DownloadManager._persistDebounceDelay,
        () {
          _manifestDebounceTimer = null;
          if (_manifestDirty) {
            unawaited(
              _persistManifest().catchError((Object e, StackTrace st) {
                unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
              }),
            );
          }
        },
      );
      return waiter.future;
    }

    _manifestDebounceTimer?.cancel();
    _manifestDebounceTimer = null;

    if (_manifestWriteInFlight) {
      _manifestDirty = true;
      return (_manifestNextWaiter ??= Completer<void>()).future;
    }

    _manifestDirty = false;
    _manifestWriteInFlight = true;
    final initialWaiter = _manifestNextWaiter ?? Completer<void>();
    _manifestNextWaiter = null;
    _manifestCurrentWaiter = initialWaiter;
    unawaited(_drainManifestWrites());
    return initialWaiter.future;
  }

  Future<void> _drainManifestWrites() async {
    while (true) {
      final waiter = _manifestCurrentWaiter!;
      try {
        final payload = jsonEncode(_manifestPayload());
        await _writeTextFileAtomically(_manifestFile, payload);
        if (!waiter.isCompleted) waiter.complete();
      } catch (e, st) {
        if (!waiter.isCompleted) waiter.completeError(e, st);
      }
      if (!_manifestDirty) {
        _manifestWriteInFlight = false;
        _manifestCurrentWaiter = null;
        return;
      }
      _manifestDirty = false;
      _manifestCurrentWaiter = _manifestNextWaiter ?? Completer<void>();
      _manifestNextWaiter = null;
    }
  }

  /// 等待在途与挂起防抖的清单写入落盘（重载/恢复前调用）。
  Future<void> _waitForManifestWrites() async {
    if (_manifestDebounceTimer != null) {
      _manifestDebounceTimer!.cancel();
      _manifestDebounceTimer = null;
      if (_manifestDirty) {
        try {
          await _persistManifest();
        } catch (e, st) {
          unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
        }
      }
    }
    while (_manifestWriteInFlight) {
      final current = _manifestCurrentWaiter;
      final next = _manifestNextWaiter;
      if (current != null) {
        try {
          await current.future;
        } catch (_) {}
      }
      if (next != null) {
        try {
          await next.future;
        } catch (_) {}
      }
    }
  }

  Future<void> _removeDownloadedChapter(
    String pathWord,
    String chapterUuid, {
    required bool deleteFiles,
  }) async {
    final comicChapters = _manifest[pathWord];
    if (comicChapters != null) {
      final removed = comicChapters.remove(chapterUuid) != null;
      if (comicChapters.isEmpty) {
        _manifest.remove(pathWord);
      } else {
        await _touchLocalComic(pathWord);
      }
      if (removed) _bumpCompletedRevision();
      await _persistManifest();
    }

    if (deleteFiles) {
      final dir = _chapterDirectory(pathWord, chapterUuid);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  }

  /// 准备漫画元数据与封面。
  ///
  /// 先落盘 comic.json（尚无本地封面时封面暂用远程 URL），让下载队列立即
  /// 能显示漫画名；封面文件随后在后台下载，完成后回填本地路径。
  Future<void> _ensureComicStored(String pathWord, Comic comic) async {
    final stored = _readLocalComicInfo(pathWord);
    // _readLocalComicInfo 在封面文件缺失时会将 coverPath 置 null，
    // 因此 coverPath 非空即代表本地封面可用。
    final hasLocalCover = stored?.coverPath?.isNotEmpty ?? false;

    await _comicDirectory(pathWord).create(recursive: true);
    await _writeComicMetadata(
      pathWord,
      LocalComicInfo(
        comic: comic.copyWith(
          cover: hasLocalCover ? stored!.coverPath : comic.cover,
        ),
        coverPath: hasLocalCover ? stored!.coverPath : null,
        updatedAt: DateTime.now(),
      ),
    );
    _notifyListeners();

    if (hasLocalCover) return;

    File? coverFile;
    try {
      coverFile = await _downloadCoverIfNeeded(pathWord, comic.cover);
    } catch (e) {
      debugPrint('Download comic cover failed: $e');
      return;
    }
    if (coverFile == null) return;

    // 回填前重读元数据，避免覆盖期间 _touchLocalComic 刷新的 updatedAt。
    final refreshed = _readLocalComicInfo(pathWord);
    if (refreshed == null) return;
    await _writeComicMetadata(
      pathWord,
      LocalComicInfo(
        comic: refreshed.comic.copyWith(cover: coverFile.path),
        coverPath: coverFile.path,
        updatedAt: refreshed.updatedAt,
      ),
    );
    _notifyListeners();
  }

  Future<File?> _downloadCoverIfNeeded(String pathWord, String coverUrl) async {
    if (coverUrl.isEmpty) return null;
    final comicDir = _comicDirectory(pathWord);
    await comicDir.create(recursive: true);
    final uri = Uri.parse(coverUrl);
    final request = await _httpClient
        .getUrl(uri)
        .timeout(DownloadManager._timeout);
    final response = await request.close().timeout(DownloadManager._timeout);
    if (response.statusCode != HttpStatus.ok) {
      try {
        await response.drain<void>().timeout(const Duration(seconds: 3));
      } catch (_) {}
      throw HttpException(
        'Cover download failed (${response.statusCode})',
        uri: uri,
      );
    }
    final extension = _resolveImageExtension(uri, response);
    final file = File(
      DownloadManager._joinPath([
        comicDir.path,
        '${DownloadManager._coverFileName}$extension',
      ]),
    );
    final sink = file.openWrite();
    try {
      await sink.addStream(response.timeout(DownloadManager._timeout));
    } finally {
      await sink.close();
    }
    return file;
  }

  Future<void> _touchLocalComic(
    String pathWord, {
    bool immediate = true,
  }) async {
    final info = _readLocalComicInfo(pathWord);
    if (info == null) return;
    final now = DateTime.now();
    final nextInfo = LocalComicInfo(
      comic: info.comic,
      coverPath: info.coverPath,
      updatedAt: now,
    );
    if (!immediate) {
      final last = _lastComicTouchAt[pathWord];
      if (last != null &&
          now.difference(last) < DownloadManager._comicTouchCoalesceInterval) {
        _comicInfoCache[pathWord] = nextInfo;
        _dirtyComicTouches.add(pathWord);
        return;
      }
    }
    _dirtyComicTouches.remove(pathWord);
    _lastComicTouchAt[pathWord] = now;
    await _writeComicMetadata(pathWord, nextInfo);
  }

  /// 将批量下载期间合并延后的 `comic.json` 时间戳更新统一落盘。
  Future<void> _flushDirtyComicTouches() async {
    if (_dirtyComicTouches.isEmpty) return;
    final pending = List<String>.of(_dirtyComicTouches);
    _dirtyComicTouches.clear();
    await Future.wait([
      for (final pathWord in pending)
        () async {
          final info = _comicInfoCache[pathWord];
          if (info == null || !_manifest.containsKey(pathWord)) return;
          _lastComicTouchAt[pathWord] = info.updatedAt;
          try {
            await _writeComicMetadata(pathWord, info);
          } catch (e, st) {
            unawaited(AppLogger.instance.recordWarning(e, stackTrace: st));
          }
        }(),
    ]);
  }

  Future<void> _writeComicMetadata(String pathWord, LocalComicInfo info) {
    _comicInfoCache[pathWord] = info;
    return _writeSerializedText(
      _comicMetadataWriteTails,
      pathWord,
      _comicMetadataFile(pathWord),
      jsonEncode(info.toJson()),
    );
  }

  Future<void> _writeChapterMetadata(
    String pathWord,
    String chapterUuid,
    ChapterDetail detail,
  ) => _writeSerializedText(
    _chapterMetadataWriteTails,
    _taskKey(pathWord, chapterUuid),
    _chapterMetadataFile(pathWord, chapterUuid),
    jsonEncode(detail.toDownloadJson()),
  );

  Future<void> _removeLocalComic(String pathWord) async {
    _comicInfoCache.remove(pathWord);
    _lastComicTouchAt.remove(pathWord);
    _dirtyComicTouches.remove(pathWord);
    final dir = _comicDirectory(pathWord);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// 在后台 Isolate 一次性预热所有已下载漫画的 `comic.json` 与封面路径缓存，
  /// 避免打开本地漫画页调用 [localComics] 时在 UI 线程同步读盘数百次。
  Future<void> _preloadComicInfos() async {
    final root = _rootDirectory;
    if (root == null || _manifest.isEmpty) return;
    final gen = _comicPreloadGeneration;
    final rootPath = root.path;
    final isIOS = AppPlatform.isIOS;
    final targets = <String, String>{
      for (final pathWord in _manifest.keys)
        if (!_comicInfoCache.containsKey(pathWord))
          pathWord: _comicDirectory(pathWord).path,
    };
    if (targets.isEmpty) return;
    try {
      final loaded = await Isolate.run(
        () => _preloadComicInfosSync(rootPath, targets, isIOS),
      );
      if (gen != _comicPreloadGeneration) return;
      var updated = false;
      for (final entry in loaded.entries) {
        if (!_comicInfoCache.containsKey(entry.key)) {
          _comicInfoCache[entry.key] = entry.value;
          updated = true;
        }
      }
      if (updated) _notifyListeners();
    } catch (e, st) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: st,
          source: 'downloads.preload_comics',
        ),
      );
    }
  }

  LocalComicInfo? _readLocalComicInfo(String pathWord) {
    if (_comicInfoCache.containsKey(pathWord)) {
      return _comicInfoCache[pathWord];
    }
    final file = _comicMetadataFile(pathWord);
    if (!file.existsSync()) {
      _comicInfoCache[pathWord] = null;
      return null;
    }
    try {
      final decoded = asJsonMap(jsonDecode(file.readAsStringSync()));
      if (decoded == null) {
        _comicInfoCache[pathWord] = null;
        return null;
      }
      final info = LocalComicInfo.fromJson(decoded);
      final storedCover = info.coverPath;
      if (storedCover == null || storedCover.isEmpty) {
        _comicInfoCache[pathWord] = info;
        return info;
      }
      final resolved = DownloadedFilePath.resolve(
        storedCover,
        rootPath: _rootDirectory!.path,
        directoryPath: _comicDirectory(pathWord).path,
        relocateIOSContainer: AppPlatform.isIOS,
      );
      final cover = resolved != null && File(resolved).existsSync()
          ? resolved
          : null;
      final normalized = LocalComicInfo(
        comic: info.comic.copyWith(cover: cover ?? ''),
        coverPath: cover,
        updatedAt: info.updatedAt,
      );
      _comicInfoCache[pathWord] = normalized;
      return normalized;
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'downloads.read_comic',
        ),
      );
      return null;
    }
  }

  Future<void> _resetDirectory(Directory dir) async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
  }

  File get _manifestFile => File(
    DownloadManager._joinPath([
      _rootDirectory!.path,
      DownloadManager._manifestFileName,
    ]),
  );

  Directory _comicDirectory(String pathWord) {
    return Directory(
      DownloadManager._joinPath([
        _rootDirectory!.path,
        DownloadManager._safePathSegment(pathWord),
      ]),
    );
  }

  File _comicMetadataFile(String pathWord) {
    return File(
      DownloadManager._joinPath([
        _comicDirectory(pathWord).path,
        DownloadManager._comicMetaFileName,
      ]),
    );
  }

  Directory _chapterDirectory(String pathWord, String chapterUuid) {
    return Directory(
      DownloadManager._joinPath([
        _comicDirectory(pathWord).path,
        DownloadManager._safePathSegment(chapterUuid),
      ]),
    );
  }

  File _chapterMetadataFile(String pathWord, String chapterUuid) {
    return File(
      DownloadManager._joinPath([
        _chapterDirectory(pathWord, chapterUuid).path,
        DownloadManager._chapterMetaFileName,
      ]),
    );
  }

  /// 返回漫画离线下载目录（调用前须确保已完成 [init]）。
  Directory comicDirectoryFor(String pathWord) => _comicDirectory(pathWord);

  /// 返回章节离线下载目录（调用前须确保已完成 [init]）。
  Directory chapterDirectoryFor(String pathWord, String chapterUuid) =>
      _chapterDirectory(pathWord, chapterUuid);

  /// 原子登记跨设备离线资源包导入的单部漫画元数据与章节索引。
  Future<void> registerImportedComicAndChapters({
    required String pathWord,
    LocalComicInfo? comicInfo,
    required List<DownloadedChapterSummary> chapters,
    required bool overwriteExisting,
  }) => registerImportedBatch([
    (pathWord: pathWord, comicInfo: comicInfo, chapters: chapters),
  ], overwriteExisting: overwriteExisting);

  /// 批量登记跨设备离线资源包导入的多部漫画与章节索引：只做一次全量 manifest 写盘与通知。
  Future<void> registerImportedBatch(
    List<
      ({
        String pathWord,
        LocalComicInfo? comicInfo,
        List<DownloadedChapterSummary> chapters,
      })
    >
    items, {
    required bool overwriteExisting,
  }) async {
    if (items.isEmpty) return;
    await init();
    var manifestChanged = false;
    for (final item in items) {
      if (item.comicInfo != null) {
        final existingInfo = _readLocalComicInfo(item.pathWord);
        if (overwriteExisting || existingInfo == null) {
          await _comicDirectory(item.pathWord).create(recursive: true);
          await _writeComicMetadata(item.pathWord, item.comicInfo!);
        }
      }
      if (item.chapters.isNotEmpty) {
        final bucket = _manifest.putIfAbsent(
          item.pathWord,
          () => <String, DownloadedChapterSummary>{},
        );
        for (final summary in item.chapters) {
          if (overwriteExisting || !bucket.containsKey(summary.chapterUuid)) {
            bucket[summary.chapterUuid] = summary;
            manifestChanged = true;
          }
        }
      }
    }
    if (manifestChanged) {
      _bumpCompletedRevision();
      await _persistManifest();
    }
    _notifyListeners();
  }
}

Map<String, LocalComicInfo?> _preloadComicInfosSync(
  String rootPath,
  Map<String, String> comicDirByPathWord,
  bool isIOS,
) {
  final result = <String, LocalComicInfo?>{};
  for (final entry in comicDirByPathWord.entries) {
    final comicDirPath = entry.value;
    final file = File(
      '$comicDirPath${Platform.pathSeparator}${DownloadManager._comicMetaFileName}',
    );
    if (!file.existsSync()) {
      result[entry.key] = null;
      continue;
    }
    try {
      final decoded = asJsonMap(jsonDecode(file.readAsStringSync()));
      if (decoded == null) {
        result[entry.key] = null;
        continue;
      }
      final info = LocalComicInfo.fromJson(decoded);
      final storedCover = info.coverPath;
      if (storedCover == null || storedCover.isEmpty) {
        result[entry.key] = info;
        continue;
      }
      final resolved = DownloadedFilePath.resolve(
        storedCover,
        rootPath: rootPath,
        directoryPath: comicDirPath,
        relocateIOSContainer: isIOS,
      );
      final cover = resolved != null && File(resolved).existsSync()
          ? resolved
          : null;
      result[entry.key] = LocalComicInfo(
        comic: info.comic.copyWith(cover: cover ?? ''),
        coverPath: cover,
        updatedAt: info.updatedAt,
      );
    } catch (_) {
      // 跳过异常条目，留待按需读取时记录告警。
    }
  }
  return result;
}
