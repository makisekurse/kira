import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_logger.dart';
import 'app_platform.dart';

typedef VolumeKeyMethodCallHandler = Future<dynamic> Function(MethodCall call);

/// 管理 Android 原生音量键翻页通道（`io.github.caolib.kira/volume`）的租约栈。
///
/// 漫画阅读器、小说阅读器与收藏图片全屏画廊共用同一条原生通道，且画廊可以直接
/// 跳入阅读页后再返回。通过后进先出租约栈统一托管 [MethodChannel.setMethodCallHandler]
/// 与原生 `enable` / `disable` 状态，避免子路由退出时清掉下层页面的监听与拦截。
class VolumeKeyChannel {
  VolumeKeyChannel._();

  static final VolumeKeyChannel instance = VolumeKeyChannel._();

  static const MethodChannel channel = MethodChannel(
    'io.github.caolib.kira/volume',
  );

  final List<VolumeKeyLease> _stack = [];
  bool _handlerAttached = false;
  bool _channelAvailable = true;
  bool _lastNativeEnabled = false;
  int _sessionGeneration = 0;

  /// 为当前页面申请一个音量键租约，压入栈顶成为当前唯一接收者。
  VolumeKeyLease acquire({
    required VolumeKeyMethodCallHandler onMethodCall,
    required String source,
    bool enabled = false,
  }) {
    if (_stack.isEmpty) {
      // 新会话开始时重新探测原生通道可用性，避免测试或异常会话污染后续页面。
      _channelAvailable = true;
    }
    final lease = VolumeKeyLease._(
      channel: this,
      onMethodCall: onMethodCall,
      source: source,
      enabled: enabled,
    );
    _stack.add(lease);
    _ensureHandlerAttached();
    _syncNativeState(source: source);
    return lease;
  }

  void _updateLease(VolumeKeyLease lease) {
    if (!_stack.contains(lease)) return;
    _syncNativeState(source: lease.source);
  }

  void _releaseLease(VolumeKeyLease lease) {
    if (!_stack.remove(lease)) return;
    if (_stack.isEmpty) {
      _syncNativeState(source: lease.source);
      if (_handlerAttached) {
        channel.setMethodCallHandler(null);
        _handlerAttached = false;
      }
      _sessionGeneration++;
      _channelAvailable = true;
      return;
    }
    _syncNativeState(source: _stack.last.source);
  }

  void _ensureHandlerAttached() {
    if (_handlerAttached) return;
    channel.setMethodCallHandler(_handleMethodCall);
    _handlerAttached = true;
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (_stack.isEmpty) return null;
    return _stack.last._onMethodCall(call);
  }

  void _syncNativeState({required String source}) {
    final targetEnabled = _stack.isNotEmpty && _stack.last.enabled;
    if (targetEnabled == _lastNativeEnabled) return;
    if (!AppPlatform.supportsReaderVolumeKeys || !_channelAvailable) {
      _lastNativeEnabled = false;
      return;
    }
    _lastNativeEnabled = targetEnabled;
    unawaited(
      _invokeNative(
        targetEnabled,
        source: source,
        generation: _sessionGeneration,
      ),
    );
  }

  Future<void> _invokeNative(
    bool enabled, {
    required String source,
    required int generation,
  }) async {
    try {
      await channel.invokeMethod<void>(enabled ? 'enable' : 'disable');
    } on MissingPluginException {
      // 桌面/测试环境没有音量键原生实现：静默降级，不再重复尝试。
      if (_sessionGeneration == generation) {
        _channelAvailable = false;
        if (_lastNativeEnabled == enabled) {
          _lastNativeEnabled = false;
        }
      }
    } on PlatformException catch (error, stack) {
      unawaited(
        AppLogger.instance.recordWarning(
          error,
          stackTrace: stack,
          source: source,
        ),
      );
      if (_sessionGeneration == generation) {
        _channelAvailable = false;
        if (_lastNativeEnabled == enabled) {
          _lastNativeEnabled = false;
        }
      }
    }
  }

  @visibleForTesting
  void debugReset() {
    for (final lease in List<VolumeKeyLease>.of(_stack)) {
      lease._disposed = true;
    }
    _stack.clear();
    if (_handlerAttached) {
      channel.setMethodCallHandler(null);
      _handlerAttached = false;
    }
    _sessionGeneration++;
    _channelAvailable = true;
    _lastNativeEnabled = false;
  }
}

/// 单个页面的音量键通道租约句柄；在页面退出（`PopScope` / 路由替换 / `dispose`）时释放。
class VolumeKeyLease {
  VolumeKeyLease._({
    required VolumeKeyChannel channel,
    required VolumeKeyMethodCallHandler onMethodCall,
    required this.source,
    required bool enabled,
  }) : _channel = channel,
       _onMethodCall = onMethodCall,
       _enabled = enabled;

  final VolumeKeyChannel _channel;
  final VolumeKeyMethodCallHandler _onMethodCall;
  final String source;
  bool _enabled;
  bool _disposed = false;

  bool get enabled => !_disposed && _enabled;

  bool get isDisposed => _disposed;

  void setEnabled(bool value) {
    if (_disposed || _enabled == value) return;
    _enabled = value;
    _channel._updateLease(this);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _enabled = false;
    _channel._releaseLease(this);
  }
}
