import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../models/chapter.dart';
import '../../models/pica_models.dart';
import '../../models/pica_settings.dart';
import '../../utils/app_dio.dart';
import '../../utils/app_logger.dart';
import '../../utils/json_helpers.dart';
import '../../utils/pica_id.dart';
import 'pica_signer.dart';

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

/// 哔咔（PicACG）独立接口客户端。
///
/// 复用 Kira 统一的 [AppDio]（自动继承全局代理与超时配置），
/// 不耦合拷贝/热辣的 `ApiTransport`，支持双线路 + 自定义反代、4 档画质头、
/// 瞬断重试以及 401 静默续登。
class PicaApi {
  static final PicaApi _instance = PicaApi._();
  factory PicaApi() => _instance;
  PicaApi._();

  final PicaSettings _settings = PicaSettings();
  late final Dio _dio = _createDio();

  List<PicaCategory>? _cachedCategories;
  List<String>? _cachedHotKeywords;
  final Map<String, List<PicaEpisode>> _episodesCache = {};
  Future<String?>? _reloginFuture;

  static Dio _createDio() {
    final dio = AppDio.create(source: 'pica_api', enableErrorLog: false);
    dio.options
      ..connectTimeout = const Duration(seconds: 12)
      ..receiveTimeout = const Duration(seconds: 18)
      ..responseType = ResponseType.json
      ..validateStatus = (status) =>
          status == 200 || status == 400 || status == 401;
    return dio;
  }

  void clearCaches() {
    _cachedCategories = null;
    _cachedHotKeywords = null;
    _episodesCache.clear();
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? body,
    bool requireAuth = true,
    bool allowRelogin = true,
    String? baseUrlOverride,
  }) async {
    if (requireAuth && !_settings.isLoggedIn) {
      throw const PicaApiException('请先登录哔咔账号', isUnauthorized: true);
    }
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final queryStr = query == null || query.isEmpty
        ? ''
        : Uri(
            queryParameters: query.map((k, v) => MapEntry(k, v.toString())),
          ).query;
    final pathWithQuery = queryStr.isEmpty ? cleanPath : '$cleanPath?$queryStr';
    final baseUrl = baseUrlOverride ?? _settings.activeBaseUrl;
    final fullUrl = '$baseUrl$cleanPath';

    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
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
        final rawMap = resp.data is Map
            ? Map<String, dynamic>.from(resp.data as Map)
            : null;
        if (status == 200 && rawMap != null) {
          return rawMap;
        }
        if (status == 401) {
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
                baseUrlOverride: baseUrlOverride,
              );
            }
          }
          await _settings.clearSession(keepCredentials: true);
          throw const PicaApiException(
            '哔咔登录已失效，请重新登录',
            statusCode: 401,
            isUnauthorized: true,
          );
        }
        if (status == 400 && rawMap != null) {
          final msg = jsonString(rawMap, 'message');
          throw PicaApiException(
            msg.isEmpty ? '哔咔请求被拒绝 (400)' : msg,
            statusCode: 400,
          );
        }
        if (status >= 500 && status < 600 && attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 500 * (attempt + 1)),
          );
          continue;
        }
        throw PicaApiException('哔咔服务异常 (HTTP $status)', statusCode: status);
      } on PicaApiException {
        rethrow;
      } on DioException catch (e) {
        lastError = e;
        final retryable =
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.connectionError ||
            e.error is HandshakeException;
        if (retryable && attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 500 * (attempt + 1)),
          );
          continue;
        }
        final msg = switch (e.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.receiveTimeout ||
          DioExceptionType.sendTimeout => '连接哔咔服务器超时，可在网络设置切换线路或开启代理',
          DioExceptionType.connectionError => '无法连接哔咔服务器，请切换线路或检查代理',
          _ => e.message ?? e.toString(),
        };
        throw PicaApiException(msg);
      }
    }
    throw PicaApiException('请求哔咔失败: $lastError');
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
    final raw = await _request('POST', 'users/punch-in');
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
    PicaLeaderboardPeriod period,
  ) async {
    final raw = await _request(
      'GET',
      'comics/leaderboard',
      query: {'tt': period.apiValue, 'ct': 'VC'},
    );
    final docs = jsonList(jsonMap(raw, 'data'), 'comics');
    return [
      for (final item in docs.whereType<Map>())
        PicaComicSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<PicaComicSummary>> getRandomComics() async {
    final raw = await _request('GET', 'comics/random');
    final docs = jsonList(jsonMap(raw, 'data'), 'comics');
    return [
      for (final item in docs.whereType<Map>())
        PicaComicSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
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
      final rest = await Future.wait([
        for (var p = 2; p <= totalPages; p++)
          _request('GET', 'comics/$id/eps', query: {'page': p}),
      ]);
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
      final rest = await Future.wait([
        for (var p = 2; p <= totalPages; p++)
          _request(
            'GET',
            'comics/$comicId/order/$order/pages',
            query: {'page': p},
          ),
      ]);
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
  }) async {
    final comicId =
        PicaId.extractComicId(comicIdOrPathWord) ?? comicIdOrPathWord.trim();
    final eps = await getAllEpisodes(comicId, forceRefresh: forceRefresh);
    return [
      for (var i = 0; i < eps.length; i++)
        Chapter(
          uuid: PicaId.chapterUuid(comicId, eps[i].order),
          index: i,
          name: eps[i].title.isEmpty ? '第 ${eps[i].order} 话' : eps[i].title,
          ordered: eps[i].order,
          datetimeCreated: eps[i].updatedAt.isEmpty ? null : eps[i].updatedAt,
          prev: i > 0 ? PicaId.chapterUuid(comicId, eps[i - 1].order) : null,
          next: i + 1 < eps.length
              ? PicaId.chapterUuid(comicId, eps[i + 1].order)
              : null,
        ),
    ];
  }

  /// 切换收藏，返回切换后是否已收藏。
  Future<bool> toggleFavourite(String comicId) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request('POST', 'comics/$id/favourite');
    return jsonString(jsonMap(raw, 'data'), 'action') == 'favourite';
  }

  /// 切换点赞，返回切换后是否已点赞。
  Future<bool> toggleLike(String comicId) async {
    final id = PicaId.extractComicId(comicId) ?? comicId.trim();
    final raw = await _request('POST', 'comics/$id/like');
    return jsonString(jsonMap(raw, 'data'), 'action') == 'like';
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
    );
  }

  Future<void> postReply(String commentId, String content) async {
    await _request(
      'POST',
      'comments/$commentId',
      body: {'content': content.trim()},
    );
  }

  Future<bool> toggleCommentLike(String commentId) async {
    final raw = await _request('POST', 'comments/$commentId/like');
    return jsonString(jsonMap(raw, 'data'), 'action') == 'like';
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
