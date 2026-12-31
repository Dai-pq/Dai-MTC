import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/reader/reader_screen.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets(
      'Long-pressing translated paragraph opens exact original index even when replace_rules inserts \\n\\n or empties a paragraph',
      (tester) async {
    late AppDatabase appDb;
    late BookRepository repo;

    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
      repo = BookRepository(appDb.db);
      await repo.upsertBook(
        const BookRecord(
          id: 'b_usr02',
          bookIdentityKey: 'usr02|book',
          title: 'Truyện USR-02',
        ),
      );
      await repo.upsertChapters('b_usr02', const [
        ChapterRecord(
          id: 'ch_usr02_1',
          bookId: 'b_usr02',
          idx: 1,
          title: 'Chương 1',
          url: 'https://example.invalid/usr02/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'ch_usr02_1',
        rawText: '原文一\n原文二\n原文三\n原文四',
        rawHash: 'hash_usr02',
      );
      await repo.saveTranslation(
        bookId: 'b_usr02',
        chapterId: 'ch_usr02_1',
        result: const TranslationResult(
          translatedTitle: 'Chương 1: Kiểm thử lệch đoạn',
          paragraphs: [
            'Đoạn một có MARKER giữa câu.',
            'DELETE_ME',
            'Đoạn ba cần dịch lại.',
            'Đoạn bốn cuối chương.',
          ],
          newTerms: [],
          summary: '',
          model: 'mock',
          tokensIn: 10,
          tokensOut: 10,
        ),
      );
      await repo.upsertReplaceRule(
        const ReplaceRule(
          id: 'r_insert_newline',
          scope: 'book',
          bookId: 'b_usr02',
          pattern: 'MARKER',
          replacement: 'phần A\n\nphần B',
        ),
      );
      await repo.upsertReplaceRule(
        const ReplaceRule(
          id: 'r_empty_para',
          scope: 'book',
          bookId: 'b_usr02',
          pattern: 'DELETE_ME',
          replacement: '',
        ),
      );
    });
    addTearDown(() async => tester.runAsync(() => appDb.close()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ReaderScreen(bookId: 'b_usr02', chapterId: 'ch_usr02_1'),
        ),
      ),
    );

    await _waitFor(tester, find.text('Đoạn ba cần dịch lại.'));
    expect(find.text('Đoạn ba cần dịch lại.'), findsOneWidget);
    expect(find.text('DELETE_ME'), findsNothing);
    expect(find.textContaining('phần A\n\nphần B'), findsOneWidget);

    // Long-press paragraph index 2 ("Đoạn ba cần dịch lại.") -> must open dialog for [3], not [2] or [4].
    await tester.longPress(find.text('Đoạn ba cần dịch lại.'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Dịch lại đoạn [3]'), findsOneWidget);
    expect(find.text('原文三'), findsOneWidget);

    await tester.tap(find.text('Hủy'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
