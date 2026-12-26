import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/utils/cover_brightness_filter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Finder findForegroundScrim() => find.descendant(
    of: find.byType(CoverBrightnessFilter),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.position == DecorationPosition.foreground,
    ),
  );

  testWidgets(
    'applies foreground scrim in dark mode when brightness is reduced',
    (tester) async {
      await UserManager().init();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          darkTheme: ThemeData(brightness: Brightness.dark),
          themeMode: ThemeMode.dark,
          home: const Scaffold(
            body: CoverBrightnessFilter(child: SizedBox(width: 10, height: 10)),
          ),
        ),
      );

      expect(find.byType(ColorFiltered), findsNothing);
      expect(findForegroundScrim(), findsOneWidget);
      final box = tester.widget<DecoratedBox>(findForegroundScrim());
      final decoration = box.decoration as BoxDecoration;
      expect(
        decoration.color?.a,
        closeTo(1.0 - UserManager.defaultDarkModeCoverBrightness, 1e-3),
      );
    },
  );

  testWidgets('skips foreground scrim in light mode', (tester) async {
    await UserManager().init();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: ThemeMode.light,
        home: const Scaffold(
          body: CoverBrightnessFilter(child: SizedBox(width: 10, height: 10)),
        ),
      ),
    );

    expect(findForegroundScrim(), findsNothing);
  });

  testWidgets('applies foreground scrim in system dark mode', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await UserManager().init();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: CoverBrightnessFilter(child: SizedBox(width: 10, height: 10)),
        ),
      ),
    );

    expect(findForegroundScrim(), findsOneWidget);
  });

  testWidgets('updates foreground scrim when brightness setting changes', (
    tester,
  ) async {
    final user = UserManager();
    await user.init();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: ThemeMode.dark,
        home: const Scaffold(
          body: CoverBrightnessFilter(child: SizedBox(width: 10, height: 10)),
        ),
      ),
    );

    expect(findForegroundScrim(), findsOneWidget);

    await user.setDarkModeCoverBrightness(1.0);
    await tester.pump();

    expect(findForegroundScrim(), findsNothing);

    await user.setDarkModeCoverBrightness(0.1);
    await tester.pump();

    expect(findForegroundScrim(), findsOneWidget);
    final box = tester.widget<DecoratedBox>(findForegroundScrim());
    final decoration = box.decoration as BoxDecoration;
    expect(decoration.color?.a, closeTo(0.9, 1e-3));
  });

  testWidgets('does not rebuild when unrelated UserManager settings change', (
    tester,
  ) async {
    final user = UserManager();
    await user.init();

    var innerBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        darkTheme: ThemeData(brightness: Brightness.dark),
        themeMode: ThemeMode.dark,
        home: Scaffold(
          body: CoverBrightnessFilter(
            child: Builder(
              builder: (_) {
                innerBuilds++;
                return const SizedBox(width: 10, height: 10);
              },
            ),
          ),
        ),
      ),
    );

    final initialBox = tester.widget<DecoratedBox>(findForegroundScrim());
    expect(innerBuilds, 1);

    // 变更与封面亮度无关的设置不应重建 CoverBrightnessFilter 或分配新装饰。
    var notifiedSynchronously = false;
    void listener() => notifiedSynchronously = true;
    user.addListener(listener);
    final pendingSave = user.setDiscoverSource('copy');
    expect(notifiedSynchronously, isTrue);
    user.removeListener(listener);
    await pendingSave;
    await tester.pump();

    final afterBox = tester.widget<DecoratedBox>(findForegroundScrim());
    expect(identical(initialBox.decoration, afterBox.decoration), true);
    expect(innerBuilds, 1);
  });
}
