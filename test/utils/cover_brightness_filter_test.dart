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

  testWidgets('applies color filter in dark mode when brightness is reduced', (
    tester,
  ) async {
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

    expect(find.byType(ColorFiltered), findsOneWidget);
  });

  testWidgets('skips color filter in light mode', (tester) async {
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

    expect(find.byType(ColorFiltered), findsNothing);
  });

  testWidgets('applies color filter in system dark mode', (tester) async {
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

    expect(find.byType(ColorFiltered), findsOneWidget);
  });

  testWidgets('updates color filter when brightness setting changes', (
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

    expect(find.byType(ColorFiltered), findsOneWidget);

    await user.setDarkModeCoverBrightness(1.0);
    await tester.pump();

    expect(find.byType(ColorFiltered), findsNothing);

    await user.setDarkModeCoverBrightness(0.1);
    await tester.pump();

    expect(find.byType(ColorFiltered), findsOneWidget);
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

    final initialFilter = tester.widget<ColorFiltered>(
      find.byType(ColorFiltered),
    );
    expect(innerBuilds, 1);

    // 变更与封面亮度无关的设置不应重建 CoverBrightnessFilter 或分配新滤镜。
    var notifiedSynchronously = false;
    void listener() => notifiedSynchronously = true;
    user.addListener(listener);
    final pendingSave = user.setDiscoverSource('copy');
    expect(notifiedSynchronously, isTrue);
    user.removeListener(listener);
    await pendingSave;
    await tester.pump();

    final afterFilter = tester.widget<ColorFiltered>(
      find.byType(ColorFiltered),
    );
    expect(identical(initialFilter.colorFilter, afterFilter.colorFilter), true);
    expect(innerBuilds, 1);
  });
}
