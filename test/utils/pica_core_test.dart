import 'package:flutter_test/flutter_test.dart';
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
  });

  tearDown(() {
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
