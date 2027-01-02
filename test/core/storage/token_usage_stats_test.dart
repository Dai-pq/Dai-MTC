import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MultiChunkFakeEngine implements TranslationEngine {
  _MultiChunkFakeEngine({this.emitNewTermOnCall});

  final int? emitNewTermOnCall;
  int calls = 0;

  @override
  String get engineId => 'fake-perf11';

  @override
  bool get requiresApiKey => false;

  @override
  Stream<String> translateStream(TranslationRequest request) async* {
    final res = await translate(request);
    yield res.paragraphs.join('\n');
  }

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    calls++;
    final newTerms = calls == emitNewTermOnCall
        ? const [
            TranslationTerm(src: '秘境', vi: 'Bí Cảnh', type: 'place'),
          ]
        : const <TranslationTerm>[];
    return TranslationResult(
      translatedTitle: request.rawTitle,
      paragraphs: [
        for (var i = 0; i < request.paragraphs.length; i++)
          'Đoạn dịch hợp lệ số ${calls}_$i đã hoàn chỉnh.',
      ],
      newTerms: newTerms,
      summary: 'Tóm tắt $calls',
      model: engineId,
      tokensIn: 100,
      tokensOut: 100,
    );
  }
}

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

  test('SQL GROUP BY getTokenUsageSummary aggregates 2,000 translations quickly and picks latest model',
      () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    final repo = BookRepository(db.db);

    const bookCount = 20;
    const chaptersPerBook = 100;
    final baseTs = DateTime(2026, 12, 20, 10, 0).millisecondsSinceEpoch;

    await db.db.transaction((txn) async {
      for (var b = 0; b < bookCount; b++) {
        await txn.insert('books', {
          'id': 'bk_$b',
          'book_identity_key': 'bk_$b|author',
          'title': 'Truyện $b',
          'author': 'Tác giả $b',
        });
        for (var c = 1; c <= chaptersPerBook; c++) {
          final chId = 'bk_${b}_c_$c';
          await txn.insert('chapters', {
            'id': chId,
            'book_id': 'bk_$b',
            'idx': c,
            'title': 'Chương $c',
            'url': '/bk/$b/$c',
          });
          final isLatest = c == chaptersPerBook;
          await txn.insert('translations', {
            'chapter_id': chId,
            'translated_title': 'Chương $c',
            'paragraphs_json': '["nội dung"]',
            'model': isLatest ? 'gemini-3.5-flash-latest' : 'vietphrase-offline',
            'tokens_in': isLatest ? 500 : 10,
            'tokens_out': isLatest ? 600 : 20,
            'created_at': baseTs + ((c % 10) * 86400000) + c,
          });
        }
      }
    });

    final sw = Stopwatch()..start();
    final summary = await repo.getTokenUsageSummary(recentDays: 7);
    sw.stop();
    debugPrint(
      '[PERF-08 Q5 SQL GROUP BY] 2,000 translations -> ${sw.elapsedMilliseconds} ms '
      '(${summary.byBook.length} books, ${summary.recentDays.length} days)',
    );

    expect(summary.translatedChapters, bookCount * chaptersPerBook);
    expect(summary.byBook.length, bookCount);
    expect(summary.recentDays.length, 7);
    expect(summary.byModel['gemini-3.5-flash-latest']?.tokensIn, 20 * 500);
    expect(summary.byModel['vietphrase-offline']?.tokensOut, 20 * 99 * 20);
    expect(sw.elapsedMilliseconds, lessThan(2000));
  });

  test('TranslationPipeline caches GlossaryAhoCorasickMatcher across chunks until glossary grows (PERF-11)',
      () async {
    final engineStatic = _MultiChunkFakeEngine();
    final pipelineStatic = TranslationPipeline(
      engine: engineStatic,
      maxCharsPerChunk: 40,
    );
    var rebuildsStatic = 0;
    await pipelineStatic.translateChapter(
      TranslationRequest(
        rawTitle: 'Chương 1',
        sourceLang: 'zh',
        paragraphs: List<String>.filled(4, '韩立在青元门修炼长剑已经十年整了。' * 2),
        glossary: const [
          TranslationTerm(src: '韩立', vi: 'Hàn Lập', type: 'character'),
          TranslationTerm(src: '青元门', vi: 'Thanh Nguyên Môn', type: 'sect'),
        ],
      ),
      onGlossaryMatcherRebuilt: () => rebuildsStatic++,
    );
    expect(engineStatic.calls, 4);
    expect(rebuildsStatic, 1);

    final engineGrowing = _MultiChunkFakeEngine(emitNewTermOnCall: 2);
    final pipelineGrowing = TranslationPipeline(
      engine: engineGrowing,
      maxCharsPerChunk: 40,
    );
    var rebuildsGrowing = 0;
    await pipelineGrowing.translateChapter(
      TranslationRequest(
        rawTitle: 'Chương 1',
        sourceLang: 'zh',
        paragraphs: List<String>.filled(4, '韩立在青元门秘境修炼长剑已经十年整了。' * 2),
        glossary: const [
          TranslationTerm(src: '韩立', vi: 'Hàn Lập', type: 'character'),
        ],
      ),
      onGlossaryMatcherRebuilt: () => rebuildsGrowing++,
    );
    expect(engineGrowing.calls, 4);
    expect(rebuildsGrowing, 2);
  });
}
