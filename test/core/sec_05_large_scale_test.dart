import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/exporter/epub_exporter.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/translator/vietphrase_dictionary_store.dart';
import 'package:open_novel_ai/core/translator/vietphrase_engine.dart';

void main() {
  test('searchChaptersInBook handles 300+ chapters accurately for ASCII, CJK, and Vietnamese case-folding',
      () async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);
    final repo = BookRepository(appDb.db);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_long',
        bookIdentityKey: 'long|book',
        title: 'Truyện Dài Mẫu',
      ),
    );

    final chapters = List<ChapterRecord>.generate(
      320,
      (i) => ChapterRecord(
        id: 'ch_long_${i + 1}',
        bookId: 'b_long',
        idx: i + 1,
        title: 'Chương ${i + 1}',
        url: 'https://example.invalid/long/${i + 1}',
      ),
    );
    await repo.upsertChapters('b_long', chapters);

    for (var i = 1; i <= 320; i++) {
      final rawText = i == 250
          ? '林风在秘境中发现上古灵剑。'
          : (i == 310
              ? 'Guild Master appears in chapter 310.'
              : 'Nội dung thường của chương $i.');
      await repo.saveChapterRaw(
        chapterId: 'ch_long_$i',
        rawText: rawText,
        rawHash: 'hash_$i',
      );
      if (i == 275) {
        await repo.saveTranslation(
          bookId: 'b_long',
          chapterId: 'ch_long_$i',
          result: const TranslationResult(
            translatedTitle: 'Chương 275: Đột Phá',
            paragraphs: ['Đột phá cảnh giới Trúc Cơ thành công rực rỡ.'],
            newTerms: [],
            summary: '',
            model: 'mock',
            tokensIn: 10,
            tokensOut: 10,
          ),
        );
      }
    }

    // ASCII case-insensitive (SQLite LIKE path).
    final asciiHits = await repo.searchChaptersInBook(
      bookId: 'b_long',
      query: 'guild master',
    );
    expect(asciiHits.map((h) => h.chapterIdx), [310]);

    // CJK exact (SQLite LIKE path).
    final cjkHits = await repo.searchChaptersInBook(
      bookId: 'b_long',
      query: '上古灵剑',
    );
    expect(cjkHits.map((h) => h.chapterIdx), [250]);

    // Vietnamese accented case-folding (paged batch path: 'đột phá' matches 'Đột phá').
    final vnHits = await repo.searchChaptersInBook(
      bookId: 'b_long',
      query: 'đột phá',
    );
    expect(vnHits.map((h) => h.chapterIdx), [275]);
    expect(vnHits.single.isFromTranslation, isTrue);
  });

  test('EpubExporter batches replace_rules across 260 uncached chapters in 1 Isolate instead of 260',
      () async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);
    final repo = BookRepository(appDb.db);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_epub_batch',
        bookIdentityKey: 'epub|batch',
        title: 'Truyện Xuất Batch',
      ),
    );
    await repo.upsertReplaceRule(
      const ReplaceRule(
        id: 'r_batch_1',
        scope: 'book',
        bookId: 'b_epub_batch',
        pattern: 'Lâm Phông',
        replacement: 'Lâm Phong',
      ),
    );

    const chapterCount = 260;
    final chapters = List<ChapterRecord>.generate(
      chapterCount,
      (i) => ChapterRecord(
        id: 'ch_ep_${i + 1}',
        bookId: 'b_epub_batch',
        idx: i + 1,
        title: 'Chương ${i + 1}',
        url: 'https://example.invalid/ep/${i + 1}',
      ),
    );
    await repo.upsertChapters('b_epub_batch', chapters);
    for (var i = 1; i <= chapterCount; i++) {
      await repo.saveChapterRaw(
        chapterId: 'ch_ep_$i',
        rawText: 'Chương $i: Lâm Phông bước vào sơn cốc.',
        rawHash: 'ep_hash_$i',
      );
    }

    var isolateBatches = 0;
    final export = await EpubExporter.exportBookToBytes(
      repo: repo,
      bookId: 'b_epub_batch',
      replaceBatchSize: 300,
      onReplaceIsolateBatchRun: (count) => isolateBatches = count,
    );

    expect(export.chapterCount, chapterCount);
    expect(isolateBatches, 1);
    final cachedRows = await appDb.db.query('render_cache');
    expect(cachedRows, hasLength(chapterCount));
    expect(cachedRows.first['rendered_text'], contains('Lâm Phong'));
    expect(cachedRows.first['rendered_text'], isNot(contains('Lâm Phông')));
  });

  test('VietPhraseDictionaryStore parses in background isolate and enforces file size cap',
      () async {
    final tmpDir = Directory.systemTemp.createTempSync('vp_sec05_');
    addTearDown(() async => tmpDir.delete(recursive: true));

    final store = VietPhraseDictionaryStore(
      customDirectory: tmpDir,
      maxFileBytes: 128,
    );

    final smallFile = File('${tmpDir.path}/small_vp.txt')
      ..writeAsStringSync('灵剑=linh kiếm\n修仙=tu tiên\n');
    final savedCount =
        await store.saveLayerFile(VietPhraseLayer.vietPhrase, smallFile.path);
    expect(savedCount, 2);

    final stats = await store.loadStats();
    expect(stats.vietPhraseCount, 2);
    final dict = await store.loadDictionary();
    expect(dict.vietPhraseCount, 2);
    final translated = await VietPhraseEngine(dictionary: dict).translate(
      const TranslationRequest(
        rawTitle: '灵剑',
        paragraphs: ['灵剑修仙'],
        sourceLang: 'zh',
      ),
    );
    expect(translated.paragraphs.single.toLowerCase(), contains('linh kiếm'));

    final oversizedFile = File('${tmpDir.path}/oversized_vp.txt')
      ..writeAsStringSync('a=b\n' * 60);
    await expectLater(
      store.saveLayerFile(VietPhraseLayer.vietPhrase, oversizedFile.path),
      throwsA(isA<FormatException>()),
    );
  });
}
