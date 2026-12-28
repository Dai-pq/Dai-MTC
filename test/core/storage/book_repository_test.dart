import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);
  });

  tearDown(() async {
    await appDb.close();
  });

  test('imports Novel Fever shelf and lists in history/bookmarks with sorting', () async {
    final count = await repo.importNovelFeverShelf('''
Quỷ Bí Chi Chủ | 372/1257
Phàm Nhân Tu Tiên - Đã đọc 93/100
Truyện Chưa Đọc
''');
    expect(count, 3);

    final bookmarks = await repo.listBookmarkedBooks(sort: ShelfSortOrder.titleAsc);
    expect(bookmarks.length, 3);
    expect(bookmarks.every((b) => b.isPendingMatch), isTrue);

    final history = await repo.listHistoryBooks();
    expect(history.length, 2);
    expect(history.map((b) => b.title), containsAll(['Quỷ Bí Chi Chủ', 'Phàm Nhân Tu Tiên']));
  });

  test('saves chapters, raw text, and reading progress cleanly', () async {
    const book = BookRecord(
      id: 'b_test',
      bookIdentityKey: 'truyen_test',
      title: 'Truyện Test',
      author: 'Tác Giả A',
      inBookmark: true,
    );
    await repo.upsertBook(book);

    await repo.upsertChapters('b_test', const [
      ChapterRecord(
        id: 'ch_1',
        bookId: 'b_test',
        idx: 1,
        title: 'Chương 1: Mở đầu',
        url: 'https://example.test/b/1',
      ),
      ChapterRecord(
        id: 'ch_2',
        bookId: 'b_test',
        idx: 2,
        title: 'Chương 2: Tiếp theo',
        url: 'https://example.test/b/2',
      ),
    ]);

    await repo.saveChapterRaw(
      chapterId: 'ch_1',
      rawText: 'Đoạn văn mẫu chương 1.',
      rawHash: 'hash_1',
    );

    final content = await repo.getChapterContent('ch_1');
    expect(content, isNotNull);
    expect(content!.displayTitle, 'Chương 1: Mở đầu');
    expect(content.displayText, 'Đoạn văn mẫu chương 1.');

    await repo.saveReadingProgress(
      bookId: 'b_test',
      chapterId: 'ch_1',
      chapterIdx: 1,
      scrollPercent: 0.45,
    );

    final updatedBook = await repo.getBook('b_test');
    expect(updatedBook!.inHistory, isTrue);
    expect(updatedBook.lastReadChapterIdx, 1);
  });

  test('toggles bookmark, notify, and removes from shelf', () async {
    const book = BookRecord(
      id: 'b_menu',
      bookIdentityKey: 'truyen_menu',
      title: 'Truyện Menu',
      inBookmark: true,
      inHistory: true,
    );
    await repo.upsertBook(book);

    await repo.toggleNotify('b_menu', true);
    expect((await repo.getBook('b_menu'))!.notifyEnabled, isTrue);

    await repo.removeFromShelf('b_menu');
    final after = await repo.getBook('b_menu');
    expect(after!.inBookmark, isFalse);
    expect(after.inHistory, isFalse);
    expect(after.notifyEnabled, isFalse);
  });
}
