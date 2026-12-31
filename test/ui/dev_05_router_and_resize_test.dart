import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/main.dart';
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
  test('resolveScrollRestoreTarget uses scrollPercent when paged pageIndex mismatches scroll pixels', () {
    // Paged mode saved page 5 (scrollOffset=5.0) at 50% progress; reopened in Scroll mode (max=2000px).
    expect(
      ReaderScreen.resolveScrollRestoreTarget(
        scrollOffset: 5.0,
        scrollPercent: 0.5,
        maxScrollExtent: 2000.0,
      ),
      closeTo(1000.0, 0.01),
    );

    // Normal Scroll mode reopen with matching viewport preserves exact pixel offset.
    expect(
      ReaderScreen.resolveScrollRestoreTarget(
        scrollOffset: 820.0,
        scrollPercent: 0.4,
        maxScrollExtent: 2000.0,
      ),
      closeTo(820.0, 0.01),
    );

    // Rotation changed maxScrollExtent from 3000 to 1800: 1500px vs 900px (>5% gap) -> restore 50%.
    expect(
      ReaderScreen.resolveScrollRestoreTarget(
        scrollOffset: 1500.0,
        scrollPercent: 0.5,
        maxScrollExtent: 1800.0,
      ),
      closeTo(900.0, 0.01),
    );

    // Backup restore with scrollOffset=0.0 and scrollPercent=0.6 -> restore 60%.
    expect(
      ReaderScreen.resolveScrollRestoreTarget(
        scrollOffset: 0.0,
        scrollPercent: 0.6,
        maxScrollExtent: 1000.0,
      ),
      closeTo(600.0, 0.01),
    );
  });

  testWidgets('OpenNovelAiApp keeps current route across parent rebuilds', (tester) async {
    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
    });
    addTearDown(() async => tester.runAsync(() => appDb.close()));

    late StateSetter rebuildParent;
    var tick = 0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: StatefulBuilder(
          builder: (context, setState) {
            rebuildParent = setState;
            return OpenNovelAiApp(
              initialLocation: tick >= 0 ? '/library' : '/settings',
            );
          },
        ),
      ),
    );
    await _waitFor(tester, find.text('Cài Đặt'));

    // Navigate to Cài Đặt (/settings).
    await tester.tap(find.text('Cài Đặt'));
    await _waitFor(tester, find.text('Cài Đặt & AI'));
    expect(find.text('Cài Đặt & AI'), findsOneWidget);

    // Trigger multiple parent rebuilds (simulating theme/window/media rebuilds).
    rebuildParent(() => tick++);
    await tester.pump();
    rebuildParent(() => tick++);
    await tester.pump();

    // Must remain on /settings instead of resetting to /library.
    expect(find.text('Cài Đặt & AI'), findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('ReaderScreen restores ~50% scroll position when saved offset was paged page index',
      (tester) async {
    late AppDatabase appDb;
    late BookRepository repo;
    final longBody = List<String>.generate(
      80,
      (i) => 'Đoạn số ${i + 1}: Nội dung giả lập đủ dài để tạo thanh cuộn dọc rõ rệt trên màn hình đọc truyện.',
    ).join('\n\n');

    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
      repo = BookRepository(appDb.db);
      await repo.upsertBook(
        const BookRecord(
          id: 'b_dev05',
          bookIdentityKey: 'dev05|book',
          title: 'Truyện DEV-05',
        ),
      );
      await repo.upsertChapters('b_dev05', const [
        ChapterRecord(
          id: 'ch_dev05_1',
          bookId: 'b_dev05',
          idx: 1,
          title: 'Chương 1',
          url: 'https://example.invalid/dev05/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'ch_dev05_1',
        rawText: longBody,
        rawHash: 'hash_dev05',
      );
      // Simulate progress saved in Paged mode (page 5 = 50%).
      await repo.saveReadingProgress(
        bookId: 'b_dev05',
        chapterId: 'ch_dev05_1',
        chapterIdx: 1,
        scrollPercent: 0.5,
        scrollOffset: 5.0,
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
          home: const ReaderScreen(bookId: 'b_dev05', chapterId: 'ch_dev05_1'),
        ),
      ),
    );

    await _waitFor(tester, find.textContaining('Đoạn số 1:'));
    await tester.pump();
    await tester.pump();

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final maxExtent = scrollable.position.maxScrollExtent;
    expect(maxExtent, greaterThan(500));
    expect(scrollable.position.pixels, closeTo(maxExtent * 0.5, 10.0));

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
