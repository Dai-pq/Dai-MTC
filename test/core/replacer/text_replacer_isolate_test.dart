import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/replacer/text_replacer_isolate.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';

class _FailingReplaceRule extends ReplaceRule {
  const _FailingReplaceRule({required this.exitWithoutResult})
      : super(id: 'failure', scope: 'global', pattern: 'a', replacement: 'X');

  final bool exitWithoutResult;

  @override
  bool get isEnabled {
    if (exitWithoutResult) Isolate.exit();
    throw StateError('Worker failure');
  }
}

void main() {
  const redosRules = [
    ReplaceRule(
      id: 'redos',
      scope: 'global',
      pattern: r'(a+)+$',
      replacement: 'X',
      isRegex: true,
      wholeWord: false,
    ),
  ];

  for (final exitWithoutResult in [false, true]) {
    test('returns error fallback on worker failure (exit: $exitWithoutResult)',
        () async {
      final rules = [_FailingReplaceRule(exitWithoutResult: exitWithoutResult)];
      final applied = await TextReplacerIsolate.applyInIsolate(
        sourceText: 'abc',
        rules: rules,
      );
      expect(applied.renderedText, 'abc');
      expect(applied.totalMatches, 0);
      expect(applied.skippedInvalidRuleIds, ['error']);

      final preview = await TextReplacerIsolate.previewAcrossChaptersInIsolate(
        chapterTexts: const {'sample': 'abc'},
        rules: rules,
      );
      expect(preview.totalMatches, 0);
      expect(preview.affectedChapters, 0);
      expect(preview.skippedInvalidRuleIds, ['error']);
    });
  }

  test('kills a ReDoS apply worker at its deadline and returns original text',
      () async {
    final sourceText = '${'a' * 34}!';
    final watch = Stopwatch()..start();
    final result = await TextReplacerIsolate.applyInIsolate(
      sourceText: sourceText,
      rules: redosRules,
      timeout: const Duration(milliseconds: 250),
    );
    watch.stop();

    expect(watch.elapsedMilliseconds, lessThan(1500));
    expect(result.renderedText, sourceText);
    expect(result.totalMatches, 0);
    expect(result.skippedInvalidRuleIds, contains('timeout'));

    final recovered = await TextReplacerIsolate.applyInIsolate(
      sourceText: 'aaaa',
      rules: redosRules,
    );
    expect(recovered.renderedText, 'X');
    expect(recovered.skippedInvalidRuleIds, isEmpty);
  });

  test('kills a ReDoS batch preview worker at its deadline', () async {
    final watch = Stopwatch()..start();
    final result = await TextReplacerIsolate.previewAcrossChaptersInIsolate(
      chapterTexts: {'sample': '${'a' * 34}!'},
      rules: redosRules,
      timeout: const Duration(milliseconds: 250),
    );
    watch.stop();

    expect(watch.elapsedMilliseconds, lessThan(1500));
    expect(result.totalMatches, 0);
    expect(result.affectedChapters, 0);
    expect(result.skippedInvalidRuleIds, contains('timeout'));
  });

  test('apply preserves book/global ordering and Unicode whole words', () async {
    const source = 'lỗi cũ, đừng thay từlỗi!';
    final result = await TextReplacerIsolate.applyInIsolate(
      sourceText: source,
      bookId: 'sample',
      rules: const [
        ReplaceRule(
          id: 'global',
          scope: 'global',
          pattern: 'chữ mới',
          replacement: 'chữ đúng',
        ),
        ReplaceRule(
          id: 'book',
          scope: 'book',
          bookId: 'sample',
          pattern: 'lỗi cũ',
          replacement: 'chữ mới',
        ),
        ReplaceRule(
          id: 'whole_word',
          scope: 'global',
          pattern: 'lỗi',
          replacement: 'sai',
        ),
      ],
    );

    expect(result.renderedText, 'chữ đúng, đừng thay từlỗi!');
    expect(result.totalMatches, 2);
    expect(result.skippedInvalidRuleIds, isEmpty);
    expect(source, 'lỗi cũ, đừng thay từlỗi!');
  });

  test('TextReplacerIsolate runs preview across chapters and computes stable rulesVersion',
      () async {
    const rules = [
      ReplaceRule(
        id: 'r1',
        scope: 'book',
        bookId: 'b1',
        pattern: 'tu 6',
        replacement: 'tu vi',
      ),
    ];

    final v1 = TextReplacerIsolate.computeRulesVersion(rules);
    final v2 = TextReplacerIsolate.computeRulesVersion(rules);
    expect(v1, v2);
    expect(v1, greaterThan(0));

    final preview = await TextReplacerIsolate.previewAcrossChaptersInIsolate(
      chapterTexts: const {
        'c1': 'Hắn có tu 6 cao thâm.',
        'c2': 'Hắn bị tù 6 năm.',
        'c3': 'Luyện tu 6 suốt đêm.',
      },
      rules: rules,
      bookId: 'b1',
    );
    expect(preview.totalMatches, 2);
    expect(preview.affectedChapters, 2);
    expect(preview.skippedInvalidRuleIds, isEmpty);
  });

  group('BookRepository.getRenderedTranslatedParagraphs cache', () {
    const bookId = 'b_paragraph_cache';
    const chapterId = 'ch_paragraph_cache';
    const paragraphs = ['split', 'erase', 'c'];
    const rendered = ['a\n\nb', '', 'c'];
    late AppDatabase appDb;
    late BookRepository repo;
    late int isolateRuns;

    Future<void> saveParagraphs(List<String> values) => repo.saveTranslation(
          bookId: bookId,
          chapterId: chapterId,
          result: TranslationResult(
            translatedTitle: 'Sample translation',
            paragraphs: values,
            newTerms: const [],
            summary: '',
            model: 'test',
            tokensIn: 0,
            tokensOut: 0,
          ),
        );

    Future<List<String>> renderParagraphs({
      List<String> values = paragraphs,
      String? id = chapterId,
      Duration timeout = const Duration(seconds: 3),
    }) =>
        repo.getRenderedTranslatedParagraphs(
          paragraphs: values,
          chapterId: id,
          bookId: bookId,
          isolateTimeout: timeout,
          onIsolateRun: () => isolateRuns++,
        );

    setUp(() async {
      appDb = await AppDatabase.openInMemory();
      addTearDown(appDb.close);
      repo = BookRepository(appDb.db);
      isolateRuns = 0;
      await repo.upsertBook(const BookRecord(
        id: bookId,
        bookIdentityKey: 'paragraph_cache',
        title: 'Sample book',
      ));
      await repo.upsertChapters(bookId, const [
        ChapterRecord(
          id: chapterId,
          bookId: bookId,
          idx: 1,
          title: 'Sample chapter',
          url: 'https://example.invalid/chapter',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: chapterId,
        rawText: 'raw split',
        rawHash: 'sample_hash',
      );
      await saveParagraphs(paragraphs);
      await repo.upsertReplaceRule(const ReplaceRule(
        id: 'split',
        scope: 'book',
        bookId: bookId,
        pattern: 'split',
        replacement: 'a\n\nb',
      ));
      await repo.upsertReplaceRule(const ReplaceRule(
        id: 'erase',
        scope: 'global',
        pattern: 'erase',
        replacement: '',
      ));
    });

    test('cache hit skips Isolate and preserves paragraph indices', () async {
      expect(await renderParagraphs(), rendered);
      expect(isolateRuns, 1);
      isolateRuns = 0;
      expect(await renderParagraphs(), rendered);
      expect(isolateRuns, 0);

      final rows = await appDb.db.query('render_cache');
      expect(rows, hasLength(1));
      final version = TextReplacerIsolate.computeRulesVersion(
        await repo.listReplaceRules(bookId: bookId),
      );
      expect(version, inInclusiveRange(0, 0x7fffffff));
      expect(rows.single['rules_version'], -(version + 1));
      expect(jsonDecode(rows.single['rendered_text']! as String), rendered);
      final content = await repo.getChapterContent(chapterId);
      expect(content!.translatedParagraphs, paragraphs);
      expect(content.rawText, 'raw split');
    });

    for (final rawFirst in [true, false]) {
      test('isolates flat and paragraph caches (raw first: $rawFirst)', () async {
        Future<String> renderRaw() => repo.getRenderedChapterText(
              chapterId: chapterId,
              sourceText: 'raw split',
              bookId: bookId,
            );

        if (rawFirst) {
          expect(await renderRaw(), 'raw a\n\nb');
          expect(await renderParagraphs(), rendered);
        } else {
          expect(await renderParagraphs(), rendered);
          expect(await renderRaw(), 'raw a\n\nb');
        }
        expect(isolateRuns, 1);
        isolateRuns = 0;
        expect(await renderParagraphs(), rendered);
        expect(await renderRaw(), 'raw a\n\nb');
        expect(isolateRuns, 0);
        var batchesRun = 0;
        expect(
          await repo.getRenderedChapterTextsBatch(
            chapterSourceTexts: const {chapterId: 'raw split'},
            bookId: bookId,
            onIsolateBatchRun: (count) => batchesRun += count,
          ),
          {chapterId: 'raw a\n\nb'},
        );
        expect(batchesRun, 0);
        final rows = await appDb.db.query('render_cache');
        expect(rows, hasLength(2));
        expect(
          rows.map((row) => (row['rules_version']! as int).isNegative),
          unorderedEquals([true, false]),
        );
      });
    }

    for (final invalidCache in ['not JSON', '{}', 'null', '["too short"]']) {
      test('recomputes invalid cache: $invalidCache', () async {
        await renderParagraphs();
        await appDb.db.update('render_cache', {'rendered_text': invalidCache});
        isolateRuns = 0;
        expect(await renderParagraphs(), rendered);
        expect(isolateRuns, 1);
        isolateRuns = 0;
        expect(await renderParagraphs(), rendered);
        expect(isolateRuns, 0);
      });
    }

    test('timeout is never cached and a later call can recover', () async {
      await repo.upsertReplaceRule(redosRules.single);
      final slowParagraphs = ['${'a' * 34}!'];
      for (var attempt = 0; attempt < 2; attempt++) {
        isolateRuns = 0;
        expect(
          await renderParagraphs(
            values: slowParagraphs,
            timeout: Duration.zero,
          ),
          slowParagraphs,
        );
        expect(isolateRuns, 1);
        expect(await appDb.db.query('render_cache'), isEmpty);
      }
      isolateRuns = 0;
      expect(await renderParagraphs(values: const ['aaaa']), ['X']);
      expect(isolateRuns, 1);
      isolateRuns = 0;
      expect(
        await renderParagraphs(values: const ['aaaa'], timeout: Duration.zero),
        ['X'],
      );
      expect(isolateRuns, 0);
    });

    for (final updateSingleParagraph in [true, false]) {
      test('invalidates on translation update (single: $updateSingleParagraph)',
          () async {
        await renderParagraphs();
        if (updateSingleParagraph) {
          await repo.updateTranslatedParagraph(
            chapterId: chapterId,
            paragraphIndex: 0,
            newParagraphText: 'updated split',
          );
        } else {
          await saveParagraphs(const ['updated split', 'erase', 'c']);
        }
        expect(await appDb.db.query('render_cache'), isEmpty);
        final content = await repo.getChapterContent(chapterId);
        expect(content!.translatedParagraphs, ['updated split', 'erase', 'c']);
        isolateRuns = 0;
        expect(
          await renderParagraphs(values: content.translatedParagraphs!),
          ['updated a\n\nb', '', 'c'],
        );
        expect(isolateRuns, 1);
        isolateRuns = 0;
        expect(
          await renderParagraphs(values: content.translatedParagraphs!),
          ['updated a\n\nb', '', 'c'],
        );
        expect(isolateRuns, 0);
        expect(content.rawText, 'raw split');
      });
    }

    test('rule changes invalidate paragraph cache by version', () async {
      await renderParagraphs();
      await repo.upsertReplaceRule(const ReplaceRule(
        id: 'split',
        scope: 'book',
        bookId: bookId,
        pattern: 'split',
        replacement: 'new',
      ));
      isolateRuns = 0;
      expect(await renderParagraphs(), ['new', '', 'c']);
      expect(isolateRuns, 1);
    });

    for (final id in <String?>[null, '', 'missing_chapter']) {
      test('renders without caching for chapter id: $id', () async {
        expect(await renderParagraphs(id: id), rendered);
        expect(await renderParagraphs(id: id), rendered);
        expect(isolateRuns, 2);
        expect(await appDb.db.query('render_cache'), isEmpty);
      });
    }

    test('chapter deletion cascades and later renders skip cache writes',
        () async {
      await renderParagraphs();
      await appDb.db.delete(
        'chapters',
        where: 'id = ?',
        whereArgs: [chapterId],
      );
      expect(await appDb.db.query('render_cache'), isEmpty);
      isolateRuns = 0;
      expect(await renderParagraphs(), rendered);
      expect(isolateRuns, 1);
      expect(await appDb.db.query('render_cache'), isEmpty);
    });
  });

  test('BookRepository.getRenderedChapterText caches in render_cache and invalidates on rule change',
      () async {
    final appDb = await AppDatabase.openInMemory();
    final repo = BookRepository(appDb.db);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_cache',
        bookIdentityKey: 'truyen_cache',
        title: 'Truyện Cache',
      ),
    );
    await repo.upsertChapters('b_cache', const [
      ChapterRecord(
        id: 'ch_cache',
        bookId: 'b_cache',
        idx: 1,
        title: 'Chương 1',
        url: 'https://example.test/c1',
      ),
    ]);

    await repo.upsertReplaceRule(
      const ReplaceRule(
        id: 'rr_cache',
        scope: 'book',
        bookId: 'b_cache',
        pattern: 'lỗi cũ',
        replacement: 'chữ đúng',
      ),
    );

    final rendered1 = await repo.getRenderedChapterText(
      chapterId: 'ch_cache',
      sourceText: 'Đây là lỗi cũ cần sửa.',
      bookId: 'b_cache',
    );
    expect(rendered1, 'Đây là chữ đúng cần sửa.');

    final cacheRows1 = await appDb.db.query('render_cache');
    expect(cacheRows1.length, 1);

    // Đổi quy tắc -> rules_version đổi -> cache tự cập nhật
    await repo.upsertReplaceRule(
      const ReplaceRule(
        id: 'rr_cache',
        scope: 'book',
        bookId: 'b_cache',
        pattern: 'lỗi cũ',
        replacement: 'chữ mới hơn',
      ),
    );
    final rendered2 = await repo.getRenderedChapterText(
      chapterId: 'ch_cache',
      sourceText: 'Đây là lỗi cũ cần sửa.',
      bookId: 'b_cache',
    );
    expect(rendered2, 'Đây là chữ mới hơn cần sửa.');

    // PERF-09 CAS race guard (#5): nếu bản dịch mới ghi đè trong lúc Isolate đang render bản cũ,
    // không được ghi kết quả cũ vào render_cache.
    await repo.saveTranslation(
      bookId: 'b_cache',
      chapterId: 'ch_cache',
      result: const TranslationResult(
        translatedTitle: 'Chương 1',
        paragraphs: ['Bản dịch CŨ lỗi cũ'],
        newTerms: [],
        summary: '',
        model: 'test',
        tokensIn: 0,
        tokensOut: 0,
      ),
    );
    Future<void>? concurrentWrite;
    final staleOut = await repo.getRenderedTranslatedParagraphs(
      paragraphs: const ['Bản dịch CŨ lỗi cũ'],
      chapterId: 'ch_cache',
      bookId: 'b_cache',
      onIsolateRun: () {
        // Ghi đè bản dịch mới trong lúc Isolate cũ đang chạy song song.
        concurrentWrite = repo.saveTranslation(
          bookId: 'b_cache',
          chapterId: 'ch_cache',
          result: const TranslationResult(
            translatedTitle: 'Chương 1',
            paragraphs: ['Bản dịch MỚI lỗi cũ'],
            newTerms: [],
            summary: '',
            model: 'test',
            tokensIn: 0,
            tokensOut: 0,
          ),
        );
      },
    );
    await concurrentWrite;
    expect(staleOut, const ['Bản dịch CŨ chữ mới hơn']);
    // Cache không bị ghi đè bản cũ -> lần đọc bản dịch mới phải render đúng bản mới.
    final freshOut = await repo.getRenderedTranslatedParagraphs(
      paragraphs: const ['Bản dịch MỚI lỗi cũ'],
      chapterId: 'ch_cache',
      bookId: 'b_cache',
    );
    expect(freshOut, const ['Bản dịch MỚI chữ mới hơn']);

    await appDb.close();
  });
}
