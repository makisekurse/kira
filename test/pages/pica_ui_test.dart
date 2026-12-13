import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/pica_models.dart';
import 'package:kira/models/pica_settings.dart';
import 'package:kira/pages/pica/pica_account_page.dart';
import 'package:kira/pages/pica/pica_filter_section.dart';
import 'package:kira/pages/pica/pica_search_filter_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    setupSecureCredentialStoreForTest();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final pica = PicaSettings()..resetPrefsCache();
    await pica.initFromPrefs(prefs);
  });

  tearDown(teardownSecureCredentialStoreForTest);

  testWidgets('PicaAccountPage 可切换线路、画质与隐藏入口开关', (tester) async {
    tester.view.physicalSize = const Size(480, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithApp(const PicaAccountPage(), wrapInScaffold: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('登录哔咔账号'), findsOneWidget);

    final listScrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;

    await tester.scrollUntilVisible(
      find.text('官方直连线路（picacomic）'),
      200,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('官方直连线路（picacomic）'));
    await tester.pumpAndSettle();
    expect(PicaSettings().apiRoute, PicaApiRoute.picacomic);

    await tester.scrollUntilVisible(
      find.text('中'),
      200,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('中'));
    await tester.pumpAndSettle();
    expect(PicaSettings().imageQuality, PicaImageQuality.medium);

    await tester.scrollUntilVisible(
      find.text('隐藏哔咔入口'),
      200,
      scrollable: listScrollable,
    );
    await tester.tap(find.text('隐藏哔咔入口'));
    await tester.pumpAndSettle();
    expect(PicaSettings().hideEntry, isTrue);
  });

  testWidgets('PicaFilterSection 支持分区黑名单与屏蔽标签管理，且搜索筛选弹窗自动隐藏黑名单分区', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrapWithApp(
        const SingleChildScrollView(
          child: PicaFilterSection(initiallyExpanded: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, '耽美花園'));
    await tester.pumpAndSettle();
    expect(PicaSettings().isCategoryBlocked('耽美花园'), isTrue);

    // 打开高级搜索筛选弹窗时，已被拉黑的「耽美花園」不应出现在可选分类中。
    PicaSearchFilterResult? picked;
    await tester.pumpWidget(
      wrapWithApp(
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () async {
                picked = await showPicaSearchFilterSheet(
                  context,
                  initialSort: PicaSortType.dd,
                  initialCategories: const [],
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilterChip, '耽美花園'), findsNothing);
    expect(find.widgetWithText(FilterChip, '純愛'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, '純愛'));
    await tester.tap(find.widgetWithText(ChoiceChip, '最多喜欢'));
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    expect(picked!.sort, PicaSortType.ld);
    expect(picked!.categories, ['純愛']);
  });
}
