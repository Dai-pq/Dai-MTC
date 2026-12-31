import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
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

    await appDb.close();
  });
}
