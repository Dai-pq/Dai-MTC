import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/replacer/text_replacer_isolate.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';

void main() {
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
