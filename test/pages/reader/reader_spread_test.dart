import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kira/models/chapter.dart';
import 'package:kira/models/reader_settings.dart';
import 'package:kira/pages/reader/reader_spread.dart';

ChapterDetail _chapter(String uuid, int pageCount) => ChapterDetail(
  uuid: uuid,
  index: 0,
  name: uuid,
  contents: [for (var i = 0; i < pageCount; i++) 'img://$uuid/$i'],
);

void main() {
  group('shouldUseSpreadLayout', () {
    test('scroll mode never enables spread layout', () {
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.doublePage,
          isPageMode: false,
          viewportSize: const Size(1280, 800),
        ),
        isFalse,
      );
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.auto,
          isPageMode: false,
          viewportSize: const Size(1280, 800),
        ),
        isFalse,
      );
    });

    test('single layout stays single even on wide landscape', () {
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.single,
          isPageMode: true,
          viewportSize: const Size(1280, 800),
        ),
        isFalse,
      );
    });

    test('doublePage activates on any landscape including phones', () {
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.doublePage,
          isPageMode: true,
          viewportSize: const Size(700, 390),
        ),
        isTrue,
      );
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.doublePage,
          isPageMode: true,
          viewportSize: const Size(390, 700),
        ),
        isFalse,
      );
    });

    test('auto activates only on wide landscape >= 840dp', () {
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.auto,
          isPageMode: true,
          viewportSize: const Size(839, 500),
        ),
        isFalse,
      );
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.auto,
          isPageMode: true,
          viewportSize: const Size(840, 600),
        ),
        isTrue,
      );
      expect(
        shouldUseSpreadLayout(
          layout: ReaderPageLayout.auto,
          isPageMode: true,
          viewportSize: const Size(900, 1200),
        ),
        isFalse,
      );
    });
  });

  group('buildReaderSpreads & alignment', () {
    test('firstPageSingle keeps cover alone and pairs remaining pages', () {
      final pages = flattenChainPages([_chapter('c1', 5)]);
      final sizes = {for (final p in pages) p.source: const Size(800, 1200)};

      final withCoverSingle = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
      );
      expect(withCoverSingle.map((s) => s.globalIndices).toList(), [
        [0],
        [1, 2],
        [3, 4],
      ]);

      final withoutCoverSingle = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        firstPageSingle: false,
      );
      expect(withoutCoverSingle.map((s) => s.globalIndices).toList(), [
        [0, 1],
        [2, 3],
        [4],
      ]);
    });

    test('wide images stay single and never pair with adjacent pages', () {
      final pages = flattenChainPages([_chapter('c1', 6)]);
      final sizes = {
        for (final p in pages) p.source: const Size(800, 1200),
        'img://c1/2': const Size(1600, 1000),
      };

      final spreads = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
      );
      expect(spreads.map((s) => s.globalIndices).toList(), [
        [0],
        [1],
        [2],
        [3, 4],
        [5],
      ]);
    });

    test('never pairs pages across chapter boundaries', () {
      final pages = flattenChainPages([_chapter('c1', 2), _chapter('c2', 3)]);
      final sizes = {for (final p in pages) p.source: const Size(800, 1200)};

      final spreads = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
      );
      expect(spreads.map((s) => s.globalIndices).toList(), [
        [0],
        [1],
        [2],
        [3, 4],
      ]);
    });

    test('RTL reverses visual order and spine alignment hugs center seam', () {
      const spread = ReaderSpread([1, 2]);
      expect(spread.visualGlobalIndices(rtl: false), [1, 2]);
      expect(spread.visualGlobalIndices(rtl: true), [2, 1]);

      expect(
        readerSpreadImageAlignment(leafCount: 1, visualIndex: 0),
        Alignment.center,
      );
      expect(
        readerSpreadImageAlignment(leafCount: 2, visualIndex: 0),
        Alignment.centerRight,
      );
      expect(
        readerSpreadImageAlignment(leafCount: 2, visualIndex: 1),
        Alignment.centerLeft,
      );
    });
  });

  group('custom spread pairs', () {
    test('forces adjacent pairing over firstPageSingle and wide detection without letting preceding page steal it', () {
      final pages = flattenChainPages([_chapter('c1', 6)]);
      final sizes = {
        for (final p in pages) p.source: const Size(800, 1200),
        'img://c1/2': const Size(1500, 1000), // slightly wide page
      };

      final spreads = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        customPairs: const {
          'c1': [
            ReaderCustomSpreadPair(firstLocalIndex: 2, secondLocalIndex: 3),
          ],
        },
      );

      expect(spreads.map((s) => s.globalIndices).toList(), [
        [0],
        [1],
        [2, 3],
        [4, 5],
      ]);
      expect(spreads[2].isCustomPaired, isTrue);
      expect(spreads[2].reversed, isFalse);
    });

    test('reversed custom pair flips visual order in both LTR and RTL', () {
      final pages = flattenChainPages([_chapter('c1', 3)]);
      final sizes = {for (final p in pages) p.source: const Size(800, 1200)};

      final spreads = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        customPairs: const {
          'c1': [
            ReaderCustomSpreadPair(
              firstLocalIndex: 0,
              secondLocalIndex: 1,
              reversed: true,
            ),
          ],
        },
      );

      expect(spreads.map((s) => s.globalIndices).toList(), [
        [0, 1],
        [2],
      ]);
      expect(spreads.first.visualGlobalIndices(rtl: false), [1, 0]);
      expect(spreads.first.visualGlobalIndices(rtl: true), [0, 1]);
      expect(spreads.first.stableKey(pages), 'c1:0|c1:1:rev');
    });

    test(
      'upsertChapterCustomSpreadPair replaces overlapping pairs cleanly',
      () {
        final initial = [
          const ReaderCustomSpreadPair(firstLocalIndex: 1, secondLocalIndex: 2),
          const ReaderCustomSpreadPair(firstLocalIndex: 5, secondLocalIndex: 6),
        ];
        final updated = upsertChapterCustomSpreadPair(
          initial,
          const ReaderCustomSpreadPair(
            firstLocalIndex: 2,
            secondLocalIndex: 3,
            reversed: true,
          ),
        );
        expect(updated, const [
          ReaderCustomSpreadPair(
            firstLocalIndex: 2,
            secondLocalIndex: 3,
            reversed: true,
          ),
          ReaderCustomSpreadPair(firstLocalIndex: 5, secondLocalIndex: 6),
        ]);
      },
    );
  });
}
