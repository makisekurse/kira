import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/favorite_image.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/favorite_images/favorite_image_gallery_viewer.dart';
import 'package:kira/utils/favorite_image_store.dart';
import 'package:kira/utils/volume_key_channel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Future<void> _sendVolumeEvent(
  WidgetTester tester,
  String method, [
  Object? arguments,
]) async {
  const codec = StandardMethodCodec();
  final encoded = codec.encodeMethodCall(MethodCall(method, arguments));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'io.github.caolib.kira/volume',
    encoded,
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tempDir;
  late List<String> nativeCalls;

  setUp(() async {
    VolumeKeyChannel.instance.debugReset();
    SharedPreferences.setMockInitialValues({});
    setupSecureCredentialStoreForTest();
    UserManager().reader.resetPrefsCache();
    await UserManager().reader.initFromPrefs(
      await SharedPreferences.getInstance(),
    );
    await UserManager().reader.setVolumeKey(true);
    await UserManager().reader.setInstantPageTurn(false);

    tempDir = await Directory.systemTemp.createTemp('kira_fav_vol_test_');
    nativeCalls = <String>[];
    messenger.setMockMethodCallHandler(VolumeKeyChannel.channel, (call) async {
      nativeCalls.add(call.method);
      return null;
    });
  });

  tearDown(() async {
    VolumeKeyChannel.instance.debugReset();
    messenger.setMockMethodCallHandler(VolumeKeyChannel.channel, null);
    teardownSecureCredentialStoreForTest();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('VolumeKeyChannel 租约栈', () {
    testWidgets('叠栈后仅栈顶接收事件，子路由退出后无缝恢复下层拦截', (tester) async {
      final galleryEvents = <String>[];
      final readerEvents = <String>[];

      final galleryLease = VolumeKeyChannel.instance.acquire(
        onMethodCall: (call) async => galleryEvents.add(call.method),
        source: 'test.gallery',
        enabled: true,
      );
      await tester.pump();
      expect(nativeCalls, ['enable']);

      // 模拟画廊跳入滚动模式阅读页（栈顶默认禁用拦截）
      final readerLease = VolumeKeyChannel.instance.acquire(
        onMethodCall: (call) async => readerEvents.add(call.method),
        source: 'test.reader',
      );
      await tester.pump();
      expect(nativeCalls, ['enable', 'disable']);

      // 阅读页切到翻页模式启用拦截，按键仅派发到阅读页
      readerLease.setEnabled(true);
      await tester.pump();
      expect(nativeCalls, ['enable', 'disable', 'enable']);

      await _sendVolumeEvent(tester, 'volumeDown', {'repeat': false});
      expect(readerEvents, ['volumeDown']);
      expect(galleryEvents, isEmpty);

      // 阅读页退出：不触发误禁用，画廊立即恢复接收音量键事件
      readerLease.dispose();
      await tester.pump();
      expect(nativeCalls, ['enable', 'disable', 'enable']);

      await _sendVolumeEvent(tester, 'volumeUp', {'repeat': false});
      expect(galleryEvents, ['volumeUp']);

      // 画廊退出：栈空，原生禁用拦截
      galleryLease.dispose();
      await tester.pump();
      expect(nativeCalls, ['enable', 'disable', 'enable', 'disable']);
    });

    testWidgets('非 Android 平台不向原生发送音量键通道调用', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final lease = VolumeKeyChannel.instance.acquire(
        onMethodCall: (_) async {},
        source: 'test.ios',
        enabled: true,
      );
      await tester.pump();
      lease.dispose();
      await tester.pump();

      expect(nativeCalls, isEmpty);
    });
  });

  group('FavoriteImageGalleryViewer 音量键翻页', () {
    Future<(FavoriteImageStore, List<FavoriteImage>)> seedImages(
      WidgetTester tester,
      int count,
    ) async {
      final store = FavoriteImageStore.forTesting(rootDirectory: tempDir);
      final images = <FavoriteImage>[];
      await tester.runAsync(() async {
        await store.ensureLoaded();
        for (var i = 0; i < count; i++) {
          images.add(
            await store.addImage(
              bytes: _tinyPng,
              context: FavoriteImageContext(
                sourceKind: FavoriteImageSourceKind.comic,
                workPathWord: 'demo',
                workName: '测试漫画',
                chapterOrVolumeId: 'c1',
                chapterOrVolumeName: '第 1 话',
                pageNumber: i + 1,
              ),
            ),
          );
        }
      });
      return (store, images);
    }

    testWidgets('支持短按平滑翻页、边界钳制、长按连发直跳与退出释放', (tester) async {
      final (store, images) = await seedImages(tester, 4);

      await tester.pumpWidget(
        wrapWithApp(
          FavoriteImageGalleryViewer(
            store: store,
            initialImageIds: images.map((e) => e.id).toList(),
            initialIndex: 0,
          ),
          wrapInScaffold: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(nativeCalls, ['enable']);
      expect(find.text('1 / 4'), findsOneWidget);

      // 首页按音量+不越界
      await _sendVolumeEvent(tester, 'volumeUp', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('1 / 4'), findsOneWidget);

      // 短按音量-平滑翻到第 2 张
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);

      // 短按音量+翻回第 1 张
      await _sendVolumeEvent(tester, 'volumeUp', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('1 / 4'), findsOneWidget);

      // 长按连发：同帧两条 repeat 合并为 1 页直跳，下一帧继续推进到第 3 张
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 1,
      });
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 2,
      });
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('2 / 4'), findsOneWidget);

      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 3,
      });
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('3 / 4'), findsOneWidget);

      // 再前进到末页后按音量-不越界
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 4,
      });
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('4 / 4'), findsOneWidget);

      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': true,
        'repeatCount': 5,
      });
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('4 / 4'), findsOneWidget);

      await _sendVolumeEvent(tester, 'volumeKeyUp');
      await tester.pump();

      // 卸载页面后释放原生拦截
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(nativeCalls, ['enable', 'disable']);
    });

    testWidgets('放大浏览时仍可通过音量键翻页并自动复位缩放锁', (tester) async {
      final (store, images) = await seedImages(tester, 3);

      await tester.pumpWidget(
        wrapWithApp(
          FavoriteImageGalleryViewer(
            store: store,
            initialImageIds: images.map((e) => e.id).toList(),
            initialIndex: 0,
          ),
          wrapInScaffold: false,
        ),
      );
      await tester.pumpAndSettle();

      // 双击放大当前图片，确认 PageView 进入缩放锁定态
      final center = tester.getCenter(find.byType(PageView));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(
        tester.widget<PageView>(find.byType(PageView)).physics,
        isA<NeverScrollableScrollPhysics>(),
      );

      // 按音量-仍可翻到下一页，并恢复横向滑动
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(tester.widget<PageView>(find.byType(PageView)).physics, isNull);
    });

    testWidgets('弹出详情抽屉时自动暂停音量键拦截，关闭抽屉后立即恢复', (tester) async {
      final (store, images) = await seedImages(tester, 3);

      await tester.pumpWidget(
        wrapWithApp(
          FavoriteImageGalleryViewer(
            store: store,
            initialImageIds: images.map((e) => e.id).toList(),
            initialIndex: 0,
          ),
          wrapInScaffold: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(nativeCalls, ['enable']);

      // 打开图片详情底部弹窗：画廊不再是顶层路由，自动关闭原生拦截并忽略按键
      await tester.tap(find.byIcon(Icons.info_outline));
      await tester.pumpAndSettle();
      expect(nativeCalls, ['enable', 'disable']);

      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);

      // 关闭底部弹窗后恢复原生拦截，音量键重新生效
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      expect(nativeCalls, ['enable', 'disable', 'enable']);

      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
    });

    testWidgets('遵循音量键翻页全局设置开关并支持动态切换', (tester) async {
      final (store, images) = await seedImages(tester, 2);
      await UserManager().reader.setVolumeKey(false);

      await tester.pumpWidget(
        wrapWithApp(
          FavoriteImageGalleryViewer(
            store: store,
            initialImageIds: images.map((e) => e.id).toList(),
            initialIndex: 0,
          ),
          wrapInScaffold: false,
        ),
      );
      await tester.pumpAndSettle();

      // 关闭状态下不启用原生拦截且不响应按键
      expect(nativeCalls, isEmpty);
      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);

      // 动态打开后立即生效
      await UserManager().reader.setVolumeKey(true);
      await tester.pump();
      expect(nativeCalls, ['enable']);

      await _sendVolumeEvent(tester, 'volumeDown', {
        'repeat': false,
        'repeatCount': 0,
      });
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
    });
  });
}
