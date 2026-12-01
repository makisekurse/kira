import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../models/sr_profile.dart';
import '../models/user_manager.dart';
import '../theme/app_icon_sizes.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_status_colors.dart';
import '../theme/app_typography.dart';
import '../utils/app_logger.dart';
import '../utils/download_directory.dart';
import '../utils/download_manager.dart';
import '../utils/offline_transfer/offline_pack_service.dart';
import '../utils/offline_transfer/offline_transfer_models.dart';
import '../utils/saf_file_exporter.dart';
import '../utils/sr_disk_cache.dart';
import '../utils/sr_queue_manager.dart';
import '../utils/toast.dart';

part 'offline_transfer/export_tab.dart';
part 'offline_transfer/import_tab.dart';

/// 双设备离线漫画与超分缓存资源包（`.kirapack`）导出 / 导入页。
class OfflineTransferPage extends StatefulWidget {
  final int initialTab;
  final OfflinePackService? service;

  const OfflineTransferPage({super.key, this.initialTab = 0, this.service});

  @override
  State<OfflineTransferPage> createState() => _OfflineTransferPageState();
}

class _OfflineTransferPageState extends State<OfflineTransferPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final OfflinePackService _service;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1),
    );
    _service = widget.service ?? OfflinePackService();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('离线与超分资源包'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.outbox_rounded), text: '导出资源包'),
            Tab(icon: Icon(Icons.move_to_inbox_rounded), text: '导入资源包'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _OfflinePackExportTab(service: _service),
          _OfflinePackImportTab(service: _service),
        ],
      ),
    );
  }
}

String _formatPackBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 100 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}
