import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 单页超分三阶段性能记录（解码 / GPU 推理 / 编码落盘）。
class SrPageTimingRecord {
  final DateTime at;
  final String comicName;
  final String chapterName;
  final int pageIndex;
  final String profileName;
  final String backendName;
  final int inputWidth;
  final int inputHeight;
  final int outputWidth;
  final int outputHeight;
  final int tileSize;
  final String cacheFormat;
  final int decodeMs;
  final int gpuMs;
  final int encodeMs;
  final int totalMs;
  final String status;
  final String? error;

  const SrPageTimingRecord({
    required this.at,
    required this.comicName,
    required this.chapterName,
    required this.pageIndex,
    required this.profileName,
    required this.backendName,
    required this.inputWidth,
    required this.inputHeight,
    required this.outputWidth,
    required this.outputHeight,
    required this.tileSize,
    required this.cacheFormat,
    required this.decodeMs,
    required this.gpuMs,
    required this.encodeMs,
    required this.totalMs,
    required this.status,
    this.error,
  });
}

/// 原生推理前留痕，用于判断上次进程是否因驱动/显存异常在原生层中断。
class SrNativeBreadcrumb {
  final String stage;
  final String profileName;
  final String backendName;
  final int width;
  final int height;
  final int tileSize;
  final DateTime startedAt;
  final bool completed;

  const SrNativeBreadcrumb({
    required this.stage,
    required this.profileName,
    required this.backendName,
    required this.width,
    required this.height,
    required this.tileSize,
    required this.startedAt,
    required this.completed,
  });

  Map<String, dynamic> toJson() => {
    'stage': stage,
    'profileName': profileName,
    'backendName': backendName,
    'width': width,
    'height': height,
    'tileSize': tileSize,
    'startedAt': startedAt.millisecondsSinceEpoch,
    'completed': completed,
  };

  factory SrNativeBreadcrumb.fromJson(Map<String, dynamic> json) {
    return SrNativeBreadcrumb(
      stage: (json['stage'] as String?) ?? '',
      profileName: (json['profileName'] as String?) ?? '',
      backendName: (json['backendName'] as String?) ?? '',
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      tileSize: (json['tileSize'] as num?)?.toInt() ?? 0,
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['startedAt'] as num?)?.toInt() ?? 0,
      ),
      completed: json['completed'] == true,
    );
  }
}

/// 超分运行时诊断与耗时统计中心。
class SrDiagnostics extends ChangeNotifier {
  SrDiagnostics._();

  static final SrDiagnostics instance = SrDiagnostics._();

  static const int _maxHistory = 30;
  static const String _breadcrumbFileName = 'sr_last_breadcrumb.json';

  final Queue<SrPageTimingRecord> _history = Queue<SrPageTimingRecord>();
  SrNativeBreadcrumb? _previousInterruptedBreadcrumb;
  String? _lastBackendName;
  int _lastTileSize = 0;
  int _lastHeapBudgetMb = 0;
  bool _loadedBreadcrumb = false;
  String? _breadcrumbPath;
  Future<void> _breadcrumbWriteTail = Future<void>.value();

  List<SrPageTimingRecord> get recentRecords =>
      List<SrPageTimingRecord>.unmodifiable(_history);

  SrNativeBreadcrumb? get previousInterruptedBreadcrumb =>
      _previousInterruptedBreadcrumb;

  String? get lastBackendName => _lastBackendName;
  int get lastTileSize => _lastTileSize;
  int get lastHeapBudgetMb => _lastHeapBudgetMb;

  List<SrPageTimingRecord> get _okRecords =>
      _history.where((r) => r.status == 'ok' && r.totalMs > 0).toList();

  int get avgDecodeMs {
    final ok = _okRecords;
    if (ok.isEmpty) return 0;
    return (ok.fold<int>(0, (s, r) => s + r.decodeMs) / ok.length).round();
  }

  int get avgGpuMs {
    final ok = _okRecords;
    if (ok.isEmpty) return 0;
    return (ok.fold<int>(0, (s, r) => s + r.gpuMs) / ok.length).round();
  }

  int get avgEncodeMs {
    final ok = _okRecords;
    if (ok.isEmpty) return 0;
    return (ok.fold<int>(0, (s, r) => s + r.encodeMs) / ok.length).round();
  }

  int get avgTotalMs {
    final ok = _okRecords;
    if (ok.isEmpty) return 0;
    return (ok.fold<int>(0, (s, r) => s + r.totalMs) / ok.length).round();
  }

  double get pagesPerSecond {
    final avg = avgTotalMs;
    if (avg <= 0) return 0;
    return 1000.0 / avg;
  }

  Future<void> init() async {
    if (_loadedBreadcrumb) return;
    _loadedBreadcrumb = true;
    try {
      final dir = await getApplicationSupportDirectory();
      _breadcrumbPath = p.join(dir.path, _breadcrumbFileName);
      final file = File(_breadcrumbPath!);
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map<String, dynamic>) {
          final parsed = SrNativeBreadcrumb.fromJson(raw);
          if (!parsed.completed && parsed.stage.isNotEmpty) {
            _previousInterruptedBreadcrumb = parsed;
            notifyListeners();
          }
        }
      }
    } catch (_) {}
  }

  void updateEngineMetadata({
    String? backendName,
    int? tileSize,
    int? heapBudgetMb,
  }) {
    var changed = false;
    if (backendName != null &&
        backendName.isNotEmpty &&
        _lastBackendName != backendName) {
      _lastBackendName = backendName;
      changed = true;
    }
    if (tileSize != null && tileSize > 0 && _lastTileSize != tileSize) {
      _lastTileSize = tileSize;
      changed = true;
    }
    if (heapBudgetMb != null &&
        heapBudgetMb > 0 &&
        _lastHeapBudgetMb != heapBudgetMb) {
      _lastHeapBudgetMb = heapBudgetMb;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void markNativeStageStarted({
    required String stage,
    required String profileName,
    required String backendName,
    required int width,
    required int height,
    required int tileSize,
  }) {
    final crumb = SrNativeBreadcrumb(
      stage: stage,
      profileName: profileName,
      backendName: backendName,
      width: width,
      height: height,
      tileSize: tileSize,
      startedAt: DateTime.now(),
      completed: false,
    );
    _enqueueBreadcrumbWrite(crumb);
  }

  void markNativeStageCompleted({
    required String stage,
    required String profileName,
    required String backendName,
    required int width,
    required int height,
    required int tileSize,
  }) {
    final crumb = SrNativeBreadcrumb(
      stage: stage,
      profileName: profileName,
      backendName: backendName,
      width: width,
      height: height,
      tileSize: tileSize,
      startedAt: DateTime.now(),
      completed: true,
    );
    _enqueueBreadcrumbWrite(crumb);
  }

  void recordPage(SrPageTimingRecord record) {
    if (record.backendName.isNotEmpty) {
      _lastBackendName = record.backendName;
    }
    if (record.tileSize > 0) {
      _lastTileSize = record.tileSize;
    }
    _history.addFirst(record);
    while (_history.length > _maxHistory) {
      _history.removeLast();
    }
    notifyListeners();
  }

  void clearPreviousInterruptedBreadcrumb() {
    _previousInterruptedBreadcrumb = null;
    final path = _breadcrumbPath;
    if (path != null) {
      _breadcrumbWriteTail = _breadcrumbWriteTail.then((_) async {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      });
    }
    notifyListeners();
  }

  void clearHistory() {
    _history.clear();
    notifyListeners();
  }

  void _enqueueBreadcrumbWrite(SrNativeBreadcrumb crumb) {
    final path = _breadcrumbPath;
    if (path == null) return;
    final encoded = jsonEncode(crumb.toJson());
    // 串行异步写入且不触发同步 fsync，彻底避免每页超分在 UI 线程造成 5~30ms 阻塞尖峰。
    _breadcrumbWriteTail = _breadcrumbWriteTail.then((_) async {
      try {
        await File(path).writeAsString(encoded);
      } catch (_) {}
    });
  }
}
