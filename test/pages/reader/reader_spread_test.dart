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

  group('quick pairing adjustment', () {
    test('splits a paired spread and toggles back cleanly', () {
      final pages = flattenChainPages([_chapter('c1', 5)]);
      final sizes = {for (final p in pages) p.source: const Size(800, 1200)};
      var restarts = <String, List<int>>{};

      final initial = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        pairingRestarts: restarts,
      );
      // initial[1] is [1, 2]
      final target = readerQuickPairingTarget(
        pages: pages,
        spread: initial[1],
        pairingRestarts: restarts,
        naturalSizes: sizes,
      );
      expect(target, 2);

      final toggledOn = toggleChapterPairingRestart(const [], target!);
      expect(toggledOn.added, isTrue);
      restarts = {'c1': toggledOn.updated};

      final adjusted = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        pairingRestarts: restarts,
      );
      expect(adjusted.map((s) => s.globalIndices).toList(), [
        [0],
        [1],
        [2, 3],
        [4],
      ]);

      // Anchor page 1 is now spread index 1 ([1]), and quick target still points to 2 for undo.
      final undoTarget = readerQuickPairingTarget(
        pages: pages,
        spread: adjusted[1],
        pairingRestarts: restarts,
        naturalSizes: sizes,
      );
      expect(undoTarget, 2);
      final toggledOff = toggleChapterPairingRestart(
        restarts['c1']!,
        undoTarget!,
      );
      expect(toggledOff.added, isFalse);
      expect(toggledOff.updated, isEmpty);
    });

    test('toggles single cover into paired (0, 1) and back', () {
      final pages = flattenChainPages([_chapter('c1', 4)]);
      final sizes = {for (final p in pages) p.source: const Size(800, 1200)};
      final initial = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
      );
      final target = readerQuickPairingTarget(
        pages: pages,
        spread: initial[0],
        pairingRestarts: const {},
        naturalSizes: sizes,
      );
      expect(target, 0);

      final paired = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        pairingRestarts: const {
          'c1': [0],
        },
      );
      expect(paired.map((s) => s.globalIndices).toList(), [
        [0, 1],
        [2, 3],
      ]);
    });

    test('wide page returns null quick pairing target', () {
      final pages = flattenChainPages([_chapter('c1', 3)]);
      final sizes = {
        'img://c1/0': const Size(1600, 1000),
        'img://c1/1': const Size(800, 1200),
        'img://c1/2': const Size(800, 1200),
      };
      final spreads = buildReaderSpreads(
        pages: pages,
        spreadEnabled: true,
        naturalSizes: sizes,
        firstPageSingle: false,
      );
      expect(
        readerQuickPairingTarget(
          pages: pages,
          spread: spreads[0],
          pairingRestarts: const {},
          naturalSizes: sizes,
        ),
        isNull,
      );
    });
  });

  group('custom spread pairs', () {
    test(
      'forces adjacent pairing over firstPageSingle and wide detection without letting preceding page steal it',
      () {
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
      },
    );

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
