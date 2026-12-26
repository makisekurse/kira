part of '../search_page.dart';

/// 「发现」标签页：按题材 tag / 大分类浏览漫画，可切换 HOT / COPY 两个源。
///
/// 没有搜索框——关键字搜索走的是另一个接口（见 [_SearchTab]）。
/// 数据源独立于首页，用 [UserManager.discoverSource] 单独持久化。
class _DiscoverTab extends StatefulWidget {
  const _DiscoverTab({required this.api, required this.initRepository});

  final ApiClient api;
  final SearchInitRepository initRepository;

  @override
  State<_DiscoverTab> createState() => _DiscoverTabState();
}

class _DiscoverTabState extends State<_DiscoverTab>
    with AutomaticKeepAliveClientMixin, BranchDeferredInit {
  final _user = UserManager();
  final _themeIndex = ComicThemeIndex.instance;
  final _scrollController = ScrollController();

  // 请求与界面都使用同一个源快照，不在设置通知到达前混用新旧源。
  late String _source = _effectiveDiscoverSource(_user.discoverSource);
  late SearchInitRepository _initRepo = _repositoryForSource(_source);
  late final _copyFilterRepo = CopyFilterRepository(api: widget.api);
  late final _popularListRepos = {
    'hot': DiscoverPopularListRepository(api: widget.api),
    'copy': DiscoverPopularListRepository(source: 'copy', api: widget.api),
  };

  List<m.Theme> _tags = [];
  List<Comic> _comics = [];
  List<Comic> _visibleComics = const [];
  m.CopyFilterOptions _copyFilters = m.CopyFilterOptions.empty;

  String? _selectedTag;
  String? _selectedTop;
  String _ordering = ApiOrdering.popular;
  bool _tagsExpanded = false;
  bool _loadingMore = false;
  bool _searching = false;
  final ValueNotifier<bool> _canScrollUp = ValueNotifier<bool>(false);
  List<m.Theme>? _cachedTagNamesSource;
  Map<String, String> _cachedTagNamesByPathWord = const {};
  bool _metadataLoading = false;
  bool _tagsFailed = false;
  bool _copyFiltersFailed = false;
  Object? _metadataError;
  bool _listFailed = false;
  Object? _listError;
  bool _loadMoreFailed = false;
  Object? _loadMoreError;
  bool _hasMore = false;
  int _offset = 0;
  int _total = 0;

  // 元数据不受筛选变化影响；列表的每次首屏请求则使旧首屏和分页一起失效。
  int _metadataEpoch = 0;
  int _listEpoch = 0;
  int _autoFillUsedForEpoch = 0;
  bool _autoFilling = false;
  late bool _lastHidePicaEntry = _user.pica.hideEntry;
  late bool _lastDiscoverListView = _user.general.discoverListView;
  bool _syncingReadingProgress = false;
  bool _syncReadingProgressPending = false;

  String _effectiveDiscoverSource(String raw) =>
      (raw == 'pica' && _user.pica.hideEntry) ? 'hot' : raw;

  bool get _isPicaSource => _source == 'pica' && !_user.pica.hideEntry;
  bool get _isCopySource => _source == 'copy';
  bool get _hasRawResults => _comics.isNotEmpty;
  bool get _hasVisibleResults => _visibleComics.isNotEmpty;
  bool get _metadataFailed => _tagsFailed || _copyFiltersFailed;
  bool get _canLoadMore =>
      _hasRawResults &&
      _hasMore &&
      !_searching &&
      !_loadingMore &&
      !_listFailed &&
      !_loadMoreFailed;

  /// 切到「搜索」再切回来时保留筛选、漫画列表与滚动位置。
  @override
  bool get wantKeepAlive => true;

  bool get _canResetFilters =>
      _selectedTop != null ||
      _selectedTag != null ||
      _ordering != ApiOrdering.popular;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onUserChanged);
    _user.general.addListener(_onFilterChanged);
    _themeIndex.addListener(_onFilterChanged);
    deferInitialLoadToBranchActivation();
  }

  @override
  void onBranchFirstActivated() {
    unawaited(_themeIndex.ensureLoaded());
    if (_isPicaSource) return;
    _kickFilterIndexing();
    // 仅首次激活的初始化允许读默认列表缓存；切源/重置/刷新都直连。
    unawaited(_reload(useListCache: true));
  }

  @override
  void dispose() {
    _themeIndex.removeListener(_onFilterChanged);
    _user.general.removeListener(_onFilterChanged);
    _user.removeListener(_onUserChanged);
    _canScrollUp.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  SearchInitRepository _repositoryForSource(String source) {
    final effective = source == 'copy' ? 'copy' : 'hot';
    return widget.initRepository.source == effective
        ? widget.initRepository
        : SearchInitRepository(source: effective, api: widget.api);
  }

  bool _isCurrentMetadata(int epoch, String source) =>
      mounted &&
      epoch == _metadataEpoch &&
      source == _source &&
      source == _effectiveDiscoverSource(_user.discoverSource);

  bool _isCurrentList(int epoch, String source) =>
      mounted &&
      epoch == _listEpoch &&
      source == _source &&
      source == _effectiveDiscoverSource(_user.discoverSource);

  void _recomputeFiltered() {
    final exempt = _selectedTag != null && _selectedTag!.isNotEmpty
        ? {_selectedTag!}
        : const <String>{};
    final filtered = ComicContentFilter.filterComics(
      _comics,
      settings: _user.general,
      themeIndex: _themeIndex,
      exemptThemePathWords: exempt,
    );
    _visibleComics = filtered.visible;
  }

  void _kickFilterIndexing() {
    if (_isPicaSource) return;
    ComicBlockedThemeSyncer.instance.kickIndexing(
      settings: _user.general,
      api: widget.api,
      themeIndex: _themeIndex,
      visibleComics: _visibleComics,
      scope: 'discover',
      preferredSource: _source,
      exemptThemes: _selectedTag == null ? const <String>{} : {_selectedTag!},
    );
  }

  void _onFilterChanged() {
    if (!mounted) return;
    final listView = _user.general.discoverListView;
    if (_isPicaSource) {
      if (_lastDiscoverListView != listView) {
        _lastDiscoverListView = listView;
        setState(() {});
      }
      return;
    }
    _lastDiscoverListView = listView;
    setState(_recomputeFiltered);
    _kickFilterIndexing();
    if (listView && _hasVisibleResults) {
      unawaited(_syncVisibleReadingProgress());
    }
    if (_user.general.isComicFilterActive &&
        !_searching &&
        !_loadingMore &&
        !_autoFilling &&
        !_listFailed &&
        !_loadMoreFailed &&
        _hasRawResults &&
        _hasMore &&
        _visibleComics.length < ComicContentFilter.minInitialVisibleCount &&
        _autoFillUsedForEpoch < ComicContentFilter.maxAutoFillPages) {
      unawaited(
        _autoFillRemaining(
          epoch: _listEpoch,
          source: _source,
          ordering: _ordering,
          tag: _selectedTag,
          top: _selectedTop,
          targetVisibleCount: ComicContentFilter.minInitialVisibleCount,
        ),
      );
    }
  }

  void _onUserChanged() {
    if (!mounted) return;
    final source = _effectiveDiscoverSource(_user.discoverSource);
    final hidePica = _user.pica.hideEntry;
    if (source != _source) {
      _lastHidePicaEntry = hidePica;
      unawaited(_switchSource(source));
    } else if (hidePica != _lastHidePicaEntry) {
      _lastHidePicaEntry = hidePica;
      setState(() {});
    }
  }

  /// 先同步页面快照再启动请求，避免设置异步落盘/通知期间刷新到旧源。
  Future<void> _selectSource(String source) async {
    if (source == _source) return;
    final saveSource = _user.setDiscoverSource(source);
    unawaited(_switchSource(source));
    try {
      await saveSource;
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'discover_tab.set_source',
        ),
      );
    }
  }

  Future<void> _switchSource(String source, {bool forceRefresh = false}) {
    setState(() {
      _source = source;
      if (source != 'pica') {
        _initRepo = _repositoryForSource(source);
      }
      _tags = [];
      _copyFilters = m.CopyFilterOptions.empty;
      _selectedTag = null;
      _selectedTop = null;
      _ordering = ApiOrdering.popular;
      _tagsExpanded = false;
    });
    if (source == 'pica') return Future<void>.value();
    final reload = _reload(forceRefresh: forceRefresh);
    unawaited(_scrollToTop());
    return reload;
  }

  /// 列表与筛选元数据并行更新，刷新手势会等到两者都完成。
  Future<void> _reload({
    bool forceRefresh = false,
    bool keepResults = false,
    bool useListCache = false,
  }) async {
    await Future.wait<void>([
      _loadMetadata(forceRefresh: forceRefresh),
      _loadComics(
        forceRefresh: forceRefresh,
        keepResults: keepResults,
        useListCache: useListCache,
      ),
    ]);
  }

  Future<void> _refresh() {
    final source = _effectiveDiscoverSource(_user.discoverSource);
    if (source != _source) {
      return _switchSource(source, forceRefresh: true);
    }
    return _reload(forceRefresh: true, keepResults: true);
  }

  /// 重置仍然展示「全部 + 热度」列表，不再退回只有题材的空白态。
  void _resetFilters() {
    setState(() {
      _selectedTop = null;
      _selectedTag = null;
      _ordering = ApiOrdering.popular;
      _recomputeFiltered();
    });
    unawaited(_loadComics());
    unawaited(_scrollToTop());
  }

  Future<void> _loadMetadata({bool forceRefresh = false}) async {
    final epoch = ++_metadataEpoch;
    final source = _source;
    final repository = _initRepo;
    setState(() {
      _metadataLoading = true;
      _tagsFailed = false;
      _copyFiltersFailed = false;
      _metadataError = null;
    });
    try {
      await Future.wait<void>([
        _loadInit(repository, epoch, source, forceRefresh: forceRefresh),
        if (source == 'copy')
          _loadCopyFilters(epoch, source, forceRefresh: forceRefresh),
      ]);
    } finally {
      if (_isCurrentMetadata(epoch, source)) {
        setState(() => _metadataLoading = false);
      }
    }
  }

  Future<void> _loadInit(
    SearchInitRepository repository,
    int epoch,
    String source, {
    required bool forceRefresh,
  }) async {
    try {
      final data = forceRefresh
          ? await repository.forceRefreshApi()
          : await repository.load();
      if (!_isCurrentMetadata(epoch, source)) return;
      _themeIndex.recordKnownThemes(data.tags);
      setState(() => _tags = data.tags);
    } catch (e, stack) {
      if (!_isCurrentMetadata(epoch, source)) return;
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'discover_tab.load_init',
        ),
      );
      // 刷新可能使尚未显示的缓存回包失效；失败后在当前代次恢复缓存。
      if (_tags.isEmpty) {
        try {
          final cached = await repository.loadFromCache();
          if (!_isCurrentMetadata(epoch, source)) return;
          if (cached != null) {
            _themeIndex.recordKnownThemes(cached.tags);
            setState(() => _tags = cached.tags);
          }
        } catch (cacheError, cacheStack) {
          if (!_isCurrentMetadata(epoch, source)) return;
          unawaited(
            AppLogger.instance.recordWarning(
              cacheError,
              stackTrace: cacheStack,
              source: 'discover_tab.restore_tags_cache',
            ),
          );
        }
      }
      setState(() {
        _tagsFailed = true;
        _metadataError = e;
      });
    }
  }

  Future<void> _loadCopyFilters(
    int epoch,
    String source, {
    required bool forceRefresh,
  }) async {
    try {
      final options = forceRefresh
          ? await _copyFilterRepo.forceRefreshApi()
          : await _copyFilterRepo.load();
      if (!_isCurrentMetadata(epoch, source)) return;
      setState(() => _copyFilters = options);
    } catch (e, stack) {
      if (!_isCurrentMetadata(epoch, source)) return;
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'discover_tab.load_copy_filters',
        ),
      );
      if (_copyFilters.tops.isEmpty) {
        try {
          final cached = await _copyFilterRepo.loadFromCache();
          if (!_isCurrentMetadata(epoch, source)) return;
          if (cached != null) setState(() => _copyFilters = cached);
        } catch (cacheError, cacheStack) {
          if (!_isCurrentMetadata(epoch, source)) return;
          unawaited(
            AppLogger.instance.recordWarning(
              cacheError,
              stackTrace: cacheStack,
              source: 'discover_tab.restore_copy_filters_cache',
            ),
          );
        }
      }
      setState(() {
        _copyFiltersFailed = true;
        _metadataError = e;
      });
    }
  }

  Future<({List<Comic> list, int total})> _fetchComicPage({
    required String source,
    required String ordering,
    required int offset,
    required String? tag,
    required String? top,
  }) => source == 'copy'
      ? widget.api.manga.getCopyComicList(
          ordering: ordering,
          offset: offset,
          theme: tag,
          top: top,
        )
      : widget.api.manga.getComicList(
          ordering: ordering,
          offset: offset,
          theme: tag,
        );

  /// 仅「分支首次激活 + 默认条件（全部题材 + 热度）+ offset 0」走仓库缓存
  /// （TTL 1 天，[forceRefresh] 绕过）；切源/重置/筛选等后续操作一律直连 API，
  /// 保证用户主动操作总能看到最新列表。
  Future<({List<Comic> list, int total})> _fetchFirstPage({
    required bool forceRefresh,
    required bool useListCache,
    required String source,
    required String ordering,
    required String? tag,
    required String? top,
  }) async {
    final isDefaultQuery =
        ordering == ApiOrdering.popular && tag == null && top == null;
    if (!isDefaultQuery || !useListCache) {
      return _fetchComicPage(
        source: source,
        ordering: ordering,
        offset: 0,
        tag: tag,
        top: top,
      );
    }
    final page = _popularListRepos[source]!;
    final data = forceRefresh
        ? await page.forceRefreshApi()
        : await page.load();
    return (list: data.list, total: data.total);
  }

  Future<void> _autoFillRemaining({
    required int epoch,
    required String source,
    required String ordering,
    required String? tag,
    required String? top,
    required int targetVisibleCount,
  }) async {
    if (!_user.general.isComicFilterActive || _autoFilling) return;
    _autoFilling = true;
    try {
      while (_autoFillUsedForEpoch < ComicContentFilter.maxAutoFillPages &&
          _hasMore &&
          _visibleComics.length < targetVisibleCount) {
        if (ComicContentFilter.autoFillDelay > Duration.zero) {
          await Future<void>.delayed(ComicContentFilter.autoFillDelay);
        }
        if (!_isCurrentList(epoch, source)) return;
        _autoFillUsedForEpoch++;
        try {
          final next = await _fetchComicPage(
            source: source,
            ordering: ordering,
            offset: _offset,
            tag: tag,
            top: top,
          );
          if (!_isCurrentList(epoch, source)) return;
          _themeIndex.recordComics(next.list);
          setState(() {
            _comics.addAll(next.list);
            _offset += next.list.length;
            _total = next.total;
            _hasMore = next.list.isNotEmpty && _offset < _total;
            _recomputeFiltered();
          });
          _kickFilterIndexing();
          if (_user.general.discoverListView && _hasVisibleResults) {
            unawaited(_syncVisibleReadingProgress());
          }
        } catch (e, stack) {
          if (!_isCurrentList(epoch, source)) return;
          unawaited(
            AppLogger.instance.recordWarning(
              e,
              stackTrace: stack,
              source: 'discover_tab.auto_fill',
            ),
          );
          setState(() {
            _loadMoreFailed = true;
            _loadMoreError = e;
          });
          return;
        }
      }
    } finally {
      _autoFilling = false;
    }
  }

  Future<void> _loadComics({
    bool keepResults = false,
    bool forceRefresh = false,
    bool useListCache = false,
  }) async {
    final epoch = ++_listEpoch;
    _autoFillUsedForEpoch = 0;
    final source = _source;
    final ordering = _ordering;
    final tag = _selectedTag;
    final top = _selectedTop;
    setState(() {
      if (!keepResults) {
        _comics = [];
        _visibleComics = const [];
        _offset = 0;
        _total = 0;
        _hasMore = false;
        _tagsExpanded = false;
      }
      _searching = true;
      _loadingMore = false;
      _listFailed = false;
      _loadMoreFailed = false;
      _loadMoreError = null;
    });
    try {
      final result = await _fetchFirstPage(
        forceRefresh: forceRefresh,
        useListCache: useListCache,
        source: source,
        ordering: ordering,
        tag: tag,
        top: top,
      );
      if (!_isCurrentList(epoch, source)) return;
      _themeIndex.recordComics(result.list);
      setState(() {
        _comics = List.of(result.list);
        _total = result.total;
        _offset = result.list.length;
        _hasMore = result.list.isNotEmpty && _offset < _total;
        _recomputeFiltered();
      });
      _kickFilterIndexing();
      if (_user.general.discoverListView && _hasVisibleResults) {
        unawaited(_syncVisibleReadingProgress());
      }
      await _autoFillRemaining(
        epoch: epoch,
        source: source,
        ordering: ordering,
        tag: tag,
        top: top,
        targetVisibleCount: ComicContentFilter.minInitialVisibleCount,
      );
    } catch (e, stack) {
      if (!_isCurrentList(epoch, source)) return;
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'discover_tab.load_comics',
        ),
      );
      setState(() {
        _listFailed = true;
        _listError = e;
      });
    } finally {
      if (_isCurrentList(epoch, source)) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _loadMore({bool retry = false}) async {
    if (_searching ||
        _loadingMore ||
        !_hasRawResults ||
        !_hasMore ||
        _listFailed ||
        (_loadMoreFailed && !retry)) {
      return;
    }
    final epoch = _listEpoch;
    final source = _source;
    final ordering = _ordering;
    final tag = _selectedTag;
    final top = _selectedTop;
    final offset = _offset;
    final visibleBefore = _visibleComics.length;
    setState(() {
      _loadingMore = true;
      _loadMoreFailed = false;
      _loadMoreError = null;
    });
    try {
      final result = await _fetchComicPage(
        source: source,
        ordering: ordering,
        offset: offset,
        tag: tag,
        top: top,
      );
      if (!_isCurrentList(epoch, source)) return;
      _themeIndex.recordComics(result.list);
      setState(() {
        _comics.addAll(result.list);
        _offset = offset + result.list.length;
        _total = result.total;
        // 某些源的 total 会滞后；空页必须终止，不能反复请求同一 offset。
        _hasMore = result.list.isNotEmpty && _offset < _total;
        _recomputeFiltered();
      });
      _kickFilterIndexing();
      if (_user.general.discoverListView && _hasVisibleResults) {
        unawaited(_syncVisibleReadingProgress());
      }
      if (_visibleComics.length <= visibleBefore) {
        _autoFillUsedForEpoch = 0;
        await _autoFillRemaining(
          epoch: epoch,
          source: source,
          ordering: ordering,
          tag: tag,
          top: top,
          targetVisibleCount: visibleBefore + 1,
        );
      }
    } catch (e, stack) {
      if (!_isCurrentList(epoch, source)) return;
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'discover_tab.load_more',
        ),
      );
      setState(() {
        _loadMoreFailed = true;
        _loadMoreError = e;
      });
    } finally {
      if (_isCurrentList(epoch, source)) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _setOrdering(String value) {
    if (_ordering == value) return;
    setState(() => _ordering = value);
    unawaited(_loadComics());
    unawaited(_scrollToTop());
  }

  /// 题材与 COPY 地区可叠加；null 表示「全部」。
  void _selectTag(String? tagPathWord) {
    setState(() {
      _selectedTag = tagPathWord;
      _recomputeFiltered();
    });
    unawaited(_loadComics());
    unawaited(_scrollToTop());
  }

  void _selectTop(String? topPathWord) {
    setState(() => _selectedTop = topPathWord);
    unawaited(_loadComics());
    unawaited(_scrollToTop());
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _toggleTagsExpanded() {
    setState(() => _tagsExpanded = !_tagsExpanded);
  }

  Future<void> _handleLongPressTag(String pathWord, String name) async {
    final nowBlocked = await confirmToggleComicThemeBlock(
      context,
      pathWord: pathWord,
      displayName: name,
    );
    if (!mounted) return;
    if (nowBlocked &&
        _selectedTag != null &&
        GeneralSettings.normalizeThemePathWord(_selectedTag!) ==
            GeneralSettings.normalizeThemePathWord(pathWord)) {
      _selectTag(null);
    }
  }

  List<FilterChipOption> _topOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.searchFilterAll,
      value: '',
      icon: Icons.public,
      selected: _selectedTop == null,
    ),
    for (final t in _copyFilters.tops)
      FilterChipOption(
        label: t.name,
        value: t.pathWord,
        selected: _selectedTop == t.pathWord,
      ),
  ];

  List<FilterChipOption> _tagOptions(AppLocalizations l10n) {
    final hideBlocked = _user.general.comicFilterEnabled;
    final blockedSet = _user.general.comicBlockedThemeSet;
    return [
      FilterChipOption(
        label: l10n.searchFilterAll,
        value: '',
        icon: Icons.local_offer_outlined,
        selected: _selectedTag == null,
      ),
      for (final t in _tags)
        if (!hideBlocked ||
            _selectedTag == t.pathWord ||
            !blockedSet.contains(
              GeneralSettings.normalizeThemePathWord(t.pathWord),
            ))
          FilterChipOption(
            label: t.name,
            value: t.pathWord,
            selected: _selectedTag == t.pathWord,
          ),
    ];
  }

  List<FilterChipOption> _orderingOptions(AppLocalizations l10n) => [
    FilterChipOption(
      label: l10n.popularOrder,
      value: ApiOrdering.popular,
      icon: Icons.whatshot,
      selected: _ordering == ApiOrdering.popular,
    ),
    FilterChipOption(
      label: l10n.updateOrder,
      value: ApiOrdering.datetimeUpdated,
      icon: Icons.schedule,
      selected: _ordering == ApiOrdering.datetimeUpdated,
    ),
  ];

  Widget _buildFilters(BuildContext context, double hp) {
    final l10n = AppLocalizations.of(context)!;
    final blockedTagsForGrid = _user.general.comicFilterEnabled
        ? _user.general.comicBlockedThemeSet
        : const <String>{};

    return Padding(
      padding: EdgeInsets.fromLTRB(hp, AppSpacing.md, hp, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_metadataLoading || (_searching && _hasRawResults)) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (_metadataFailed)
            InlineRetryNotice(
              message: l10n.discoverFiltersFailed,
              detail: NetworkError.describe(_metadataError),
              onRetry: () => unawaited(_loadMetadata(forceRefresh: true)),
            ),
          if (_isCopySource && _copyFilters.tops.isNotEmpty) ...[
            FilterChipRow(
              options: _topOptions(l10n),
              onTap: (o) => _selectTop(o.value.isEmpty ? null : o.value),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          FilterChipRow(
            options: _orderingOptions(l10n),
            wrap: true,
            onTap: (o) => _setOrdering(o.value),
            // 行尾仅保留常驻的视图切换与三源切换，避免「重置」出现后把行尾整体挤到下一行。
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DiscoverViewModeButton(
                  isListView: _user.general.discoverListView,
                  onToggle: _toggleViewMode,
                ),
                const SizedBox(width: AppSpacing.xs),
                _DiscoverSourceSwitcher(
                  currentSource: _source,
                  allowPica: !_user.pica.hideEntry,
                  onSelected: (next) => unawaited(_selectSource(next)),
                ),
              ],
            ),
          ),
          // 展开时只渲染下面的题材网格，不再重复一条横向 chip 行。
          if (_tags.isNotEmpty && !_tagsExpanded) ...[
            const SizedBox(height: AppSpacing.sm),
            FilterChipRow(
              options: _tagOptions(l10n),
              onTap: (o) => _selectTag(o.value.isEmpty ? null : o.value),
              onLongPress: (o) =>
                  unawaited(_handleLongPressTag(o.value, o.label)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_canResetFilters) ...[
                    filterRowButton(
                      onPressed: _resetFilters,
                      icon: Icons.restart_alt,
                      label: l10n.resetButton,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  FilterTagsToggleButton(
                    expanded: false,
                    onPressed: _toggleTagsExpanded,
                  ),
                ],
              ),
            ),
          ],
          if (_tagsExpanded && _tags.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            SectionHeader(
              title: l10n.allTagsTitle,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_canResetFilters) ...[
                    filterRowButton(
                      onPressed: _resetFilters,
                      icon: Icons.restart_alt,
                      label: l10n.resetButton,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  FilterTagsToggleButton(
                    expanded: true,
                    onPressed: _toggleTagsExpanded,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            AllTagsGrid(
              tags: [
                for (final t in _tags)
                  FilterTagOption(
                    name: t.name,
                    pathWord: t.pathWord,
                    count: t.count,
                  ),
              ],
              selectedTag: _selectedTag,
              blockedTags: blockedTagsForGrid,
              onSelected: _selectTag,
              onLongPressTag: (t) =>
                  unawaited(_handleLongPressTag(t.pathWord, t.name)),
            ),
          ],
          if (_tags.isEmpty && _canResetFilters) ...[
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: Alignment.centerRight,
              child: filterRowButton(
                onPressed: _resetFilters,
                icon: Icons.restart_alt,
                label: l10n.resetButton,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _toggleViewMode() {
    final next = !_user.general.discoverListView;
    unawaited(_user.general.setDiscoverListView(next));
    if (next) {
      unawaited(_syncVisibleReadingProgress());
    }
  }

  final Map<String, String> _localProgressByPathWord = {};

  Future<void> _syncVisibleReadingProgress() async {
    if (!_user.general.discoverListView || _visibleComics.isEmpty) return;
    if (_syncingReadingProgress) {
      _syncReadingProgressPending = true;
      return;
    }
    _syncingReadingProgress = true;
    try {
      do {
        _syncReadingProgressPending = false;
        if (!mounted ||
            !_user.general.discoverListView ||
            _visibleComics.isEmpty) {
          return;
        }
        final missing = <String>[
          for (final comic in _visibleComics)
            if (comic.pathWord.isNotEmpty &&
                !_localProgressByPathWord.containsKey(comic.pathWord))
              comic.pathWord,
        ];
        if (missing.isEmpty) continue;
        final summaries = await ReadingHistory.readBookshelfSummariesForComics(
          missing,
        );
        if (!mounted) return;
        var hasNonEmpty = false;
        for (final pw in missing) {
          final name = summaries.latestChapterNames[pw]?.trim() ?? '';
          _localProgressByPathWord[pw] = name;
          if (name.isNotEmpty) hasNonEmpty = true;
        }
        if (hasNonEmpty) {
          setState(() {});
        }
      } while (_syncReadingProgressPending && mounted);
    } finally {
      _syncingReadingProgress = false;
    }
  }

  Map<String, String> _resolveTagNamesByPathWord() {
    if (identical(_cachedTagNamesSource, _tags)) {
      return _cachedTagNamesByPathWord;
    }
    _cachedTagNamesSource = _tags;
    return _cachedTagNamesByPathWord = <String, String>{
      for (final t in _tags)
        GeneralSettings.normalizeThemePathWord(t.pathWord): t.name,
    };
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isListView = _user.general.discoverListView;
    if (_isPicaSource) {
      return PicaDiscoverView(
        viewModeSwitcher: DiscoverViewModeButton(
          isListView: isListView,
          onToggle: _toggleViewMode,
        ),
        sourceSwitcher: _DiscoverSourceSwitcher(
          currentSource: _source,
          allowPica: !_user.pica.hideEntry,
          onSelected: (next) => unawaited(_selectSource(next)),
        ),
      );
    }
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final cardExtent = ScreenLayout.cardExtent(screenWidth);
    final tagNamesByPathWord = _resolveTagNamesByPathWord();

    void openComic(Comic comic, String heroTagBase) {
      context
          .pushNamed(
            AppRoutes.comicDetail,
            pathParameters: {'pathWord': comic.pathWord},
            extra: ComicDetailExtra(
              initialComic: comic,
              heroTagBase: heroTagBase,
            ),
          )
          .then((_) {
            if (!mounted) return;
            _localProgressByPathWord.remove(comic.pathWord);
            if (_user.general.discoverListView) {
              unawaited(_syncVisibleReadingProgress());
            }
          });
    }

    return Stack(
      children: [
        RefreshIndicator(
          onRefresh: _refresh,
          child: ResultScrollListener(
            canScrollUpNotifier: _canScrollUp,
            onLoadMore: _canLoadMore ? _loadMore : null,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                // 全部筛选和题材网格一起滚出视口，只有外层 TabBar 固定。
                SliverToBoxAdapter(child: _buildFilters(context, hp)),
                if (_searching && !_hasRawResults)
                  isListView
                      ? SliverComicDetailedListSkeleton(horizontalPadding: hp)
                      : SliverComicGridSkeleton(
                          horizontalPadding: hp,
                          cardExtent: cardExtent,
                        ),
                if (!_searching && _listFailed && !_hasRawResults)
                  SliverErrorRetryView(
                    message: _listError == null
                        ? l10n.discoverRequestFailed
                        : NetworkError.message(_listError!),
                    onRetry: () => unawaited(_loadComics()),
                  ),
                if (!_searching && !_listFailed && !_hasRawResults)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.all(hp),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.auto_stories_outlined,
                            size: AppIconSize.empty,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            l10n.discoverEmptyResults,
                            textAlign: TextAlign.center,
                            style: tt.bodyLarge?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!_searching &&
                    !_listFailed &&
                    _hasRawResults &&
                    !_hasVisibleResults)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: ComicAllHiddenView(
                      hasMore: _hasMore,
                      loadingMore: _loadingMore,
                      onLoadMore: _loadMore,
                      initialTags: _tags,
                      api: widget.api,
                    ),
                  ),
                if (_hasVisibleResults)
                  isListView
                      ? _ComicDetailedList(
                          comics: _visibleComics,
                          hp: hp,
                          loadingMore: _loadingMore,
                          scope: 'discover',
                          progressByPathWord: _localProgressByPathWord,
                          tagNamesByPathWord: tagNamesByPathWord,
                          onOpen: openComic,
                        )
                      : _ComicGrid(
                          comics: _visibleComics,
                          hp: hp,
                          cardExtent: cardExtent,
                          loadingMore: _loadingMore,
                          scope: 'discover',
                          onOpen: openComic,
                        ),
                if (_listFailed && _hasRawResults)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: hp),
                      child: InlineRetryNotice(
                        message: _listError == null
                            ? l10n.discoverRequestFailed
                            : NetworkError.message(_listError!),
                        onRetry: () =>
                            unawaited(_loadComics(keepResults: true)),
                      ),
                    ),
                  ),
                if (_loadMoreFailed)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: hp),
                      child: InlineRetryNotice(
                        message: l10n.loadMoreFailed,
                        detail: NetworkError.describe(_loadMoreError),
                        onRetry: () => unawaited(_loadMore(retry: true)),
                      ),
                    ),
                  )
                else if (_hasVisibleResults &&
                    _hasMore &&
                    !_listFailed &&
                    !_searching)
                  SliverToBoxAdapter(
                    child: LoadMoreFooter(
                      loading: _loadingMore,
                      onPressed: _loadMore,
                      label: l10n.loadMoreProgress(_offset, _total),
                      horizontalPadding: hp,
                    ),
                  ),
                const SliverToBoxAdapter(child: BranchBottomSlack(extra: 72)),
              ],
            ),
          ),
        ),
        Positioned(
          right: AppSpacing.md,
          // 叠加悬浮导航栏高度，底栏隐藏时按钮落到屏幕底部。
          bottom: AppSpacing.md + NavBarInset.of(context),
          child: ValueListenableBuilder<bool>(
            valueListenable: _canScrollUp,
            builder: (context, canScrollUp, _) => canScrollUp
                ? BackToTopButton(onPressed: _scrollToTop)
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}
