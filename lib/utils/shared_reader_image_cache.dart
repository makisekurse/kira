import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// 漫画图片共享 `CacheManager` 注册中心。
///
/// 阅读器与后台超分队列共享同一个 `readerImageCache` 实例与合法 CDN 请求头，
/// 避免并发创建多个 `CacheManager` 抢写同一个 SQLite 数据库或因缺少请求头导致 403。
abstract final class SharedReaderImageCache {
  static CacheManager? _instance;
  static int _timeoutSeconds = 15;
  static bool _hasCompletionHook = false;

  static const Map<String, String> defaultHeaders = {
    'user-agent':
        'Mozilla/5.0 (Linux; Android 12; 23117RK66C Build/V417IR; wv) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
        'Chrome/110.0.5481.154 Mobile Safari/537.36',
    'accept':
        'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
    'x-requested-with': 'com.manga2020.app',
    'sec-fetch-site': 'cross-site',
    'sec-fetch-mode': 'no-cors',
    'sec-fetch-dest': 'image',
    'accept-encoding': 'gzip, deflate',
    'accept-language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
  };

  /// 由阅读器或后台超分获取唯一共享实例；阅读器可传入 [onLoadCompleted] 回调做加载统计。
  static CacheManager obtain({
    int timeoutSeconds = 15,
    FileService? readerFileService,
    void Function(String url, Duration elapsed)? onLoadCompleted,
  }) {
    final safeTimeout = timeoutSeconds.clamp(5, 120);
    final hasHook = readerFileService != null || onLoadCompleted != null;
    final needRebuild =
        _instance == null ||
        _timeoutSeconds != safeTimeout ||
        (hasHook && !_hasCompletionHook);
    if (needRebuild) {
      _instance = CacheManager(
        Config(
          'readerImageCache',
          fileService:
              readerFileService ??
              _MangaHeaderFileService(
                Duration(seconds: safeTimeout),
                onLoadCompleted: onLoadCompleted,
              ),
        ),
      );
      _timeoutSeconds = safeTimeout;
      _hasCompletionHook = hasHook;
    }
    return _instance!;
  }
}

class _MangaHeaderFileService extends FileService {
  _MangaHeaderFileService(this.timeout, {this.onLoadCompleted})
    : _httpClient = HttpClient()..connectionTimeout = timeout;

  final Duration timeout;
  final HttpClient _httpClient;
  final void Function(String url, Duration elapsed)? onLoadCompleted;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final stopwatch = onLoadCompleted != null ? (Stopwatch()..start()) : null;
    final request = await _httpClient.getUrl(Uri.parse(url)).timeout(timeout);
    SharedReaderImageCache.defaultHeaders.forEach(request.headers.set);
    headers?.forEach(request.headers.add);
    final response = await request.close().timeout(timeout);
    return _SimpleImageResponse(
      response,
      timeout,
      url: url,
      stopwatch: stopwatch,
      onLoadCompleted: onLoadCompleted,
    );
  }
}

class _SimpleImageResponse implements FileServiceResponse {
  static const Map<String, String> _imageExtensions = {
    'image/jpeg': '.jpg',
    'image/png': '.png',
    'image/gif': '.gif',
    'image/webp': '.webp',
    'image/bmp': '.bmp',
    'image/svg+xml': '.svg',
    'image/tiff': '.tiff',
    'image/vnd.microsoft.icon': '.ico',
  };

  _SimpleImageResponse(
    this._response,
    this._timeout, {
    required this.url,
    this.stopwatch,
    this.onLoadCompleted,
  });

  final HttpClientResponse _response;
  final Duration _timeout;
  final String url;
  final Stopwatch? stopwatch;
  final void Function(String url, Duration elapsed)? onLoadCompleted;
  final DateTime _receivedAt = DateTime.now();
  bool _recorded = false;

  @override
  Stream<List<int>> get content {
    final base = _response.timeout(_timeout);
    final hook = onLoadCompleted;
    if (hook == null) return base;
    return base.transform(
      StreamTransformer<List<int>, List<int>>.fromHandlers(
        handleDone: (sink) {
          if (!_recorded) {
            _recorded = true;
            stopwatch?.stop();
            hook(url, stopwatch?.elapsed ?? Duration.zero);
          }
          sink.close();
        },
        handleError: (error, stackTrace, sink) {
          _recorded = true;
          sink.addError(error, stackTrace);
        },
      ),
    );
  }

  @override
  int? get contentLength =>
      _response.contentLength >= 0 ? _response.contentLength : null;

  @override
  int get statusCode => _response.statusCode;

  @override
  DateTime get validTill {
    var age = const Duration(days: 7);
    final control = _response.headers.value(HttpHeaders.cacheControlHeader);
    if (control != null) {
      for (final raw in control.split(',')) {
        final s = raw.trim().toLowerCase();
        if (s == 'no-cache') {
          age = Duration.zero;
        } else if (s.startsWith('max-age=')) {
          final secs = int.tryParse(s.substring(8)) ?? 0;
          if (secs > 0) age = Duration(seconds: secs);
        }
      }
    }
    return _receivedAt.add(age);
  }

  @override
  String? get eTag => _response.headers.value(HttpHeaders.etagHeader);

  @override
  String get fileExtension {
    final ct = _response.headers.value(HttpHeaders.contentTypeHeader);
    if (ct == null) return '';
    try {
      final parsed = ContentType.parse(ct);
      return _imageExtensions[parsed.mimeType] ?? '.${parsed.subType}';
    } catch (_) {
      return '';
    }
  }
}
