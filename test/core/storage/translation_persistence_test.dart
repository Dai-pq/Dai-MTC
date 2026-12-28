import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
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

  test('saveTranslation persists translation + glossary without mutating raw_text and invalidates render_cache', () async {
    await repo.upsertBook(
      const BookRecord(
        id: 'b_tr1',
        bookIdentityKey: 'truyen-dich|tac-gia',
        title: 'Truyện Dịch AI',
      ),
    );
    await repo.upsertChapters('b_tr1', const [
      ChapterRecord(
        id: 'ch_tr1',
        bookId: 'b_tr1',
        idx: 1,
        title: '第一章 青云',
        url: '/book/tr1/1',
      ),
    ]);
    await repo.saveChapterRaw(
      chapterId: 'ch_tr1',
      rawText: '林风来到青云宗。',
      rawHash: 'hash_raw_1',
    );
    await repo.upsertReplaceRule(
      const ReplaceRule(
        id: 'rr_1',
        scope: 'book',
        bookId: 'b_tr1',
        pattern: 'Thanh Vân',
        replacement: 'Thanh Vân Sơn',
      ),
    );

    // Render trước khi dịch -> dùng bản gốc raw.
    final beforeContent = await repo.getChapterContent('ch_tr1');
    final renderedBefore = await repo.getRenderedChapterText(
      chapterId: 'ch_tr1',
      sourceText: beforeContent!.displayText,
      bookId: 'b_tr1',
    );
    expect(renderedBefore, '林风来到青云宗。');

    // Lưu bản dịch AI kèm glossary mới phát hiện.
    await repo.saveTranslation(
      bookId: 'b_tr1',
      chapterId: 'ch_tr1',
      result: const TranslationResult(
        translatedTitle: 'Chương 1: Thanh Vân',
        paragraphs: ['Lâm Phong bước tới Thanh Vân tông.'],
        newTerms: [
          TranslationTerm(src: '林风', vi: 'Lâm Phong', type: 'character'),
          TranslationTerm(src: '青云宗', vi: 'Thanh Vân tông', type: 'place'),
        ],
        summary: 'Lâm Phong đến Thanh Vân tông.',
        model: 'gemini-2.5-flash',
        tokensIn: 120,
        tokensOut: 95,
      ),
    );

    // Bản gốc `chapter_raw` vẫn còn nguyên vẹn (non-destructive).
    final afterContent = await repo.getChapterContent('ch_tr1');
    expect(afterContent!.rawText, '林风来到青云宗。');
    expect(afterContent.displayTitle, 'Chương 1: Thanh Vân');
    expect(afterContent.displayText, 'Lâm Phong bước tới Thanh Vân tông.');

    // `render_cache` đã bị invalidate và áp replace_rules lên bản dịch mới.
    final renderedAfter = await repo.getRenderedChapterText(
      chapterId: 'ch_tr1',
      sourceText: afterContent.displayText,
      bookId: 'b_tr1',
    );
    expect(renderedAfter, 'Lâm Phong bước tới Thanh Vân Sơn tông.');

    // Glossary đã được lưu không trùng lặp.
    final glossary = await repo.listGlossaryTerms('b_tr1');
    expect(glossary, hasLength(2));
    expect(glossary.map((g) => g.vi), containsAll(['Lâm Phong', 'Thanh Vân tông']));
  });
}
