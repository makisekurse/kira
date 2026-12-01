import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/novel_reader_settings.dart';
import '../models/reader_settings.dart';
import '../models/user_manager.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../utils/app_platform.dart';
import '../utils/font_manager.dart';
import '../utils/image_load_stats.dart';
import '../utils/sr_disk_cache.dart';
import '../utils/sr_queue_manager.dart';
import '../widgets/app_sheet.dart';
import '../widgets/collapsible_content.dart';
import '../widgets/collapsible_switch_tile.dart';
import '../widgets/reader_settings_fold.dart';
import '../widgets/reader_status_settings.dart';
import '../widgets/settings_section.dart';
import 'novel_reader/novel_reader_settings_sheet.dart';
import 'reader/reader_long_press_zoom.dart';
import 'reader/reader_sr_model_manager.dart';
import 'reader/reader_sr_model_sheet.dart';

part 'reader_settings/comic_reader_quality_card.dart';
part 'reader_settings/comic_reader_settings_tab.dart';

/// 独立「阅读设置」页面：在「我的」页无需打开漫画/小说即可预先调整全部阅读与画质配置。
/// 底层与阅读器内设置面板共用 [UserManager().reader] 与 [NovelReaderSettings]。
class ReaderSettingsPage extends StatefulWidget {
  const ReaderSettingsPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  State<ReaderSettingsPage> createState() => _ReaderSettingsPageState();
}

class _ReaderSettingsPageState extends State<ReaderSettingsPage>
    with TickerProviderStateMixin {
  final _user = UserManager();
  TabController? _tabController;
  NovelReaderSettings? _novelSettings;
  bool _novelLoaded = false;

  @override
  void initState() {
    super.initState();
    _user.addListener(_onUserChanged);
    _syncTabController();
    if (_user.showNovel) {
      unawaited(_loadNovelSettings());
    }
  }

  @override
  void dispose() {
    _user.removeListener(_onUserChanged);
    _tabController?.dispose();
    super.dispose();
  }

  void _syncTabController() {
    final wantTabs = _user.showNovel;
    if (wantTabs && _tabController == null) {
      _tabController = TabController(
        length: 2,
        initialIndex: widget.initialTab.clamp(0, 1),
        vsync: this,
      );
    } else if (!wantTabs && _tabController != null) {
      _tabController?.dispose();
      _tabController = null;
    }
  }

  void _onUserChanged() {
    if (!mounted) return;
    final hadTabs = _tabController != null;
    _syncTabController();
    if (!hadTabs && _user.showNovel && !_novelLoaded) {
      unawaited(_loadNovelSettings());
    }
    setState(() {});
  }

  Future<void> _loadNovelSettings() async {
    final loaded = await NovelReaderSettings.load();
    if (!mounted) return;
    setState(() {
      _novelSettings = loaded;
      _novelLoaded = true;
    });
  }

  Future<void> _updateNovelSettings(NovelReaderSettings next) async {
    setState(() => _novelSettings = next);
    await next.save();
  }

  String? _resolveNovelFontFamily(NovelReaderSettings settings) {
    final chosen = settings.fontFamily.trim();
    if (chosen.isEmpty) {
      final appFont = _user.theme.appFontFamily;
      return appFont.isEmpty || appFont == FontManager.defaultFontId
          ? null
          : appFont;
    }
    return chosen == FontManager.defaultFontId ? null : chosen;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final showNovel = _user.showNovel;
    final tabController = _tabController;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.readerSettingsPageTitle),
        bottom: showNovel && tabController != null
            ? TabBar(
                controller: tabController,
                tabs: [
                  Tab(
                    key: const ValueKey('reader-settings-comic-tab'),
                    text: l10n.readerSettingsComicTab,
                  ),
                  Tab(
                    key: const ValueKey('reader-settings-novel-tab'),
                    text: l10n.readerSettingsNovelTab,
                  ),
                ],
              )
            : null,
      ),
      body: showNovel && tabController != null
          ? TabBarView(
              controller: tabController,
              children: [
                const _ComicReaderSettingsTab(),
                _buildNovelTab(context),
              ],
            )
          : const _ComicReaderSettingsTab(),
    );
  }

  Widget _buildNovelTab(BuildContext context) {
    final settings = _novelSettings;
    if (settings == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return NovelReaderSettingsSheet(
      showHeader: false,
      settings: settings,
      systemBrightness: Theme.of(context).brightness,
      fontFamily: _resolveNovelFontFamily(settings),
      onChanged: (next) => unawaited(_updateNovelSettings(next)),
    );
  }
}
