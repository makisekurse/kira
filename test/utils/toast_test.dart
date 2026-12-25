import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/utils/toast.dart';

import '../test_helpers.dart';

void main() {
  setUp(setupSecureCredentialStoreForTest);
  tearDown(teardownSecureCredentialStoreForTest);

  for (final accessible in [false, true]) {
    testWidgets(
      'showActionSnackBar 即使带操作按钮也会按时自动消失 (accessibleNavigation=$accessible)',
      (tester) async {
        late BuildContext captured;
        var actionCount = 0;

        await tester.pumpWidget(
          wrapWithApp(
            Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(accessibleNavigation: accessible),
                child: Scaffold(
                  body: Builder(
                    builder: (innerContext) {
                      captured = innerContext;
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        showActionSnackBar(
          captured,
          message: '已加入图片收藏',
          actionLabel: '加入画册',
          onAction: () => actionCount++,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('已加入图片收藏'), findsOneWidget);
        expect(find.text('加入画册'), findsOneWidget);
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.persist, isFalse);
        expect(snackBar.showCloseIcon, isTrue);

        // 等待超过 duration 后应自动消失，不再永久滞留屏幕。
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();

        expect(find.text('已加入图片收藏'), findsNothing);
        expect(actionCount, 0);
      },
    );
  }

  testWidgets('showActionSnackBar 支持手动点关闭图标立即消失，且支持点击操作按钮', (tester) async {
    late BuildContext captured;
    var actionCount = 0;

    await tester.pumpWidget(
      wrapWithApp(
        Scaffold(
          body: Builder(
            builder: (innerContext) {
              captured = innerContext;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    showActionSnackBar(
      captured,
      message: '已加入图片收藏',
      actionLabel: '加入画册',
      onAction: () => actionCount++,
    );
    await tester.pumpAndSettle();
    expect(find.text('已加入图片收藏'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('已加入图片收藏'), findsNothing);

    showActionSnackBar(
      captured,
      message: '已加入图片收藏',
      actionLabel: '加入画册',
      onAction: () => actionCount++,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入画册'));
    await tester.pumpAndSettle();
    expect(actionCount, 1);
    expect(find.text('已加入图片收藏'), findsNothing);
  });
}
