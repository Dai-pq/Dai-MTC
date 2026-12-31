import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('BookRepository.getTokenUsageSummary aggregates tokens by book, model and day', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    final repo = BookRepository(db.db);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_1',
        bookIdentityKey: 'book_1',
        title: 'Thế Giới Hoàn Mỹ',
      ),
    );
    await repo.upsertBook(
      const BookRecord(
        id: 'b_2',
        bookIdentityKey: 'book_2',
        title: 'Phàm Nhân Tu Tiên',
      ),
    );
    await repo.upsertChapters('b_1', const [
      ChapterRecord(id: 'c1', bookId: 'b_1', idx: 1, title: 'C1', url: 'https://a.invalid/1'),
      ChapterRecord(id: 'c2', bookId: 'b_1', idx: 2, title: 'C2', url: 'https://a.invalid/2'),
    ]);
    await repo.upsertChapters('b_2', const [
      ChapterRecord(id: 'c3', bookId: 'b_2', idx: 1, title: 'C1', url: 'https://b.invalid/1'),
    ]);

    await repo.saveTranslation(
      bookId: 'b_1',
      chapterId: 'c1',
      result: const TranslationResult(
        translatedTitle: 'Chương 1',
        paragraphs: ['Nội dung 1'],
        newTerms: [],
        summary: 'Tóm tắt 1',
        model: 'gemini-3.5-flash',
        tokensIn: 1200,
        tokensOut: 1400,
      ),
    );
    await repo.saveTranslation(
      bookId: 'b_1',
      chapterId: 'c2',
      result: const TranslationResult(
        translatedTitle: 'Chương 2',
        paragraphs: ['Nội dung 2'],
        newTerms: [],
        summary: 'Tóm tắt 2',
        model: 'gemini-3.5-flash',
        tokensIn: 1000,
        tokensOut: 1100,
      ),
    );
    await repo.saveTranslation(
      bookId: 'b_2',
      chapterId: 'c3',
      result: const TranslationResult(
        translatedTitle: 'Chương 1',
        paragraphs: ['Nội dung 3'],
        newTerms: [],
        summary: 'Tóm tắt 3',
        model: 'deepseek-flash',
        tokensIn: 800,
        tokensOut: 900,
      ),
    );

    final summary = await repo.getTokenUsageSummary();
    expect(summary.translatedChapters, 3);
    expect(summary.totalTokensIn, 3000);
    expect(summary.totalTokensOut, 3400);
    expect(summary.totalTokens, 6400);
    expect(summary.byBook.length, 2);
    expect(summary.byBook.first.title, 'Thế Giới Hoàn Mỹ');
    expect(summary.byBook.first.totalTokens, 4700);
    expect(summary.byModel['gemini-3.5-flash']?.tokensIn, 2200);
    expect(summary.byModel['deepseek-flash']?.tokensOut, 900);
    expect(summary.recentDays, isNotEmpty);
  });
}
