import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_localizations.dart';
import '../models/novel_reading_progress.dart';
import '../models/pica_settings.dart';
import '../models/reader_settings.dart';
import '../models/user_manager.dart';
import '../repositories/comic_detail_repository.dart';
import '../repositories/novel_repository.dart';
import '../routing/app_router.dart';
import '../routing/branch_activation.dart';

import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/app_storage.dart';
import '../utils/app_update.dart';
import '../utils/dir_stats.dart';
import '../utils/favorite_image_store.dart';
import '../utils/novel_illustration_cache.dart';
import '../utils/novel_reading_store.dart';
import '../utils/reading_history.dart';
import '../utils/reading_stats.dart';
import '../utils/reading_stats_offline.dart';
import '../utils/remote_notice_service.dart';
import '../utils/screen_layout.dart';
import '../utils/settings_rebuild_guard.dart';
import '../utils/sr_disk_cache.dart';

import '../widgets/account_avatar.dart';
import '../widgets/branch_bottom_slack.dart';
import '../widgets/setting_tile_group.dart';
import 'reader/reader_sr_disk_cache.dart';
part 'profile/profile_cards.dart';

const _noticeCenterColor = Color(0xFFEB6F92);

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage>
    with SettingsRebuildGuard<ProfilePage>, BranchDeferredInit {
  final _user = UserManager();
  final _favoriteImages = FavoriteImageStore();
  final _readerSettings = ReaderSettings();
  final _picaSettings = PicaSettings();

  /// 最近一次阅读记录,供「继续阅读」入口展示。null 表示无本地阅读记录。
  ({String pathWord, ReadingRecord record, String comicName})? _continueRecord;

  /// 最近一次轻小说阅读进度,供「继续阅读轻小说」入口展示。
  NovelReadingProgress? _continueNovel;

  /// 可再生缓存总占用（图片/正文/超分/临时诊断）；异步计算完成前为 null。
  int? _totalCacheBytes;

  /// 阅读统计入口副标题摘要（严格联动 `PicaSettings.hideEntry`）。
  ProfileStatsSummary? _statsSummary;

  bool _branchVisible = true;
  bool _comicHistoryDirty = false;
  bool _novelHistoryDirty = false;
  bool _statsSummaryDirty = false;

  @override
  void initState() {
    super.initState();
    _user.addListener(handleSettingsChanged);
    _favoriteImages.addListener(_onFavoriteImagesChanged);
    _readerSettings.addListener(_onStatsSummaryDependencyChanged);
    _picaSettings.addListener(_onStatsSummaryDependencyChanged);
    // 页面常驻于底部导航分支，initState 只在首次进入时跑一次；
    // 漫画与轻小说进度监听解耦，且在非前台时仅标脏、切回前台再刷，避免阅读翻页触发后台读盘。
    ReadingHistory.changes.addListener(_onComicHistoryChanged);
    NovelReadingStore.changes.addListener(_onNovelHistoryChanged);
    ReadingStats.changes.addListener(_onStatsSummaryDependencyChanged);
    deferInitialLoadToBranchActivation();
  }

  @override
  void onBranchFirstActivated() {
    unawaited(_loadContinueRecord());
    unawaited(_loadContinueNovel());
    unawaited(_loadCacheSizeSummary());
    unawaited(_loadStatsSummary());
    unawaited(_favoriteImages.ensureLoaded());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    final becameVisible = visible && !_branchVisible;
    _branchVisible = visible;
    if (becameVisible && branchInitialLoadStarted) {
      if (_comicHistoryDirty) {
        _comicHistoryDirty = false;
        unawaited(_loadContinueRecord());
      }
      if (_novelHistoryDirty) {
        _novelHistoryDirty = false;
        unawaited(_loadContinueNovel());
      }
      if (_statsSummaryDirty) {
        _statsSummaryDirty = false;
        unawaited(_loadStatsSummary());
      }
    }
  }

  @override
  void dispose() {
    ReadingStats.changes.removeListener(_onStatsSummaryDependencyChanged);
    _picaSettings.removeListener(_onStatsSummaryDependencyChanged);
    _readerSettings.removeListener(_onStatsSummaryDependencyChanged);
    NovelReadingStore.changes.removeListener(_onNovelHistoryChanged);
    ReadingHistory.changes.removeListener(_onComicHistoryChanged);
    _favoriteImages.removeListener(_onFavoriteImagesChanged);
    _user.removeListener(handleSettingsChanged);
    super.dispose();
  }

  @override
  Object watchedSettings() => (
    _user.isLoggedIn,
    _user.username,
    _user.nickname,
    _user.avatar,
    _user.showNovel,
  );

  @override
  void onWatchedSettingsChanged() {
    setState(() {});
    // 开关重新打开时补一次进度加载，避免入口一直空缺。
    if (_user.showNovel && branchInitialLoadStarted) {
      unawaited(_loadContinueNovel());
    }
  }

  void _onFavoriteImagesChanged() {
    if (mounted) setState(() {});
  }

  void _onComicHistoryChanged() {
    if (!branchInitialLoadStarted) return;
    if (!_branchVisible) {
      _comicHistoryDirty = true;
      return;
    }
    unawaited(_loadContinueRecord());
  }

  void _onNovelHistoryChanged() {
    if (!branchInitialLoadStarted) return;
    if (!_branchVisible) {
      _novelHistoryDirty = true;
      return;
    }
    unawaited(_loadContinueNovel());
  }

  void _onStatsSummaryDependencyChanged() {
    if (!branchInitialLoadStarted) return;
    if (!_branchVisible) {
      _statsSummaryDirty = true;
      return;
    }
    unawaited(_loadStatsSummary());
  }

  Future<void> _loadStatsSummary() async {
    try {
      final summary = await computeProfileStatsSummary();
      if (!mounted) return;
      setState(() => _statsSummary = summary);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'profile.load_stats_summary',
        ),
      );
    }
  }

  Future<void> _loadCacheSizeSummary() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final supportDir = await getApplicationSupportDirectory();
      final sep = Platform.pathSeparator;
      final bytes = await sumCacheDirectoriesAndApks(
        directoryPaths: <String>[
          '${tempDir.path}${sep}readerImageCache',
          '${tempDir.path}$sep${NovelIllustrationCache.cacheKey}',
          '${tempDir.path}$sep${DefaultCacheManager.key}',
          '${tempDir.path}$sep${AppPersistentCache.cacheDirectoryName}',
          '${tempDir.path}$sep${ReaderSrDiskCache.dirName}',
          '${tempDir.path}${sep}kira_ncnn_cache',
          '${tempDir.path}${sep}kira_exports',
          '${supportDir.path}$sep${FileNovelCacheStore.directoryName}',
          '${supportDir.path}$sep${SrDiskCache.rootDirName}',
          '${supportDir.path}${sep}logs',
        ],
        apkRootDirPath: tempDir.path,
      );
      if (!mounted) return;
      setState(() => _totalCacheBytes = bytes);
    } catch (_) {
      // path_provider 不可用时静默忽略（例如精简 widget 测试环境）。
    }
  }

  /// 载入最近一条本地阅读记录。记录里的漫画名可能为空(旧记录),
  /// 此时回退到详情本地缓存取一次名字——避免「继续阅读」副标题缺名字。
  Future<void> _loadContinueRecord() async {
    final latest = await ReadingHistory.latestRecord();
    final record = latest?.record;
    if (latest == null || record == null) {
      if (!mounted) return;
      setState(() {
        _continueRecord = null;
      });
      return;
    }
    var comicName = record.comicName;
    if (comicName.isEmpty) {
      try {
        final data = await ComicDetailRepository(
          latest.pathWord,
        ).loadFromCache();
        comicName = data?.comic.name ?? '';
      } catch (e, stack) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: stack,
            source: 'profile.load_continue_record',
          ),
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _continueRecord = (
        pathWord: latest.pathWord,
        record: record,
        comicName: comicName,
      );
    });
  }

  /// 载入本机最近一条轻小说阅读进度,只读本地存储,不发业务请求。
  Future<void> _loadContinueNovel() async {
    if (!_user.showNovel) return;
    try {
      final recent = await NovelReadingStore().readRecent(limit: 1);
      if (!mounted) return;
      setState(() => _continueNovel = recent.isEmpty ? null : recent.first);
    } catch (e, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: stack,
          source: 'profile.load_continue_novel',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hp = ScreenLayout.horizontalPadding(screenWidth);
    final isWide =
        ScreenLayout.contentWidth(screenWidth) >= ScreenLayout.wideBreakpoint;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).top),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(hp, 0, hp, 16),
              // 宽屏双栏：左列为账号/通用设置卡片 + 关于卡片，
              // 右列为下载/记录卡片，独占一列（入口最多）；窄屏维持单列纵向排布。
              child: isWide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              _buildGeneralSettingsCard(),
                              const SizedBox(height: AppSpacing.md),
                              _buildAboutCard(),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(child: _buildDataSettingsCard()),
                      ],
                    )
                  : Column(
                      children: [
                        _buildGeneralSettingsCard(),
                        const SizedBox(height: AppSpacing.md),
                        _buildDataSettingsCard(),
                        const SizedBox(height: AppSpacing.md),
                        _buildAboutCard(),
                      ],
                    ),
            ),
          ),
          // 悬浮底栏浮在内容之上，末尾补一段底栏高度的留白，否则最底下的
          // 「关于」卡片会被盖住。
          const SliverToBoxAdapter(
            child: BranchBottomSlack(extra: AppSpacing.md),
          ),
        ],
      ),
    );
  }
}

class _NoticeRedDot extends StatelessWidget {
  const _NoticeRedDot({required this.color, required this.borderColor});

  final Color color;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1.2),
      ),
    );
  }
}

class _SettingIcon extends StatelessWidget {
  final IconData icon;

  const _SettingIcon({required this.icon});

  @override
  Widget build(BuildContext context) {
    // 与许可证页头部图标同款：裸图标 + 主题色，不带底衬色块。
    return Icon(
      icon,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      size: 24,
    );
  }
}
