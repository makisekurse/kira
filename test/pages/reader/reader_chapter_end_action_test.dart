import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/chapter_comment.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/models/user_manager.dart';
import 'package:kira/pages/reader/reader_inline_comments.dart';
import 'package:kira/pages/reader/reader_spread.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test_helpers.dart';

ChapterDetail _chapter(String uuid, {String? next, int pages = 2}) {
  return ChapterDetail(
    uuid: uuid,
    name: '第 $uuid 话',
    index: int.tryParse(uuid) ?? 0,
    contents: List.generate(pages, (i) => 'https://example.com/$uuid/$i.jpg'),
    next: next,
  );
}

void main() {
  setUp(() async {
    setupSecureCredentialStoreForTest();
    SharedPreferences.setMockInitialValues({});
    await UserManager().init();
  });
  tearDown(teardownSecureCredentialStoreForTest);

  test('ReaderSettings 持久化章末接续方式', () async {
    final settings = ReaderSettings();
    await UserManager().init();
    expect(settings.chapterEndAction, ReaderChapterEndAction.inlineComments);

    await settings.setChapterEndAction(ReaderChapterEndAction.nextChapter);
    expect(settings.chapterEndAction, ReaderChapterEndAction.nextChapter);

    await UserManager().init();
    expect(settings.chapterEndAction, ReaderChapterEndAction.nextChapter);

    await settings.setChapterEndAction(ReaderChapterEndAction.endPage);
    await UserManager().init();
    expect(settings.chapterEndAction, ReaderChapterEndAction.endPage);
  });

  test('buildReaderPageItems 在直接下一话模式下省略中间章末过渡页', () {
    final chain = [_chapter('1', next: '2'), _chapter('2')];
    final pages = flattenChainPages(chain);
    final spreads = buildReaderSpreads(
      pages: pages,
      spreadEnabled: false,
      naturalSizes: const {},
    );

    final withEnds = buildReaderPageItems(
      chain: chain,
      spreads: spreads,
      pages: pages,
    );
    expect(
      withEnds.whereType<ReaderChapterEndPageItem>().map((e) => e.chapterUuid),
      ['1', '2'],
    );

    final directNext = buildReaderPageItems(
      chain: chain,
      spreads: spreads,
      pages: pages,
      includeChapterEndPages: false,
    );
    expect(
      directNext.whereType<ReaderChapterEndPageItem>().map(
        (e) => e.chapterUuid,
      ),
      ['2'],
    );
    // 第 1 话末图之后紧接第 2 话第 1 图
    expect(directNext[1], isA<ReaderSpreadPageItem>());
    expect(directNext[2], isA<ReaderSpreadPageItem>());
    expect((directNext[2] as ReaderSpreadPageItem).spread.firstGlobalIndex, 2);
  });

  testWidgets('ReaderInlineCommentsView 在整页与内嵌模式均正常展示评论与下一话按钮', (tester) async {
    var nextTapped = false;
    var catalogTapped = false;
    const sampleComments = [
      ChapterComment(
        id: 1,
        createAt: '2026-12-01 12:00:00',
        userId: 'u1',
        userName: '测试读者',
        userAvatar: '',
        comment: '这一话太精彩了！',
      ),
    ];

    for (final embedded in [false, true]) {
      nextTapped = false;
      catalogTapped = false;
      await tester.pumpWidget(
        wrapWithApp(
          Scaffold(
            body: ReaderInlineCommentsView(
              chapterUuid: 'ch-1',
              chapterName: '第 1 话',
              hasNext: true,
              isDownloaded: false,
              isVerticalScrollEmbedded: embedded,
              initialComments: sampleComments,
              initialTotal: 1,
              onCatalog: () => catalogTapped = true,
              onOpenFullSheet: () {},
              onNextChapter: () => nextTapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('第 1 话'), findsOneWidget);
      expect(find.text('这一话太精彩了！'), findsOneWidget);
      expect(find.text('测试读者'), findsOneWidget);

      await tester.tap(find.text('下一话'));
      expect(nextTapped, isTrue);

      await tester.tap(find.text('目录'));
      expect(catalogTapped, isTrue);
    }
  });
}
