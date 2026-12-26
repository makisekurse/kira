import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:native_flutter_proxy/native_flutter_proxy.dart';

import '../l10n/app_localizations.dart';
import '../models/user_manager.dart';
import 'app_logger.dart';

class NetworkProxyEndpoint {
  final String host;
  final int port;
  final NetworkProxyType type;

  const NetworkProxyEndpoint({
    required this.host,
    required this.port,
    required this.type,
  });

  String get findProxyRule {
    final rule = type == NetworkProxyType.socks ? 'SOCKS' : 'PROXY';
    return '$rule $host:$port';
  }

  String get label {
    final typeLabel = type == NetworkProxyType.socks ? 'SOCKS5' : 'HTTP';
    return '$typeLabel $host:$port';
  }
}

class NetworkProxy {
  static final _user = UserManager();
  static bool _initialized = false;
  static NetworkProxyEndpoint? _systemProxy;
  static bool? _hasEnvProxy;
  static NetworkProxyEndpoint? _cachedManualProxy;
  static String? _cachedManualHost;
  static int? _cachedManualPort;
  static NetworkProxyType? _cachedManualType;

  static bool get _envHasProxy {
    final cached = _hasEnvProxy;
    if (cached != null) return cached;
    final env = Platform.environment;
    final has =
        (env['http_proxy']?.isNotEmpty ?? false) ||
        (env['HTTP_PROXY']?.isNotEmpty ?? false) ||
        (env['https_proxy']?.isNotEmpty ?? false) ||
        (env['HTTPS_PROXY']?.isNotEmpty ?? false) ||
        (env['all_proxy']?.isNotEmpty ?? false) ||
        (env['ALL_PROXY']?.isNotEmpty ?? false);
    _hasEnvProxy = has;
    return has;
  }

  static String activeProxyDescription(AppLocalizations l10n) {
    switch (_user.networkProxyMode) {
      case NetworkProxyMode.system:
        return _systemProxy?.label ?? l10n.networkSystemProxyNotDetected;
      case NetworkProxyMode.manual:
        return _manualProxy?.label ?? l10n.networkManualProxyNotConfigured;
      case NetworkProxyMode.direct:
        return l10n.networkProxyDirectActive;
    }
  }

  /// Synchronously installs [HttpOverrides.global] and registers native proxy
  /// change callbacks without waiting for platform/registry proxy probing.
  static void installOverrides() {
    if (_initialized) return;
    _initialized = true;
    HttpOverrides.global = _ProxyHttpOverrides();
    _registerNativeProxyCallback();
  }

  static Future<void> init({bool awaitSystemProxy = true}) async {
    final alreadyInitialized = _initialized;
    installOverrides();
    if (alreadyInitialized) return;
    final refresh = refreshSystemProxy();
    if (awaitSystemProxy) {
      await refresh;
    } else {
      unawaited(refresh);
    }
  }

  static Future<NetworkProxyEndpoint?> refreshSystemProxy() async {
    _hasEnvProxy = null;
    final proxy =
        await _readNativeSystemProxy() ??
        await _readWindowsSystemProxy() ??
        (_envHasProxy
            ? _readEnvironmentProxy(Uri.parse('https://www.google.com/'))
            : null);
    _systemProxy = proxy;
    return proxy;
  }

  static HttpClient createHttpClient({
    Duration? connectionTimeout,
    bool useProxy = true,
  }) {
    final client = HttpClient();
    client.findProxy = useProxy ? findProxy : directFindProxy;
    if (connectionTimeout != null) {
      client.connectionTimeout = connectionTimeout;
    }
    return client;
  }

  static String directFindProxy(Uri uri) => 'DIRECT';

  static String findProxy(Uri uri) {
    final mode = _user.networkProxyMode;
    if (mode == NetworkProxyMode.direct) return 'DIRECT';
    if (mode == NetworkProxyMode.system) {
      final sys = _systemProxy;
      if (sys == null && !_envHasProxy) return 'DIRECT';
      final host = uri.host.toLowerCase();
      if (_isLocalHost(host) || _isUpdateMirrorUri(uri, host)) return 'DIRECT';
      return sys?.findProxyRule ??
          _readEnvironmentProxy(uri)?.findProxyRule ??
          'DIRECT';
    }
    final manual = _manualProxy;
    if (manual == null) return 'DIRECT';
    final host = uri.host.toLowerCase();
    if (_isLocalHost(host) || _isUpdateMirrorUri(uri, host)) return 'DIRECT';
    return manual.findProxyRule;
  }

  static NetworkProxyEndpoint? parseManualProxy({
    required String host,
    required String port,
    required NetworkProxyType type,
  }) {
    final trimmedHost = host.trim();
    final parsedPort = int.tryParse(port.trim());
    if (trimmedHost.isEmpty) return null;

    return _parseHostPort(trimmedHost, type, fallbackPort: parsedPort);
  }

  static NetworkProxyEndpoint? get _manualProxy {
    if (!_user.hasManualProxy) return null;
    final host = _user.networkProxyHost;
    final port = _user.networkProxyPort;
    final type = _user.networkProxyType;
    if (_cachedManualProxy != null &&
        _cachedManualHost == host &&
        _cachedManualPort == port &&
        _cachedManualType == type) {
      return _cachedManualProxy;
    }
    _cachedManualHost = host;
    _cachedManualPort = port;
    _cachedManualType = type;
    return _cachedManualProxy = NetworkProxyEndpoint(
      host: host,
      port: port,
      type: type,
    );
  }

  static Future<NetworkProxyEndpoint?> _readNativeSystemProxy() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;

    try {
      final setting = await NativeProxyReader.proxySetting.timeout(
        const Duration(seconds: 2),
      );
      final host = setting.host?.trim();
      final port = setting.port;
      if (setting.enabled &&
          host != null &&
          host.isNotEmpty &&
          UserManager.isValidProxyPort(port)) {
        return NetworkProxyEndpoint(
          host: host,
          port: port!,
          type: NetworkProxyType.http,
        );
      }
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }

    return null;
  }

  static Future<NetworkProxyEndpoint?> _readWindowsSystemProxy() async {
    if (!Platform.isWindows) return null;

    const registryPath =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    try {
      final enableResult = await Process.run('reg', [
        'query',
        registryPath,
        '/v',
        'ProxyEnable',
      ]).timeout(const Duration(seconds: 2));
      if (enableResult.exitCode != 0 ||
          !_windowsProxyEnabled(enableResult.stdout.toString())) {
        return null;
      }

      final serverResult = await Process.run('reg', [
        'query',
        registryPath,
        '/v',
        'ProxyServer',
      ]).timeout(const Duration(seconds: 2));
      if (serverResult.exitCode != 0) return null;

      return _parseWindowsProxyServer(serverResult.stdout.toString());
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static NetworkProxyEndpoint? _readEnvironmentProxy(Uri uri) {
    try {
      return _parseFindProxyResult(HttpClient.findProxyFromEnvironment(uri));
    } catch (e, stack) {
      AppLogger.instance.recordWarning(
        e,
        stackTrace: stack,
        source: 'network_proxy.read_env_proxy',
      );
      return null;
    }
  }

  static void _registerNativeProxyCallback() {
    if (!Platform.isAndroid && !Platform.isIOS) return;

    try {
      NativeProxyReader.setProxyChangedCallback((setting) async {
        final host = setting.host?.trim();
        final port = setting.port;
        if (setting.enabled &&
            host != null &&
            host.isNotEmpty &&
            UserManager.isValidProxyPort(port)) {
          _systemProxy = NetworkProxyEndpoint(
            host: host,
            port: port!,
            type: NetworkProxyType.http,
          );
        } else {
          _systemProxy = null;
        }
      });
    } catch (e, stack) {
      AppLogger.instance.recordWarning(
        e,
        stackTrace: stack,
        source: 'network_proxy.native_proxy_callback',
      );
    }
  }

  static bool _windowsProxyEnabled(String output) {
    final normalized = output.toLowerCase();
    return normalized.contains('proxyenable') &&
        (normalized.contains('0x1') || RegExp(r'\b1\b').hasMatch(normalized));
  }

  static NetworkProxyEndpoint? _parseWindowsProxyServer(String output) {
    final lines = output.split(RegExp(r'\r?\n'));
    for (final line in lines) {
      final index = line.toLowerCase().indexOf('proxyserver');
      if (index < 0) continue;

      final value = line.substring(index + 'proxyserver'.length).trim();
      final parts = value.split(RegExp(r'\s+'));
      final server = parts.isEmpty ? '' : parts.last.trim();
      if (server.isEmpty || server.toLowerCase().startsWith('reg_')) {
        continue;
      }

      return _parseWindowsProxyValue(server);
    }
    return null;
  }

  static NetworkProxyEndpoint? _parseWindowsProxyValue(String value) {
    if (!value.contains('=')) {
      return _parseHostPort(value, NetworkProxyType.http);
    }

    final entries = <String, String>{};
    for (final segment in value.split(';')) {
      final index = segment.indexOf('=');
      if (index <= 0) continue;
      entries[segment.substring(0, index).trim().toLowerCase()] = segment
          .substring(index + 1)
          .trim();
    }

    final socks = entries['socks'];
    final candidate = entries['https'] ?? entries['http'] ?? socks;
    final type = candidate == socks
        ? NetworkProxyType.socks
        : NetworkProxyType.http;
    return candidate == null ? null : _parseHostPort(candidate, type);
  }

  static NetworkProxyEndpoint? _parseFindProxyResult(String result) {
    for (final rawRule in result.split(';')) {
      final rule = rawRule.trim();
      if (rule.isEmpty || rule.toUpperCase() == 'DIRECT') continue;

      final upper = rule.toUpperCase();
      if (upper.startsWith('PROXY ')) {
        return _parseHostPort(
          rule.substring('PROXY '.length),
          NetworkProxyType.http,
        );
      }
      if (upper.startsWith('SOCKS ')) {
        return _parseHostPort(
          rule.substring('SOCKS '.length),
          NetworkProxyType.socks,
        );
      }
    }
    return null;
  }

  static NetworkProxyEndpoint? _parseHostPort(
    String value,
    NetworkProxyType type, {
    int? fallbackPort,
  }) {
    var text = value.trim();
    if (text.isEmpty) return null;

    final schemeIndex = text.indexOf('://');
    if (schemeIndex >= 0) {
      final uri = Uri.tryParse(text);
      final host = uri?.host.trim() ?? '';
      final port = uri?.hasPort == true ? uri!.port : fallbackPort;
      if (host.isNotEmpty && UserManager.isValidProxyPort(port)) {
        return NetworkProxyEndpoint(host: host, port: port!, type: type);
      }
      text = text.substring(schemeIndex + 3);
    }

    final atIndex = text.lastIndexOf('@');
    if (atIndex >= 0) text = text.substring(atIndex + 1);

    String host;
    int? port = fallbackPort;
    if (text.startsWith('[')) {
      final end = text.indexOf(']');
      if (end <= 0) return null;
      host = text.substring(1, end);
      if (end + 1 < text.length && text[end + 1] == ':') {
        port = int.tryParse(text.substring(end + 2));
      }
    } else {
      final colon = text.lastIndexOf(':');
      if (colon > 0) {
        host = text.substring(0, colon).trim();
        port = int.tryParse(text.substring(colon + 1).trim());
      } else {
        host = text.trim();
      }
    }

    if (host.isEmpty || !UserManager.isValidProxyPort(port)) return null;
    return NetworkProxyEndpoint(host: host, port: port!, type: type);
  }

  static String? _cachedMirrorSelected;
  static List<String>? _cachedMirrorCustom;
  static List<({String scheme, String host, int port})> _cachedMirrors =
      const [];

  static List<({String scheme, String host, int port})> _resolveMirrors() {
    final selected = _user.updateMirrorPrefix;
    final custom = _user.customUpdateMirrorPrefixes;
    if (_cachedMirrorSelected == selected &&
        _cachedMirrorCustom != null &&
        _sameStringList(_cachedMirrorCustom!, custom)) {
      return _cachedMirrors;
    }
    final parsed = <({String scheme, String host, int port})>[];
    for (final prefix in UserManager.updateMirrorFallbackChain(
      selected,
      custom,
    )) {
      final mirrorUri = Uri.tryParse(prefix);
      if (mirrorUri == null ||
          !mirrorUri.hasScheme ||
          !mirrorUri.hasAuthority) {
        continue;
      }
      parsed.add((
        scheme: mirrorUri.scheme,
        host: mirrorUri.host.toLowerCase(),
        port: _effectivePort(mirrorUri),
      ));
    }
    _cachedMirrorSelected = selected;
    _cachedMirrorCustom = List<String>.of(custom);
    _cachedMirrors = parsed;
    return parsed;
  }

  static bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _isLocalHost(String host) {
    if (host == 'localhost' ||
        host == '::1' ||
        host.startsWith('127.') ||
        host.startsWith('10.') ||
        host.startsWith('192.168.')) {
      return true;
    }
    if (host.length > 7 &&
        host.startsWith('172.') &&
        host.codeUnitAt(6) == 46) {
      final d1 = host.codeUnitAt(4) - 48;
      final d2 = host.codeUnitAt(5) - 48;
      if (d1 >= 1 && d1 <= 3 && d2 >= 0 && d2 <= 9) {
        final octet = d1 * 10 + d2;
        return octet >= 16 && octet <= 31;
      }
    }
    return false;
  }

  /// 镜像下载直连：候选镜像（当前选中 + 其余内置/自定义）都按直连处理，
  /// 否则兜底切换到备用镜像时会被代理再绕一层。
  static bool _isUpdateMirrorUri(Uri uri, String host) {
    final port = _effectivePort(uri);
    for (final mirror in _resolveMirrors()) {
      if (uri.scheme == mirror.scheme &&
          host == mirror.host &&
          port == mirror.port) {
        return true;
      }
    }
    return false;
  }

  static int _effectivePort(Uri uri) {
    if (uri.hasPort) return uri.port;
    return uri.scheme == 'http' ? 80 : 443;
  }
}

class _ProxyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)..findProxy = NetworkProxy.findProxy;
  }
}
