import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// 漫画图片共享 `CacheManager` 注册中心。
///
/// 阅读器与后台超分队列共享同一个 `readerImageCache` 实例与合法 CDN 请求头，
/// 避免并发创建多个 `CacheManager` 抢写同一个 SQLite 数据库或因缺少请求头导致 403。
abstract final class SharedReaderImageCache {
  static CacheManager? _instance;
  static int _timeoutSeconds = 15;
  static bool _hasReaderFileService = false;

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

  /// 由阅读器或后台超分获取唯一共享实例；阅读器可传入带统计埋点的自定义 [fileService]。
  static CacheManager obtain({
    int timeoutSeconds = 15,
    FileService? readerFileService,
  }) {
    final safeTimeout = timeoutSeconds.clamp(5, 120);
    final needRebuild =
        _instance == null ||
        _timeoutSeconds != safeTimeout ||
        (readerFileService != null && !_hasReaderFileService);
    if (needRebuild) {
      _instance = CacheManager(
        Config(
          'readerImageCache',
          fileService:
              readerFileService ??
              _MangaHeaderFileService(Duration(seconds: safeTimeout)),
        ),
      );
      _timeoutSeconds = safeTimeout;
      _hasReaderFileService = readerFileService != null;
    }
    return _instance!;
  }
}

class _MangaHeaderFileService extends FileService {
  _MangaHeaderFileService(this.timeout)
    : _httpClient = HttpClient()..connectionTimeout = timeout;

  final Duration timeout;
  final HttpClient _httpClient;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final request = await _httpClient.getUrl(Uri.parse(url)).timeout(timeout);
    SharedReaderImageCache.defaultHeaders.forEach(request.headers.set);
    headers?.forEach(request.headers.add);
    final response = await request.close().timeout(timeout);
    return _SimpleImageResponse(response, timeout);
  }
}

class _SimpleImageResponse implements FileServiceResponse {
  static const Map<String, String> _imageExtensions = {
    'image/jpeg': '.jpg',
    'image/png': '.png',
    'image/gif': '.gif',
    'image/webp': '.webp',
    'image/bmp': '.bmp',
  };

  _SimpleImageResponse(this._response, this._timeout);

  final HttpClientResponse _response;
  final Duration _timeout;
  final DateTime _receivedAt = DateTime.now();

  @override
  Stream<List<int>> get content => _response.timeout(_timeout);

  @override
  int? get contentLength =>
      _response.contentLength >= 0 ? _response.contentLength : null;

  @override
  int get statusCode => _response.statusCode;

  @override
  DateTime get validTill => _receivedAt.add(const Duration(days: 7));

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
