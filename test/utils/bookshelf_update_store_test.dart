import 'package:flutter_test/flutter_test.dart';
import 'package:kira/utils/bookshelf_update_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('首次加载静默建立基准，未追平或未读完的收藏不乱标有更新', () async {
    final updated = await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(
        pathWord: 'comic-a',
        lastChapterId: 'ch-100',
        lastBrowseId: 'ch-10',
      ),
      BookshelfUpdateEntry(
        pathWord: 'comic-b',
        lastChapterId: 'extra-1',
        lastBrowseId: 'ch-88',
      ),
    ]);

    expect(updated, isEmpty);

    // 再次刷新且最新话未变化时，依旧不误报
    final second = await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(
        pathWord: 'comic-a',
        lastChapterId: 'ch-100',
        lastBrowseId: 'ch-10',
      ),
    ]);
    expect(second, isEmpty);
  });

  test('最新话相比已看基准真正变化时亮标，点进详情页无需读最新话即可消标', () async {
    await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(
        pathWord: 'comic-a',
        lastChapterId: 'ch-100',
        lastBrowseId: 'ch-50',
      ),
    ]);

    // 漫画真的更新了第 101 话
    final updated = await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(
        pathWord: 'comic-a',
        lastChapterId: 'ch-101',
        lastBrowseId: 'ch-50',
      ),
    ]);
    expect(updated, {'comic-a'});

    // 点进详情页后直接 markSeen，即便没点开 ch-101 也立即消标
    await BookshelfUpdateStore.comics.markSeen('comic-a', 'ch-101');
    final afterSeen = await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(
        pathWord: 'comic-a',
        lastChapterId: 'ch-101',
        lastBrowseId: 'ch-50',
      ),
    ]);
    expect(afterSeen, isEmpty);
  });

  test('本地已读或云端已读到最新话时自动推进基准不亮标', () async {
    await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(
        pathWord: 'comic-a',
        lastChapterId: 'ch-10',
        lastBrowseId: 'ch-10',
      ),
      BookshelfUpdateEntry(
        pathWord: 'comic-b',
        lastChapterId: 'ch-20',
        lastBrowseId: 'ch-20',
      ),
    ]);

    final updated = await BookshelfUpdateStore.comics.reconcile(
      const [
        BookshelfUpdateEntry(
          pathWord: 'comic-a',
          lastChapterId: 'ch-11',
          lastBrowseId: 'ch-10',
        ),
        BookshelfUpdateEntry(
          pathWord: 'comic-b',
          lastChapterId: 'ch-21',
          lastBrowseId: 'ch-21',
        ),
      ],
      localReadIds: {
        'comic-a': {'ch-11'},
      },
    );
    expect(updated, isEmpty);
  });

  test('markAllSeen 一键清除全部更新红标，且漫画与轻小说互不干扰', () async {
    await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: '1'),
      BookshelfUpdateEntry(pathWord: 'c2', lastChapterId: '1'),
    ]);
    await BookshelfUpdateStore.novels.reconcile(const [
      BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: 'v1'),
    ]);

    final comicUpdates = await BookshelfUpdateStore.comics.reconcile(const [
      BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: '2'),
      BookshelfUpdateEntry(pathWord: 'c2', lastChapterId: '2'),
    ]);
    final novelUpdates = await BookshelfUpdateStore.novels.reconcile(const [
      BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: 'v2'),
    ]);
    expect(comicUpdates, {'c1', 'c2'});
    expect(novelUpdates, {'c1'});

    await BookshelfUpdateStore.comics.markAllSeen(const [
      BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: '2'),
      BookshelfUpdateEntry(pathWord: 'c2', lastChapterId: '2'),
    ]);

    expect(
      await BookshelfUpdateStore.comics.reconcile(const [
        BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: '2'),
        BookshelfUpdateEntry(pathWord: 'c2', lastChapterId: '2'),
      ]),
      isEmpty,
    );
    // 轻小说基准未被漫画清标影响
    expect(
      await BookshelfUpdateStore.novels.reconcile(const [
        BookshelfUpdateEntry(pathWord: 'c1', lastChapterId: 'v2'),
      ]),
      {'c1'},
    );
  });
}
