part of '../novel_reader_page.dart';

extension _NovelReaderStatsPart on _NovelReaderPageState {
  bool get _canCollectReadingStats =>
      !_disposed &&
      !_loading &&
      _statsForeground &&
      (_statsRoute?.isCurrent ?? true) &&
      ReadingStats.isEnabled &&
      !_statsIncognito &&
      !_suppressStatsAfterJump &&
      _sliderValue == null;

  ReadingDurationTracker _createNovelDurationTracker() {
    return ReadingDurationTracker(
      isNovel: true,
      onRecordInterval: (seconds, startedAt, endedAt) {
        final book = _currentStatsBook();
        final name = (book?.name.trim().isNotEmpty == true)
            ? book!.name.trim()
            : _fallbackName;
        final tags = book?.themes
            .map((tag) => tag.name)
            .where((n) => n.trim().isNotEmpty)
            .toList(growable: false);
        final authors = book?.authors
            .map((author) => author.name)
            .where((n) => n.trim().isNotEmpty)
            .toList(growable: false);
        return ReadingStats.recordReadingDuration(
          seconds: seconds,
          isNovel: true,
          startedAt: startedAt,
          recordedAt: endedAt,
          pathWord: _pathWord,
          workName: name,
          tags: tags,
          authors: authors,
          source: _offline ? 'local' : 'online',
        );
      },
    );
  }

  NovelBook? _currentStatsBook() {
    final activeVolId = _currentVolumeId;
    return (_stackContents[activeVolId] ?? _content)?.detail.book ??
        _accessDetail?.book;
  }

  void _syncReadingDurationTracker() {
    final active =
        !_disposed &&
        !_loading &&
        _statsForeground &&
        (_statsRoute?.isCurrent ?? true) &&
        ReadingStats.isEnabled &&
        !_statsIncognito &&
        _error == null &&
        _document != null &&
        _document!.itemCount > 0;
    _durationTracker.setActive(active);
  }

  void _setStatsIncognito(bool value) {
    if (_statsIncognito == value) return;
    _refresh(() => _statsIncognito = value);
    _syncReadingDurationTracker();
    if (!value) _sampleReadingStats();
  }

  void _initializeReadingStats() {
    if (!ReadingStats.isEnabled) return;
    _statsQueue = _statsQueue.then((_) async {
      try {
        await ReadingStats.initializeNovelsFromHistory();
      } catch (error, stack) {
        _warn(error, stack, 'stats.initialize');
      }
    });
  }

  void _onReadingStatsSettingChanged() {
    final enabled = ReadingStats.isEnabled;
    if (enabled == _statsEnabled) return;
    _statsEnabled = enabled;
    if (enabled) _initializeReadingStats();
    _syncReadingDurationTracker();
    _refresh(() {});
  }

  void _sampleReadingStats() {
    if (!_canCollectReadingStats) return;
    if (_paged) {
      _pageViewKey.currentState?.sampleVisibleText();
    } else {
      _viewportKey.currentState?.sampleVisibleText();
    }
  }

  void _recordVisibleText(List<NovelVisibleTextRange> ranges) {
    if (!_canCollectReadingStats) return;
    _durationTracker.markActivity();
    final pathWord = _pathWord;
    final readAt = DateTime.now();
    final source = _offline ? 'local' : 'online';
    // 所有身份和原文引用在同步阶段捕获，异步排队不再读取新卷/新书状态。
    final records = [
      for (final range in ranges)
        if (!range.paragraph.entry.isImage && range.end > range.start)
          (
            range: range,
            volumeId: range.paragraph.volumeId.isEmpty
                ? _volumeId
                : range.paragraph.volumeId,
            book: (_stackContents[range.paragraph.volumeId] ?? _content)
                ?.detail
                .book,
          ),
    ];
    final fallbackName = _fallbackName;
    _statsQueue = _statsQueue.then((_) async {
      for (final record in records) {
        try {
          await ReadingStats.recordNovelReading(
            pathWord: pathWord,
            volumeId: record.volumeId,
            entryIndex: record.range.paragraph.entry.entryIndex,
            paragraphIndex: record.range.paragraph.paragraphIndex,
            text: record.range.paragraph.text,
            start: record.range.start,
            end: record.range.end,
            novelName: record.book?.name.isNotEmpty == true
                ? record.book!.name
                : fallbackName,
            tags: record.book?.themes.map((tag) => tag.name).toList(),
            authors: record.book?.authors.map((a) => a.name).toList(),
            source: source,
            readAt: readAt,
          );
        } catch (error, stack) {
          _warn(error, stack, 'stats.record');
        }
      }
    });
  }

  Future<void> _flushReadingStats() async {
    try {
      await _durationTracker.flush();
      await _statsQueue;
      await ReadingStats.flush();
    } catch (error, stack) {
      _warn(error, stack, 'stats.flush');
    }
  }

  /// 离页销毁专用：严格串联进度落盘、时长终结与统计队列，确保最后一段时长立即可靠写盘。
  Future<void> _disposeReadingStats() async {
    try {
      await _flush(flushStats: false);
      await _durationTracker.dispose();
      await _statsQueue;
      await ReadingStats.flush();
    } catch (error, stack) {
      _warn(error, stack, 'stats.dispose');
    }
  }
}
