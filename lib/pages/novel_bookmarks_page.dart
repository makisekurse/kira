import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material3_expressive_loading_indicator/material3_expressive_loading_indicator.dart';

import '../api/novel/novel_api.dart' show novelErrorMessage;
import '../l10n/app_localizations.dart';
import '../models/novel_reading_progress.dart';
import '../providers/novel_providers.dart';
import '../routing/app_router.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/novel_bookmark_store.dart';
import '../utils/novel_chapter_display.dart';
import '../utils/novel_reading_store.dart';
import '../utils/screen_layout.dart';
import '../utils/time_format.dart';
import '../utils/toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/bookmark_group_card.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/novel_widgets.dart';

/// 统一书签页的轻小说分页，不查询网络目录，也不改写最后阅读进度。
class NovelBookmarksPage extends ConsumerStatefulWidget {
  const NovelBookmarksPage({
    super.key,
    required this.onChanged,
    this.query = '',
  });

  final VoidCallback onChanged;

  /// 宿主页搜索框的关键词，空串表示不过滤。
  final String query;

  @override
  ConsumerState<NovelBookmarksPage> createState() => NovelBookmarksPageState();
}

class NovelBookmarksPageState extends ConsumerState<NovelBookmarksPage>
    with AutomaticKeepAliveClientMixin {
  late final NovelBookmarkStore _store;
  ScaffoldMessengerState? _messenger;
  bool _loading = true;
  bool _failed = false;
  Object? _loadError;
  bool _updating = false;

  bool get hasBookmarks =>
      !_loading && !_updating && _store.bookmarks.isNotEmpty;

  /// 每部轻小说的本地阅读进度（null 表示查过但没有），供组头「继续阅读」。
  final Map<String, NovelReadingProgress?> _history = {};
  final Set<String> _fetchingHistory = {};
  final Set<String> _queuedHistoryBatch = {};
  bool _historyBatchScheduled = false;

  List<NovelBookmark>? _cachedSourceBookmarks;
  List<NovelBookmarkGroup>? _cachedSourceGroups;
  String? _cachedQuery;
  List<MapEntry<String, List<NovelBookmark>>> _cachedGroups = const [];
  Map<String, NovelBookmarkGroup> _groupMetaByPath = const {};
  Map<String, String> _groupNameByPath = const {};
  Map<String, String> _groupCoverByPath = const {};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _store = ref.read(novelBookmarkStoreProvider)..addListener(_onStoreChanged);
    NovelReadingStore.changes.addListener(_onHistoryChanged);
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _messenger?.clearSnackBars();
    NovelReadingStore.changes.removeListener(_onHistoryChanged);
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
  }

  /// 阅读进度变化（包括在别处阅读）时丢弃缓存，下次 build 重新查询。
  void _onHistoryChanged() {
    if (!mounted || _history.isEmpty) return;
    setState(_history.clear);
  }

  void _scheduleHistoryLoad(String pathWord) {
    if (_history.containsKey(pathWord) || _fetchingHistory.contains(pathWord)) {
      return;
    }
    _queuedHistoryBatch.add(pathWord);
    if (_historyBatchScheduled) return;
    _historyBatchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _historyBatchScheduled = false;
      if (!mounted || _queuedHistoryBatch.isEmpty) return;
      final batch = _queuedHistoryBatch
          .where((p) => !_history.containsKey(p) && _fetchingHistory.add(p))
          .toList();
      _queuedHistoryBatch.clear();
      if (batch.isEmpty) return;
      unawaited(_loadHistoryBatch(batch));
    });
  }

  Future<void> _loadHistoryBatch(List<String> pathWords) async {
    final store = ref.read(novelReadingStoreProvider);
    final results = <String, NovelReadingProgress?>{};
    try {
      await Future.wait(
        pathWords.map((pathWord) async {
          try {
            results[pathWord] = await store.readProgress(pathWord);
          } catch (error, stack) {
            _logFailure(error, stack);
          }
        }),
      );
      if (!mounted || results.isEmpty) return;
      setState(() => _history.addAll(results));
    } finally {
      _fetchingHistory.removeAll(pathWords);
    }
  }

  /// 组头「继续阅读」：直接跳到该轻小说的本地阅读位置。
  Future<void> _continueReading(String pathWord) async {
    final progress = _history[pathWord];
    if (progress == null) return;
    _messenger?.clearSnackBars();
    await context.pushNamed(
      AppRoutes.novelReader,
      pathParameters: {
        'pathWord': progress.pathWord,
        'volumeId': progress.volumeId,
      },
      extra: NovelReaderExtra(
        name: progress.name,
        cover: progress.cover,
        entryIndex: progress.entryIndex,
        initialParagraphIndex: progress.paragraphIndex,
        initialParagraphAlignment: progress.paragraphAlignment,
        noDetailBelow: true,
      ),
    );
    if (!mounted) return;
    // 返回时进度已更新：丢缓存重查，下次仍从最新位置继续。
    setState(() => _history.remove(pathWord));
  }

  Future<void> _load({bool refresh = false}) async {
    try {
      if (refresh) {
        await _store.reload();
      } else {
        await _store.ensureLoaded();
      }
      if (mounted) setState(() => _failed = false);
    } catch (error, stack) {
      _logFailure(error, stack);
      if (mounted) {
        setState(() {
          _failed = true;
          _loadError = error;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        widget.onChanged();
      }
    }
  }

  void _logFailure(Object error, StackTrace stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        'Novel bookmark page operation failed (${error.runtimeType})',
        stackTrace: stack,
        source: 'novel_bookmarks_page',
      ),
    );
  }

  Future<void> _update(
    Future<List<NovelBookmark>> Function() action, {
    bool undo = false,
    List<NovelBookmarkGroup> removedGroups = const [],
  }) async {
    if (_updating) return;
    setState(() => _updating = true);
    widget.onChanged();
    try {
      final removed = await action();
      if (mounted &&
          !undo &&
          (removed.isNotEmpty || removedGroups.isNotEmpty)) {
        _showUndo(removed, removedGroups: removedGroups);
      }
    } catch (error, stack) {
      _logFailure(error, stack);
      if (mounted) {
        showToast(
          context,
          AppLocalizations.of(
            context,
          )!.bookmarksUpdateFailedDetail(novelErrorMessage(error)),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _updating = false);
        widget.onChanged();
      }
    }
  }

  Future<void> _remove(NovelBookmark bookmark) => _update(() async {
    final removed = await _store.remove(bookmark.id);
    return removed == null ? const [] : [removed];
  });

  Future<void> _clearGroup(String pathWord) {
    final group = _groupMetaOf(pathWord);
    return _update(
      () => _store.removeGroup(pathWord),
      removedGroups: group != null ? [group] : const [],
    );
  }

  Future<void> clearAll() async {
    if (!hasBookmarks) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.bookmarksClearTitle,
      content: l10n.bookmarksTabClearContent(l10n.novelTitle),
      confirmLabel: l10n.cacheClearButton,
    );
    if (confirmed && mounted) await _update(_store.clear);
  }

  void _showUndo(
    List<NovelBookmark> removed, {
    List<NovelBookmarkGroup> removedGroups = const [],
  }) {
    final l10n = AppLocalizations.of(context)!;
    final style = TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onInverseSurface,
    );
    _messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.fixed,
          duration: const Duration(seconds: 5),
          content: Row(
            children: [
              Expanded(
                child: Text(
                  removed.length <= 1
                      ? l10n.bookmarkDeleted
                      : l10n.bookmarksGroupDeleted(removed.length),
                ),
              ),
              TextButton(
                style: style,
                onPressed: () {
                  _messenger?.hideCurrentSnackBar();
                  unawaited(
                    _update(() async {
                      await _store.restoreAll(removed, groups: removedGroups);
                      return const [];
                    }, undo: true),
                  );
                },
                child: Text(l10n.bookmarkUndo),
              ),
              TextButton(
                style: style,
                onPressed: () => _messenger?.hideCurrentSnackBar(),
                child: Text(l10n.closeButton),
              ),
            ],
          ),
        ),
      );
  }

  Future<void> _open(NovelBookmark bookmark) async {
    _messenger?.clearSnackBars();
    await context.pushNamed(
      AppRoutes.novelReader,
      pathParameters: {
        'pathWord': bookmark.pathWord,
        'volumeId': bookmark.volumeId,
      },
      extra: NovelReaderExtra(
        name: bookmark.name,
        cover: bookmark.cover,
        entryIndex: bookmark.entryIndex,
        initialParagraphIndex: bookmark.paragraphIndex,
        initialParagraphAlignment: bookmark.paragraphAlignment,
        noDetailBelow: true,
        // 书签进入时短暂高亮目标段落。
        highlightParagraph: true,
      ),
    );
    if (mounted) setState(() {});
  }

  /// 组元数据（书签删光后仍保留）；没有则返回 null。
  NovelBookmarkGroup? _groupMetaOf(String pathWord) =>
      _groupMetaByPath[pathWord];

  /// 组头书名：优先书签自带，其次组元数据，最后回退 pathWord。
  String _groupNameOf(String pathWord) =>
      _groupNameByPath[pathWord] ?? pathWord;

  /// 组头封面：优先书签自带，其次组元数据。
  String _groupCoverOf(String pathWord) => _groupCoverByPath[pathWord] ?? '';

  List<MapEntry<String, List<NovelBookmark>>> _grouped(String query) {
    final sourceBookmarks = _store.bookmarks;
    final sourceGroups = _store.groups;
    if (identical(_cachedSourceBookmarks, sourceBookmarks) &&
        identical(_cachedSourceGroups, sourceGroups) &&
        _cachedQuery == query) {
      return _cachedGroups;
    }

    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final groups = <String, List<NovelBookmark>>{};
    final metaByPath = <String, NovelBookmarkGroup>{};
    final updatedAtByPath = <String, DateTime>{};
    final nameByPath = <String, String>{};
    final coverByPath = <String, String>{};

    for (final group in sourceGroups) {
      metaByPath[group.pathWord] = group;
    }
    for (final bookmark in sourceBookmarks) {
      final path = bookmark.pathWord;
      groups.putIfAbsent(path, () => []).add(bookmark);
      updatedAtByPath.putIfAbsent(path, () => bookmark.updatedAt);
      if (bookmark.name.isNotEmpty) {
        nameByPath.putIfAbsent(path, () => bookmark.name);
      }
      if (bookmark.cover.isNotEmpty) {
        coverByPath.putIfAbsent(path, () => bookmark.cover);
      }
    }
    // 书签被删光的组仍在：用组元数据补成空组，只显示组头与继续阅读。
    for (final group in sourceGroups) {
      final path = group.pathWord;
      groups.putIfAbsent(path, () => const []);
      updatedAtByPath.putIfAbsent(path, () => group.updatedAt);
      if (group.name.isNotEmpty) {
        nameByPath.putIfAbsent(path, () => group.name);
      }
      if (group.cover.isNotEmpty) {
        coverByPath.putIfAbsent(path, () => group.cover);
      }
    }
    final all = groups.entries.toList()
      ..sort(
        (a, b) => (updatedAtByPath[b.key] ?? epoch).compareTo(
          updatedAtByPath[a.key] ?? epoch,
        ),
      );
    _groupMetaByPath = metaByPath;
    _groupNameByPath = nameByPath;
    _groupCoverByPath = coverByPath;
    _cachedSourceBookmarks = sourceBookmarks;
    _cachedSourceGroups = sourceGroups;
    _cachedQuery = query;
    if (query.isEmpty) return _cachedGroups = all;
    return _cachedGroups = all
        .where(
          (entry) =>
              entry.value.any((b) => _matchesQuery(b, query)) ||
              (nameByPath[entry.key] ?? entry.key).toLowerCase().contains(
                query,
              ),
        )
        .toList();
  }

  /// 组头点击进入详情；书签删光的组也能进。
  Future<void> _openDetails(String pathWord) async {
    _messenger?.clearSnackBars();
    await context.pushNamed(
      AppRoutes.novelDetail,
      pathParameters: {'pathWord': pathWord},
    );
    if (mounted) setState(() {});
  }

  /// 书名、卷名与章节名都参与匹配（卷内章节名通常不带卷名前缀）。
  bool _matchesQuery(NovelBookmark bookmark, String query) {
    if (query.isEmpty) return true;
    return bookmark.name.toLowerCase().contains(query) ||
        bookmark.volumeName.toLowerCase().contains(query) ||
        bookmark.chapterName.toLowerCase().contains(query);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const Center(child: ExpressiveLoadingIndicator());
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final query = widget.query.trim().toLowerCase();
    final entries = _grouped(query);
    final searching = query.isNotEmpty;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    // 宽屏（横屏 / 桌面窗口）每组书签卡片两列并排，窄屏保持单列。
    final twoColumn =
        ScreenLayout.contentWidth(screenWidth) >= ScreenLayout.wideBreakpoint;
    // 两列各自堆叠：组卡片高度随书签条数变化，按行配对会在矮的一侧留白。
    final (leftColumn, rightColumn) = twoColumn
        ? ScreenLayout.splitTwoColumns(
            entries.length,
            (index) => entries[index].value.length + 1,
          )
        : (const <int>[], const <int>[]);

    Widget groupCard(int index) {
      final pathWord = entries[index].key;
      final bookmarks = entries[index].value;
      _scheduleHistoryLoad(pathWord);
      final progress = _history[pathWord];
      return BookmarkGroupCard(
        groupDismissKey: ValueKey('novel_bookmark_group_$pathWord'),
        headerTapKey: ValueKey('novel_bookmark_details_$pathWord'),
        continueButtonKey: ValueKey('novel_bookmark_continue_$pathWord'),
        title: _groupNameOf(pathWord),
        cover: CardTheme(
          data: CardTheme.of(context).copyWith(elevation: 0),
          child: NovelCover(url: _groupCoverOf(pathWord)),
        ),
        continueLabel: progress == null ? null : _continueLabel(progress),
        onContinue: progress == null ? null : () => _continueReading(pathWord),
        disableDismiss: _updating,
        dividerIndent: AppSpacing.md,
        useMetaStyleForRow: true,
        onOpenWork: () => unawaited(_openDetails(pathWord)),
        onClearGroup: () => _clearGroup(pathWord),
        items: [
          for (final b in bookmarks)
            BookmarkRowItem(
              dismissKey: ValueKey('novel_bookmark_${b.id}'),
              tapKey: ValueKey('novel_bookmark_open_${b.id}'),
              title: _chapterLabel(b),
              meta:
                  '${_percentLabel(b.progress)}% · ${TimeFormat.relative(b.updatedAt, l10n)}',
              onTap: () => unawaited(_open(b)),
              onRemove: () => _remove(b),
            ),
        ],
      );
    }

    /// 一列内的组卡片，纵向堆叠，卡片间距与单列一致。
    Widget bookmarkColumn(List<int> indices) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final index in indices)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: groupCard(index),
          ),
      ],
    );

    return RefreshIndicator(
      onRefresh: () => _load(refresh: true),
      child: CustomScrollView(
        key: const PageStorageKey('novel_bookmarks_list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_failed)
            SliverErrorRetryView(
              message: _loadError == null
                  ? l10n.bookmarksLoadFailed
                  : '${l10n.bookmarksLoadFailed}：'
                        '${novelErrorMessage(_loadError)}',
              onRetry: () => _load(refresh: true),
            )
          else if (entries.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: BookmarkEmptyView(
                searching: searching,
                emptySubtitle: l10n.novelBookmarksEmptySubtitle,
              ),
            )
          else ...[
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                hp,
                AppSpacing.sm,
                hp,
                AppSpacing.md,
              ),
              sliver: twoColumn
                  ? SliverToBoxAdapter(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: bookmarkColumn(leftColumn)),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(child: bookmarkColumn(rightColumn)),
                        ],
                      ),
                    )
                  : SliverList.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, index) => Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: groupCard(index),
                      ),
                    ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
                child: Text(
                  l10n.bookmarksSwipeHint,
                  textAlign: TextAlign.center,
                  style: AppTypography.meta(
                    theme.textTheme,
                  )?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 与本地小说页 FAB 一致：卷名 + 卷内百分比。
  static String _continueLabel(NovelReadingProgress progress) => [
    progress.volumeName,
    '${_percentLabel(progress.progress)}%',
  ].where((part) => part.isNotEmpty).join(' · ');

  /// 卷名 + 去重后的章节名，两者都空时返回空串。
  static String _chapterLabel(NovelBookmark bookmark) => [
    bookmark.volumeName,
    stripVolumePrefix(bookmark.chapterName, bookmark.volumeName),
  ].where((part) => part.isNotEmpty).join(' · ');

  /// 百分比保留两位小数；未到结尾不得四舍五入成 100%。
  static String _percentLabel(double progress) {
    if (progress >= 1) return '100.00';
    final percent = progress * 100;
    return (percent > 99.99 ? 99.99 : percent).toStringAsFixed(2);
  }
}
