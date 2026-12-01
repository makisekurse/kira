import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/reader_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(setupSecureCredentialStoreForTest);
  tearDown(teardownSecureCredentialStoreForTest);

  testWidgets('开启轻小说开关时显示漫画阅读与轻小说阅读双 Tab，并同步底层漫画设置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await UserManager().init(persistMigrations: false);
    await UserManager().theme.setShowNovel(true);

    await tester.pumpWidget(
      wrapWithApp(const ReaderSettingsPage(), wrapInScaffold: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('阅读设置'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reader-settings-comic-tab')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('reader-settings-novel-tab')),
      findsOneWidget,
    );

    // 切换漫画阅读模式至翻页模式，验证写入共享 ReaderSettings。
    await tester.tap(find.text('翻页'));
    await tester.pumpAndSettle();
    expect(UserManager().readerMode, 1);

    // 切到轻小说阅读 Tab，确认复用 NovelReaderSettingsSheet 且不重复展示大标题。
    await tester.tap(find.byKey(const ValueKey('reader-settings-novel-tab')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('novel-reader-mode')), findsOneWidget);
  });

  testWidgets('关闭轻小说开关时仅展示漫画阅读单页，不显示 TabBar', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await UserManager().init(persistMigrations: false);
    await UserManager().theme.setShowNovel(false);
    addTearDown(() => UserManager().theme.setShowNovel(true));

    await tester.pumpWidget(
      wrapWithApp(const ReaderSettingsPage(), wrapInScaffold: false),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TabBar), findsNothing);
    expect(
      find.byKey(const ValueKey('reader-settings-mode-card')),
      findsOneWidget,
    );
  });
}
