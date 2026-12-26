import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import '../repositories/comic_detail_repository.dart';
import '../routing/app_router.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/app_logger.dart';
import '../utils/bookmark_store.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/reading_history.dart';
import '../utils/screen_layout.dart';
import '../utils/time_format.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/bookmark_group_card.dart';
import '../widgets/cover_image.dart';
import 'favorite_images/favorite_bookmark_import_sheet.dart';
import 'novel_bookmarks_page.dart';

/// 本地书签按漫画/轻小说分开管理，清空只影响当前类型。
class BookmarksPage extends StatefulWidget {
  const BookmarksPage({super.key});

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

class _BookmarksPageState extends State<BookmarksPage>
    with SingleTickerProviderStateMixin {
  final _comicKey = GlobalKey<_ComicBookmarksPageState>();
  final _novelKey = GlobalKey<NovelBookmarksPageState>();
  final _searchController = TextEditingController();
  late final TabController _tabs;
  int _tabIndex = 0;

  /// 搜索词由宿主页持有：切换 tab 后沿用同一关键词，两个分页各自过滤。
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this)..addListener(_onTabChanged);
    _searchController.addListener(_onQueryChanged);
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_onQueryChanged)
      ..dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    if (_searchController.text == _query) return;
    setState(() => _query = _searchController.text);
  }

  void _onTabChanged() {
    if (_tabIndex == _tabs.index) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    setState(() => _tabIndex = _tabs.index);
  }

  void _onItemsChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // 通用页「轻小说」开关关闭时隐藏 tab 组件，只展示漫画书签。
    final showNovel = UserManager().showNovel;
    final isComicTab = _tabIndex == 0 || !showNovel;
    final hasComicBookmarks = _comicKey.currentState?.hasBookmarks == true;
    final canClear = isComicTab
        ? hasComicBookmarks
        : _novelKey.currentState?.hasBookmarks == true;
    final hp = ScreenLayout.horizontalPadding(MediaQuery.sizeOf(context).width);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.bookmarksTitle),
        actions: [
          if (isComicTab && hasComicBookmarks)
            IconButton(
              key: const ValueKey('bookmarks_import_to_favorites'),
              icon: const Icon(Icons.photo_library_outlined),
              tooltip: l10n.favoriteImagesImportBookmarksTooltip,
              onPressed: () => unawaited(
                showImportBookmarksToFavoritesSheet(
                  context,
                  showOpenGalleryAction: true,
                ),
              ),
            ),
          if (canClear)
            IconButton(
              key: const ValueKey('bookmarks_clear_current_type'),
              icon: const Icon(Icons.delete_outline),
              tooltip: l10n.bookmarksClearTitle,
              onPressed: () {
                if (isComicTab) {
                  unawaited(_comicKey.currentState?._clearAll());
                } else {
                  unawaited(_novelKey.currentState?.clearAll());
                }
              },
            ),
        ],
        bottom: showNovel
            ? TabBar(
                controller: _tabs,
                tabs: [
                  Tab(text: l10n.comicTabLabel),
                  Tab(text: l10n.novelTitle),
                ],
              )
            : null,
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, AppSpacing.xs),
            child: SearchBar(
              controller: _searchController,
              hintText: l10n.bookmarksSearchHint,
              leading: const Padding(
                padding: EdgeInsets.only(left: AppSpacing.sm),
                child: Icon(Icons.search),
              ),
              trailing: _query.isEmpty
                  ? null
                  : [
                      IconButton(
                        key: const ValueKey('bookmarks_search_clear'),
                        icon: const Icon(Icons.clear),
                        tooltip: l10n.searchClearTooltip,
                        onPressed: _searchController.clear,
                      ),
                    ],
            ),
          ),
          Expanded(
            child: showNovel
                ? TabBarView(
                    controller: _tabs,
                    children: [
                      _ComicBookmarksPage(
                        key: _comicKey,
                        query: _query,
                        onChanged: _onItemsChanged,
                      ),
                      NovelBookmarksPage(
                        key: _novelKey,
                        query: _query,
                        onChanged: _onItemsChanged,
                      ),
                    ],
                  )
                : _ComicBookmarksPage(
                    key: _comicKey,
                    query: _query,
                    onChanged: _onItemsChanged,
                  ),
          ),
        ],
      ),
    );
  }
}

class _ComicBookmarksPage extends StatefulWidget {
  const _ComicBookmarksPage({
    super.key,
    required this.onChanged,
    this.query = '',
  });

  final VoidCallback onChanged;

  /// 宿主页搜索框的关键词，空串表示不过滤。
  final String query;

  @override
  State<_ComicBookmarksPage> createState() => _ComicBookmarksPageState();
}

class _ComicBookmarksPageState extends State<_ComicBookmarksPage>
    with AutomaticKeepAliveClientMixin {
  final _store = BookmarkStore();
  bool _loading = true;

  bool get hasBookmarks => !_loading && _store.bookmarks.isNotEmpty;

  @override
  bool get wantKeepAlive => true;

  /// 根 ScaffoldMessenger：删除书签的撤销 SnackBar 显示在根上，
  /// 页面退出时需手动隐藏，否则会残留在上一个页面直到时长结束。
  /// 不用 late final：didChangeDependencies 会多次执行，重复赋值 late final 会抛异常。
  ScaffoldMessengerState? _messenger;

  /// 漫画详情本地缓存（含 null 占位表示已查过但缺失），key 为 pathWord。
  final Map<String, ComicDetailData?> _details = {};
  final Set<String> _fetchingDetails = {};

  /// 每部漫画的本地阅读记录（null 表示查过但没有），供组头「继续阅读」。
  final Map<String, ReadingRecord?> _history = {};
  final Set<String> _fetchingHistory = {};
  final Set<String> _queuedHistoryBatch = {};
  bool _historyBatchScheduled = false;

  int _detailsRevision = 0;
  List<ComicBookmark>? _cachedSourceBookmarks;
  List<ComicBookmarkGroup>? _cachedSourceGroups;
  int _cachedDetailsRevision = -1;
  String? _cachedQuery;
  List<MapEntry<String, List<ComicBookmark>>> _cachedGroups = const [];
  Map<String, ComicBookmarkGroup> _groupMetaByPath = const {};
  Map<String, String> _groupNameByPath = const {};
  Map<String, String> _groupCoverByPath = const {};

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    ReadingHistory.changes.addListener(_onHistoryChanged);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _messenger?.clearSnackBars();
    ReadingHistory.changes.removeListener(_onHistoryChanged);
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) return;
    setState(() {});
    widget.onChanged();
  }

  /// 阅读记录变化（包括在别处阅读）时丢弃缓存，下次 build 重新查询。
  void _onHistoryChanged() {
    if (!mounted || _history.isEmpty) return;
    setState(_history.clear);
  }

  /// 合并同一帧内多组缺失的本地阅读记录查询，单次 setState 批量回填，避免 G 次整页重建。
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
    final results = <String, ReadingRecord?>{};
    try {
      await Future.wait(
        pathWords.map((pathWord) async {
          try {
            results[pathWord] = await ReadingHistory.latestForComic(pathWord);
          } catch (error, stack) {
            unawaited(
              AppLogger.instance.recordWarning(
                error,
                stackTrace: stack,
                source: 'bookmarks_page.reading_history',
              ),
            );
          }
        }),
      );
      if (!mounted || results.isEmpty) return;
      setState(() => _history.addAll(results));
    } finally {
      _fetchingHistory.removeAll(pathWords);
    }
  }

  /// 组头「继续阅读」：直接跳到该漫画的本地阅读位置。
  Future<void> _continueReading(String pathWord) async {
    final record = _history[pathWord];
    if (record == null) return;
    _messenger?.clearSnackBars();
    await context.pushNamed(
      AppRoutes.reader,
      pathParameters: {'pathWord': pathWord, 'chapterUuid': record.chapterUuid},
      extra: ReaderExtra(
        comicName: record.comicName.isEmpty ? null : record.comicName,
        group: record.group,
        chapterName: record.chapterName,
        chapterListPage: record.chapterListPage,
        initialPage: record.page,
        noCatalogBelow: true,
      ),
    );
    if (!mounted) return;
    // 返回时记录已更新：丢缓存重查，下次仍从最新位置继续。
    setState(() => _history.remove(pathWord));
  }

  Future<void> _load() async {
    await _store.ensureLoaded();
    if (!mounted) return;
    setState(() => _loading = false);
    widget.onChanged();
  }

  Future<void> _refresh() async {
    _details.clear();
    _detailsRevision++;
    await _store.reload();
  }

  /// 仅从漫画详情本地缓存补充封面，绝不发网络请求：
  /// 缓存缺失或损坏时记住 null，避免后续每次 build 无限重试读盘。
  Future<void> _loadCachedDetail(String pathWord) {
    if (_details.containsKey(pathWord)) return Future.value();
    if (!_fetchingDetails.add(pathWord)) return Future.value();
    return ComicDetailRepository(pathWord)
        .loadFromCache()
        .then((data) {
          if (!mounted) return;
          if (data == null) {
            _details[pathWord] = null;
            return;
          }
          setState(() {
            _details[pathWord] = data;
            _detailsRevision++;
          });
        })
        .catchError((Object error, StackTrace stack) {
          _details[pathWord] = null;
          unawaited(
            AppLogger.instance.recordWarning(
              error,
              stackTrace: stack,
              source: 'bookmarks_page.cached_detail',
            ),
          );
        })
        .whenComplete(() => _fetchingDetails.remove(pathWord));
  }

  /// 组元数据（书签删光后仍保留）；没有则返回 null。
  ComicBookmarkGroup? _groupMetaOf(String pathWord) =>
      _groupMetaByPath[pathWord];

  /// 书签自带封面（打书签时从详情缓存读取并持久化）；旧书签缺失时
  /// 依次回退到组元数据、详情本地缓存，均无则为空（显示占位图）。
  String _groupCoverOf(String pathWord) => _groupCoverByPath[pathWord] ?? '';

  /// 组头书名：优先书签自带，其次组元数据，最后回退详情缓存 / pathWord。
  String _groupNameOf(String pathWord) =>
      _groupNameByPath[pathWord] ?? pathWord;

  /// 按漫画分组；全局列表本身按时间倒序，分组后组与组内均保持倒序。
  /// 一次 O(B + G log G) 扫描构建全部组元数据，按源列表引用与详情版本号缓存。
  List<MapEntry<String, List<ComicBookmark>>> _grouped() {
    final query = widget.query.trim().toLowerCase();
    final sourceBookmarks = _store.bookmarks;
    final sourceGroups = _store.groups;
    if (identical(_cachedSourceBookmarks, sourceBookmarks) &&
        identical(_cachedSourceGroups, sourceGroups) &&
        _cachedDetailsRevision == _detailsRevision &&
        _cachedQuery == query) {
      return _cachedGroups;
    }

    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final groups = <String, List<ComicBookmark>>{};
    final metaByPath = <String, ComicBookmarkGroup>{};
    final updatedAtByPath = <String, DateTime>{};
    final nameByPath = <String, String>{};
    final coverByPath = <String, String>{};

    for (final group in sourceGroups) {
      metaByPath[group.pathWord] = group;
    }
    for (final bookmark in sourceBookmarks) {
      final path = bookmark.pathWord;
      final list = groups.putIfAbsent(path, () => []);
      list.add(bookmark);
      updatedAtByPath.putIfAbsent(path, () => bookmark.updatedAt ?? epoch);
      if (bookmark.comicName.isNotEmpty) {
        nameByPath.putIfAbsent(path, () => bookmark.comicName);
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
      if (group.comicName.isNotEmpty) {
        nameByPath.putIfAbsent(path, () => group.comicName);
      }
      if (group.cover.isNotEmpty) {
        coverByPath.putIfAbsent(path, () => group.cover);
      }
    }
    for (final path in groups.keys) {
      final detail = _details[path];
      if (detail != null) {
        if (detail.comic.name.isNotEmpty) {
          nameByPath.putIfAbsent(path, () => detail.comic.name);
        }
        if (detail.comic.cover.isNotEmpty) {
          coverByPath.putIfAbsent(path, () => detail.comic.cover);
        }
      }
      nameByPath.putIfAbsent(path, () => path);
      coverByPath.putIfAbsent(path, () => '');
    }

    final entries = groups.entries.toList()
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
    _cachedDetailsRevision = _detailsRevision;
    _cachedQuery = query;
    if (query.isEmpty) return _cachedGroups = entries;
    return _cachedGroups = entries
        .where(
          (entry) =>
              entry.value.any((b) => _matchesQuery(b, query)) ||
              (nameByPath[entry.key] ?? entry.key).toLowerCase().contains(
                query,
              ),
        )
        .toList();
  }

  bool _matchesQuery(ComicBookmark bookmark, String query) {
    if (query.isEmpty) return true;
    return bookmark.comicName.toLowerCase().contains(query) ||
        bookmark.chapterName.toLowerCase().contains(query);
  }

  void _showUndoSnackBar(
    String message,
    List<ComicBookmark> removed, {
    List<ComicBookmarkGroup> removedGroups = const [],
  }) {
    final l10n = AppLocalizations.of(context)!;
    // 与消息正文同色,避免默认 primary 蓝色按钮在通知条上过于扎眼。
    final btnStyle = TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onInverseSurface,
    );
    // SnackBar 原生只支持单个 action,这里用 content 内嵌 Row 放「撤销」「关闭」
    // 两个按钮,让用户既能撤销删除,也能手动关掉通知。
    _messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Row(
            children: [
              Expanded(child: Text(message)),
              TextButton(
                style: btnStyle,
                onPressed: () {
                  _store.restoreAll(removed, groups: removedGroups);
                  _messenger?.hideCurrentSnackBar();
                },
                child: Text(l10n.bookmarkUndo),
              ),
              TextButton(
                style: btnStyle,
                onPressed: () => _messenger?.hideCurrentSnackBar(),
                child: Text(l10n.closeButton),
              ),
            ],
          ),
          behavior: SnackBarBehavior.fixed,
        ),
      );
  }

  Future<void> _remove(ComicBookmark bookmark) async {
    final l10n = AppLocalizations.of(context)!;
    await _store.remove(bookmark.id);
    if (!mounted) return;
    _showUndoSnackBar(l10n.bookmarkDeleted, [bookmark]);
  }

  Future<void> _clearGroup(String pathWord) async {
    final group = _groupMetaOf(pathWord);
    final removed = await _store.removeGroup(pathWord);
    if (!mounted || (removed.isEmpty && group == null)) return;
    final l10n = AppLocalizations.of(context)!;
    _showUndoSnackBar(
      removed.isEmpty
          ? l10n.bookmarkDeleted
          : l10n.bookmarksGroupDeleted(removed.length),
      removed,
      removedGroups: group != null ? [group] : const [],
    );
  }

  Future<void> _clearAll() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.bookmarksClearTitle,
      content: l10n.bookmarksTabClearContent(l10n.comicTabLabel),
      confirmLabel: l10n.cacheClearButton,
    );
    if (!confirmed || !mounted) return;
    final removed = await _store.clear();
    if (!mounted || removed.isEmpty) return;
    _showUndoSnackBar(l10n.bookmarksGroupDeleted(removed.length), removed);
  }

  Future<void> _openBookmark(ComicBookmark bookmark) async {
    // 打开阅读器前清掉撤销 SnackBar：阅读器为全屏覆盖式页面,
    // 通知赖在根 messenger 上既无法手动关闭也干扰阅读体验。
    _messenger?.clearSnackBars();
    await context.pushNamed(
      AppRoutes.reader,
      pathParameters: {
        'pathWord': bookmark.pathWord,
        'chapterUuid': bookmark.chapterUuid,
      },
      extra: ReaderExtra(
        comicName: bookmark.comicName,
        group: bookmark.group.isNotEmpty ? bookmark.group : null,
        chapterName: bookmark.chapterName,
        initialPage: bookmark.page,
        noCatalogBelow: true,
      ),
    );
    if (!mounted) return;

    // Store 的通知可能发生在阅读器覆盖本页期间；路由返回时再重建一次，
    // 确保刚添加或取消的书签立即反映到列表中。
    setState(() {});
  }

  Future<void> _openComic(String pathWord) async {
    // 与 _openBookmark 一致：跳转详情前清掉可能残留的撤销 SnackBar。
    _messenger?.clearSnackBars();
    await context.pushNamed(
      AppRoutes.comicDetail,
      pathParameters: {'pathWord': pathWord},
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final groups = _grouped();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    // 宽屏（横屏 / 桌面窗口）每组书签卡片两列并排，窄屏保持单列。
    final twoColumn =
        ScreenLayout.contentWidth(screenWidth) >= ScreenLayout.wideBreakpoint;
    // 「搜不到」和「一条书签都没有」要分开：否则搜索无结果会被误读成书签丢了。
    final searching = widget.query.trim().isNotEmpty;

    Widget groupCard(int index) {
      final group = groups[index];
      final pathWord = group.key;
      final bookmarks = group.value;
      final coverUrl = _groupCoverOf(pathWord);
      _scheduleHistoryLoad(pathWord);
      // build 期间不得同步触发 setState，延迟到帧结束后再拉取缓存封面。
      if (coverUrl.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _loadCachedDetail(pathWord),
        );
      }
      final record = _history[pathWord];
      return BookmarkGroupCard(
        groupDismissKey: ValueKey('bookmark_group_$pathWord'),
        headerTapKey: ValueKey('bookmark_comic_$pathWord'),
        continueButtonKey: ValueKey('bookmark_continue_$pathWord'),
        title: _groupNameOf(pathWord),
        cover: _BookmarkCover(coverUrl: coverUrl),
        continueLabel: record == null ? null : _continueLabel(record),
        onContinue: record == null ? null : () => _continueReading(pathWord),
        onOpenWork: () => _openComic(pathWord),
        onClearGroup: () => _clearGroup(pathWord),
        items: [
          for (final b in bookmarks)
            BookmarkRowItem(
              dismissKey: ValueKey('bookmark_${b.id}'),
              tapKey: ValueKey('bookmark_open_${b.id}'),
              title: b.chapterName.trim(),
              meta: [
                l10n.favoriteImagesPageLabel(b.page),
                if (b.updatedAt != null)
                  TimeFormat.relative(b.updatedAt!, l10n),
              ].where((part) => part.isNotEmpty).join(' · '),
              onTap: () => _openBookmark(b),
              onRemove: () => _remove(b),
            ),
        ],
      );
    }

    Widget swipeHint() => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Text(
          l10n.bookmarksSwipeHint,
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ),
    );

    return _loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(
            onRefresh: _refresh,
            child: groups.isEmpty
                ? LayoutBuilder(
                    builder: (context, constraints) => ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(
                          height: constraints.maxHeight,
                          child: BookmarkEmptyView(
                            searching: searching,
                            emptySubtitle: l10n.bookmarksEmptySubtitle,
                          ),
                        ),
                      ],
                    ),
                  )
                : twoColumn
                ? ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(hp, 8, hp, 24),
                    itemCount: (groups.length + 1) ~/ 2 + 1,
                    itemBuilder: (context, rowIndex) {
                      final rowCount = (groups.length + 1) ~/ 2;
                      if (rowIndex == rowCount) return swipeHint();
                      final leftIdx = rowIndex * 2;
                      final rightIdx = leftIdx + 1;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: groupCard(leftIdx)),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: rightIdx < groups.length
                                  ? groupCard(rightIdx)
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      );
                    },
                  )
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(hp, 8, hp, 24),
                    itemCount: groups.length + 1,
                    itemBuilder: (context, index) => index == groups.length
                        ? swipeHint()
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: groupCard(index),
                          ),
                  ),
          );
  }

  /// 与详情页 FAB 一致：章节名 + 当前页/总页数；只有一页时只显示章节名。
  static String _continueLabel(ReadingRecord record) {
    final chapter = record.chapterName.trim();
    if (record.totalPage <= 1) return chapter;
    return chapter.isEmpty
        ? '${record.page}/${record.totalPage}'
        : '$chapter · ${record.page}/${record.totalPage}';
  }
}

/// 书签封面：带圆角与亮度滤镜，加载失败退化为占位图标。
class _BookmarkCover extends StatelessWidget {
  final String coverUrl;

  const _BookmarkCover({required this.coverUrl});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: AppRadius.smR,
      child: CoverBrightnessFilter(
        child: coverUrl.isNotEmpty
            ? CoverImage(
                url: coverUrl,
                width: 56,
                placeholder: _placeholder(cs),
                errorWidget: _placeholder(cs, error: true),
              )
            : _placeholder(cs),
      ),
    );
  }

  Widget _placeholder(ColorScheme cs, {bool error = false}) {
    return Container(
      color: cs.surfaceContainerHighest,
      child: Center(
        child: Icon(
          error ? Icons.broken_image : Icons.image,
          color: cs.onSurfaceVariant,
          size: 22,
        ),
      ),
    );
  }
}
