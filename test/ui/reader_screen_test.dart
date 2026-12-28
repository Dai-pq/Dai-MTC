import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_reader',
        bookIdentityKey: 'truyen_doc_thu',
        title: 'Truyện Đọc Thử',
        author: 'Tác Giả Mẫu',
        intro: 'Giới thiệu mẫu cho màn Chi Tiết.',
        inBookmark: true,
      ),
    );
    await repo.upsertChapters('b_reader', const [
      ChapterRecord(
        id: 'ch_1',
        bookId: 'b_reader',
        idx: 1,
        title: 'Chương 1: Khởi đầu',
        url: 'https://example.test/b/1',
      ),
    ]);
    await repo.saveChapterRaw(
      chapterId: 'ch_1',
      rawText: 'Ta gặp tên lỗi dịch trên đường tới thành cổ.',
      rawHash: 'hash_ch_1',
    );
    await appDb.db.insert('replace_rules', {
      'id': 'rr_1',
      'scope': 'book',
      'book_id': 'b_reader',
      'pattern': 'tên lỗi dịch',
      'replacement': 'Lâm Phong',
      'is_regex': 0,
      'whole_word': 1,
      'case_sensitive': 0,
      'priority': 10,
      'is_enabled': 1,
      'created_at': 1,
    });
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets(
      'BookDetail opens Reader with non-destructive replace_rules and Settings sheet',
      (tester) async {
    final router = createAppRouter(initialLocation: '/book/b_reader');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(appDb)],
        child: MaterialApp.router(
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );
    await _waitFor(tester, find.text('Đọc ngay'));

    expect(find.text('Truyện Đọc Thử'), findsWidgets);
    expect(find.text('Đọc ngay'), findsOneWidget);

    await tester.tap(find.text('Đọc ngay'));
    await _waitFor(
      tester,
      find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'),
    );

    // Non-destructive replacement applied on screen
    expect(
      find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'),
      findsOneWidget,
    );

    // Verify raw text in SQLite is NOT mutated
    final rawRows = await tester.runAsync(
      () => appDb.db.query(
        'chapter_raw',
        where: 'chapter_id = ?',
        whereArgs: ['ch_1'],
      ),
    );
    expect(
      rawRows!.first['raw_text'],
      'Ta gặp tên lỗi dịch trên đường tới thành cổ.',
    );

    // Open Reader Settings sheet and toggle Lật trang mode
    await tester.tap(find.byTooltip('Cài đặt trình đọc'));
    await tester.pumpAndSettle();
    expect(find.text('Lật trang'), findsOneWidget);
    await tester.tap(find.text('Lật trang'));
    await tester.pumpAndSettle();
  });
}
