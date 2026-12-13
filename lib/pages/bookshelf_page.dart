import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../l10n/app_localizations.dart';
import '../models/api_ordering.dart';
import '../models/comic.dart' hide Theme;
import '../models/pica_settings.dart';
import '../models/user_manager.dart';
import '../providers/app_providers.dart';
import '../providers/repository_providers.dart';
import '../repositories/bookshelf_repository.dart';
import '../routing/app_router.dart';
import '../routing/branch_activation.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/bookshelf_update_store.dart';
import '../utils/cover_brightness_filter.dart';
import '../utils/download_manager.dart';
import '../utils/network_error.dart';
import '../utils/reading_history.dart';
import '../utils/screen_layout.dart';
import '../utils/time_format.dart';
import '../utils/toast.dart';
import '../utils/zh_search_normalizer.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/app_hero.dart';
import '../widgets/app_sheet.dart';
import '../widgets/back_to_top_button.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/comic_card_skeleton.dart';
import '../widgets/comic_card_surface.dart';
import '../widgets/comic_hero_tags.dart';
import '../widgets/cover_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/load_more_footer.dart';
import '../widgets/login_expired_dialog.dart';
import '../widgets/ordering_tile.dart';
import '../widgets/update_badge.dart';
import 'novel_bookshelf_page.dart';
import 'pica/pica_bookshelf_view.dart';

part 'bookshelf/bookshelf_cards.dart';
part 'bookshelf/bookshelf_grids.dart';
part 'bookshelf/bookshelf_sync.dart';
part 'bookshelf/bookshelf_toolbar.dart';

enum BookshelfTab { comic, novel }

enum _BookshelfFilter { all, updated, unread, downloaded }

enum _BookshelfViewMode { grid3, grid4, list }

class BookshelfPage extends StatefulWidget {
  final BookshelfTab initialTab;

  /// 后台全量补页之间的温和节流间隔；测试可覆写为 [Duration.zero]。
  @visibleForTesting
  static Duration syncPageDelay = const Duration(milliseconds: 60);

  const BookshelfPage({super.key, this.initialTab = BookshelfTab.comic});

  @override
  State<BookshelfPage> createState() => _BookshelfRootState();
}

class _BookshelfRootState extends State<BookshelfPage> {
  @override
  Widget build(BuildContext context) {
    final user = UserManager();
    return ListenableBuilder(
      listenable: user.theme,
      builder: (context, _) {
        // 通用页「轻小说」开关关闭时隐藏 tab 组件，只展示漫画书架。
        if (!user.showNovel) {
          return const Scaffold(body: _ComicBookshelfPage(active: true));
        }
        return _BookshelfDualTabs(initialTab: widget.initialTab);
      },
    );
  }
}

class _BookshelfDualTabs extends StatefulWidget {
  final BookshelfTab initialTab;

  const _BookshelfDualTabs({required this.initialTab});

  @override
  State<_BookshelfDualTabs> createState() => _BookshelfTabsState();
}

class _BookshelfTabsState extends State<_BookshelfDualTabs>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late int _selected;
  final _visited = [false, false];
  final _totals = [0, 0];

  @override
  void initState() {
    super.initState();
    _selected = widget.initialTab.index;
    _visited[_selected] = true;
    _tabs = TabController(length: 2, vsync: this, initialIndex: _selected);
  }

  @override
  void didUpdateWidget(covariant _BookshelfDualTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      _tabs.index = widget.initialTab.index;
      _select(_tabs.index);
    }
  }

  void _select(int index) {
    setState(() {
      _selected = index;
      _visited[index] = true;
    });
  }

  void _updateTotal(int index, int total) {
    if (!mounted || _totals[index] == total) return;
    setState(() => _totals[index] = total);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      // 顶部不放「书架」大标题，TabBar 直接顶到状态栏下方。
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 0,
        bottom: TabBar(
          controller: _tabs,
          onTap: _select,
          tabs: [
            Tab(
              text: _totals[0] > 0
                  ? '${l10n.comicTabLabel} (${_totals[0]})'
                  : l10n.comicTabLabel,
            ),
            Tab(
              text: _totals[1] > 0
                  ? '${l10n.novelTitle} (${_totals[1]})'
                  : l10n.novelTitle,
            ),
          ],
        ),
      ),
      // Only load a shelf after it is selected, then preserve its scroll state.
      body: IndexedStack(
        index: _selected,
        children: [
          _visited[0]
              ? TickerMode(
                  enabled: _selected == 0,
                  child: _ComicBookshelfPage(
                    active: _selected == 0,
                    onTotalChanged: (total) => _updateTotal(0, total),
                  ),
                )
              : const SizedBox.shrink(),
          _visited[1]
              ? TickerMode(
                  enabled: _selected == 1,
                  child: NovelBookshelfPage(
                    active: _selected == 1,
                    onTotalChanged: (total) => _updateTotal(1, total),
                  ),
                )
              : const SizedBox.shrink(),
        ],
      ),
    );
  }
}

class _ComicBookshelfPage extends ConsumerStatefulWidget {
  const _ComicBookshelfPage({required this.active, this.onTotalChanged});

  /// 共享 Tab 是否处于前台：重新激活时按缓存年龄决定是否静默刷新。
  final bool active;
  final ValueChanged<int>? onTotalChanged;

  @override
  ConsumerState<_ComicBookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends ConsumerState<_ComicBookshelfPage>
    with WidgetsBindingObserver, BranchDeferredInit {
  static const _cacheTtl = Duration(minutes: 30);
  ApiClient get _api => ref.read(apiClientProvider);
  ComicBookshelfRepository get _comicRepo =>
      ref.read(comicBookshelfRepoProvider);
  late final UserManager _user = ref.read(userManagerProvider);
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  int _lastDownloadedSignature = -1;

  List<BookshelfItem> _items = [];
  Map<String, String> _searchIndex = {};
  Set<String> _updatedPathWords = <String>{};
  Map<String, Set<String>> _localReadChapterIds = {};
  Map<String, String> _localLatestChapters = {};

  int _dataRevision = 0;
  int _countsRevision = -1;
  int _cachedUpdatedCount = 0;
  int _cachedUnreadCount = 0;
  int _cachedDownloadedCount = 0;
  Object? _visibleCacheKey;
  List<BookshelfItem> _cachedVisibleItems = const [];

  int _historyGeneration = 0;
  int _syncGeneration = 0;
  bool _loading = true;
  bool _syncingAll = false;
  bool _loadingMore = false;
  bool _refreshing = false;
  String? _loadError;
  String? _loadMoreError;
  int _offset = 0;
  int _total = 0;
  DateTime? _comicCacheTime;
  bool _showingLoginPrompt = false;
  late bool _lastIsLoggedIn;
  late String? _lastToken;
  late String _ordering = _user.bookshelfOrdering;

  _BookshelfFilter _filter = _BookshelfFilter.all;
  _BookshelfViewMode _viewMode = _BookshelfViewMode.grid3;
  bool _pinUpdates = false;
  String _searchQuery = '';
  String _normalizedSearchQuery = '';
  bool _showBackToTop = false;
  bool _showPicaShelf = false;

  static const _showUpdateOnlyKey = 'local_bookshelf_show_update_only';
  static const _legacyShowUpdateOnlyKey = 'bookshelf_show_update_only';
  static const _filterKey = 'local_bookshelf_filter';
  static const _viewModeKey = 'local_bookshelf_view_mode';
  static const _pinUpdatesKey = 'local_bookshelf_pin_updates';

  void _setState(VoidCallback fn) => setState(fn);

  void _markDataDirty() => _dataRevision++;

  int _computeDownloadedSignature() {
    final downloads = DownloadManager();
    var hash = 0;
    for (final item in _items) {
      if (!downloads.hasDownloadedChapters(item.comic.pathWord)) continue;
      final count = downloads.downloadedChapterIds(item.comic.pathWord).length;
      if (count > 0) {
        hash = Object.hash(hash, item.comic.pathWord, count);
      }
    }
    return hash;
  }

  @override
  void initState() {
    super.initState();
    _lastIsLoggedIn = _user.isLoggedIn;
    _lastToken = _user.token;
    WidgetsBinding.instance.addObserver(this);
    _user.addListener(_onUserChanged);
    _searchController.addListener(_onSearchChanged);
    ReadingHistory.changes.addListener(_onReadingHistoryChanged);
    BookshelfUpdateStore.comics.changes.addListener(_onReadingHistoryChanged);
    ComicBookshelfRepository.collectionChanges.addListener(
      _onCollectionChanged,
    );
    DownloadManager().addListener(_onDownloadsChanged);
    deferInitialLoadToBranchActivation();
  }

  @override
  void onBranchFirstActivated() {
    unawaited(_loadPreferences());
    if (_user.isLoggedIn) {
      unawaited(
        _tryLoadCache().then((cacheMatched) {
          if (!mounted) return;
          if (!cacheMatched || _currentItemsEmpty) {
            unawaited(_load(silent: true));
          } else if (_offset < _total) {
            unawaited(_syncRemainingPages(_syncGeneration));
          }
        }),
      );
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    ++_syncGeneration;
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    _searchController.dispose();
    _user.removeListener(_onUserChanged);
    ReadingHistory.changes.removeListener(_onReadingHistoryChanged);
    BookshelfUpdateStore.comics.changes.removeListener(
      _onReadingHistoryChanged,
    );
    ComicBookshelfRepository.collectionChanges.removeListener(
      _onCollectionChanged,
    );
    DownloadManager().removeListener(_onDownloadsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _ensureFresh();
  }

  @override
  void didUpdateWidget(covariant _ComicBookshelfPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) _ensureFresh();
    if (oldWidget.onTotalChanged != widget.onTotalChanged) {
      _notifyTotalChanged();
    }
  }

  void _notifyTotalChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onTotalChanged?.call(_total);
    });
  }

  void _onReadingHistoryChanged() {
    if (_items.isNotEmpty) unawaited(_reloadLocalChapters());
  }

  void _onDownloadsChanged() {
    if (!mounted || _items.isEmpty) return;
    final signature = _computeDownloadedSignature();
    if (signature == _lastDownloadedSignature) return;
    _lastDownloadedSignature = signature;
    setState(() {});
  }

  void _onSearchChanged() {
    final raw = _searchController.text;
    if (raw == _searchQuery) return;
    setState(() {
      _searchQuery = raw;
      _normalizedSearchQuery = ZhSearchNormalizer.normalize(raw);
    });
  }

  void _clearSearch() {
    _searchController.clear();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// 缓存新鲜时只重读本地已读状态（若尚未全量同步则顺手补齐）；过期时静默重拉。
  void _ensureFresh() {
    if (!_user.isLoggedIn || _refreshing || _loading) return;
    final cacheTime = _comicCacheTime;
    if (cacheTime != null && DateTime.now().difference(cacheTime) < _cacheTtl) {
      unawaited(_reloadLocalChapters());
      if (_offset < _total && !_syncingAll) {
        unawaited(_syncRemainingPages(_syncGeneration));
      }
      return;
    }
    unawaited(_load(silent: true));
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _onUserChanged() {
    if (!mounted) return;

    final isLoggedIn = _user.isLoggedIn;
    final token = _user.token;
    final loginChanged = isLoggedIn != _lastIsLoggedIn || token != _lastToken;
    final nextOrdering = _user.bookshelfOrdering;
    final orderingChanged = _ordering != nextOrdering;

    _lastIsLoggedIn = isLoggedIn;
    _lastToken = token;

    if (!isLoggedIn) {
      if (loginChanged) {
        ++_syncGeneration;
        setState(() {
          _items = [];
          _searchIndex = {};
          _updatedPathWords = <String>{};
          _localReadChapterIds = {};
          _localLatestChapters = {};
          _markDataDirty();
          ++_historyGeneration;
          _total = 0;
          _offset = 0;
          _loading = false;
          _syncingAll = false;
          _loadingMore = false;
          _loadMoreError = null;
          _loadError = null;
          _refreshing = false;
          _ordering = nextOrdering;
        });
        _notifyTotalChanged();
      } else if (orderingChanged) {
        setState(() => _ordering = nextOrdering);
      }
      return;
    }

    if (orderingChanged) {
      setState(() => _ordering = nextOrdering);
    }

    if (loginChanged) {
      unawaited(_load(silent: true, force: true));
    }
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFilter = prefs.getString(_filterKey);
    var legacyUpdateOnly = prefs.getBool(_showUpdateOnlyKey);
    final oldLegacy = prefs.getBool(_legacyShowUpdateOnlyKey);
    if (legacyUpdateOnly == null && oldLegacy != null) {
      legacyUpdateOnly = oldLegacy;
      await prefs.setBool(_showUpdateOnlyKey, oldLegacy);
    }
    if (oldLegacy != null) {
      await prefs.remove(_legacyShowUpdateOnlyKey);
    }

    final filter = _parseFilter(savedFilter, legacyUpdateOnly);
    final viewMode = _parseViewMode(prefs.getString(_viewModeKey));
    final pinUpdates = prefs.getBool(_pinUpdatesKey) ?? false;

    if (!mounted) return;
    setState(() {
      _filter = filter;
      _viewMode = viewMode;
      _pinUpdates = pinUpdates;
    });
  }

  _BookshelfFilter _parseFilter(String? raw, bool? legacyUpdateOnly) {
    if (raw != null) {
      for (final value in _BookshelfFilter.values) {
        if (value.name == raw) return value;
      }
    }
    return legacyUpdateOnly == true
        ? _BookshelfFilter.updated
        : _BookshelfFilter.all;
  }

  _BookshelfViewMode _parseViewMode(String? raw) {
    if (raw != null) {
      for (final value in _BookshelfViewMode.values) {
        if (value.name == raw) return value;
      }
    }
    return _BookshelfViewMode.grid3;
  }

  void _setFilter(_BookshelfFilter filter) {
    if (_filter == filter) return;
    setState(() => _filter = filter);
    unawaited(_saveFilter(filter));
    if (filter != _BookshelfFilter.all && _offset < _total && !_syncingAll) {
      unawaited(_syncRemainingPages(_syncGeneration));
    }
  }

  Future<void> _saveFilter(_BookshelfFilter filter) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_filterKey, filter.name);
    await prefs.setBool(_showUpdateOnlyKey, filter == _BookshelfFilter.updated);
    await prefs.remove(_legacyShowUpdateOnlyKey);
  }

  void _cycleViewMode() {
    final next = switch (_viewMode) {
      _BookshelfViewMode.grid3 => _BookshelfViewMode.grid4,
      _BookshelfViewMode.grid4 => _BookshelfViewMode.list,
      _BookshelfViewMode.list => _BookshelfViewMode.grid3,
    };
    _setViewMode(next);
  }

  void _setViewMode(_BookshelfViewMode mode) {
    if (_viewMode == mode) return;
    setState(() => _viewMode = mode);
    unawaited(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_viewModeKey, mode.name);
    }());
  }

  void _setPinUpdates(bool value) {
    if (_pinUpdates == value) return;
    setState(() => _pinUpdates = value);
    unawaited(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_pinUpdatesKey, value);
    }());
  }

  Future<bool> _tryLoadCache() async {
    final comicCached = await _comicRepo.loadFromCache();
    if (comicCached == null || comicCached.items.isEmpty) return false;
    if (comicCached.ordering.isNotEmpty && comicCached.ordering != _ordering) {
      return false;
    }
    final localState = await _resolveLocalState(comicCached.items);
    if (!mounted) return false;
    _rebuildSearchIndex(comicCached.items);
    setState(() {
      _items = List<BookshelfItem>.of(comicCached.items);
      _updatedPathWords = Set<String>.of(localState.updatedPathWords);
      _localReadChapterIds = Map<String, Set<String>>.of(
        localState.readChapterIds,
      );
      _localLatestChapters = Map<String, String>.of(
        localState.latestChapterNames,
      );
      _markDataDirty();
      ++_historyGeneration;
      _total = comicCached.total < comicCached.items.length
          ? comicCached.items.length
          : comicCached.total;
      _offset = comicCached.items.length;
      _comicCacheTime = comicCached.cacheTime;
      _loading = false;
    });
    _notifyTotalChanged();
    return true;
  }

  Future<void> _saveComicCache(
    List<BookshelfItem> items,
    int total,
    DateTime cacheTime,
    String ordering,
  ) async {
    await _comicRepo.saveToCache(
      ComicBookshelfData(
        items: items,
        total: total,
        cacheTime: cacheTime,
        ordering: ordering,
      ),
    );
  }

  Future<void> _load({bool silent = false, bool force = false}) async {
    if (!force && !_currentItemsEmpty) {
      final cacheTime = _comicCacheTime;
      if (cacheTime != null &&
          DateTime.now().difference(cacheTime) < _cacheTtl) {
        if (_offset < _total && !_syncingAll) {
          unawaited(_syncRemainingPages(_syncGeneration));
        }
        return;
      }
    }
    if (_refreshing && !force) return;
    final syncGen = ++_syncGeneration;
    _refreshing = true;
    final isInitial = _currentItemsEmpty;
    setState(() {
      if (isInitial) _loading = true;
      _syncingAll = false;
      _loadingMore = false;
      _loadError = null;
      _loadMoreError = null;
    });
    _offset = 0;
    var succeeded = false;
    try {
      final data = await _api.manga.getBookshelf(ordering: _ordering);
      if (!mounted || syncGen != _syncGeneration) return;
      final firstPage = _BookshelfSync.mergeUniqueItems(const [], data.list);
      final localState = await _resolveLocalState(firstPage);
      if (!mounted || syncGen != _syncGeneration) return;
      final now = DateTime.now();
      final nextTotal = data.total < firstPage.length
          ? firstPage.length
          : data.total;
      final nextOffset = data.list.length > nextTotal
          ? nextTotal
          : data.list.length;
      _rebuildSearchIndex(firstPage);
      setState(() {
        _items = firstPage;
        _updatedPathWords = Set<String>.of(localState.updatedPathWords);
        _localReadChapterIds = Map<String, Set<String>>.of(
          localState.readChapterIds,
        );
        _localLatestChapters = Map<String, String>.of(
          localState.latestChapterNames,
        );
        _markDataDirty();
        ++_historyGeneration;
        _total = nextTotal;
        _offset = nextOffset;
        _comicCacheTime = now;
        _loading = false;
        _loadError = null;
      });
      succeeded = true;
      _notifyTotalChanged();
      unawaited(_saveComicCache(firstPage, nextTotal, now, _ordering));
      if (!silent && mounted) {
        showToast(context, AppLocalizations.of(context)!.refreshSuccess);
      }
      if (nextOffset < nextTotal) {
        unawaited(_syncRemainingPages(syncGen));
      }
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'bookshelf_page.load',
        ),
      );
      if (!mounted || syncGen != _syncGeneration) return;
      if (isInitial) {
        setState(() {
          _loading = false;
          _loadError = NetworkError.message(e);
        });
      }
      if (_isUnauthorized(e)) {
        await _handleUnauthorized();
      } else if (!silent) {
        final l10n = AppLocalizations.of(context)!;
        showToast(
          context,
          l10n.refreshFailedDetail(NetworkError.message(e, l10n: l10n)),
          isError: true,
        );
      }
    } finally {
      if (syncGen == _syncGeneration) {
        _refreshing = false;
        if (mounted) {
          setState(() {});
          if (!silent && succeeded && _scrollController.hasClients) {
            _scrollController.jumpTo(0);
          }
        }
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _syncingAll || _refreshing || _offset >= _total) return;
    await _syncRemainingPages(_syncGeneration, isManualLoadMore: true);
  }

  bool _isUnauthorized(Object error) =>
      error is DioException && error.response?.statusCode == 401;

  Future<void> _handleUnauthorized() async {
    if (_showingLoginPrompt || !mounted) return;
    _showingLoginPrompt = true;

    await _user.logout();
    if (!mounted) {
      _showingLoginPrompt = false;
      return;
    }

    final shouldLogin = await showLoginExpiredDialog(
      context,
      content: AppLocalizations.of(context)!.loginExpiredBookshelfContent,
    );

    if (shouldLogin == true && mounted) {
      final loggedIn = await context.pushNamed<bool>(AppRoutes.login);
      if (loggedIn == true && mounted) {
        unawaited(_load(silent: true, force: true));
      }
    } else if (mounted) {
      showToast(
        context,
        AppLocalizations.of(context)!.loginToViewBookshelf,
        isError: true,
      );
    }

    _showingLoginPrompt = false;
  }

  bool get _currentItemsEmpty => _items.isEmpty;

  String get _cacheTimeLabel {
    final cacheTime = _comicCacheTime;
    if (cacheTime == null) return '';
    final l10n = AppLocalizations.of(context)!;
    return l10n.refreshedAt(TimeFormat.relative(cacheTime, l10n));
  }

  @override
  Widget build(BuildContext context) {
    final pica = PicaSettings();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    if (_showPicaShelf && !pica.hideEntry) {
      final l10n = AppLocalizations.of(context)!;
      final topInset = _user.showNovel
          ? 0.0
          : MediaQuery.paddingOf(context).top;
      return Scaffold(
        body: Column(
          children: [
            SizedBox(height: topInset + 6),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: hp),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text(l10n.picaBookshelfDefaultTab),
                      selected: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() => _showPicaShelf = false),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    ChoiceChip(
                      avatar: const Icon(Icons.bolt_rounded, size: 15),
                      label: Text(l10n.picaBookshelfTab),
                      selected: true,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) {},
                    ),
                  ],
                ),
              ),
            ),
            const Expanded(child: PicaBookshelfView()),
          ],
        ),
      );
    }

    final cardExtent = ScreenLayout.cardExtent(screenWidth);
    final visible = _visibleItems();
    final stillScanningForUpdates =
        _filter == _BookshelfFilter.updated &&
        visible.isEmpty &&
        (_syncingAll || _offset < _total);

    return Scaffold(
      floatingActionButton: _showBackToTop
          ? BackToTopButton(onPressed: _scrollToTop)
          : null,
      body: RefreshIndicator(
        onRefresh: () => _load(force: true),
        edgeOffset: MediaQuery.paddingOf(context).top,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.vertical) {
              final shouldShow = n.metrics.pixels > 400;
              if (shouldShow != _showBackToTop) {
                setState(() => _showBackToTop = shouldShow);
              }
              if (!_loading &&
                  !_syncingAll &&
                  _loadMoreError == null &&
                  n.metrics.pixels > 0 &&
                  n.metrics.pixels > n.metrics.maxScrollExtent - 300) {
                unawaited(_loadMore());
              }
            }
            return false;
          },
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverAppBar(
                floating: true,
                snap: true,
                automaticallyImplyLeading: false,
                toolbarHeight: 0,
                bottom: PreferredSize(
                  preferredSize: Size.fromHeight(
                    _toolbarContentHeight(context),
                  ),
                  child: _buildToolbar(context, hp),
                ),
              ),
              if (_loading)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: hp),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (_, _) => const ComicCardSkeleton(),
                      childCount: 12,
                    ),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: cardExtent,
                      childAspectRatio: 0.54,
                      mainAxisSpacing: AppSpacing.md,
                      crossAxisSpacing: AppSpacing.md,
                    ),
                  ),
                )
              else if (_currentItemsEmpty && _loadError != null)
                SliverFillRemaining(
                  child: ErrorRetryView(
                    message: AppLocalizations.of(
                      context,
                    )!.refreshFailedDetail(_loadError!),
                    onRetry: () => unawaited(_load(force: true)),
                  ),
                )
              else if (_currentItemsEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildEmptyState(context),
                )
              else if (stillScanningForUpdates)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildScanningUpdates(context),
                )
              else if (visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildFilteredEmptyState(context),
                )
              else
                _buildComicCollection(context, hp, visible),
              if (!_loading &&
                  !_currentItemsEmpty &&
                  !_syncingAll &&
                  _offset < _total)
                SliverToBoxAdapter(
                  child: LoadMoreFooter(
                    loading: _loadingMore,
                    onPressed: _loadMore,
                    label: _loadMoreError != null
                        ? AppLocalizations.of(context)!.retryButton
                        : AppLocalizations.of(
                            context,
                          )!.loadMoreProgress(_offset, _total),
                    detail: _loadMoreError,
                    horizontalPadding: hp,
                  ),
                ),
              const SliverToBoxAdapter(
                child: BranchBottomSlack(extra: AppSpacing.xxl),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
