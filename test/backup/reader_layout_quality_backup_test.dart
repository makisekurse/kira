import 'package:flutter_test/flutter_test.dart';
import 'package:kira/backup/backup_codec.dart';
import 'package:kira/models/general_settings.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/secure_credential_store.dart';
import 'package:kira/utils/settings_backup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../account_storage_test_support.dart';
import 'backup_test_support.dart';

class _ReaderSettingsRuntime extends TestBackupRuntime {
  @override
  Future<void> reload(Set<BackupCategory> categories) async {
    await super.reload(categories);
    if (categories.contains(BackupCategory.settings)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      await GeneralSettings().initFromPrefs(prefs);
      await ReaderSettings().initFromPrefs(prefs);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final generalSettings = GeneralSettings();
  final settings = ReaderSettings();
  final codec = BackupCodec();
  late AccountPreferencesPlatform platform;
  late MemoryBackupJournal journal;
  late _ReaderSettingsRuntime runtime;
  late SettingsBackupService service;

  SettingsBackupService createService() => SettingsBackupService(
    journal: journal,
    runtime: runtime,
    logger: TestBackupLogger(),
  );

  setUp(() async {
    platform = AccountPreferencesPlatform()..install();
    SecureCredentialStore.resetInstance();
    generalSettings.resetPrefsCache();
    settings.resetPrefsCache();
    final prefs = await SharedPreferences.getInstance();
    await generalSettings.initFromPrefs(prefs);
    await settings.initFromPrefs(prefs);
    journal = MemoryBackupJournal();
    runtime = _ReaderSettingsRuntime();
    service = createService();
  });

  tearDown(() {
    generalSettings.resetPrefsCache();
    settings.resetPrefsCache();
    platform.dispose();
    SecureCredentialStore.resetInstance();
  });

  test(
    'page layout, viewer trigger, sharpness, discover list view, and Route C quality settings survive backup round-trip',
    () async {
      await generalSettings.setDiscoverListView(true);
      await settings.setPageLayout(ReaderPageLayout.doublePage);
      await settings.setFirstPageSingle(false);
      await settings.setDoubleTapImageViewer(true);
      await settings.setSharpness(0.45);
      await settings.setRestoreMode(ReaderRestoreMode.restore);
      await settings.setActiveRestoreLevel(ReaderRestoreLevel.vl);
      await settings.setRestoreMode(ReaderRestoreMode.soft);
      await settings.setActiveRestoreLevel(ReaderRestoreLevel.ul);
      await settings.setFastUpscaleMode(ReaderFastUpscaleMode.artcnnDn);
      await settings.setAiSrEnabled(true);
      await settings.setAiSrModelId('cugan_se_denoise2x_2x');
      await settings.setSrOnlyLowRes(false);
      await settings.setSrPrefetchNext(false);
      await settings.setSrCacheLimitMb(4096);
      await settings.setSrAutoQueueChapters(5);
      await settings.setSrBgChargingOnly(true);
      await settings.setSrBgPauseLowBattery(false);
      await settings.setSrPerformanceMode(SrPerformanceMode.ultra);
      await settings.setSrCacheFormat(SrCacheFormat.webp);
      await settings.setSrReuseAnyProfile(false);
      await settings.setSrProtectDownloadedCache(false);

      final document = (await service.capture()).select({
        BackupCategory.settings,
      });
      final encoded = await codec.encode(await codec.prepare(document));
      final parsed = await codec.decode(encoded.bytes);

      // Reset to defaults / clean storage, then restore from parsed backup.
      await generalSettings.setDiscoverListView(false);
      await settings.setPageLayout(ReaderPageLayout.single);
      await settings.setFirstPageSingle(true);
      await settings.setDoubleTapImageViewer(false);
      await settings.resetSharpness();
      await settings.setRestoreMode(ReaderRestoreMode.off);
      await settings.setRestoreLevel(ReaderRestoreLevel.s);
      await settings.setRestoreSoftLevel(ReaderRestoreLevel.s);
      await settings.setFastUpscaleMode(ReaderFastUpscaleMode.off);
      await settings.setAiSrEnabled(false);
      await settings.setAiSrModelId('');
      await settings.setSrOnlyLowRes(true);
      await settings.setSrPrefetchNext(true);
      await settings.setSrCacheLimitMb(512);
      await settings.setSrAutoQueueChapters(0);
      await settings.setSrBgChargingOnly(false);
      await settings.setSrBgPauseLowBattery(true);
      await settings.setSrPerformanceMode(SrPerformanceMode.balanced);
      await settings.setSrCacheFormat(SrCacheFormat.autoJpeg);
      await settings.setSrReuseAnyProfile(true);
      await settings.setSrProtectDownloadedCache(true);

      await service.restore(parsed, {BackupCategory.settings});

      expect(generalSettings.discoverListView, isTrue);
      expect(settings.pageLayout, ReaderPageLayout.doublePage);
      expect(settings.firstPageSingle, isFalse);
      expect(settings.doubleTapImageViewer, isTrue);
      expect(settings.sharpness, 0.45);
      expect(settings.sharpnessRestore, 0.45);
      expect(settings.restoreMode, ReaderRestoreMode.soft);
      expect(settings.restoreLastMode, ReaderRestoreMode.soft);
      expect(settings.restoreLevel, ReaderRestoreLevel.vl);
      expect(settings.restoreSoftLevel, ReaderRestoreLevel.ul);
      expect(settings.activeRestoreLevel, ReaderRestoreLevel.ul);
      expect(settings.fastUpscaleMode, ReaderFastUpscaleMode.artcnnDn);
      expect(settings.aiSrEnabled, isTrue);
      expect(settings.aiSrModelId, 'cugan_se_denoise2x_2x');
      expect(settings.srOnlyLowRes, isFalse);
      expect(settings.srPrefetchNext, isFalse);
      expect(settings.srCacheLimitMb, 4096);
      expect(settings.srAutoQueueChapters, 5);
      expect(settings.srBgChargingOnly, isTrue);
      expect(settings.srBgPauseLowBattery, isFalse);
      expect(settings.srPerformanceMode, SrPerformanceMode.ultra);
      expect(settings.srCacheFormat, SrCacheFormat.webp);
      expect(settings.srReuseAnyProfile, isFalse);
      expect(settings.srProtectDownloadedCache, isFalse);
    },
  );
}
