import 'package:flutter_test/flutter_test.dart';
import 'package:kira/backup/backup_codec.dart';
import 'package:kira/models/general_settings.dart';
import 'package:kira/models/secure_credential_store.dart';
import 'package:kira/utils/settings_backup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../account_storage_test_support.dart';
import '../backup/backup_test_support.dart';

class _GeneralSettingsRuntime extends TestBackupRuntime {
  @override
  Future<void> reload(Set<BackupCategory> categories) async {
    await super.reload(categories);
    if (categories.contains(BackupCategory.settings)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await GeneralSettings().initFromPrefs(prefs);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GeneralSettings settings;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    settings = GeneralSettings()..resetPrefsCache();
  });

  test('剪贴板分享链接自动识别默认关闭', () async {
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    expect(settings.autoCheckClipboardSharedLinks, isFalse);
  });

  test('开关持久化，重载保留选择且每次修改只通知一次', () async {
    final prefs = await SharedPreferences.getInstance();
    await settings.initFromPrefs(prefs);
    var notifications = 0;
    void onChanged() => notifications++;
    settings.addListener(onChanged);
    addTearDown(() => settings.removeListener(onChanged));

    await settings.setAutoCheckClipboardSharedLinks(true);
    expect(settings.autoCheckClipboardSharedLinks, isTrue);
    expect(prefs.getBool('auto_check_clipboard_shared_links'), isTrue);
    expect(notifications, 1);

    settings.resetPrefsCache();
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    expect(settings.autoCheckClipboardSharedLinks, isTrue);
    await settings.setAutoCheckClipboardSharedLinks(true);
    expect(notifications, 1);

    await settings.setAutoCheckClipboardSharedLinks(false);
    expect(prefs.getBool('auto_check_clipboard_shared_links'), isFalse);
    expect(notifications, 2);
    settings.resetPrefsCache();
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    expect(settings.autoCheckClipboardSharedLinks, isFalse);
  });

  test('未设置时恢复默认值并重新绑定持久化后端', () async {
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    await settings.setAutoCheckClipboardSharedLinks(true);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await settings.initFromPrefs(prefs);
    expect(settings.autoCheckClipboardSharedLinks, isFalse);
    await settings.setAutoCheckClipboardSharedLinks(true);
    expect(prefs.getBool('auto_check_clipboard_shared_links'), isTrue);
  });

  test('剪贴板开关按布尔型普通设置纳入备份', () {
    const key = 'auto_check_clipboard_shared_links';
    expect(BackupSchema.categoryOf(key), BackupCategory.settings);
    expect(BackupSchema.typeOf(key), 'bool');
  });

  test('漫画屏蔽开关与规则持久化、去重归一化、清空及备份类型一致', () async {
    final prefs = await SharedPreferences.getInstance();
    await settings.initFromPrefs(prefs);
    expect(settings.comicFilterEnabled, isTrue);
    expect(settings.comicBlockedThemes, isEmpty);
    expect(settings.comicBlockedKeywords, isEmpty);

    await settings.addComicBlockedTheme(' DanMei ');
    await settings.addComicBlockedTheme('danmei'); // 重复忽略
    await settings.addComicBlockedKeyword('BL');
    await settings.addComicBlockedKeyword('bl'); // 归一化重复忽略
    await settings.setComicFilterEnabled(false);

    expect(settings.comicBlockedThemes, ['danmei']);
    expect(settings.comicBlockedKeywords, ['BL']);
    expect(settings.comicFilterEnabled, isFalse);

    // 模拟重启重新加载
    settings.resetPrefsCache();
    await settings.initFromPrefs(await SharedPreferences.getInstance());
    expect(settings.comicFilterEnabled, isFalse);
    expect(settings.comicBlockedThemes, ['danmei']);
    expect(settings.comicBlockedKeywords, ['BL']);

    await settings.clearComicFilterRules();
    expect(settings.hasComicFilterRules, isFalse);

    expect(
      BackupSchema.categoryOf(GeneralSettings.keyComicFilterEnabled),
      BackupCategory.settings,
    );
    expect(BackupSchema.typeOf(GeneralSettings.keyComicFilterEnabled), 'bool');
    expect(
      BackupSchema.categoryOf(GeneralSettings.keyComicBlockedThemes),
      BackupCategory.settings,
    );
    expect(
      BackupSchema.typeOf(GeneralSettings.keyComicBlockedThemes),
      'string_list',
    );
    expect(
      BackupSchema.categoryOf(GeneralSettings.keyComicBlockedKeywords),
      BackupCategory.settings,
    );
    expect(
      BackupSchema.typeOf(GeneralSettings.keyComicBlockedKeywords),
      'string_list',
    );
  });

  test('漫画屏蔽偏好通过真实 store setter 备份导出→解析→恢复→重载完整往返', () async {
    final platform = AccountPreferencesPlatform()..install();
    SecureCredentialStore.resetInstance();
    addTearDown(() {
      settings.resetPrefsCache();
      platform.dispose();
      SecureCredentialStore.resetInstance();
    });

    settings.resetPrefsCache();
    await settings.initFromPrefs(await SharedPreferences.getInstance());

    // 写入非默认值
    await settings.setComicFilterEnabled(false);
    await settings.setComicBlockedThemes(['danmei', 'baihe']);
    await settings.setComicBlockedKeywords(['BL', 'ABO']);

    final codec = BackupCodec();
    final service = SettingsBackupService(
      journal: MemoryBackupJournal(),
      runtime: _GeneralSettingsRuntime(),
      logger: TestBackupLogger(),
    );
    final exported = (await service.capture()).select({
      BackupCategory.settings,
    });
    final encoded = await codec.encode(await codec.prepare(exported));
    final decoded = await codec.decode(encoded.bytes);

    // 恢复前改回默认/清空状态
    await settings.setComicFilterEnabled(true);
    await settings.clearComicFilterRules();
    expect(settings.comicFilterEnabled, isTrue);
    expect(settings.comicBlockedThemes, isEmpty);
    expect(settings.comicBlockedKeywords, isEmpty);

    // 执行真实恢复并验证重载结果
    await service.restore(decoded, {BackupCategory.settings});
    expect(settings.comicFilterEnabled, isFalse);
    expect(settings.comicBlockedThemes, ['danmei', 'baihe']);
    expect(settings.comicBlockedKeywords, ['BL', 'ABO']);
  });
}
