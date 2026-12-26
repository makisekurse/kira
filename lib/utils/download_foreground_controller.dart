import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart' show clock;
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import '../l10n/app_localizations.dart';
import '../models/download_activity_snapshot.dart';
import '../models/user_manager.dart';
import 'app_logger.dart';
import 'download_manager.dart';

/// 后台保活与前台服务运行状态快照（供下载中心与超分队列页直观诊断）。
class BackgroundKeepAliveStatus {
  final bool supported;
  final bool serviceRunning;
  final bool notificationGranted;
  final bool ignoringBatteryOptimizations;
  final String? lastError;

  const BackgroundKeepAliveStatus({
    required this.supported,
    required this.serviceRunning,
    required this.notificationGranted,
    required this.ignoringBatteryOptimizations,
    this.lastError,
  });

  bool get needsAttention =>
      supported && (!ignoringBatteryOptimizations || !notificationGranted);
}

@pragma('vm:entry-point')
void _kiraForegroundTaskCallback() {
  FlutterForegroundTask.setTaskHandler(_KiraForegroundTaskHandler());
}

class _KiraForegroundTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(id);
  }
}

/// 漫画、轻小说下载与后台超分队列共享同一个 Android 前台服务。
class DownloadForegroundController extends ChangeNotifier {
  static DownloadForegroundController? activeInstance;

  DownloadForegroundController({
    Listenable? listenable,
    List<ComicDownloadTaskInfo> Function()? tasks,
    DownloadActivitySnapshot Function()? activity,
    bool Function()? hasExtraRunnableWork,
    String? Function(AppLocalizations)? customText,
    String Function(AppLocalizations)? title,
    String Function(AppLocalizations)? channelName,
    VoidCallback? onPauseAllRequested,
    DownloadForegroundGateway? gateway,
    bool? supported,
  }) : _listenable = listenable ?? DownloadManager(),
       _activityOf =
           activity ?? (() => comicActivity((tasks ?? _defaultTasks)())),
       _hasExtraRunnableWork = hasExtraRunnableWork,
       _customTextOf = customText,
       _genericActivity = activity != null,
       _titleOf = title ?? ((l10n) => l10n.downloadForegroundTitle),
       _channelNameOf =
           channelName ?? ((l10n) => l10n.downloadForegroundChannel),
       _onPauseAllRequested = onPauseAllRequested,
       _gateway = gateway ?? FlutterForegroundTaskGateway(),
       _supported = supported ?? Platform.isAndroid;

  static List<ComicDownloadTaskInfo> _defaultTasks() => DownloadManager().tasks;
  static const Duration _minUpdateInterval = Duration(milliseconds: 800);
  static const String actionPauseAll = 'kira_pause_all';

  final Listenable _listenable;
  final DownloadActivitySnapshot Function() _activityOf;
  final bool Function()? _hasExtraRunnableWork;
  final String? Function(AppLocalizations)? _customTextOf;
  final bool _genericActivity;
  final String Function(AppLocalizations) _titleOf;
  final String Function(AppLocalizations) _channelNameOf;
  final VoidCallback? _onPauseAllRequested;
  final DownloadForegroundGateway _gateway;
  final bool _supported;

  bool _attached = false;
  bool _alignChecked = false;
  bool _serviceWanted = false;
  bool _serviceRunning = false;
  bool _notificationGranted = true;
  bool _ignoringBatteryOptimizations = true;
  String? _lastError;
  String? _lastText;
  String? _pendingText;
  DateTime _lastUpdateAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _trailing;
  Future<void> _tail = Future<void>.value();

  BackgroundKeepAliveStatus get keepAliveStatus => BackgroundKeepAliveStatus(
    supported: _supported,
    serviceRunning: _serviceRunning,
    notificationGranted: _notificationGranted,
    ignoringBatteryOptimizations: _ignoringBatteryOptimizations,
    lastError: _lastError,
  );

  @visibleForTesting
  static bool serviceShouldRun(List<ComicDownloadTaskInfo> tasks) =>
      comicActivity(tasks).hasRunnableWork;

  static DownloadActivitySnapshot comicActivity(
    List<ComicDownloadTaskInfo> tasks,
  ) {
    var active = 0, pending = 0, done = 0, total = 0;
    for (final task in tasks) {
      switch (task.status) {
        case ComicDownloadTaskStatus.downloading:
          active++;
          final progress = task.progress;
          if (progress != null) {
            done += progress.completed;
            total += progress.total;
          }
        case ComicDownloadTaskStatus.pending:
          pending++;
        case ComicDownloadTaskStatus.paused:
          break;
      }
    }
    return DownloadActivitySnapshot(
      active: active,
      pending: pending,
      completed: done,
      total: total,
    );
  }

  @visibleForTesting
  static String composeText(
    AppLocalizations l10n,
    List<ComicDownloadTaskInfo> tasks,
  ) => _composeComicText(l10n, comicActivity(tasks));

  static String _composeComicText(
    AppLocalizations l10n,
    DownloadActivitySnapshot activity,
  ) {
    final body = l10n.downloadForegroundBody(activity.active, activity.pending);
    final files = l10n.downloadForegroundImages(
      activity.completed,
      activity.total,
    );
    return activity.total > 0 ? '$body · $files' : body;
  }

  /// 中立快照用于合并漫画与轻小说；保留 [composeText] 的旧漫画文案兼容性。
  static String composeActivityText(
    AppLocalizations l10n,
    DownloadActivitySnapshot activity,
  ) {
    final body = l10n.downloadForegroundGenericBody(
      activity.active,
      activity.pending,
    );
    final files = l10n.downloadForegroundFiles(
      activity.completed,
      activity.total,
    );
    return activity.total > 0 ? '$body · $files' : body;
  }

  String _composeActivityText(
    AppLocalizations l10n,
    DownloadActivitySnapshot activity,
  ) => _genericActivity
      ? composeActivityText(l10n, activity)
      : _composeComicText(l10n, activity);

  void attach({bool deferInitialSync = false}) {
    if (_attached || !_supported) return;
    _attached = true;
    activeInstance = this;
    final diag = _diagnosticsGateway;
    diag?.setTaskDataCallback(_handleTaskData);
    _listenable.addListener(_onChanged);
    void runInitial() {
      if (!_attached) return;
      unawaited(refreshDiagnostics());
      unawaited(sync());
    }

    if (deferInitialSync) {
      WidgetsBinding.instance.addPostFrameCallback((_) => runInitial());
    } else {
      runInitial();
    }
  }

  @visibleForTesting
  void detach() {
    if (!_attached) return;
    _attached = false;
    if (identical(activeInstance, this)) {
      activeInstance = null;
    }
    _trailing?.cancel();
    _trailing = null;
    _diagnosticsGateway?.removeTaskDataCallback(_handleTaskData);
    _listenable.removeListener(_onChanged);
  }

  DownloadForegroundDiagnosticsGateway? get _diagnosticsGateway =>
      _gateway is DownloadForegroundDiagnosticsGateway ? _gateway : null;

  void _handleTaskData(Object data) {
    if (data == actionPauseAll) {
      _onPauseAllRequested?.call();
    }
  }

  /// 刷新通知权限与系统电池优化白名单状态。
  Future<void> refreshDiagnostics() async {
    if (!_supported) return;
    try {
      final running = await _gateway.isRunning();
      final diag = _diagnosticsGateway;
      final notif = diag != null
          ? await diag.isNotificationPermissionGranted()
          : true;
      final battery = diag != null
          ? await diag.isIgnoringBatteryOptimizations()
          : true;
      _serviceRunning = running;
      _notificationGranted = notif;
      _ignoringBatteryOptimizations = battery;
      notifyListeners();
    } catch (_) {}
  }

  /// 引导用户授予通知权限（展示后台进度条与快捷暂停按钮）。
  Future<bool> requestNotificationPermission() async {
    if (!_supported) return true;
    try {
      await _gateway.ensureNotificationPermission();
    } catch (_) {}
    await refreshDiagnostics();
    await sync();
    return _notificationGranted;
  }

  /// 引导用户豁免系统电池优化（防止锁屏/切后台后被系统冻结）。
  Future<bool> requestIgnoreBatteryOptimization() async {
    if (!_supported) return true;
    try {
      await _diagnosticsGateway?.requestIgnoreBatteryOptimization();
    } catch (_) {}
    await refreshDiagnostics();
    await sync();
    return _ignoringBatteryOptimizations;
  }

  /// 应用回到前台时复查保活状态：若之前冷启动因 Activity 未就绪导致启动失败，立刻补拉服务。
  Future<void> onAppResumed() async {
    if (!_supported) return;
    await refreshDiagnostics();
    await sync();
  }

  @visibleForTesting
  Future<void> flush() => _tail;
  void _onChanged() => unawaited(sync());

  @visibleForTesting
  Future<void> sync() async {
    if (!_supported) return;
    final activity = _activityOf();
    final l10n = _resolveL10n();
    final title = _titleOf(l10n);
    final channel = _channelNameOf(l10n);
    final hasWork =
        activity.hasRunnableWork || (_hasExtraRunnableWork?.call() ?? false);
    if (hasWork) {
      final text =
          _customTextOf?.call(l10n) ?? _composeActivityText(l10n, activity);
      if (!_serviceWanted || !_serviceRunning) {
        _serviceWanted = true;
        _pendingText = null;
        _trailing?.cancel();
        _trailing = null;
        _enqueue(() => _start(title, channel, text));
      } else {
        _pendingText = text;
        _scheduleUpdate();
      }
      return;
    }
    if (_serviceWanted || _serviceRunning) {
      _serviceWanted = false;
      _pendingText = null;
      _trailing?.cancel();
      _trailing = null;
      _enqueue(_stop);
    } else if (!_alignChecked) {
      _alignChecked = true;
      _enqueue(_stopZombie);
    }
  }

  Future<void> _start(String title, String channel, String text) async {
    if (!_serviceWanted) return;
    try {
      if (await _gateway.isRunning()) {
        _serviceRunning = true;
        _lastError = null;
        _lastText = text;
        await _gateway.update(title: title, text: text);
      } else {
        // 通知权限检查/请求绝不阻断前台服务拉起：即使尚未授予通知权限或冷启动
        // 尚未绑定 Activity，Android 仍允许以前台服务 + WakeLock 提升进程保活级别。
        try {
          await _gateway.ensureNotificationPermission();
        } catch (permErr, permStack) {
          _log('通知权限检查异常（继续拉起保活服务）', permErr, permStack);
        }
        if (!_serviceWanted) return;
        await _gateway.start(title: title, text: text, channelName: channel);
        _serviceRunning = true;
        _lastError = null;
        _lastText = text;
      }
      _lastUpdateAt = clock.now();
      try {
        final diag = _diagnosticsGateway;
        if (diag != null) {
          _notificationGranted = await diag.isNotificationPermissionGranted();
          _ignoringBatteryOptimizations = await diag
              .isIgnoringBatteryOptimizations();
        }
      } catch (_) {}
      notifyListeners();
    } catch (error, stack) {
      _serviceRunning = false;
      // 关键修复：启动失败必须复位 _serviceWanted，避免进入永久死锁再也不拉起前台服务。
      _serviceWanted = false;
      _lastError = '$error';
      _log('启动失败', error, stack);
      notifyListeners();
    }
  }

  void _scheduleUpdate() {
    final sinceLast = clock.now().difference(_lastUpdateAt);
    if (sinceLast >= _minUpdateInterval) {
      _flushUpdate();
      return;
    }
    _trailing ??= Timer(_minUpdateInterval - sinceLast, () {
      _trailing = null;
      _flushUpdate();
    });
  }

  void _flushUpdate() {
    final text = _pendingText;
    _pendingText = null;
    if (text == null ||
        !_serviceWanted ||
        !_serviceRunning ||
        text == _lastText) {
      return;
    }
    _lastText = text;
    _lastUpdateAt = clock.now();
    final title = _titleOf(_resolveL10n());
    _enqueue(() async {
      if (_serviceWanted && _serviceRunning) {
        await _gateway.update(title: title, text: text);
      }
    });
  }

  Future<void> _stop() async {
    _serviceRunning = false;
    try {
      if (await _gateway.isRunning()) await _gateway.stop();
    } catch (error, stack) {
      _log('停止失败', error, stack);
    }
    notifyListeners();
  }

  Future<void> _stopZombie() async {
    try {
      if (await _gateway.isRunning()) await _gateway.stop();
    } catch (error, stack) {
      _log('清理残留服务失败', error, stack);
    }
  }

  void _enqueue(Future<void> Function() operation) {
    _tail = _tail.then((_) async {
      try {
        await operation();
      } catch (error, stack) {
        _log('服务操作失败', error, stack);
      }
    });
  }

  void _log(String operation, Object error, StackTrace stack) {
    unawaited(
      AppLogger.instance.recordWarning(
        '下载前台服务$operation: $error',
        stackTrace: stack,
        source: 'download_foreground',
      ),
    );
  }

  AppLocalizations _resolveL10n() {
    final configured = UserManager().locale;
    final Locale locale = switch (configured) {
      'zh' => const Locale('zh'),
      'zh-Hant' => const Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hant',
      ),
      _ => _systemLocale(),
    };
    return lookupAppLocalizations(locale);
  }

  static Locale _systemLocale() {
    final system = WidgetsBinding.instance.platformDispatcher.locale;
    if (system.languageCode == 'zh') {
      final country = system.countryCode?.toUpperCase();
      if (system.scriptCode == 'Hant' ||
          country == 'TW' ||
          country == 'HK' ||
          country == 'MO') {
        return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      }
    }
    return const Locale('zh');
  }
}

abstract interface class DownloadForegroundGateway {
  Future<bool> isRunning();
  Future<void> ensureNotificationPermission();
  Future<void> start({
    required String title,
    required String text,
    required String channelName,
  });
  Future<void> update({required String title, required String text});
  Future<void> stop();
}

abstract interface class DownloadForegroundDiagnosticsGateway
    implements DownloadForegroundGateway {
  Future<bool> isNotificationPermissionGranted();
  Future<bool> isIgnoringBatteryOptimizations();
  Future<bool> requestIgnoreBatteryOptimization();
  void setTaskDataCallback(void Function(Object data) callback);
  void removeTaskDataCallback(void Function(Object data) callback);
}

class FlutterForegroundTaskGateway
    implements DownloadForegroundDiagnosticsGateway {
  static const int _serviceId = 420435;
  bool _optionsReady = false;

  void _ensureOptions(String channelName) {
    if (_optionsReady) return;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'kira_comic_download',
        channelName: channelName,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        // allowWakeLock 默认即为 true，再显式开启 WiFi Lock 以防止锁屏断网。
        allowWifiLock: true,
      ),
    );
    _optionsReady = true;
  }

  @override
  Future<bool> isRunning() => FlutterForegroundTask.isRunningService;

  @override
  Future<void> ensureNotificationPermission() async {
    if (await FlutterForegroundTask.checkNotificationPermission() ==
        NotificationPermission.granted) {
      return;
    }
    await FlutterForegroundTask.requestNotificationPermission();
  }

  @override
  Future<bool> isNotificationPermissionGranted() async {
    final status = await FlutterForegroundTask.checkNotificationPermission();
    return status == NotificationPermission.granted;
  }

  @override
  Future<bool> isIgnoringBatteryOptimizations() =>
      FlutterForegroundTask.isIgnoringBatteryOptimizations;

  @override
  Future<bool> requestIgnoreBatteryOptimization() =>
      FlutterForegroundTask.requestIgnoreBatteryOptimization();

  @override
  void setTaskDataCallback(void Function(Object data) callback) {
    FlutterForegroundTask.addTaskDataCallback(callback);
  }

  @override
  void removeTaskDataCallback(void Function(Object data) callback) {
    FlutterForegroundTask.removeTaskDataCallback(callback);
  }

  @override
  Future<void> start({
    required String title,
    required String text,
    required String channelName,
  }) async {
    _ensureOptions(channelName);
    final result = await FlutterForegroundTask.startService(
      serviceId: _serviceId,
      serviceTypes: const [ForegroundServiceTypes.dataSync],
      notificationTitle: title,
      notificationText: text,
      notificationButtons: const [
        NotificationButton(
          id: DownloadForegroundController.actionPauseAll,
          text: '暂停全部',
        ),
      ],
      callback: _kiraForegroundTaskCallback,
    );
    if (result is ServiceRequestFailure) throw result.error;
  }

  @override
  Future<void> update({required String title, required String text}) async {
    final result = await FlutterForegroundTask.updateService(
      notificationTitle: title,
      notificationText: text,
      notificationButtons: const [
        NotificationButton(
          id: DownloadForegroundController.actionPauseAll,
          text: '暂停全部',
        ),
      ],
    );
    if (result is ServiceRequestFailure) throw result.error;
  }

  @override
  Future<void> stop() async {
    final result = await FlutterForegroundTask.stopService();
    if (result is ServiceRequestFailure) throw result.error;
  }
}
