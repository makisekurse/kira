import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/api/pica/pica_api.dart';
import 'package:kira/api/pica/pica_signer.dart';
import 'package:kira/backup/backup_category.dart';
import 'package:kira/models/general_settings.dart';
import 'package:kira/models/pica_models.dart';
import 'package:kira/models/pica_settings.dart';
import 'package:kira/models/secure_credential_store.dart';
import 'package:kira/utils/comic_content_filter.dart';
import 'package:kira/utils/pica_id.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

class _FakePicaAdapter implements HttpClientAdapter {
  _FakePicaAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Map<String, dynamic> data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GeneralSettings general;
  late PicaSettings pica;

  setUp(() async {
    setupSecureCredentialStoreForTest();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    general = GeneralSettings()..resetPrefsCache();
    await general.initFromPrefs(prefs);
    pica = PicaSettings()..resetPrefsCache();
    await pica.initFromPrefs(prefs);
    PicaApi()
      ..clearCaches()
      ..configureForTest();
  });

  tearDown(() {
    PicaApi()
      ..clearCaches()
      ..configureForTest();
    teardownSecureCredentialStoreForTest();
  });

  group('PicaId 命名空间与标题清洗', () {
    test('comicPathWord 与 chapterUuid 编解码往返一致', () {
      const id = '5822a6e3ad7ede654696e482';
      final pw = PicaId.comicPathWord(id);
      expect(pw, 'pica:$id');
      expect(PicaId.isPica(pw), isTrue);
      expect(PicaId.isPica('normal_comic'), isFalse);
      expect(PicaId.extractComicId(pw), id);

      final epUuid = PicaId.chapterUuid(id, 12);
      expect(epUuid, 'pica:$id:ep:12');
      final parsed = PicaId.parseChapterUuid(epUuid);
      expect(parsed, isNotNull);
      expect(parsed!.comicId, id);
      expect(parsed.order, 12);
      expect(PicaId.extractComicId(epUuid), id);
    });

    test('parseThemePathWord 区分哔咔分区与标签', () {
      final cat = PicaId.parseThemePathWord(
        PicaId.categoryThemePathWord('耽美花園'),
      );
      expect(cat, isNotNull);
      expect(cat!.isCategory, isTrue);
      expect(cat.label, '耽美花園');

      final tag = PicaId.parseThemePathWord(PicaId.tagThemePathWord('纯爱'));
      expect(tag, isNotNull);
      expect(tag!.isCategory, isFalse);
      expect(tag.label, '纯爱');

      expect(PicaId.parseThemePathWord('danmei'), isNull);
    });

    test('cleanTitleForSearch 去除展会/汉化组前后缀并在过短时保底原名', () {
      expect(
        PicaId.cleanTitleForSearch('[C104] [某汉化组] 某部同人本 (完整版) [无修正]'),
        '某部同人本',
      );
      expect(PicaId.cleanTitleForSearch('（同人誌）【漢化】测试作品名'), '测试作品名');
      expect(PicaId.cleanTitleForSearch('[仅括号]'), '[仅括号]');
      expect(PicaId.cleanTitleForSearch('A'), 'A');
    });
  });

  group('PicaSigner 与图片地址解析', () {
    test('HMAC-SHA256 签名稳定且对前导斜杠与方法大小写规范化', () {
      final sig1 = PicaSigner.sign(
        pathWithQuery: 'comics?page=1&s=dd',
        timestamp: '1700000000',
        method: 'get',
      );
      final sig2 = PicaSigner.sign(
        pathWithQuery: '/comics?page=1&s=dd',
        timestamp: '1700000000',
        method: 'GET',
      );
      expect(sig1, sig2);
      expect(sig1.length, 64);

      final headers = PicaSigner.buildHeaders(
        pathWithQuery: 'categories',
        method: 'GET',
        token: 'tok-123',
        imageQuality: PicaImageQuality.high,
        timestampSeconds: 1700000000,
      );
      expect(headers['authorization'], 'tok-123');
      expect(headers['image-quality'], 'high');
      expect(headers['signature'], isNotEmpty);
    });

    test('PicaImageRef 根据线路自动重写 picacomic -> go2778 并规范 /static/', () {
      const ref = PicaImageRef(
        fileServer: 'https://storage1.picacomic.com',
        path: 'tobeimg/abc.jpg',
      );
      expect(
        ref.resolveUrl(PicaApiRoute.picacomic),
        'https://storage1.picacomic.com/static/tobeimg/abc.jpg',
      );
      expect(
        ref.resolveUrl(PicaApiRoute.go2778),
        'https://storage1.go2778.com/static/tobeimg/abc.jpg',
      );

      const staticRef = PicaImageRef(
        fileServer: 'https://storage-b.picacomic.com/static/',
        path: '/foo/bar.png',
      );
      expect(
        staticRef.resolveUrl(PicaApiRoute.picacomic),
        'https://storage-b.picacomic.com/static/foo/bar.png',
      );
    });

    test('PicaComicSummary.toKiraComic 对重复分类与标签按大小写无关去重', () {
      const summary = PicaComicSummary(
        id: 'dup-1',
        title: '雪山素女',
        categories: ['SM', '強暴', 'SM'],
        tags: ['sm', '強暴', '古風'],
        thumb: PicaImageRef(fileServer: 'https://s.example.com', path: '1.jpg'),
      );
      final comic = summary.toKiraComic(PicaApiRoute.picacomic);
      expect(comic.themes.map((t) => t.name).toList(), ['SM', '強暴', '古風']);
      expect(comic.themes.first.pathWord, PicaId.categoryThemePathWord('SM'));
      expect(comic.themes.last.pathWord, PicaId.tagThemePathWord('古風'));
    });
  });

  group('PicaApi 502 重试、双线路容灾、缓存与分页限流', () {
    Dio buildDio(_FakePicaAdapter adapter) {
      final dio = Dio(
        BaseOptions(validateStatus: (status) => status != null && status < 600),
      );
      dio.httpClientAdapter = adapter;
      return dio;
    }

    test('502 瞬时失败自动退避重试并在主线路全部失败时自动容灾切至备用官方线路', () async {
      await pica.setApiRoute(PicaApiRoute.go2778);
      await pica.saveSession(email: 'a@b.c', password: 'pw', token: 'tok');

      final requestedHosts = <String>[];
      final dio = buildDio(
        _FakePicaAdapter((options) async {
          requestedHosts.add(options.uri.host);
          if (options.uri.host == 'picaapi.go2778.com') {
            return _jsonBody({'error': 'bad gateway'}, statusCode: 502);
          }
          return _jsonBody({
            'code': 200,
            'data': {
              'comics': [
                {
                  '_id': 'rank-1',
                  'title': '容灾成功作品',
                  'thumb': {
                    'fileServer': 'https://img.picacomic.com',
                    'path': 'a.jpg',
                  },
                },
              ],
            },
          });
        }),
      );
      PicaApi().configureForTest(dio: dio, retryDelays: const [Duration.zero]);

      final list = await PicaApi().getLeaderboard(PicaLeaderboardPeriod.h24);
      expect(list.map((e) => e.title), ['容灾成功作品']);
      // 主线路 1 次首次 + 3 次重试 = 4 次，随后切至官方备用线路成功。
      expect(requestedHosts.where((h) => h == 'picaapi.go2778.com').length, 4);
      expect(
        requestedHosts.where((h) => h == 'picaapi.picacomic.com').length,
        1,
      );

      // 再次调用直接命中内存缓存，不发网络请求。
      final countBeforeCache = requestedHosts.length;
      final cached = await PicaApi().getLeaderboard(PicaLeaderboardPeriod.h24);
      expect(cached.length, 1);
      expect(requestedHosts.length, countBeforeCache);
    });

    test('双线路均返回 502 时收敛为友好中文提示，不透出原始 Dio 英文文案', () async {
      await pica.setApiRoute(PicaApiRoute.go2778);
      await pica.saveSession(email: 'a@b.c', password: 'pw', token: 'tok');

      final dio = buildDio(
        _FakePicaAdapter((_) async {
          return _jsonBody({'message': 'bad gateway'}, statusCode: 502);
        }),
      );
      PicaApi().configureForTest(dio: dio, retryDelays: const [Duration.zero]);

      await expectLater(
        () => PicaApi().getRandomComics(forceRefresh: true),
        throwsA(
          isA<PicaApiException>()
              .having((e) => e.statusCode, 'statusCode', 502)
              .having((e) => e.message, 'message', contains('502'))
              .having(
                (e) => e.message,
                'message',
                isNot(contains('validateStatus')),
              ),
        ),
      );
    });

    test('多页章节分页请求受批量并发度上限约束，且单话可补填总页数', () async {
      await pica.saveSession(email: 'a@b.c', password: 'pw', token: 'tok');

      var inFlight = 0;
      var maxInFlight = 0;
      final dio = buildDio(
        _FakePicaAdapter((options) async {
          inFlight++;
          if (inFlight > maxInFlight) maxInFlight = inFlight;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          inFlight--;
          final page = int.parse(options.queryParameters['page'].toString());
          if (options.path.contains('single-comic')) {
            return _jsonBody({
              'code': 200,
              'data': {
                'eps': {
                  'pages': 1,
                  'docs': [
                    {'_id': 'ep1', 'title': '全一话', 'order': 1},
                  ],
                },
              },
            });
          }
          return _jsonBody({
            'code': 200,
            'data': {
              'eps': {
                'pages': 7,
                'docs': [
                  {'_id': 'ep-$page', 'title': '第$page话', 'order': page},
                ],
              },
            },
          });
        }),
      );
      PicaApi().configureForTest(dio: dio, retryDelays: const [Duration.zero]);

      final eps = await PicaApi().getAllEpisodes('multi-comic');
      expect(eps.length, 7);
      expect(maxInFlight, lessThanOrEqualTo(3));

      final singleChapters = await PicaApi().getKiraChapters(
        'single-comic',
        singleEpisodePagesCount: 480,
      );
      expect(singleChapters.length, 1);
      expect(singleChapters.first.size, 480);
    });

    test('收藏/点赞/发评论等非幂等写操作绝不自动重试或容灾重发，并发送 {} 载荷与严格校验 action', () async {
      await pica.setApiRoute(PicaApiRoute.go2778);
      await pica.saveSession(email: 'a@b.c', password: 'pw', token: 'tok');

      // 1. 同一秒内连续构造请求头会生成独立随机 nonce，避免代理重放/缓存命中。
      final h1 = PicaSigner.buildHeaders(
        pathWithQuery: 'comics/c1/favourite',
        method: 'POST',
        token: 'tok',
        imageQuality: PicaImageQuality.original,
        timestampSeconds: 1700000000,
      );
      final h2 = PicaSigner.buildHeaders(
        pathWithQuery: 'comics/c1/favourite',
        method: 'POST',
        token: 'tok',
        imageQuality: PicaImageQuality.original,
        timestampSeconds: 1700000000,
      );
      expect(h1['nonce']!.length, 32);
      expect(h2['nonce']!.length, 32);
      expect(h1['nonce'], isNot(h2['nonce']));
      expect(h1['signature'], isNot(h2['signature']));

      // 2. toggleFavourite 遇到 502 仅发 1 次，绝不重试或切到备用线路导致二次翻转。
      var favouriteAttempts = 0;
      Object? capturedBody;
      final failDio = buildDio(
        _FakePicaAdapter((options) async {
          favouriteAttempts++;
          capturedBody = options.data;
          return _jsonBody({'error': 'bad gateway'}, statusCode: 502);
        }),
      );
      PicaApi().configureForTest(
        dio: failDio,
        retryDelays: const [Duration.zero],
      );

      await expectLater(
        () => PicaApi().toggleFavourite('pica:comic-502'),
        throwsA(
          isA<PicaApiException>().having((e) => e.statusCode, 'code', 502),
        ),
      );
      expect(favouriteAttempts, 1);
      expect(capturedBody, isA<Map>());

      // 3. 连续收藏 -> 取消收藏 -> 再次收藏都能准确解析，且支持纯文本 JSON 响应与拦截异常 action。
      var serverFav = false;
      var callCount = 0;
      final toggleDio = buildDio(
        _FakePicaAdapter((options) async {
          callCount++;
          if (callCount == 4) {
            return _jsonBody({
              'code': 200,
              'data': {'action': ''},
            });
          }
          serverFav = !serverFav;
          final payload = jsonEncode({
            'code': 200,
            'message': 'success',
            'data': {'action': serverFav ? 'favourite' : 'un_favourite'},
          });
          // 第 2 次模拟代理返回 text/plain 包裹的 JSON 字符串，验证仍可正确解码。
          return ResponseBody.fromString(
            payload,
            200,
            headers: {
              Headers.contentTypeHeader: [
                callCount == 2 ? 'text/plain' : Headers.jsonContentType,
              ],
            },
          );
        }),
      );
      PicaApi().configureForTest(
        dio: toggleDio,
        retryDelays: const [Duration.zero],
      );

      expect(await PicaApi().toggleFavourite('pica:comic-1'), isTrue);
      expect(await PicaApi().toggleFavourite('pica:comic-1'), isFalse);
      expect(await PicaApi().toggleFavourite('pica:comic-1'), isTrue);
      await expectLater(
        () => PicaApi().toggleFavourite('pica:comic-1'),
        throwsA(isA<PicaApiException>()),
      );

      // 4. 含空格分类名（如 Love Live）的签名路径与 Dio 实际发送 URL 完全一致。
      RequestOptions? capturedQueryReq;
      final queryDio = buildDio(
        _FakePicaAdapter((options) async {
          capturedQueryReq = options;
          return _jsonBody({
            'code': 200,
            'data': {
              'comics': {'page': 1, 'pages': 1, 'total': 0, 'docs': []},
            },
          });
        }),
      );
      PicaApi().configureForTest(
        dio: queryDio,
        retryDelays: const [Duration.zero],
      );
      await PicaApi().getComics(category: 'Love Live');
      expect(capturedQueryReq, isNotNull);
      final expectedPathWithQuery = 'comics?${capturedQueryReq!.uri.query}';
      final expectedSig = PicaSigner.sign(
        pathWithQuery: expectedPathWithQuery,
        timestamp: capturedQueryReq!.headers['time'].toString(),
        method: 'GET',
        requestNonce: capturedQueryReq!.headers['nonce'].toString(),
      );
      expect(capturedQueryReq!.headers['signature'], expectedSig);
    });
  });

  group('PicaSettings 持久化、凭据隔离与备份白名单', () {
    test('偏好持久化和 BackupSchema 分类正确，且账号凭据不落入普通 prefs', () async {
      await pica.setApiRoute(PicaApiRoute.picacomic);
      await pica.setCustomApiHost('proxy.example.com');
      await pica.setImageQuality(PicaImageQuality.medium);
      await pica.setHideEntry(true);
      await pica.toggleBlockedCategory('耽美花園');
      await pica.toggleHiddenCategory('重口地帶');
      await pica.toggleBlockedTag('NTR');
      await pica.saveSession(
        email: 'user@example.com',
        password: 'secret-password',
        token: 'jwt-token',
      );

      final prefs = await SharedPreferences.getInstance();
      // 凭据走 SecureCredentialStore，不得在 BackupSchema 中登记。
      expect(BackupSchema.categoryOf('pica_account_v1'), isNull);
      expect(
        await SecureCredentialStore().readPicaAccount(),
        contains('jwt-token'),
      );
      expect(
        BackupSchema.categoryOf(PicaSettings.keyApiRoute),
        BackupCategory.settings,
      );
      expect(
        BackupSchema.categoryOf(PicaSettings.keyBlockedCategories),
        BackupCategory.settings,
      );
      expect(
        BackupSchema.categoryOf(PicaSettings.keyBlockedTags),
        BackupCategory.settings,
      );

      // 重新初始化读取全部偏好与会话。
      final reloaded = PicaSettings()..resetPrefsCache();
      await reloaded.initFromPrefs(prefs);
      expect(reloaded.apiRoute, PicaApiRoute.picacomic);
      expect(reloaded.customApiHost, 'https://proxy.example.com/');
      expect(reloaded.imageQuality, PicaImageQuality.medium);
      expect(reloaded.hideEntry, isTrue);
      expect(reloaded.isCategoryBlocked('耽美花园'), isTrue);
      expect(reloaded.isCategoryHidden('重口地帶'), isTrue);
      expect(reloaded.isTagBlocked('ntr'), isTrue);
      expect(reloaded.isLoggedIn, isTrue);
      expect(reloaded.email, 'user@example.com');
    });
  });

  group('ComicContentFilter 统一哔咔与跨源过滤', () {
    const thumb = PicaImageRef(
      fileServer: 'https://storage1.picacomic.com',
      path: 'a.jpg',
    );

    test('支持哔咔分区黑名单、标签屏蔽、跨源关键词及显式分类豁免', () async {
      await pica.toggleBlockedCategory('耽美花園');
      await pica.toggleBlockedTag('绿帽');
      await general.addComicBlockedKeyword('ntr');

      const c1 = PicaComicSummary(
        id: '1',
        title: '普通纯爱本',
        categories: ['純愛', '耽美花園'],
        thumb: thumb,
      );
      const c2 = PicaComicSummary(
        id: '2',
        title: '测试作品二',
        categories: ['短篇'],
        tags: ['綠帽'],
        thumb: thumb,
      );
      const c3 = PicaComicSummary(
        id: '3',
        title: '[汉化] NTR 剧情本',
        categories: ['長篇'],
        thumb: thumb,
      );
      const c4 = PicaComicSummary(
        id: '4',
        title: 'Blue Lock 热血番外',
        categories: ['全彩'],
        thumb: thumb,
      );

      final result = ComicContentFilter.filterPicaComics(
        [c1, c2, c3, c4],
        settings: general,
        picaSettings: pica,
      );
      expect(result.hiddenCount, 3);
      expect(result.visible.map((e) => e.id), ['4']);

      // 用户显式点进「耽美花园」分区时，该分区临时豁免。
      final exemptResult = ComicContentFilter.filterPicaComics(
        [c1, c2],
        settings: general,
        picaSettings: pica,
        exemptCategories: const {'耽美花园'},
      );
      expect(exemptResult.hiddenCount, 1);
      expect(exemptResult.visible.map((e) => e.id), ['1']);

      // 转换后的 Kira Comic 也走统一过滤并输出可读屏蔽原因。
      final kiraComic = c1.toKiraComic(PicaApiRoute.picacomic);
      final match = ComicContentFilter.matchComic(
        kiraComic,
        settings: general,
        picaSettings: pica,
      );
      expect(match, isNotNull);
      expect(match!.describeReasons(), contains('耽美花園'));
      expect(
        ComicContentFilter.isThemeInBlocklist(
          PicaId.categoryThemePathWord('耽美花園'),
          picaSettings: pica,
        ),
        isTrue,
      );
    });
  });
}
