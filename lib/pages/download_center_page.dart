import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../l10n/app_localizations.dart';
import '../models/sr_queue_models.dart';
import '../models/user_manager.dart';
import '../routing/app_router.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../theme/app_typography.dart';
import '../utils/download_foreground_controller.dart';
import '../utils/download_manager.dart';
import '../utils/novel_download_manager.dart';
import '../utils/sr_diagnostics.dart';
import '../utils/sr_queue_manager.dart';
import '../utils/toast.dart';
import '../widgets/app_confirm_dialog.dart';
import '../widgets/cover_image.dart';
import '../widgets/download_settings_sheet.dart';
import '../widgets/select_tile.dart';
import '../widgets/sr_diagnostics_sheet.dart';
import 'local_comics_page.dart';
import 'local_novels_page.dart';

part 'download_center_page_parts/queue_view.dart';
part 'download_center_page_parts/queue_cards.dart';
part 'download_center_page_parts/sr_queue_view.dart';

class DownloadCenterPage extends StatefulWidget {
  /// 0：漫画；1：轻小说；2：下载队列。
  /// 轻小说开关关闭时没有小说页：1 落到漫画，≥2 落到队列。
  final int initialTab;
  final String? initialQueueSub;
  final DownloadManager? comicDownloads;
  final NovelDownloadManager? novelDownloads;
  final SrQueueManager? srQueue;

  const DownloadCenterPage({
    super.key,
    this.initialTab = 0,
    this.initialQueueSub,
    this.comicDownloads,
    this.novelDownloads,
    this.srQueue,
  });

  @override
  State<DownloadCenterPage> createState() => _DownloadCenterPageState();
}

class _DownloadCenterPageState extends State<DownloadCenterPage>
    with TickerProviderStateMixin {
  TabController? _tabController;
  late final _comicDownloads = widget.comicDownloads ?? DownloadManager();
  late final _novelDownloads = widget.novelDownloads ?? NovelDownloadManager();
  late final _srQueue = widget.srQueue ?? SrQueueManager.instance;
  late final Listenable _queueCountListenable = Listenable.merge([
    _comicDownloads,
    _novelDownloads,
    _srQueue,
  ]);
  late final Listenable _queueHeaderListenable = Listenable.merge([
    _comicDownloads,
    _novelDownloads,
    _srQueue,
    UserManager().reader,
  ]);
  late bool _showNovel;
  late int _queueSubIndex;

  @override
  void initState() {
    super.initState();
    _showNovel = UserManager().showNovel;
    _queueSubIndex = widget.initialQueueSub == 'sr' ? 1 : 0;
    _tabController = _showNovel
        ? TabController(
            length: 3,
            vsync: this,
            initialIndex: widget.initialTab.clamp(0, 2),
          )
        : TabController(
            length: 2,
            vsync: this,
            initialIndex: widget.initialTab >= 2 ? 1 : 0,
          );
    unawaited(_novelDownloads.init());
    unawaited(_srQueue.init());
  }

  @override
  void dispose() {
    _tabController?.dispose();
    super.dispose();
  }

  void _openOfflineTransfer() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.pushNamed(AppRoutes.offlineTransfer);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final controller = _tabController!;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.downloadCenterTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: TextButton.icon(
              key: const ValueKey('download-center-offline-transfer-btn'),
              onPressed: _openOfflineTransfer,
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              label: const Text('导入/导出'),
            ),
          ),
        ],
        bottom: TabBar(
          controller: controller,
          tabs: [
            Tab(
              icon: const Icon(Icons.menu_book_outlined),
              text: l10n.comicTabLabel,
            ),
            if (_showNovel)
              Tab(
                icon: const Icon(Icons.auto_stories_outlined),
                text: l10n.novelTitle,
              ),
            Tab(
              icon: ListenableBuilder(
                listenable: _queueCountListenable,
                builder: (context, child) {
                  var srActiveCount = 0;
                  for (final t in _srQueue.batchTasks) {
                    if (t.isRunnable ||
                        t.status == SrChapterTaskStatus.waitingDownload) {
                      srActiveCount++;
                    }
                  }
                  final queueCount =
                      _comicDownloads.tasks.length +
                      _novelDownloads.tasks.length +
                      srActiveCount;
                  return Badge(
                    isLabelVisible: queueCount > 0,
                    label: Text('$queueCount'),
                    child: child,
                  );
                },
                child: const Icon(Icons.downloading_outlined),
              ),
              text: l10n.downloadQueueTab,
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: controller,
        children: [
          LocalComicsPage(
            embedded: true,
            trailingAction: _settingsFab('download_settings_comic'),
          ),
          if (_showNovel)
            LocalNovelsPage(
              embedded: true,
              trailingAction: _settingsFab('download_settings_novel'),
            ),
          _buildQueueTab(),
        ],
      ),
    );
  }

  Widget _buildQueueTab() {
    return Column(
      children: [
        ListenableBuilder(
          listenable: _queueHeaderListenable,
          builder: (context, _) {
            final summary = _comicDownloads.lastBatchSummary;
            final downloadCount =
                _comicDownloads.tasks.length + _novelDownloads.tasks.length;
            final srCount = _srQueue.batchTasks.length;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      key: const ValueKey('download-center-queue-sub-segment'),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: 0,
                          icon: const Icon(
                            Icons.downloading_outlined,
                            size: 16,
                          ),
                          label: Text(
                            downloadCount > 0
                                ? '下载队列 ($downloadCount)'
                                : '下载队列',
                          ),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: const Icon(
                            Icons.auto_awesome_outlined,
                            size: 16,
                          ),
                          label: Text(srCount > 0 ? '超分队列 ($srCount)' : '超分队列'),
                        ),
                      ],
                      selected: {_queueSubIndex},
                      onSelectionChanged: (v) =>
                          setState(() => _queueSubIndex = v.first),
                    ),
                  ),
                ),
                _BackgroundKeepAliveBanner(
                  hasActiveWork:
                      downloadCount > 0 || _srQueue.hasActiveBackgroundWork,
                ),
                if (_queueSubIndex == 0 && summary != null)
                  _BatchSummaryBanner(
                    summary: summary,
                    onRetry: _retryFailedBatch,
                    onDismiss: _comicDownloads.clearBatchSummary,
                  ),
              ],
            );
          },
        ),
        if (_queueSubIndex == 0)
          Expanded(
            child: _withSettingsFab(
              _UnifiedDownloadQueueView(
                comicDownloads: _comicDownloads,
                novelDownloads: _novelDownloads,
              ),
              'download_settings_queue',
            ),
          )
        else
          Expanded(child: _SrQueueView(srQueue: _srQueue)),
      ],
    );
  }

  Future<void> _retryFailedBatch() async {
    final added = await _comicDownloads.retryFailedBatch();
    if (!mounted || added == 0) return;
    showToast(
      context,
      AppLocalizations.of(context)!.downloadBatchRequeued(added),
    );
  }

  /// 统一打开同一个下载设置面板（同时包含漫画与轻小说配置）。
  Widget _settingsFab(String heroTag) {
    return FloatingActionButton(
      heroTag: heroTag,
      tooltip: AppLocalizations.of(context)!.downloadSettingsTitle,
      onPressed: () => showDownloadSettingsSheet(
        context,
        downloads: _comicDownloads,
        novelDownloads: _novelDownloads,
      ),
      child: const Icon(Icons.settings_outlined),
    );
  }

  Widget _withSettingsFab(Widget child, String heroTag) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(right: 16, bottom: 16, child: _settingsFab(heroTag)),
      ],
    );
  }
}
