import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;

import '../../models/chapter.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../utils/app_dio.dart';
import '../../utils/app_logger.dart';
import '../../utils/json_helpers.dart';
import '../../utils/pica_id.dart';
import 'pica_signer.dart';

typedef PicaFavouriteChange = ({
  String comicId,
  bool isFavourite,
  PicaComicSummary? comic,
  int seq,
});

class PicaApiException implements Exception {
  final String message;
  final int? statusCode;
  final bool isUnauthorized;

  const PicaApiException(
    this.message, {
    this.statusCode,
    this.isUnauthorized = false,
  });

  @override
  String toString() => message;
}

class _PicaRouteAttemptFailure implements Exception {
  final PicaApiException exception;
  final bool allowFailover;

  const _PicaRouteAttemptFailure(this.exception, {required this.allowFailover});
}

/// 哔咔（PicACG）独立接口客户端。
///
/// 复用 Kira 统一的 [AppDio]（自动继承全局代理与超时配置），
/// 不耦合拷贝/热辣的 `ApiTransport`，支持双线路自动容灾 + 自定义反代、4 档画质头、
/// 幂等请求指数退避重试（非幂等写/切换操作绝不自动重试或容灾重发）、分页限流并发、
/// 首页内存缓存以及 401 静默续登。
class PicaApi {
  static final PicaApi _instance = PicaApi._();
  factory PicaApi() => _instance;
  PicaApi._();

  /// 哔咔收藏状态变更通知（供哔咔书架即时增删，无需手动下拉刷新）。
  static final ValueNotifier<PicaFavouriteChange?> favouriteChanges =
      ValueNotifier<PicaFavouriteChange?>(null);
  static int _favouriteChangeSeq = 0;

  static void notifyFavouriteChanged(
    String comicIdOrPathWord, {
    required bool isFavourite,
    PicaComicSummary? comic,
  }) {
    final id =
        PicaId.extractComicId(comicIdOrPathWord) ?? comicIdOrPathWord.trim();
    if (id.isEmpty) return;
    favouriteChanges.value = (
      comicId: id,
      isFavourite: isFavourite,
      comic: comic,
      seq: ++_favouriteChangeSeq,
    );
  }

  static const List<Duration> _defaultRetryDelays = [
    Duration(milliseconds: 350),
    Duration(milliseconds: 800),
    Duration(milliseconds: 1500),
  ];
  static const int _pageBatchConcurrency = 3;

  final PicaSettings _settings = PicaSettings();
  Dio? _dioInstance;
  Dio? _testDioOverride;
  List<Duration> _retryDelays = _defaultRetryDelays;

  Dio get _dio => _testDioOverride ?? (_dioInstance ??= _createDio());

  List<PicaCategory>? _cachedCategories;
  List<String>? _cachedHotKeywords;
  final Map<PicaLeaderboardPeriod, List<PicaComicSummary>> _leaderboardCache =
      {};
  List<PicaComicSummary>? _cachedRandomComics;
  final Map<String, List<PicaEpisode>> _episodesCache = {};
  Future<String?>? _reloginFuture;

  static Dio _createDio() {
    final dio = AppDio.create(source: 'pica_api', enableErrorLog: false);
    dio.options
      ..connectTimeout = const Duration(seconds: 12)
      ..receiveTimeout = const Duration(seconds: 18)
      ..responseType = ResponseType.json
      ..validateStatus = (status) => status != null && status < 600;
    return dio;
  }

  /// 仅供单元测试注入自定义 Dio 与重试间隔。
  @visibleForTesting
  void configureForTest({Dio? dio, List<Duration>? retryDelays}) {
    _testDioOverride = dio;
    _retryDelays = retryDelays ?? _defaultRetryDelays;
  }

  List<PicaComicSummary>? cachedLeaderboard(PicaLeaderboardPeriod period) =>
      _leaderboardCache[period];

  List<PicaComicSummary>? get cachedRandomComics => _cachedRandomComics;

  List<PicaCategory>? get cachedCategories => _cachedCategories;

  void invalidateEpisodesCache(String comicIdOrPathWord) {
    final id =
        PicaId.extractComicId(comicIdOrPathWord) ?? comicIdOrPathWord.trim();
    if (id.isNotEmpty) _episodesCache.remove(id);
  }

  void clearCaches() {
    _cachedCategories = null;
    _cachedHotKeywords = null;
    _leaderboardCache.clear();
    _cachedRandomComics = null;
    _episodesCache.clear();
  }

  String? _fallbackOfficialBaseUrl(String? baseUrlOverride) {
    if (baseUrlOverride != null) return null;
    return switch (_settings.apiRoute) {
      PicaApiRoute.go2778 => PicaApiRoute.picacomic.defaultBaseUrl,
      PicaApiRoute.picacomic => PicaApiRoute.go2778.defaultBaseUrl,
      PicaApiRoute.custom => null,
    };
  }

  static bool _isRetryableStatus(int status) =>
      status == 429 || (status >= 500 && status < 600);

  static Map<String, dynamic>? _extractJsonMap(dynamic data) {
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static PicaApiException _statusException(int status) {
    if (status == 429) {
      return const PicaApiException('哔咔请求过于频繁 (429)，请稍后重试', statusCode: 429);
    }
    if (status >= 500 && status < 600) {
      return PicaApiException(
        '哔咔服务器暂时繁忙 ($status)，请重试或切换线路',
        statusCode: status,
      );
    }
    if (status == 404) {
      return const PicaApiException('哔咔内容不存在或已被移除 (404)', statusCode: 404);
    }
    if (status == 403) {
      return const PicaApiException('哔咔请求被服务器拒绝 (403)', statusCode: 403);
    }
    return PicaApiException(
      status > 0 ? '哔咔服务异常 (HTTP $status)' : '哔咔服务响应异常，请重试或切换线路',
      statusCode: status > 0 ? status : null,
    );
  }

  static ({PicaApiException exception, bool retryable}) _classifyDioException(
    DioException e,
  ) {
    final statusCode = e.response?.statusCode;
    if (e.type == DioExceptionType.badResponse && statusCode != null) {
      return (
        exception: _statusException(statusCode),
        retryable: _isRetryableStatus(statusCode),
      );
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return (
        exception: const PicaApiException('连接哔咔服务器超时，请重试或在网络设置切换线路'),
        retryable: true,
      );
    }
    if (e.type == DioExceptionType.connectionError ||
        e.error is HandshakeException ||
        e.error is SocketException) {
      return (
        exception: const PicaApiException('无法连接哔咔服务器，请切换线路或检查代理'),
        retryable: true,
      );
    }
    return (
      exception: const PicaApiException('哔咔网络请求失败，请重试或切换线路'),
      retryable: false,
    );
  }

  Duration _retryDelayFor(int attempt) {
    if (_retryDelays.isEmpty) return Duration.zero;
    final idx = math.min(attempt, _retryDelays.length - 1);
    return _retryDelays[idx];
  }

  Future<Map<String, dynamic>> _requestOnBaseUrl({
    required String baseUrl,
    required String method,
    required String path,
    required String cleanPath,
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    required bool requireAuth,
    required bool allowRelogin,
    required bool idempotent,
    String? baseUrlOverride,
    required int maxRetries,
  }) async {
    final fullUrl = '$baseUrl$cleanPath';
    // 直接以 Dio 最终发送的 RequestOptions.uri.query 参与签名，确保含空格/中文
    // 的分类或标签参数（如「Love Live」「英語 ENG」）与实际发送 URL 逐字节一致。
    final reqUri = RequestOptions(path: fullUrl, queryParameters: query).uri;
    final pathWithQuery = reqUri.hasQuery
        ? '$cleanPath?${reqUri.query}'
        : cleanPath;

    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      final headers = PicaSigner.buildHeaders(
        pathWithQuery: pathWithQuery,
        method: method,
        token: requireAuth ? _settings.token : '',
        imageQuality: _settings.imageQuality,
      );
      try {
        final resp = await _dio.request<dynamic>(
          fullUrl,
          queryParameters: query,
          data: body,
          options: Options(method: method, headers: headers),
        );
        final status = resp.statusCode ?? 0;
        final rawMap = _extractJsonMap(resp.data);
        final bizCode = rawMap == null
            ? status
            : jsonInt(rawMap, 'code', fallback: status);
        if (status == 401 ||
            (status == 200 && rawMap != null && bizCode == 401)) {
          if (requireAuth && allowRelogin && _settings.hasSavedCredentials) {
            final newToken = await _trySilentRelogin();
            if (newToken != null && newToken.isNotEmpty) {
              return await _request(
                method,
                path,
                query: query,
                body: body,
                requireAuth: requireAuth,
                allowRelogin: false,
                idempotent: idempotent,
                baseUrlOverride: baseUrlOverride,
              );
            }
          }
          await _settings.clearSession(keepCredentials: true);
          throw const _PicaRouteAttemptFailure(
            PicaApiException(
              '哔咔登录已失效，请重新登录',
              statusCode: 401,
              isUnauthorized: true,
            ),
            allowFailover: false,
          );
        }
        if (status == 200 && rawMap != null) {
          if (bizCode == 200) {
            return rawMap;
          }
          if (idempotent && _isRetryableStatus(bizCode)) {
            if (attempt < maxRetries) {
              final delay = _retryDelayFor(attempt);
              if (delay > Duration.zero) await Future<void>.delayed(delay);
              continue;
            }
            throw _PicaRouteAttemptFailure(
              _statusException(bizCode),
              allowFailover: true,
            );
          }
          final msg = jsonString(rawMap, 'message');
          throw _PicaRouteAttemptFailure(
            PicaApiException(
              msg.isEmpty ? '哔咔服务异常 ($bizCode)' : msg,
              statusCode: bizCode > 0 ? bizCode : null,
            ),
            allowFailover: false,
          );
        }
        if (status == 400 && rawMap != null) {
          final msg = jsonString(rawMap, 'message');
          throw _PicaRouteAttemptFailure(
            PicaApiException(
              msg.isEmpty ? '哔咔请求被拒绝 (400)' : msg,
              statusCode: 400,
            ),
            allowFailover: false,
          );
        }
        final retryableBody = status == 200 && rawMap == null;
        if (_isRetryableStatus(status) || retryableBody) {
          if (idempotent && attempt < maxRetries) {
            final delay = _retryDelayFor(attempt);
            if (delay > Duration.zero) await Future<void>.delayed(delay);
            continue;
          }
          throw _PicaRouteAttemptFailure(
            retryableBody
                ? const PicaApiException('哔咔服务器返回异常响应，请重试或切换线路')
                : _statusException(status),
            allowFailover: idempotent,
          );
        }
        throw _PicaRouteAttemptFailure(
          _statusException(status),
          allowFailover: false,
        );
      } on _PicaRouteAttemptFailure {
        rethrow;
      } on PicaApiException catch (e) {
        throw _PicaRouteAttemptFailure(e, allowFailover: false);
      } on DioException catch (e) {
        final classified = _classifyDioException(e);
        if (idempotent && classified.retryable && attempt < maxRetries) {
          final delay = _retryDelayFor(attempt);
          if (delay > Duration.zero) await Future<void>.delayed(delay);
          continue;
        }
        throw _PicaRouteAttemptFailure(
          classified.exception,
          allowFailover: idempotent && classified.retryable,
        );
      }
    }
    throw _PicaRouteAttemptFailure(
      const PicaApiException('哔咔服务器暂时繁忙，请重试或切换线路'),
      allowFailover: idempotent,
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    bool requireAuth = true,
    bool allowRelogin = true,
    bool idempotent = true,
    String? baseUrlOverride,
  }) async {
    if (requireAuth && !_settings.isLoggedIn) {
      throw const PicaApiException('请先登录哔咔账号', isUnauthorized: true);
    }
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final primaryBaseUrl = baseUrlOverride ?? _settings.activeBaseUrl;

    try {
      return await _requestOnBaseUrl(
        baseUrl: primaryBaseUrl,
        method: method,
        path: path,
        cleanPath: cleanPath,
        query: query,
        body: body,
        requireAuth: requireAuth,
        allowRelogin: allowRelogin,
        idempotent: idempotent,
        baseUrlOverride: baseUrlOverride,
        maxRetries: idempotent ? _defaultRetryDelays.length : 0,
      );
    } on _PicaRouteAttemptFailure catch (primaryFailure) {
      final fallbackBaseUrl = _fallbackOfficialBaseUrl(baseUrlOverride);
      if (!idempotent ||
          !primaryFailure.allowFailover ||
          fallbackBaseUrl == null ||
          fallbackBaseUrl == primaryBaseUrl) {
        throw primaryFailure.exception;
      }
      unawaited(
        AppLogger.instance.recordWarning(
          '主线路请求失败 (${primaryFailure.exception.message})，自动切换备用官方线路重试: $cleanPath',
          source: 'pica_api.route_failover',
        ),
      );
      try {
        return await _requestOnBaseUrl(
          baseUrl: fallbackBaseUrl,
          method: method,
          path: path,
          cleanPath: cleanPath,
          query: query,
          body: body,
          requireAuth: requireAuth,
          allowRelogin: allowRelogin,
          idempotent: idempotent,
          baseUrlOverride: fallbackBaseUrl,
          maxRetries: 1,
        );
      } on _PicaRouteAttemptFailure catch (fallbackFailure) {
        throw fallbackFailure.exception;
      }
    }
  }

  Future<List<T>> _fetchPagesBatched<T>(
    List<int> pages,
    Future<T> Function(int page) fetcher, {
    int batchSize = _pageBatchConcurrency,
  }) async {
    final results = <T>[];
    for (var i = 0; i < pages.length; i += batchSize) {
      final end = math.min(i + batchSize, pages.length);
      final chunk = pages.sublist(i, end);
      final chunkResults = await Future.wait([
        for (final p in chunk) fetcher(p),
      ]);
      results.addAll(chunkResults);
    }
    return results;
  }

  Future<String?> _trySilentRelogin() {
    final existing = _reloginFuture;
    if (existing != null) return existing;
    final fut = () async {
      try {
        final raw = await _request(
          'POST',
          'auth/sign-in',
          body: {'email': _settings.email, 'password': _settings.password},
          requireAuth: false,
          allowRelogin: false,
        );
        final token = jsonString(jsonMap(raw, 'data'), 'token').trim();
        if (token.isNotEmpty) {
          await _settings.updateToken(token);
          return token;
        }
      } catch (e, st) {
        unawaited(
          AppLogger.instance.recordWarning(
            e,
            stackTrace: st,
            source: 'pica_api.silent_relogin',
          ),
        );
      } finally {
        _reloginFuture = null;
      }
      return null;
    }();
    _reloginFuture = fut;
    return fut;
  }

  /// 登录哔咔账号并自动拉取用户资料、执行当日打卡。
  Future<PicaUserProfile?> login({
    required String email,
    required String password,
  }) async {
    final raw = await _request(
      'POST',
      'auth/sign-in',
      body: {'email': email.trim(), 'password': password},
      requireAuth: false,
      allowRelogin: false,
    );
    final token = jsonString(jsonMap(raw, 'data'), 'token').trim();
    if (token.isEmpty) {
      throw const PicaApiException('登录响应缺少令牌');
    }
    await _settings.saveSession(email: email, password: password, token: token);
    clearCaches();
    PicaUserProfile? profile;
    try {
      profile = await getProfile();
      if (_settings.autoPunchIn && !profile.isPunched) {
        await ensureDailyPunchIn(force: true);
      }
    } catch (e, st) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: st,
          source: 'pica_api.post_login',
        ),
      );
    }
    return profile;
  }

  Future<PicaUserProfile> getProfile() async {
    final raw = await _request('GET', 'users/profile');
    final userMap = jsonMap(jsonMap(raw, 'data'), 'user') ?? const {};
    final profile = PicaUserProfile.fromJson(
      userMap,
      _settings.effectiveImageRoute,
    );
    await _settings.updateProfile(profile);
    return profile;
  }

  Future<bool> punchIn() async {
    final raw = await _request(
      'POST',
      'users/punch-in',
      body: const <String, dynamic>{},
      idempotent: false,
    );
    final res = jsonMap(jsonMap(raw, 'data'), 'res');
    final status = jsonString(res, 'status');
    final today = _todayKey();
    await _settings.markPunchedToday(today);
    final current = _settings.profile;
    if (current != null && !current.isPunched) {
      await _settings.updateProfile(
        PicaUserProfile(
          id: current.id,
          email: current.email,
          name: current.name,
          title: current.title,
          level: current.level,
          exp: current.exp,
          slogan: current.slogan,
          avatarUrl: current.avatarUrl,
          isPunched: true,
        ),
      );
    }
    return status == 'ok';
  }

  Future<void> ensureDailyPunchIn({bool force = false}) async {
    if (!_settings.isLoggedIn || (!_settings.autoPunchIn && !force)) return;
    final today = _todayKey();
    if (!force && _settings.lastPunchDate == today) return;
    try {
      await punchIn();
    } catch (e, st) {
      unawaited(
        AppLogger.instance.recordWarning(
          e,
          stackTrace: st,
          source: 'pica_api.auto_punch_in',
        ),
      );
    }
  }

  Future<List<PicaCategory>> getCategories({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedCategories != null) {
      return _cachedCategories!;
    }
    final raw = await _request('GET', 'categories');
    final list = jsonList(jsonMap(raw, 'data'), 'categories');
    final categories = <PicaCategory>[
      for (final item in list.whereType<Map>())
        PicaCategory.fromJson(Map<String, dynamic>.from(item)),
    ].where((c) => !c.isWeb && c.title.isNotEmpty).toList();
    _cachedCategories = categories;
    return categories;
  }

  Future<List<String>> getHotKeywords({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedHotKeywords != null) {
      return _cachedHotKeywords!;
    }
    final raw = await _request('GET', 'keywords');
    final keywords = [
      for (final item in jsonList(jsonMap(raw, 'data'), 'keywords'))
        if (item != null && item.toString().trim().isNotEmpty)
          item.toString().trim(),
    ];
    _cachedHotKeywords = keywords;
    return keywords;
  }

  Future<PicaPagedResult<PicaComicSummary>> getComics({
    String? category,
    String? tag,
    String? author,
    String? chineseTeam,
    PicaSortType sort = PicaSortType.dd,
    int page = 1,
  }) async {
    final query = <String, dynamic>{'page': page, 's': sort.apiValue};
    if (category != null && category.trim().isNotEmpty) {
      query['c'] = category.trim();
    }
    if (tag != null && tag.trim().isNotEmpty) {
      query['t'] = tag.trim();
    }
    if (author != null && author.trim().isNotEmpty) {
      query['a'] = author.trim();
    }
    if (chineseTeam != null && chineseTeam.trim().isNotEmpty) {
      query['ct'] = chineseTeam.trim();
    }
    final raw = await _request('GET', 'comics', query: query);
    return _parseComicPage(raw);
  }

  Future<PicaPagedResult<PicaComicSummary>> searchComics({
    required String keyword,
    List<String> categories = const [],
    PicaSortType sort = PicaSortType.dd,
    int page = 1,
  }) async {
    final body = <String, dynamic>{
      'keyword': keyword.trim(),
      'sort': sort.apiValue,
      if (categories.isNotEmpty) 'categories': categories,
    };
    final raw = await _request(
      'POST',
      'comics/advanced-search',
      query: {'page': page},
      body: body,
    );
    return _parseComicPage(raw);
  }

  Future<List<PicaComicSummary>> getLeaderboard(
    PicaLeaderboardPeriod period, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _leaderboardCache.containsKey(period)) {
      return _leaderboardCache[period]!;
    }
    final raw = await _request(
      'GET',
      'comics/leaderboard',
      query: {'tt': period.apiValue, 'ct': 'VC'},
    );
    final docs = jsonList(jsonMap(raw, 'data'), 'comics');
    final list = [
      for (final item in docs.whereType<Map>())
        PicaComicSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
    _leaderboardCache[period] = list;
    return list;
  }

  Future<List<PicaComicSummary>> getRandomComics({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cachedRandomComics != null) {
      return _cachedRandomComics!;
    }
    final raw = await _request('GET', 'comics/random');
    final docs = jsonList(jsonMap(raw, 'data'), 'comics');
    final list = [
      for (final item in docs.whereType<Map>())
        PicaComicSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
    _cachedRandomComics = list;
    return list;
  }

  Future<PicaComicDetail> getComicDetail(String comicId) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request('GET', 'comics/$id');
    final map = jsonMap(jsonMap(raw, 'data'), 'comic') ?? const {};
    return PicaComicDetail.fromJson(map, _settings.effectiveImageRoute);
  }

  Future<List<PicaComicSummary>> getComicRecommendations(String comicId) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request('GET', 'comics/$id/recommendation');
    final docs = jsonList(jsonMap(raw, 'data'), 'comics');
    return [
      for (final item in docs.whereType<Map>())
        PicaComicSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<PicaEpisode>> getAllEpisodes(
    String comicId, {
    bool forceRefresh = false,
  }) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    if (!forceRefresh && _episodesCache.containsKey(id)) {
      return _episodesCache[id]!;
    }
    final first = await _request('GET', 'comics/$id/eps', query: {'page': 1});
    final epsMap = jsonMap(jsonMap(first, 'data'), 'eps');
    final totalPages = jsonInt(epsMap, 'pages', fallback: 1);
    final episodes = <PicaEpisode>[
      for (final item in jsonList(epsMap, 'docs').whereType<Map>())
        PicaEpisode.fromJson(Map<String, dynamic>.from(item)),
    ];
    if (totalPages > 1) {
      final rest = await _fetchPagesBatched([
        for (var p = 2; p <= totalPages; p++) p,
      ], (p) => _request('GET', 'comics/$id/eps', query: {'page': p}));
      for (final raw in rest) {
        final map = jsonMap(jsonMap(raw, 'data'), 'eps');
        for (final item in jsonList(map, 'docs').whereType<Map>()) {
          episodes.add(PicaEpisode.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    episodes.sort((a, b) => a.order.compareTo(b.order));
    _episodesCache[id] = episodes;
    return episodes;
  }

  /// 将哔咔单话所有分页图片聚合为 Kira 原生 [ChapterDetail]，无缝接入现有阅读器与下载器。
  Future<ChapterDetail> getChapterDetail(
    String comicIdOrPathWord,
    String chapterUuid, {
    bool forceRefresh = false,
  }) async {
    final parsed = PicaId.parseChapterUuid(chapterUuid);
    final comicId =
        parsed?.comicId ??
        PicaId.extractComicId(comicIdOrPathWord) ??
        comicIdOrPathWord.trim();
    final order = parsed?.order ?? 1;

    final episodesFuture = getAllEpisodes(comicId, forceRefresh: forceRefresh);
    final first = await _request(
      'GET',
      'comics/$comicId/order/$order/pages',
      query: {'page': 1},
    );
    final dataMap = jsonMap(first, 'data');
    final pagesMap = jsonMap(dataMap, 'pages');
    final epMap = jsonMap(dataMap, 'ep');
    final totalPages = jsonInt(pagesMap, 'pages', fallback: 1);
    final route = _settings.effectiveImageRoute;

    final urls = <String>[];
    void collectDocs(Map<String, dynamic>? pageObj) {
      for (final item in jsonList(pageObj, 'docs').whereType<Map>()) {
        final media = PicaImageRef.fromJson(
          jsonMap(Map<String, dynamic>.from(item), 'media'),
        );
        final url = media.resolveUrl(route);
        if (url.isNotEmpty) urls.add(url);
      }
    }

    collectDocs(pagesMap);
    if (totalPages > 1) {
      final rest = await _fetchPagesBatched(
        [for (var p = 2; p <= totalPages; p++) p],
        (p) => _request(
          'GET',
          'comics/$comicId/order/$order/pages',
          query: {'page': p},
        ),
      );
      for (final raw in rest) {
        collectDocs(jsonMap(jsonMap(raw, 'data'), 'pages'));
      }
    }

    final episodes = await episodesFuture;
    final idx = episodes.indexWhere((e) => e.order == order);
    final prevUuid = idx > 0
        ? PicaId.chapterUuid(comicId, episodes[idx - 1].order)
        : null;
    final nextUuid = idx >= 0 && idx + 1 < episodes.length
        ? PicaId.chapterUuid(comicId, episodes[idx + 1].order)
        : null;
    final epTitle = jsonString(epMap, 'title').isNotEmpty
        ? jsonString(epMap, 'title')
        : (idx >= 0 ? episodes[idx].title : '第 $order 话');

    return ChapterDetail(
      uuid: PicaId.chapterUuid(comicId, order),
      index: idx >= 0 ? idx : order - 1,
      name: epTitle,
      size: urls.length,
      prev: prevUuid,
      next: nextUuid,
      ordered: order,
      contents: urls,
    );
  }

  /// 将哔咔章节转为 Kira [Chapter] 列表，供阅读器目录弹层与下载管理器复用。
  Future<List<Chapter>> getKiraChapters(
    String comicIdOrPathWord, {
    bool forceRefresh = false,
    int? singleEpisodePagesCount,
  }) async {
    final comicId =
        PicaId.extractComicId(comicIdOrPathWord) ?? comicIdOrPathWord.trim();
    final eps = await getAllEpisodes(comicId, forceRefresh: forceRefresh);
    final singleSize =
        eps.length == 1 &&
            singleEpisodePagesCount != null &&
            singleEpisodePagesCount > 0
        ? singleEpisodePagesCount
        : 0;
    return [
      for (var i = 0; i < eps.length; i++)
        Chapter(
          uuid: PicaId.chapterUuid(comicId, eps[i].order),
          index: i,
          name: eps[i].title.isEmpty ? '第 ${eps[i].order} 话' : eps[i].title,
          size: singleSize,
          ordered: eps[i].order,
          datetimeCreated: eps[i].updatedAt.isEmpty ? null : eps[i].updatedAt,
          prev: i > 0 ? PicaId.chapterUuid(comicId, eps[i - 1].order) : null,
          next: i + 1 < eps.length
              ? PicaId.chapterUuid(comicId, eps[i + 1].order)
              : null,
        ),
    ];
  }

  static bool _parseToggleAction(
    Map<String, dynamic> raw, {
    required Set<String> activeValues,
    required Set<String> inactiveValues,
    required String errorMessage,
  }) {
    final action = jsonString(
      jsonMap(raw, 'data'),
      'action',
    ).trim().toLowerCase();
    if (activeValues.contains(action)) return true;
    if (inactiveValues.contains(action)) return false;
    throw PicaApiException(errorMessage);
  }

  /// 切换收藏，返回切换后是否已收藏。
  ///
  /// 非幂等切换操作绝不自动重试或跨线路重发，避免代理 502/超时后二次翻转把状态改回原样。
  Future<bool> toggleFavourite(String comicId) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request(
      'POST',
      'comics/$id/favourite',
      body: const <String, dynamic>{},
      idempotent: false,
    );
    return _parseToggleAction(
      raw,
      activeValues: const {'favourite', 'favorite'},
      inactiveValues: const {'un_favourite', 'unfavourite', 'un_favorite'},
      errorMessage: '哔咔收藏状态返回异常，请刷新重试',
    );
  }

  /// 切换点赞，返回切换后是否已点赞。
  Future<bool> toggleLike(String comicId) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request(
      'POST',
      'comics/$id/like',
      body: const <String, dynamic>{},
      idempotent: false,
    );
    return _parseToggleAction(
      raw,
      activeValues: const {'like'},
      inactiveValues: const {'unlike', 'un_like'},
      errorMessage: '哔咔点赞状态返回异常，请刷新重试',
    );
  }

  Future<PicaPagedResult<PicaComicSummary>> getFavouriteComics({
    PicaSortType sort = PicaSortType.dd,
    int page = 1,
  }) async {
    final raw = await _request(
      'GET',
      'users/favourite',
      query: {'s': sort.apiValue, 'page': page},
    );
    return _parseComicPage(raw);
  }

  Future<PicaPagedResult<PicaComment>> getComments(
    String comicId, {
    int page = 1,
  }) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request(
      'GET',
      'comics/$id/comments',
      query: {'page': page},
    );
    final dataMap = jsonMap(raw, 'data');
    final commentsMap = jsonMap(dataMap, 'comments');
    final route = _settings.effectiveImageRoute;
    final items = <PicaComment>[
      if (page == 1)
        for (final top in jsonList(dataMap, 'topComments').whereType<Map>())
          PicaComment.fromJson({
            ...Map<String, dynamic>.from(top),
            'isTop': true,
          }, route),
      for (final item in jsonList(commentsMap, 'docs').whereType<Map>())
        PicaComment.fromJson(Map<String, dynamic>.from(item), route),
    ];
    return PicaPagedResult(
      items: items,
      page: jsonInt(commentsMap, 'page', fallback: page),
      totalPages: jsonInt(commentsMap, 'pages', fallback: 1),
      total: jsonInt(commentsMap, 'total', fallback: items.length),
    );
  }

  Future<PicaPagedResult<PicaComment>> getSubComments(
    String commentId, {
    int page = 1,
  }) async {
    final raw = await _request(
      'GET',
      'comments/$commentId/childrens',
      query: {'page': page},
    );
    final commentsMap = jsonMap(jsonMap(raw, 'data'), 'comments');
    final route = _settings.effectiveImageRoute;
    final items = [
      for (final item in jsonList(commentsMap, 'docs').whereType<Map>())
        PicaComment.fromJson(Map<String, dynamic>.from(item), route),
    ];
    return PicaPagedResult(
      items: items,
      page: jsonInt(commentsMap, 'page', fallback: page),
      totalPages: jsonInt(commentsMap, 'pages', fallback: 1),
      total: jsonInt(commentsMap, 'total', fallback: items.length),
    );
  }

  Future<void> postComment(String comicId, String content) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    await _request(
      'POST',
      'comics/$id/comments',
      body: {'content': content.trim()},
      idempotent: false,
    );
  }

  Future<void> postReply(String commentId, String content) async {
    await _request(
      'POST',
      'comments/$commentId',
      body: {'content': content.trim()},
      idempotent: false,
    );
  }

  Future<bool> toggleCommentLike(String commentId) async {
    final raw = await _request(
      'POST',
      'comments/$commentId/like',
      body: const <String, dynamic>{},
      idempotent: false,
    );
    return _parseToggleAction(
      raw,
      activeValues: const {'like'},
      inactiveValues: const {'unlike', 'un_like'},
      errorMessage: '哔咔评论点赞状态返回异常，请刷新重试',
    );
  }

  /// 探测指定哔咔线路的连通性与延迟（ms）；失败返回 null。
  Future<int?> probeRouteLatency(
    PicaApiRoute route, {
    String? customHost,
  }) async {
    final baseUrl = route == PicaApiRoute.custom
        ? PicaSettings.normalizeCustomBaseUrl(
            customHost ?? _settings.customApiHost,
          )
        : route.defaultBaseUrl;
    if (baseUrl.isEmpty) return null;
    final sw = Stopwatch()..start();
    final probeDio = AppDio.create(source: 'pica_probe', enableErrorLog: false);
    try {
      probeDio.options
        ..connectTimeout = const Duration(seconds: 6)
        ..receiveTimeout = const Duration(seconds: 6)
        ..validateStatus = (code) => code != null && code < 500;
      final headers = PicaSigner.buildHeaders(
        pathWithQuery: 'keywords',
        method: 'GET',
        token: _settings.token,
        imageQuality: _settings.imageQuality,
      );
      await probeDio.get<dynamic>(
        '${baseUrl}keywords',
        options: Options(headers: headers),
      );
      sw.stop();
      return sw.elapsedMilliseconds;
    } catch (_) {
      return null;
    } finally {
      probeDio.close(force: true);
    }
  }

  PicaPagedResult<PicaComicSummary> _parseComicPage(Map<String, dynamic> raw) {
    final comicsMap = jsonMap(jsonMap(raw, 'data'), 'comics');
    final items = [
      for (final item in jsonList(comicsMap, 'docs').whereType<Map>())
        PicaComicSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
    return PicaPagedResult(
      items: items,
      page: jsonInt(comicsMap, 'page', fallback: 1),
      totalPages: jsonInt(comicsMap, 'pages', fallback: 1),
      total: jsonInt(comicsMap, 'total', fallback: items.length),
    );
  }

  static String _todayKey() {
    final now = DateTime.now();
    final m = now.month < 10 ? '0${now.month}' : '${now.month}';
    final d = now.day < 10 ? '0${now.day}' : '${now.day}';
    return '${now.year}-$m-$d';
  }
}
