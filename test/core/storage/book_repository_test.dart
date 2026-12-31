import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/stable_id.dart';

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

  test('does not cache an isolate timeout and allows a later successful render',
      () async {
    await repo.upsertBook(
      const BookRecord(
        id: 'timeout_book',
        bookIdentityKey: 'timeout_sample',
        title: 'Sample',
      ),
    );
    await repo.upsertChapters('timeout_book', const [
      ChapterRecord(
        id: 'timeout_chapter',
        bookId: 'timeout_book',
        idx: 1,
        title: 'Sample chapter',
        url: 'https://example.invalid/chapter/1',
      ),
    ]);
    await repo.upsertReplaceRule(
      const ReplaceRule(
        id: 'redos',
        scope: 'global',
        pattern: r'(a+)+$',
        replacement: 'X',
        isRegex: true,
        wholeWord: false,
      ),
    );
    final sourceText = '${'a' * 34}!';
    await repo.saveChapterRaw(
      chapterId: 'timeout_chapter',
      rawText: sourceText,
      rawHash: 'sample_hash',
    );

    final rendered = await repo.getRenderedChapterText(
      chapterId: 'timeout_chapter',
      sourceText: sourceText,
      bookId: 'timeout_book',
      isolateTimeout: const Duration(milliseconds: 250),
    );

    expect(rendered, sourceText);
    expect(await appDb.db.query('render_cache'), isEmpty);
    expect((await appDb.db.query('chapter_raw')).single['raw_text'], sourceText);
    expect(await appDb.db.query('translations'), isEmpty);

    // A later input under the same rules version can still populate the cache.
    final recovered = await repo.getRenderedChapterText(
      chapterId: 'timeout_chapter',
      sourceText: 'aaaa',
      bookId: 'timeout_book',
    );
    expect(recovered, 'X');
    expect((await appDb.db.query('render_cache')).single['rendered_text'], 'X');
  });

  group('NET-03 chapter metadata upsert', () {
    const chapter1 = ChapterRecord(
      id: 'chapter1',
      bookId: 'book1',
      idx: 1,
      title: 'Ch 1',
      url: 'u1',
    );
    const chapter2 = ChapterRecord(
      id: 'chapter2',
      bookId: 'book1',
      idx: 2,
      title: 'Ch 2',
      url: 'u2',
    );

    setUp(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'book1',
          bookIdentityKey: 'sample',
          title: 'Sample',
        ),
      );
    });

    test('inserts and reorders chapters without losing translated content',
        () async {
      await repo.upsertChapters('book1', const [chapter1, chapter2]);
      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Sample original.',
        rawHash: 'original_hash',
      );
      const result = TranslationResult(
        translatedTitle: 'Translated sample',
        paragraphs: ['Sample translation.'],
        newTerms: [],
        summary: 'Sample summary.',
        model: 'test',
        tokensIn: 10,
        tokensOut: 20,
      );
      await repo.saveTranslation(
        bookId: 'book1',
        chapterId: 'chapter1',
        result: result,
      );
      await appDb.db.insert('download_queue', {
        'id': 'queue1',
        'chapter_id': 'chapter1',
        'updated_at': 123,
      });
      final raw = await appDb.db.query('chapter_raw');
      final translations = await appDb.db.query('translations');
      final queue = await appDb.db.query('download_queue');

      await repo.upsertChapters('book1', const [
        ChapterRecord(
          id: 'chapter0',
          bookId: 'book1',
          idx: 1,
          title: 'Ch 0',
          url: 'u0',
        ),
        ChapterRecord(
          id: 'incoming_chapter1',
          bookId: 'book1',
          idx: 2,
          title: 'Ch 1 (sửa)',
          url: 'u1',
          rawHash: 'incoming_hash',
        ),
        ChapterRecord(
          id: 'chapter2',
          bookId: 'book1',
          idx: 3,
          title: 'Ch 2',
          url: 'u2',
        ),
      ]);

      final chapters = await repo.listChapters('book1');
      expect(chapters, hasLength(3));
      expect(chapters.map((ch) => ch.idx), [1, 2, 3]);
      expect(chapters.map((ch) => ch.url), ['u0', 'u1', 'u2']);
      expect(chapters[1].id, 'chapter1');
      expect(chapters[1].title, 'Ch 1 (sửa)');
      expect(chapters[1].rawHash, 'original_hash');
      expect(chapters[1].contentStatus, 'translated');
      expect(await appDb.db.query('chapter_raw'), raw);
      expect(await appDb.db.query('translations'), translations);
      expect(await appDb.db.query('download_queue'), queue);
      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.rawText, 'Sample original.');
      expect(content.translatedTitle, result.translatedTitle);
      expect(content.translatedParagraphs, result.paragraphs);
      expect((await repo.getBook('book1'))!.totalChapters, 3);
    });

    test('ignores late chapters for a missing or deleted book', () async {
      await expectLater(
        repo.upsertChapters('missing_book', const [chapter1]),
        completes,
      );
      await repo.upsertChapters('book1', const [chapter1]);
      await appDb.db.delete('books');

      await expectLater(
        repo.upsertChapters('book1', const [chapter1, chapter2]),
        completes,
      );

      expect(await appDb.db.query('chapters'), isEmpty);
      expect(await appDb.db.query('books'), isEmpty);
    });

    test('updates publication dates and skips unchanged or absent metadata',
        () async {
      await repo.upsertChapters('book1', const [chapter1]);
      const datedChapter = ChapterRecord(
        id: 'incoming_chapter1',
        bookId: 'book1',
        idx: 1,
        title: 'Ch 1',
        url: 'u1',
        publishedAt: '2026-12-30',
      );
      await repo.upsertChapters('book1', const [datedChapter]);
      expect(
        (await repo.listChapters('book1')).single.publishedAt,
        '2026-12-30',
      );
      const revisedChapter = ChapterRecord(
        id: 'incoming_chapter1',
        bookId: 'book1',
        idx: 1,
        title: 'Ch 1',
        url: 'u1',
        publishedAt: '2026-12-31',
      );
      await repo.upsertChapters('book1', const [revisedChapter]);
      final stored = await appDb.db.query('chapters');
      expect(stored.single['published_at'], '2026-12-31');
      await appDb.db.execute('''
        CREATE TRIGGER reject_chapter_updates BEFORE UPDATE ON chapters
        BEGIN
          SELECT RAISE(ABORT, 'Unexpected chapter update');
        END;
      ''');

      await repo.upsertChapters(
        'book1',
        const [revisedChapter, revisedChapter],
      );
      await repo.upsertChapters('book1', const [chapter1]);
      await repo.upsertChapters('book1', const []);

      expect(await appDb.db.query('chapters'), stored);
      expect((await repo.getBook('book1'))!.totalChapters, 1);
    });

    test('deduplicates input URLs and tracks their latest metadata', () async {
      const revisedChapter = ChapterRecord(
        id: 'duplicate_chapter1',
        bookId: 'book1',
        idx: 3,
        title: 'Revised Ch 1',
        url: 'u1',
      );
      await repo.upsertChapters(
        'book1',
        const [chapter1, revisedChapter, chapter1, chapter2],
      );

      final chapters = await repo.listChapters('book1');
      expect(chapters.map((ch) => ch.id), ['chapter1', 'chapter2']);
      expect(chapters.map((ch) => ch.idx), [1, 2]);
      expect(chapters.first.title, 'Ch 1');
      expect((await repo.getBook('book1'))!.totalChapters, 2);
    });

    test('ignores ID collisions without caching unsuccessful inserts',
        () async {
      await repo.upsertBook(
        const BookRecord(id: 'book2', bookIdentityKey: 'other', title: 'Other'),
      );
      await repo.upsertChapters('book2', const [
        ChapterRecord(
          id: 'other_chapter',
          bookId: 'book2',
          idx: 1,
          title: 'Other chapter',
          url: 'other_url',
        ),
      ]);
      final otherChapters = await appDb.db.query(
        'chapters',
        where: 'book_id = ?',
        whereArgs: ['book2'],
      );
      await repo.upsertChapters('book1', const [chapter1]);
      await repo.upsertChapters('book1', const [
        ChapterRecord(
          id: 'chapter1',
          bookId: 'book1',
          idx: 2,
          title: 'Colliding chapter',
          url: 'collision_url',
        ),
        chapter2,
        ChapterRecord(
          id: 'chapter2',
          bookId: 'book1',
          idx: 3,
          title: 'Colliding input chapter',
          url: 'batch_collision_url',
        ),
        ChapterRecord(
          id: 'other_chapter',
          bookId: 'book1',
          idx: 3,
          title: 'Colliding other book chapter',
          url: 'u3',
        ),
        ChapterRecord(
          id: 'chapter3',
          bookId: 'book1',
          idx: 3,
          title: 'Ch 3',
          url: 'u3',
        ),
      ]);

      final chapters = await repo.listChapters('book1');
      expect(chapters.map((ch) => ch.id), ['chapter1', 'chapter2', 'chapter3']);
      expect(chapters.map((ch) => ch.url), ['u1', 'u2', 'u3']);
      expect((await repo.getBook('book1'))!.totalChapters, 3);
      expect(
        await appDb.db.query(
          'chapters',
          where: 'book_id = ?',
          whereArgs: ['book2'],
        ),
        otherChapters,
      );
      expect((await repo.getBook('book2'))!.totalChapters, 1);
    });

    test('rolls back chapter changes when updating the book count fails',
        () async {
      await repo.upsertChapters('book1', const [chapter1]);
      final books = await appDb.db.query('books');
      final chapters = await appDb.db.query('chapters');
      await appDb.db.execute('''
        CREATE TRIGGER reject_book_count BEFORE UPDATE OF total_chapters ON books
        BEGIN
          SELECT RAISE(ABORT, 'Simulated book count failure');
        END;
      ''');

      await expectLater(
        repo.upsertChapters('book1', const [
          ChapterRecord(
            id: 'incoming_chapter1',
            bookId: 'book1',
            idx: 3,
            title: 'Revised Ch 1',
            url: 'u1',
          ),
          chapter2,
        ]),
        throwsA(isA<Exception>()),
      );

      expect(await appDb.db.query('chapters'), chapters);
      expect(await appDb.db.query('books'), books);
    });
  });

  group('NET-02 raw content refresh status', () {
    const result = TranslationResult(
      translatedTitle: 'Translated sample',
      paragraphs: ['Sample translation.'],
      newTerms: [],
      summary: 'Sample summary.',
      model: 'test',
      tokensIn: 10,
      tokensOut: 20,
    );

    setUp(() async {
      await repo.upsertBook(
        const BookRecord(id: 'book1', bookIdentityKey: 'sample', title: 'Sample'),
      );
      await repo.upsertChapters('book1', const [
        ChapterRecord(
          id: 'chapter1',
          bookId: 'book1',
          idx: 1,
          title: 'Sample chapter',
          url: 'https://example.invalid/chapter/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Sample original.',
        rawHash: 'original_hash',
      );
    });

    test('marks an untranslated chapter as raw', () async {
      final content = (await repo.getChapterContent('chapter1'))!;

      expect(content.chapter.contentStatus, 'raw');
      expect(content.chapter.rawHash, 'original_hash');
      expect(content.rawText, 'Sample original.');
      expect(await appDb.db.query('translations'), isEmpty);
    });

    test('keeps translated status and translation when the hash is unchanged',
        () async {
      await repo.saveTranslation(
        bookId: 'book1',
        chapterId: 'chapter1',
        result: result,
      );
      expect((await repo.getChapterContent('chapter1'))!.chapter.contentStatus,
          'translated');
      final translations = await appDb.db.query('translations');

      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Sample original.',
        rawHash: 'original_hash',
      );

      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.chapter.contentStatus, 'translated');
      expect(content.chapter.rawHash, 'original_hash');
      expect(content.translatedTitle, result.translatedTitle);
      expect(content.translatedParagraphs, result.paragraphs);
      expect(await appDb.db.query('translations'), translations);
    });

    test('marks changed raw content stale and preserves the old translation',
        () async {
      await repo.saveTranslation(
        bookId: 'book1',
        chapterId: 'chapter1',
        result: result,
      );
      final translations = await appDb.db.query('translations');

      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Revised sample original.',
        rawHash: 'revised_hash',
      );

      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.chapter.contentStatus, 'stale');
      expect(content.chapter.rawHash, 'revised_hash');
      expect(content.rawText, 'Revised sample original.');
      expect(content.translatedTitle, result.translatedTitle);
      expect(content.translatedParagraphs, result.paragraphs);
      expect(await appDb.db.query('translations'), translations);
    });

    test('keeps stale status when refetching the same revised hash', () async {
      await repo.saveTranslation(
        bookId: 'book1',
        chapterId: 'chapter1',
        result: result,
      );
      final translations = await appDb.db.query('translations');
      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Revised sample original.',
        rawHash: 'revised_hash',
      );
      expect((await repo.getChapterContent('chapter1'))!.chapter.contentStatus,
          'stale');

      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Revised sample original.',
        rawHash: 'revised_hash',
      );

      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.chapter.contentStatus, 'stale');
      expect(content.chapter.rawHash, 'revised_hash');
      expect(content.rawText, 'Revised sample original.');
      expect(await appDb.db.query('translations'), translations);
    });

    test('keeps a legacy translation with a null raw hash translated', () async {
      await repo.saveTranslation(
        bookId: 'book1',
        chapterId: 'chapter1',
        result: result,
      );
      await appDb.db.update(
        'chapters',
        {'raw_hash': null},
        where: 'id = ?',
        whereArgs: ['chapter1'],
      );
      final translations = await appDb.db.query('translations');

      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Sample original.',
        rawHash: 'original_hash',
      );

      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.chapter.contentStatus, 'translated');
      expect(content.chapter.rawHash, 'original_hash');
      expect(await appDb.db.query('translations'), translations);
    });

    for (final status in ['translated', 'stale']) {
      test('sets $status to raw when no translation exists', () async {
        await appDb.db.update(
          'chapters',
          {'content_status': status},
          where: 'id = ?',
          whereArgs: ['chapter1'],
        );

        await repo.saveChapterRaw(
          chapterId: 'chapter1',
          rawText: 'Revised sample original.',
          rawHash: 'revised_hash',
        );

        final content = (await repo.getChapterContent('chapter1'))!;
        expect(content.chapter.contentStatus, 'raw');
        expect(content.chapter.rawHash, 'revised_hash');
        expect(content.rawText, 'Revised sample original.');
        expect(await appDb.db.query('translations'), isEmpty);
      });
    }
  });

  group('CON-04 deleted content and reading lifecycle', () {
    const result = TranslationResult(
      translatedTitle: 'Sample title',
      paragraphs: ['Sample translation.'],
      newTerms: [TranslationTerm(src: '术语', vi: 'Thuật ngữ', type: 'term')],
      summary: '',
      model: 'test',
      tokensIn: 10,
      tokensOut: 20,
    );

    setUp(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'book1',
          bookIdentityKey: 'sample',
          title: 'Sample',
          inHistory: true,
        ),
      );
      await repo.upsertChapters('book1', const [
        ChapterRecord(
          id: 'chapter1',
          bookId: 'book1',
          idx: 1,
          title: 'Sample chapter',
          url: '/sample/1',
        ),
      ]);
    });

    for (final table in ['chapters', 'books']) {
      test('ignores late raw content and translation after deleting $table',
          () async {
        await appDb.db.delete(table);

        await repo.saveChapterRaw(
          chapterId: 'chapter1',
          rawText: 'Sample original.',
          rawHash: 'sample_hash',
        );
        await repo.saveTranslation(
          bookId: 'book1',
          chapterId: 'chapter1',
          result: result,
        );

        expect(await appDb.db.query('chapter_raw'), isEmpty);
        expect(await appDb.db.query('translations'), isEmpty);
        expect(await appDb.db.query('glossary_terms'), isEmpty);
        expect(await appDb.db.query('chapters'), isEmpty);
      });
    }

    test('ignores a translation whose chapter belongs to another book',
        () async {
      await repo.upsertBook(
        const BookRecord(
          id: 'book2',
          bookIdentityKey: 'other',
          title: 'Other book',
        ),
      );

      await repo.saveTranslation(
        bookId: 'book2',
        chapterId: 'chapter1',
        result: result,
      );

      expect(await appDb.db.query('translations'), isEmpty);
      expect(await appDb.db.query('glossary_terms'), isEmpty);
      expect((await appDb.db.query('chapters')).single['content_status'], 'empty');
    });

    test('saves final scroll without restoring a removed shelf entry', () async {
      await repo.removeFromShelf('book1');

      await repo.saveReadingProgress(
        bookId: 'book1',
        chapterId: 'chapter1',
        chapterIdx: 1,
        scrollPercent: 0.75,
        scrollOffset: 240,
        markInHistory: false,
      );

      final book = (await appDb.db.query('books')).single;
      expect(book['in_history'], 0);
      expect(book['last_read_chapter_idx'], 1);
      expect(book['last_read_at'], isNotNull);
      final progress = (await repo.getReadingProgress('book1'))!;
      expect(progress.chapterId, 'chapter1');
      expect(progress.scrollPercent, 0.75);
      expect(progress.scrollOffset, 240);
    });

    test('marks history by default for existing callers', () async {
      await repo.removeFromShelf('book1');

      await repo.saveReadingProgress(
        bookId: 'book1',
        chapterId: 'chapter1',
        chapterIdx: 1,
        scrollPercent: 0.25,
      );

      expect((await repo.getBook('book1'))!.inHistory, isTrue);
      expect((await repo.getReadingProgress('book1'))!.scrollPercent, 0.25);
    });

    test('ignores reading progress after deleting the book', () async {
      await appDb.db.delete('books');

      await repo.saveReadingProgress(
        bookId: 'book1',
        chapterId: 'chapter1',
        chapterIdx: 1,
        scrollPercent: 0.5,
      );

      expect(await appDb.db.query('reading_progress'), isEmpty);
      expect(await appDb.db.query('books'), isEmpty);
    });

    test('saves scroll with a null chapter after deleting the chapter', () async {
      await appDb.db.delete('chapters');

      await repo.saveReadingProgress(
        bookId: 'book1',
        chapterId: 'chapter1',
        chapterIdx: 1,
        scrollPercent: 0.5,
        markInHistory: false,
      );

      final progress = (await repo.getReadingProgress('book1'))!;
      expect(progress.chapterId, isNull);
      expect(progress.scrollPercent, 0.5);
      expect((await repo.getBook('book1'))!.inHistory, isTrue);
    });
  });

  group('USR-01 bindPendingBook', () {
    const targetUrl = 'https://example.invalid/b/1';

    setUp(() async {
      await appDb.db.insert('sources', {
        'id': 's1',
        'name': 'Fixture source',
        'base_url': 'https://example.invalid',
        'rule_json': '{}',
      });
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_existing',
          sourceId: 's1',
          url: targetUrl,
          bookIdentityKey: 'target',
          title: 'Target',
          author: 'Target author',
          coverUrl: 'https://example.invalid/cover.jpg',
          genre: 'Target genre',
          status: 'completed',
          intro: 'Target intro',
          inHistory: true,
          lastReadAt: 200,
          bookmarkedAt: 100,
        ),
      );
      await repo.upsertChapters('bk_existing', const [
        ChapterRecord(
          id: 'target_chapter',
          bookId: 'bk_existing',
          idx: 1,
          title: 'Downloaded chapter',
          url: '$targetUrl/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'target_chapter',
        rawText: 'Sample original.',
        rawHash: 'target_hash',
      );
      await repo.saveTranslation(
        bookId: 'bk_existing',
        chapterId: 'target_chapter',
        result: const TranslationResult(
          translatedTitle: 'Sample title',
          paragraphs: ['Sample translation.'],
          newTerms: [],
          summary: '',
          model: 'test',
          tokensIn: 10,
          tokensOut: 20,
        ),
      );
      await repo.upsertBook(
        const BookRecord(
          id: 'imp_1',
          bookIdentityKey: 'imported',
          matchStatus: 'pending_match',
          title: 'Imported',
          lastReadChapterIdx: 120,
          inBookmark: true,
          notifyEnabled: true,
          lastReadAt: 100,
          bookmarkedAt: 300,
        ),
      );
      await repo.upsertGlossaryTermRecord(
        const GlossaryTermRecord(
          id: 'imported_term',
          bookId: 'imp_1',
          src: 'sample term',
          vi: 'Thuật ngữ mẫu',
        ),
      );
      await repo.upsertReplaceRule(
        const ReplaceRule(
          id: 'imported_rule',
          scope: 'book',
          bookId: 'imp_1',
          pattern: 'sample typo',
          replacement: 'Sample correction',
        ),
      );
    });

    test('merges a pending book into the target without losing downloaded data',
        () async {
      final chapters = await appDb.db.query('chapters');
      final raw = await appDb.db.query('chapter_raw');
      final translations = await appDb.db.query('translations');

      final resolvedId = await repo.bindPendingBook(
        bookId: 'imp_1',
        sourceId: 's1',
        url: targetUrl,
        title: ' Truyện Đích ',
        author: ' ',
        coverUrl: '',
      );

      expect(resolvedId, 'bk_existing');
      expect(await repo.getBook('imp_1'), isNull);
      expect(await appDb.db.query('books'), hasLength(1));
      expect(
        await appDb.db.query(
          'books',
          where: 'source_id = ? AND url = ?',
          whereArgs: ['s1', targetUrl],
        ),
        hasLength(1),
      );
      final merged = (await repo.getBook(resolvedId))!;
      expect(merged.title, 'Truyện Đích');
      expect(merged.author, 'Target author');
      expect(merged.coverUrl, 'https://example.invalid/cover.jpg');
      expect(merged.genre, 'Target genre');
      expect(merged.status, 'completed');
      expect(merged.intro, 'Target intro');
      expect(merged.matchStatus, 'matched');
      expect(merged.bookIdentityKey, 'target');
      expect(merged.totalChapters, 1);
      expect(merged.lastReadChapterIdx, 120);
      expect(merged.inHistory, isTrue);
      expect(merged.inBookmark, isTrue);
      expect(merged.notifyEnabled, isTrue);
      expect(merged.lastReadAt, 200);
      expect(merged.bookmarkedAt, 300);
      expect(await appDb.db.query('chapters'), chapters);
      expect(await appDb.db.query('chapter_raw'), raw);
      expect(await appDb.db.query('translations'), translations);
      final term =
          (await repo.listGlossaryTermRecords(bookId: resolvedId)).single;
      expect(term.id, 'imported_term');
      expect(term.vi, 'Thuật ngữ mẫu');
      final rule = (await repo.listReplaceRules(bookId: resolvedId)).single;
      expect(rule.id, 'imported_rule');
      expect(rule.replacement, 'Sample correction');
      expect(await appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('merges a source switch and cascades only the old downloaded content',
        () async {
      await appDb.db.update(
        'books',
        {'source_id': 's1', 'url': 'https://example.invalid/old/1'},
        where: 'id = ?',
        whereArgs: ['imp_1'],
      );
      await repo.upsertChapters('imp_1', const [
        ChapterRecord(
          id: 'old_chapter',
          bookId: 'imp_1',
          idx: 1,
          title: 'Old chapter',
          url: 'https://example.invalid/old/1/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'old_chapter',
        rawText: 'Old sample.',
        rawHash: 'old_hash',
      );
      for (final entry in {
        'imp_1': 'old_chapter',
        'bk_existing': 'target_chapter',
      }.entries) {
        await appDb.db.insert('reading_progress', {
          'book_id': entry.key,
          'chapter_id': entry.value,
          'updated_at': 100,
        });
        await appDb.db.insert('download_queue', {
          'id': 'queue_${entry.key}',
          'chapter_id': entry.value,
          'updated_at': 100,
        });
        await appDb.db.insert('render_cache', {
          'chapter_id': entry.value,
          'rules_version': 1,
          'rendered_text': 'Sample rendering.',
        });
      }

      final resolvedId = await repo.bindPendingBook(
        bookId: 'imp_1',
        sourceId: 's1',
        url: targetUrl,
      );

      expect(resolvedId, 'bk_existing');
      expect(await repo.getChapterContent('old_chapter'), isNull);
      final content = (await repo.getChapterContent('target_chapter'))!;
      expect(content.rawText, 'Sample original.');
      expect(content.translatedParagraphs, ['Sample translation.']);
      expect((await repo.getBook(resolvedId))!.lastReadChapterIdx, 120);
      expect(await repo.getReadingProgress('imp_1'), isNull);
      expect((await repo.getReadingProgress(resolvedId))!.chapterId,
          'target_chapter');
      expect((await appDb.db.query('download_queue')).single['chapter_id'],
          'target_chapter');
      expect((await appDb.db.query('render_cache')).single['chapter_id'],
          'target_chapter');
      expect(await repo.listGlossaryTerms(resolvedId), hasLength(1));
      expect(await repo.listReplaceRules(bookId: resolvedId), hasLength(1));
      expect(await appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    for (final targetLocked in [false, true]) {
      test('resolves duplicate terms and rules with targetLocked=$targetLocked',
          () async {
        await repo.upsertGlossaryTermRecord(
          GlossaryTermRecord(
            id: 'target_term',
            bookId: 'bk_existing',
            src: 'sample term',
            vi: 'Target value',
            locked: targetLocked,
          ),
        );
        await repo.upsertReplaceRule(
          const ReplaceRule(
            id: 'target_rule',
            scope: 'book',
            bookId: 'bk_existing',
            pattern: 'sample typo',
            replacement: 'Target correction',
          ),
        );
        await repo.upsertReplaceRule(
          const ReplaceRule(
            id: 'global_rule',
            scope: 'global',
            pattern: 'global typo',
            replacement: 'Global correction',
          ),
        );
        final globalRules = await appDb.db.query(
          'replace_rules',
          where: "scope = 'global'",
        );

        final resolvedId = await repo.bindPendingBook(
          bookId: 'imp_1',
          sourceId: 's1',
          url: targetUrl,
          author: ' New author ',
          coverUrl: ' https://example.invalid/new-cover.jpg ',
          genre: ' New genre ',
          status: ' ongoing ',
          intro: ' New intro ',
        );

        final term =
            (await repo.listGlossaryTermRecords(bookId: resolvedId)).single;
        expect(term.id, 'target_term');
        expect(term.vi, targetLocked ? 'Target value' : 'Thuật ngữ mẫu');
        expect(term.locked, isTrue);
        expect(await appDb.db.query('glossary_terms'), hasLength(1));
        final rules = await appDb.db.query(
          'replace_rules',
          where: "scope = 'book'",
        );
        expect(rules, hasLength(1));
        expect(rules.single['id'], 'target_rule');
        expect(rules.single['replacement'], 'Target correction');
        expect(
          await appDb.db.query('replace_rules', where: "scope = 'global'"),
          globalRules,
        );
        final merged = (await repo.getBook(resolvedId))!;
        expect(merged.author, 'New author');
        expect(merged.coverUrl, 'https://example.invalid/new-cover.jpg');
        expect(merged.genre, 'New genre');
        expect(merged.status, 'ongoing');
        expect(merged.intro, 'New intro');
        expect(await appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      });
    }

    test('keeps higher target progress and flags when the imported book is empty',
        () async {
      await appDb.db.update(
        'books',
        {
          'last_read_chapter_idx': 150,
          'in_bookmark': 1,
          'notify_enabled': 1,
        },
        where: 'id = ?',
        whereArgs: ['bk_existing'],
      );
      await appDb.db.update(
        'books',
        {
          'last_read_chapter_idx': 0,
          'in_bookmark': 0,
          'notify_enabled': 0,
          'last_read_at': null,
          'bookmarked_at': null,
        },
        where: 'id = ?',
        whereArgs: ['imp_1'],
      );

      final resolvedId = await repo.bindPendingBook(
        bookId: 'imp_1',
        sourceId: 's1',
        url: targetUrl,
      );

      final merged = (await repo.getBook(resolvedId))!;
      expect(merged.lastReadChapterIdx, 150);
      expect(merged.inHistory, isTrue);
      expect(merged.inBookmark, isTrue);
      expect(merged.notifyEnabled, isTrue);
      expect(merged.lastReadAt, 200);
      expect(merged.bookmarkedAt, 100);
    });

    test('rolls back the entire merge if deleting the redundant book fails',
        () async {
      final books = await appDb.db.query('books');
      final terms = await appDb.db.query('glossary_terms');
      final rules = await appDb.db.query('replace_rules');
      await appDb.db.execute('''
        CREATE TRIGGER reject_merge_delete BEFORE DELETE ON books
        WHEN OLD.id = 'imp_1'
        BEGIN
          SELECT RAISE(ABORT, 'Simulated merge failure');
        END;
      ''');

      await expectLater(
        repo.bindPendingBook(
          bookId: 'imp_1',
          sourceId: 's1',
          url: targetUrl,
          title: 'Changed title',
        ),
        throwsA(isA<Exception>()),
      );

      expect(await appDb.db.query('books'), books);
      expect(await appDb.db.query('glossary_terms'), terms);
      expect(await appDb.db.query('replace_rules'), rules);
      expect(await appDb.db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });

    test('returns the requested ID when the book no longer exists', () async {
      final resolvedId = await repo.bindPendingBook(
        bookId: 'missing',
        sourceId: 's1',
        url: targetUrl,
      );

      expect(resolvedId, 'missing');
      expect(await appDb.db.query('books'), hasLength(2));
    });

    test('returns the original ID and keeps content on a repeated binding',
        () async {
      const newUrl = 'https://example.invalid/b/2';
      final resolvedId = await repo.bindPendingBook(
        bookId: 'imp_1',
        sourceId: 's1',
        url: newUrl,
      );
      expect(resolvedId, 'imp_1');
      final bound = (await repo.getBook(resolvedId))!;
      expect(bound.sourceId, 's1');
      expect(bound.url, newUrl);
      expect(bound.matchStatus, 'matched');
      expect(bound.lastReadChapterIdx, 120);
      expect(bound.inBookmark, isTrue);
      expect(bound.notifyEnabled, isTrue);

      final chapters = await appDb.db.query('chapters');
      final raw = await appDb.db.query('chapter_raw');
      final translations = await appDb.db.query('translations');
      // Existing callers may continue to ignore the returned ID.
      await repo.bindPendingBook(
        bookId: 'bk_existing',
        sourceId: 's1',
        url: targetUrl,
      );
      expect(await appDb.db.query('chapters'), chapters);
      expect(await appDb.db.query('chapter_raw'), raw);
      expect(await appDb.db.query('translations'), translations);
    });
  });

  group('upsertBookPreservingState', () {
    setUp(() async {
      for (final sourceId in ['s1', 's2']) {
        await appDb.db.insert('sources', {
          'id': sourceId,
          'name': sourceId,
          'base_url': 'https://example.invalid',
          'rule_json': '{}',
        });
      }
    });

    test('returns the incoming ID for a new book', () async {
      final id = stableBookId('s1', 'https://example.invalid/book/1');
      final resolvedBookId = await repo.upsertBookPreservingState(
        BookRecord(
          id: id,
          sourceId: 's1',
          url: 'https://example.invalid/book/1',
          bookIdentityKey: 'new|author',
          title: 'New book',
        ),
      );

      expect(resolvedBookId, id);
      expect((await repo.getBook(id))!.title, 'New book');
    });

    test('resolves a legacy ID by source/URL and preserves state and children',
        () async {
      const legacy = BookRecord(
        id: 'bk_legacy_random_123',
        sourceId: 's1',
        url: 'https://example.invalid/book/1',
        bookIdentityKey: 'legacy|author',
        title: 'Old title',
        totalChapters: 100,
        latestChapterTitle: 'Chapter 100',
        inHistory: true,
        inBookmark: true,
        notifyEnabled: true,
        lastReadChapterIdx: 42,
        lastReadAt: 101,
        bookmarkedAt: 102,
        lastCheckAt: 103,
      );
      await repo.upsertBook(legacy);
      await repo.upsertChapters(legacy.id, const [
        ChapterRecord(
          id: 'legacy_chapter',
          bookId: 'bk_legacy_random_123',
          idx: 42,
          title: 'Chapter 42',
          url: 'https://example.invalid/book/1/42',
        ),
      ]);
      await repo.upsertBook(legacy);
      await repo.saveChapterRaw(
        chapterId: 'legacy_chapter',
        rawText: 'Sample original.',
        rawHash: 'raw_hash',
      );
      await appDb.db.insert('reading_progress', {
        'book_id': legacy.id,
        'chapter_id': 'legacy_chapter',
        'scroll_percent': 0.75,
        'updated_at': 101,
      });

      final incomingId = stableBookId('s1', legacy.url!);
      final resolvedBookId = await repo.upsertBookPreservingState(
        BookRecord(
          id: incomingId,
          sourceId: 's1',
          url: legacy.url,
          bookIdentityKey: 'incoming|author',
          title: 'Updated title',
          coverUrl: 'https://example.invalid/cover.jpg',
        ),
      );

      expect(resolvedBookId, legacy.id);
      final stored = (await repo.getBook(resolvedBookId))!;
      expect(stored.title, 'Updated title');
      expect(stored.coverUrl, 'https://example.invalid/cover.jpg');
      expect(stored.bookIdentityKey, legacy.bookIdentityKey);
      expect(stored.inHistory, isTrue);
      expect(stored.inBookmark, isTrue);
      expect(stored.notifyEnabled, isTrue);
      expect(stored.lastReadChapterIdx, 42);
      expect(stored.lastReadAt, 101);
      expect(stored.bookmarkedAt, 102);
      expect(stored.lastCheckAt, 103);
      expect(stored.totalChapters, 100);
      expect(stored.latestChapterTitle, 'Chapter 100');
      expect(await appDb.db.query('books'), hasLength(1));
      expect(await repo.getBook(incomingId), isNull);
      expect(await repo.listChapters(legacy.id), hasLength(1));
      expect((await repo.getChapterContent('legacy_chapter'))!.rawText,
          'Sample original.');
      expect((await repo.getReadingProgress(legacy.id))!.scrollPercent, 0.75);
    });

    test('matches normalized URLs only within the same source', () async {
      await repo.upsertBook(
        const BookRecord(
          id: 'legacy_normalized',
          sourceId: 's1',
          url: 'https://EXAMPLE.invalid:443/book/1/#old',
          bookIdentityKey: 'legacy',
          title: 'Legacy',
          inBookmark: true,
          lastReadChapterIdx: 42,
        ),
      );

      expect(
        await repo.getBookBySourceAndUrl(
          's2', 'https://example.invalid/book/1',
        ),
        isNull,
      );
      expect(
        await repo.getBookBySourceAndUrl(
          's1', 'https://example.invalid/book/2',
        ),
        isNull,
      );
      final id = await repo.upsertBookPreservingState(
        BookRecord(
          id: stableBookId('s1', 'https://example.invalid/book/1'),
          sourceId: 's1',
          url: 'https://example.invalid/book/1',
          bookIdentityKey: 'incoming',
          title: 'Updated',
        ),
      );

      expect(id, 'legacy_normalized');
      expect((await repo.getBook(id))!.lastReadChapterIdx, 42);
      expect((await repo.getBook(id))!.inBookmark, isTrue);
      expect(await appDb.db.query('books'), hasLength(1));
    });

    test('returns an existing ID without requiring a source or URL', () async {
      const book = BookRecord(
        id: 'local_book',
        bookIdentityKey: 'local',
        title: 'Local',
        inBookmark: true,
      );
      expect(await repo.upsertBookPreservingState(book), book.id);
      expect(await repo.upsertBookPreservingState(book), book.id);
      expect((await repo.getBook(book.id))!.inBookmark, isTrue);
      expect(await appDb.db.query('books'), hasLength(1));
    });
  });

  group('saveTranslation stable glossary IDs', () {
    const result = TranslationResult(
      translatedTitle: 'Translated sample',
      paragraphs: ['Sample translation.'],
      newTerms: [
        TranslationTerm(src: ' 术语 ', vi: ' Thuật ngữ ', type: 'term'),
        TranslationTerm(src: '术语', vi: 'Thuật ngữ', type: 'term'),
      ],
      summary: 'Sample summary.',
      model: 'test',
      tokensIn: 10,
      tokensOut: 20,
    );

    setUp(() async {
      await repo.upsertBook(
        const BookRecord(id: 'book1', bookIdentityKey: 'sample', title: 'Sample'),
      );
      await repo.upsertChapters('book1', const [
        ChapterRecord(
          id: 'chapter1',
          bookId: 'book1',
          idx: 1,
          title: 'Sample',
          url: 'https://example.invalid/book/1/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'chapter1',
        rawText: 'Sample original.',
        rawHash: 'sample_hash',
      );
    });

    test('uses the stable ID and saves repeated terms twice without duplicates',
        () async {
      for (var attempt = 0; attempt < 2; attempt++) {
        await repo.saveTranslation(
          bookId: 'book1',
          chapterId: 'chapter1',
          result: result,
        );
      }

      final terms = await appDb.db.query('glossary_terms');
      expect(terms, hasLength(1));
      expect(terms.single['id'], stableGlossaryId('book1', '术语'));
      expect(terms.single['id'], 'gl_book1_1f65f814ce678d0e');
      expect(terms.single['src'], '术语');
      expect(terms.single['vi'], 'Thuật ngữ');
      expect(await appDb.db.query('translations'), hasLength(1));
      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.translatedTitle, result.translatedTitle);
      expect(content.translatedParagraphs, result.paragraphs);
      expect(content.rawText, 'Sample original.');
    });

    test('ignores a conflicting glossary ID and commits the translation twice',
        () async {
      await appDb.db.insert('glossary_terms', {
        'id': stableGlossaryId('book1', '术语'),
        'book_id': 'book1',
        'src': 'different term',
        'vi': 'Existing value',
        'locked': 1,
      });
      await appDb.db.insert('render_cache', {
        'chapter_id': 'chapter1',
        'rules_version': 1,
        'rendered_text': 'Old rendering',
      });

      for (var attempt = 0; attempt < 2; attempt++) {
        await repo.saveTranslation(
          bookId: 'book1',
          chapterId: 'chapter1',
          result: result,
        );
      }

      final terms = await appDb.db.query('glossary_terms');
      expect(terms, hasLength(1));
      expect(terms.single['src'], 'different term');
      expect(terms.single['vi'], 'Existing value');
      expect(terms.single['locked'], 1);
      final content = (await repo.getChapterContent('chapter1'))!;
      expect(content.translatedParagraphs, result.paragraphs);
      expect(content.chapter.contentStatus, 'translated');
      expect(content.rawText, 'Sample original.');
      expect(await appDb.db.query('render_cache'), isEmpty);
    });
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
