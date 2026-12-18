import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kira/utils/app_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('kira_kv_cache_test_');
    AppStorage.cache.setDirectoryOverrideForTest(tempDir);
  });

  tearDown(() async {
    AppStorage.cache.setDirectoryOverrideForTest(null);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'file-backed put/get/listEntries/remove do not bloat SharedPreferences',
    () async {
      final cache = AppStorage.cache;
      final prefs = await SharedPreferences.getInstance();

      await cache.put('home_v1', {
        'items': [1, 2, 3],
      }, ttl: const Duration(hours: 1));
      await cache.put('detail_a', {'title': 'Kira'});

      // 业务缓存落独立文件，不写入 SharedPreferences。
      expect(prefs.containsKey('cache_home_v1'), isFalse);
      expect(prefs.containsKey('cache_detail_a'), isFalse);
      expect(await cache.get('home_v1'), {
        'items': [1, 2, 3],
      });
      expect(await cache.get('detail_a'), {'title': 'Kira'});

      final entries = await cache.listEntries();
      expect(entries.map((e) => e.key).toSet(), {
        'cache_home_v1',
        'cache_detail_a',
      });
      expect(entries.every((e) => e.sizeBytes > 0), isTrue);

      await cache.remove('home_v1');
      expect(await cache.get('home_v1'), isNull);
      expect((await cache.listEntries()).map((e) => e.key), ['cache_detail_a']);

      await cache.removeByPrefix('detail_');
      expect(await cache.get('detail_a'), isNull);
      expect(await cache.listEntries(), isEmpty);
    },
  );

  test(
    'get() reads through legacy SharedPreferences and migrates to file',
    () async {
      final futureMs = DateTime.now()
          .add(const Duration(hours: 2))
          .millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'cache_legacy_key': jsonEncode({
          AppPersistentCache.dataKey: {'hello': 'world'},
          AppPersistentCache.expiresAtKey: futureMs,
        }),
      });

      final value = await AppStorage.cache.get('legacy_key');
      expect(value, {'hello': 'world'});

      // 等待后台单条迁移落盘并清出 SharedPreferences。
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('cache_legacy_key'), isFalse);
      final entries = await AppStorage.cache.listEntries();
      expect(entries.map((e) => e.key), contains('cache_legacy_key'));
      expect(await AppStorage.cache.get('legacy_key'), {'hello': 'world'});
    },
  );

  test(
    'clearExpired drains legacy prefs keys into files and drops expired ones',
    () async {
      final futureMs = DateTime.now()
          .add(const Duration(hours: 2))
          .millisecondsSinceEpoch;
      final pastMs = DateTime.now()
          .subtract(const Duration(minutes: 5))
          .millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        'user_pref': 'keep_me',
        'cache_legacy_fresh': jsonEncode({
          AppPersistentCache.dataKey: {'v': 'fresh'},
          AppPersistentCache.expiresAtKey: futureMs,
        }),
        'cache_legacy_stale': jsonEncode({
          AppPersistentCache.dataKey: {'v': 'stale'},
          AppPersistentCache.expiresAtKey: pastMs,
        }),
      });

      await AppStorage.cache.put('file_stale', {
        'v': 1,
      }, ttl: const Duration(milliseconds: 1));
      await AppStorage.cache.put('file_fresh', {
        'v': 2,
      }, ttl: const Duration(hours: 1));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final removed = await AppStorage.cache.clearExpired();
      expect(removed, 2); // file_stale + cache_legacy_stale

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('user_pref'), 'keep_me');
      expect(prefs.containsKey('cache_legacy_fresh'), isFalse);
      expect(prefs.containsKey('cache_legacy_stale'), isFalse);

      expect(await AppStorage.cache.get('legacy_fresh'), {'v': 'fresh'});
      expect(await AppStorage.cache.get('legacy_stale'), isNull);
      expect(await AppStorage.cache.get('file_fresh'), {'v': 2});
      expect(await AppStorage.cache.get('file_stale'), isNull);
    },
  );

  test(
    'clearExpired enforces LRU cap on comic_detail_* cache entries',
    () async {
      final cache = AppStorage.cache;
      for (var i = 0; i < 125; i++) {
        await cache.put('comic_detail_c$i', {'id': i});
      }
      expect((await cache.listEntries()).length, 125);

      final removed = await cache.clearExpired();
      expect(removed, 5);
      expect((await cache.listEntries()).length, 120);
    },
  );
}
