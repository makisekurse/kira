import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../api/api_client.dart';
import '../../l10n/app_localizations.dart';
import '../../models/chapter.dart';
import '../../models/comic.dart' hide Theme;
import '../../repositories/comic_detail_repository.dart';
import '../../theme/app_icon_sizes.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_status_colors.dart';
import '../../utils/app_logger.dart';
import '../../utils/download_manager.dart';
import '../../utils/network_error.dart';
import '../../utils/reading_history.dart';
import '../../widgets/error_retry_view.dart';
import '../../widgets/select_tile.dart';

/// 目录弹层「漫画详情」按钮的返回哨兵：阅读页收到后退出阅读、回到漫画详情页。
class ReaderCatalogExit {
  const ReaderCatalogExit();
}

const readerCatalogExit = ReaderCatalogExit();

/// 目录弹层选章结果。
class ReaderContentsSelection {
  final String chapterUuid;
  final String group;
  final int chapterListPage;

  const ReaderContentsSelection({
    required this.chapterUuid,
    required this.group,
    required this.chapterListPage,
  });
}

/// 单次阅读会话内复用的目录缓存，避免重复打开目录弹层时每次重新请求网络。
class ReaderContentsSessionCache {
  Comic? comic;
  bool comicFetched = false;
  final Map<String, ({List<Chapter> list, int total, bool fromDiskCache})>
  pages = {};
  bool reversed = false;
}

/// 漫画阅读器内目录底部弹层：在阅读画面之上直接切换分组、分页与章节，
/// 底部保留「漫画详情」入口用于退出阅读并回到漫画详情页。
class ReaderContentsSheet extends StatefulWidget {
  static const int pageSize = 100;

  const ReaderContentsSheet({
    super.key,
    required this.pathWord,
    required this.currentChapterUuid,
    this.comicName,
    this.initialGroup,
    this.initialChapterListPage,
    this.currentChapterIndex,
    this.sessionCache,
    this.downloads,
    this.downloadedChapters,
  });

  final String pathWord;
  final String currentChapterUuid;
  final String? comicName;
  final String? initialGroup;
  final int? initialChapterListPage;
  final int? currentChapterIndex;
  final ReaderContentsSessionCache? sessionCache;
  final DownloadManager? downloads;
  final List<DownloadedChapterSummary>? downloadedChapters;

  @override
  State<ReaderContentsSheet> createState() => _ReaderContentsSheetState();
}

class _ReaderContentsSheetState extends State<ReaderContentsSheet> {
  final _api = ApiClient();
  late final _repo = ComicDetailRepository(widget.pathWord);
  late final DownloadManager _downloads = widget.downloads ?? DownloadManager();
  late final ReaderContentsSessionCache _cache =
      widget.sessionCache ?? ReaderContentsSessionCache();

  Comic? _comic;
  late String _selectedGroup;
  late int _chapterPage;
  late bool _reversed;
  List<Chapter> _chapters = const [];
  int _chapterTotal = 0;
  Set<String> _readChapterUuids = const {};
  Set<String> _downloadedChapterIds = const {};

  bool _groupsLoading = false;
  bool _loadingChapters = true;
  bool _offlineFallback = false;
  Object? _loadError;
  int _chapterRequestSerial = 0;
  int _listRevision = 0;
  final _itemScrollController = ItemScrollController();

  @override
  void initState() {
    super.initState();
    _comic = _cache.comic;
    _reversed = _cache.reversed;
    final preferredGroup = widget.initialGroup?.trim() ?? '';
    _selectedGroup = preferredGroup.isNotEmpty
        ? preferredGroup
        : ReadingHistory.defaultGroup;

    final hitPage = _findCachedPageForChapter(_selectedGroup);
    if (hitPage != null) {
      _chapterPage = hitPage;
    } else {
      _chapterPage = _estimateInitialPage(
        recordedPage: widget.initialChapterListPage,
        chapterIndex: widget.currentChapterIndex,
        total: _comic?.groups?[_selectedGroup]?.count ?? 0,
      );
    }

    final initialCached = _cache.pages[_pageKey(_selectedGroup, _chapterPage)];
    if (initialCached != null) {
      _chapters = initialCached.list;
      _chapterTotal = initialCached.total;
      _loadingChapters = false;
    }

    unawaited(_bootstrap());
  }

  String _pageKey(String group, int page) => '$group:$page';

  int? _findCachedPageForChapter(String group) {
    final prefix = '$group:';
    for (final entry in _cache.pages.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      if (entry.value.list.any((c) => c.uuid == widget.currentChapterUuid)) {
        return int.tryParse(entry.key.substring(prefix.length));
      }
    }
    return null;
  }

  int _estimateInitialPage({
    int? recordedPage,
    int? chapterIndex,
    int total = 0,
  }) {
    final raw =
        (chapterIndex != null && chapterIndex >= ReaderContentsSheet.pageSize)
        ? chapterIndex ~/ ReaderContentsSheet.pageSize
        : (recordedPage ?? 0);
    return _normalizePage(raw, total);
  }

  int _normalizePage(int page, int total) {
    if (page <= 0) return 0;
    if (total <= 0) return page;
    final totalPages = (total / ReaderContentsSheet.pageSize).ceil();
    if (page >= totalPages) return totalPages - 1;
    return page;
  }

  String _resolveGroup(Comic? comic, {String? preferredGroup}) {
    final groups = comic?.groups;
    if (groups != null && groups.isNotEmpty) {
      if (preferredGroup != null && groups.containsKey(preferredGroup)) {
        return preferredGroup;
      }
      return groups.keys.first;
    }
    return preferredGroup != null && preferredGroup.isNotEmpty
        ? preferredGroup
        : ReadingHistory.defaultGroup;
  }

  Future<void> _bootstrap() async {
    ComicDetailData? diskCached;
    try {
      diskCached = await _repo.loadFromCache();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.contents.load_cache',
        ),
      );
    }

    try {
      await _downloads.init();
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.contents.init_downloads',
        ),
      );
    }

    if (!mounted) return;

    var resolvedGroup = _selectedGroup;
    var resolvedPage = _chapterPage;
    var matchedFromDisk = false;

    if (diskCached != null) {
      if (_comic == null) {
        _comic = diskCached.comic;
        _cache.comic = diskCached.comic;
      }
      final cachedGroup = diskCached.selectedGroup.trim();
      if ((widget.initialGroup == null ||
              widget.initialGroup!.trim().isEmpty) &&
          cachedGroup.isNotEmpty) {
        resolvedGroup = cachedGroup;
      }
      if (diskCached.chapters.isNotEmpty && cachedGroup.isNotEmpty) {
        final key = _pageKey(cachedGroup, diskCached.chapterPage);
        _cache.pages.putIfAbsent(
          key,
          () => (
            list: diskCached!.chapters,
            total: diskCached.chapterTotal,
            fromDiskCache: true,
          ),
        );
        final containsCurrent = diskCached.chapters.any(
          (c) => c.uuid == widget.currentChapterUuid,
        );
        if (containsCurrent &&
            (cachedGroup == resolvedGroup ||
                widget.initialGroup == null ||
                widget.initialGroup!.trim().isEmpty)) {
          resolvedGroup = cachedGroup;
          resolvedPage = diskCached.chapterPage;
          matchedFromDisk = true;
        }
      }
    }

    resolvedGroup = _resolveGroup(_comic, preferredGroup: resolvedGroup);

    ReadingRecord? history;
    try {
      history = await ReadingHistory.get(widget.pathWord, group: resolvedGroup);
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.contents.load_history',
        ),
      );
    }
    if (!mounted) return;

    if (!matchedFromDisk) {
      final hitCachedPage = _findCachedPageForChapter(resolvedGroup);
      if (hitCachedPage != null) {
        resolvedPage = hitCachedPage;
      } else {
        resolvedPage = _estimateInitialPage(
          recordedPage:
              widget.initialChapterListPage ??
              history?.chapterListPage ??
              (diskCached?.selectedGroup == resolvedGroup
                  ? diskCached?.chapterPage
                  : null),
          chapterIndex: widget.currentChapterIndex,
          total: _comic?.groups?[resolvedGroup]?.count ?? 0,
        );
      }
    }

    final downloadedIds = widget.downloadedChapters != null
        ? widget.downloadedChapters!.map((item) => item.chapterUuid).toSet()
        : _downloads.downloadedChapterIds(widget.pathWord);
    setState(() {
      _selectedGroup = resolvedGroup;
      _chapterPage = resolvedPage;
      _readChapterUuids = <String>{...?history?.readChapterUuids};
      _downloadedChapterIds = downloadedIds;
    });

    if ((_comic == null || (_comic!.groups?.isEmpty ?? true)) &&
        !_cache.comicFetched) {
      unawaited(_loadComicGroups());
    }

    final cachedEntry = _cache.pages[_pageKey(resolvedGroup, resolvedPage)];
    if (cachedEntry != null) {
      final containsCurrent = cachedEntry.list.any(
        (c) => c.uuid == widget.currentChapterUuid,
      );
      setState(() {
        _chapters = cachedEntry.list;
        _chapterTotal = cachedEntry.total;
        _loadingChapters = false;
        _offlineFallback = false;
        _loadError = null;
        _listRevision++;
      });
      // 若磁盘缓存里不含当前章（例如漫画刚更新了新话），静默后台拉新该页。
      if (cachedEntry.fromDiskCache && !containsCurrent) {
        unawaited(
          _loadChapterPage(
            resolvedPage,
            group: resolvedGroup,
            forceRefresh: true,
            keepVisible: true,
          ),
        );
      }
      return;
    }

    await _loadChapterPage(resolvedPage, group: resolvedGroup);
  }

  Future<void> _loadComicGroups() async {
    if (_groupsLoading) return;
    setState(() => _groupsLoading = true);
    try {
      final data = await _repo.load();
      if (!mounted) return;
      _cache.comic = data.comic;
      _cache.comicFetched = true;
      setState(() {
        _comic = data.comic;
        _groupsLoading = false;
      });
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.contents.load_groups',
        ),
      );
      if (mounted) setState(() => _groupsLoading = false);
    }
  }

  Future<void> _loadReadHistoryForGroup(String group) async {
    try {
      final record = await ReadingHistory.get(widget.pathWord, group: group);
      if (!mounted || group != _selectedGroup) return;
      setState(() {
        _readChapterUuids = <String>{...?record?.readChapterUuids};
      });
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.contents.load_group_history',
        ),
      );
    }
  }

  Future<void> _loadChapterPage(
    int page, {
    String? group,
    bool forceRefresh = false,
    bool keepVisible = false,
  }) async {
    final targetGroup = group ?? _selectedGroup;
    final key = _pageKey(targetGroup, page);
    if (!forceRefresh) {
      final cached = _cache.pages[key];
      if (cached != null) {
        setState(() {
          _selectedGroup = targetGroup;
          _chapterPage = page;
          _chapters = cached.list;
          _chapterTotal = cached.total;
          _loadingChapters = false;
          _offlineFallback = false;
          _loadError = null;
          _listRevision++;
        });
        return;
      }
    }

    final serial = ++_chapterRequestSerial;
    setState(() {
      _selectedGroup = targetGroup;
      _chapterPage = page;
      _loadingChapters = true;
      _loadError = null;
      if (!keepVisible) {
        _offlineFallback = false;
        _chapters = const [];
      }
    });

    try {
      final result = await _api.manga.getChapterList(
        widget.pathWord,
        group: targetGroup,
        offset: page * ReaderContentsSheet.pageSize,
      );
      if (!mounted || serial != _chapterRequestSerial) return;
      _cache.pages[key] = (
        list: result.list,
        total: result.total,
        fromDiskCache: false,
      );
      setState(() {
        _chapters = result.list;
        _chapterTotal = result.total;
        _loadingChapters = false;
        _offlineFallback = false;
        _loadError = null;
        _listRevision++;
      });
    } catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: 'reader.contents.load_chapters',
        ),
      );
      if (!mounted || serial != _chapterRequestSerial) return;
      if (keepVisible && _chapters.isNotEmpty) {
        setState(() => _loadingChapters = false);
        return;
      }
      final fallback = _buildOfflineFallbackChapters(targetGroup);
      setState(() {
        _loadingChapters = false;
        _loadError = error;
        if (fallback.isNotEmpty) {
          _chapters = fallback;
          _chapterTotal = fallback.length;
          _chapterPage = 0;
          _offlineFallback = true;
          _listRevision++;
        } else {
          _offlineFallback = false;
        }
      });
    }
  }

  List<Chapter> _buildOfflineFallbackChapters(String group) {
    final all =
        widget.downloadedChapters ??
        _downloads.downloadedChapters(widget.pathWord);
    if (all.isEmpty) return const [];
    final matching = all.where((item) => item.chapterGroup == group).toList();
    final summaries = matching.isNotEmpty ? matching : all;
    return summaries
        .map(
          (summary) => Chapter(
            uuid: summary.chapterUuid,
            index: summary.chapterIndex,
            name: summary.chapterName,
            size: summary.pageCount,
            ordered: summary.chapterOrder,
          ),
        )
        .toList(growable: false);
  }

  int get _effectiveTotal {
    if (_chapterTotal > 0) return _chapterTotal;
    final groupCount = _comic?.groups?[_selectedGroup]?.count ?? 0;
    if (groupCount > 0) return groupCount;
    return _chapters.length;
  }

  int get _totalPages => _effectiveTotal <= 0
      ? 0
      : (_effectiveTotal / ReaderContentsSheet.pageSize).ceil();

  void _selectGroup(String group) {
    if (group == _selectedGroup) return;
    final cachedPage = _findCachedPageForChapter(group) ?? 0;
    unawaited(_loadReadHistoryForGroup(group));
    unawaited(_loadChapterPage(cachedPage, group: group));
  }

  void _toggleSort() {
    setState(() {
      _reversed = !_reversed;
      _cache.reversed = _reversed;
      _listRevision++;
    });
  }

  String _headerTitle(AppLocalizations l10n) {
    final comicName = (_comic?.name ?? widget.comicName ?? '').trim();
    if (comicName.isNotEmpty) return comicName;
    final groupName = _comic?.groups?[_selectedGroup]?.name.trim() ?? '';
    if (groupName.isNotEmpty) return groupName;
    return l10n.readerContentsDefaultGroup;
  }

  Widget _buildHeader(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    ColorScheme cs,
  ) {
    final groups = _comic?.groups;
    final hasMultipleGroups = groups != null && groups.length > 1;
    final count = _effectiveTotal;

    Widget leading;
    if (hasMultipleGroups) {
      final choices = <String, String>{
        for (final entry in groups.entries)
          entry.key: entry.value.count > 0
              ? '${entry.value.name} (${entry.value.count})'
              : entry.value.name,
      };
      choices.putIfAbsent(
        _selectedGroup,
        () => l10n.readerContentsDefaultGroup,
      );
      leading = Align(
        alignment: AlignmentDirectional.centerStart,
        child: SelectTile<String>(
          key: ValueKey('reader-toc-group-$_selectedGroup'),
          value: _selectedGroup,
          leadingIcon: Icons.menu_book_outlined,
          menuMaxCharacters: 10,
          items: [
            for (final choice in choices.entries)
              SelectItem(choice.key, choice.value),
          ],
          onChanged: _selectGroup,
        ),
      );
    } else {
      leading = Row(
        children: [
          Flexible(
            child: Text(
              _headerTitle(l10n),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (count > 0) ...[
            const SizedBox(width: AppSpacing.sm),
            Text(
              l10n.readerContentsChapterCount(count),
              style: theme.textTheme.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: leading),
        IconButton(
          key: const ValueKey('reader-toc-sort'),
          tooltip: _reversed ? l10n.sortReverse : l10n.sortNormal,
          onPressed: _toggleSort,
          icon: Icon(
            _reversed ? Icons.arrow_downward : Icons.arrow_upward,
            size: AppIconSize.lg,
          ),
        ),
        IconButton(
          key: const ValueKey('reader-toc-close'),
          tooltip: l10n.closeButton,
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }

  Widget _buildPaginationBar(ColorScheme cs, ThemeData theme) {
    final total = _effectiveTotal;
    final pageCount = _totalPages;
    final shape = RoundedRectangleBorder(borderRadius: AppRadius.mdR);

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.sm),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: pageCount,
          separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
          itemBuilder: (_, page) {
            final start = page * ReaderContentsSheet.pageSize + 1;
            final end = math.min(
              (page + 1) * ReaderContentsSheet.pageSize,
              total,
            );
            final selected = page == _chapterPage;
            return FilledButton(
              key: ValueKey('reader-toc-page-$page'),
              onPressed: selected
                  ? () {}
                  : () => unawaited(_loadChapterPage(page)),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                backgroundColor: selected
                    ? cs.primary
                    : cs.surfaceContainerHigh,
                foregroundColor: selected ? cs.onPrimary : cs.onSurfaceVariant,
                shape: shape,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                textStyle: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              child: Text('$start–$end'),
            );
          },
        ),
      ),
    );
  }

  Widget _buildOfflineBanner(
    AppLocalizations l10n,
    ThemeData theme,
    ColorScheme cs,
  ) {
    final warning = AppStatusColors.warning(cs);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.sm),
      child: Container(
        key: const ValueKey('reader-toc-offline-banner'),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: AppStatusColors.fill(warning),
          borderRadius: AppRadius.mdR,
        ),
        child: Row(
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: AppIconSize.sm,
              color: warning,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                l10n.readerContentsOfflineHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: warning),
              ),
            ),
            TextButton(
              key: const ValueKey('reader-toc-offline-retry'),
              onPressed: () =>
                  unawaited(_loadChapterPage(_chapterPage, forceRefresh: true)),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(l10n.retryButton),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    ColorScheme cs,
  ) {
    if (_loadingChapters && _chapters.isEmpty) {
      return const Center(child: ExpressiveLoadingIndicator());
    }
    if (_loadError != null && _chapters.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: ErrorRetryView(
            message: NetworkError.message(_loadError!, l10n: l10n),
            onRetry: () =>
                unawaited(_loadChapterPage(_chapterPage, forceRefresh: true)),
          ),
        ),
      );
    }
    if (_chapters.isEmpty) {
      return Center(child: Text(l10n.readerContentsEmpty));
    }

    final indexed = _chapters.indexed.toList(growable: false);
    final display = _reversed
        ? indexed.reversed.toList(growable: false)
        : indexed;
    final currentRow = display.indexWhere(
      (entry) => entry.$2.uuid == widget.currentChapterUuid,
    );

    return ScrollablePositionedList.builder(
      key: ValueKey(
        'reader-toc-list-$_selectedGroup-$_chapterPage-$_reversed-$_listRevision',
      ),
      itemScrollController: _itemScrollController,
      initialScrollIndex: currentRow > 4 ? currentRow - 1 : 0,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      itemCount: display.length,
      itemBuilder: (context, row) {
        final (originalIndex, chapter) = display[row];
        final selected = chapter.uuid == widget.currentChapterUuid;
        final isRead = _readChapterUuids.contains(chapter.uuid);
        final isDownloaded = _downloadedChapterIds.contains(chapter.uuid);
        final ordinal = _offlineFallback
            ? originalIndex + 1
            : _chapterPage * ReaderContentsSheet.pageSize + originalIndex + 1;
        final ordinalText = ordinal < 100
            ? '$ordinal'.padLeft(2, '0')
            : '$ordinal';

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Material(
            color: selected ? cs.secondaryContainer : Colors.transparent,
            borderRadius: AppRadius.mdR,
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: ValueKey('reader-toc-chapter-${chapter.uuid}'),
              selected: selected,
              selectedColor: cs.onSecondaryContainer,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
              ),
              leading: Text(
                ordinalText,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected
                      ? cs.onSecondaryContainer
                      : cs.onSurfaceVariant,
                ),
              ),
              title: Text(
                chapter.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: selected
                      ? cs.onSecondaryContainer
                      : isRead
                      ? cs.onSurfaceVariant
                      : cs.onSurface,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
              trailing: (chapter.size > 0 || isDownloaded)
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (chapter.size > 0)
                          Text(
                            '${chapter.size}P',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: selected
                                  ? cs.onSecondaryContainer.withValues(
                                      alpha: 0.8,
                                    )
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        if (isDownloaded) ...[
                          if (chapter.size > 0)
                            const SizedBox(width: AppSpacing.sm),
                          Icon(
                            Icons.download_done_rounded,
                            size: AppIconSize.sm,
                            color: selected
                                ? cs.onSecondaryContainer
                                : AppStatusColors.success(cs),
                          ),
                        ],
                      ],
                    )
                  : null,
              onTap: () => Navigator.of(context).pop(
                ReaderContentsSelection(
                  chapterUuid: chapter.uuid,
                  group: _selectedGroup,
                  chapterListPage: _chapterPage,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final showProgress =
        _groupsLoading || (_loadingChapters && _chapters.isNotEmpty);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(context, l10n, theme, cs),
          const SizedBox(height: AppSpacing.xs),
          SizedBox(
            height: 2,
            child: showProgress ? const LinearProgressIndicator() : null,
          ),
          if (!_offlineFallback && _totalPages > 1)
            _buildPaginationBar(cs, theme),
          if (_offlineFallback) _buildOfflineBanner(l10n, theme, cs),
          const Divider(height: 1),
          Expanded(child: _buildBody(context, l10n, theme, cs)),
          // 独立底部操作区，不遮挡章节列表，点击可退出阅读回到漫画详情页。
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FloatingActionButton.extended(
                key: const ValueKey('reader-toc-catalog'),
                heroTag: 'reader-toc-catalog',
                tooltip: l10n.readerComicDetail,
                icon: const Icon(Icons.library_books_outlined),
                label: Text(l10n.readerComicDetail),
                onPressed: () => Navigator.of(context).pop(readerCatalogExit),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
