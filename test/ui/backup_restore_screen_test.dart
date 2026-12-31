import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/backup_service.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/settings/backup_restore_screen.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
  }
}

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

  testWidgets(
      'Shows explicit backup scope notice (excludes chapters/translations and API keys)',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: BackupRestoreScreen()),
      ),
    );
    await tester.pump();

    expect(find.textContaining('Không sao lưu: nội dung chương đã tải/đã dịch'),
        findsOneWidget);
    expect(find.textContaining('API Key và Cookie Cloudflare'), findsOneWidget);
    expect(
      find.textContaining('cần nhập lại API Key và tải/dịch lại chương'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final stale in [false, true]) {
    testWidgets(
        stale
            ? 'Restore allows a stale running queue item after a crash'
            : 'Restore blocks a fresh running queue item without changing data',
        (tester) async {
      final backup = await tester.runAsync(() async {
        await repo.upsertBook(
          const BookRecord(
            id: 'b_backup',
            bookIdentityKey: 'backup|test',
            title: 'Tiêu đề từ bản sao lưu',
          ),
        );
        final exported = await BackupService.exportBackup(appDb.db);
        await appDb.db.update(
          'books',
          {'title': 'Tiêu đề hiện tại'},
          where: 'id = ?',
          whereArgs: ['b_backup'],
        );
        await repo.upsertChapters('b_backup', const [
          ChapterRecord(
            id: 'ch_backup',
            bookId: 'b_backup',
            idx: 1,
            title: 'Chương mẫu',
            url: 'https://backup.invalid/chapter/1',
          ),
        ]);
        await repo.saveChapterRaw(
          chapterId: 'ch_backup',
          rawText: 'Đoạn văn mẫu để kiểm tra khôi phục.',
          rawHash: 'hash_backup',
        );
        final updatedAt = DateTime.now()
            .subtract(stale ? const Duration(minutes: 5) : Duration.zero)
            .millisecondsSinceEpoch;
        await appDb.db.insert('download_queue', {
          'id': 'queue_backup',
          'chapter_id': 'ch_backup',
          'action': 'translate',
          'status': 'running',
          'updated_at': updatedAt,
        });
        return exported.jsonText;
      });
      final booksBefore = await tester.runAsync(() => appDb.db.query('books'));
      final queueBefore =
          await tester.runAsync(() => appDb.db.query('download_queue'));
      final rawBefore =
          await tester.runAsync(() => appDb.db.query('chapter_raw'));

      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(appDb),
            secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          ],
          child: const MaterialApp(home: BackupRestoreScreen()),
        ),
      );
      await tester.enterText(find.byType(TextField), backup!);
      tester.testTextInput.hide();
      await tester.pump();
      final restoreButton = find.ancestor(
        of: find.text('Khôi phục dữ liệu'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      );
      await tester.ensureVisible(restoreButton);
      await tester.tap(restoreButton);

      const blockedMessage =
          'Không thể khôi phục sao lưu khi hàng đợi tải/dịch đang chạy. Hãy tạm dừng hàng đợi trước rồi thử lại.';
      final resultMessage = stale
          ? find.textContaining('Khôi phục thành công: 1 truyện')
          : find.text(blockedMessage);
      await _waitFor(tester, resultMessage);
      expect(resultMessage, findsOneWidget);
      expect(tester.widget<FilledButton>(restoreButton).onPressed, isNotNull);

      final booksAfter = await tester.runAsync(() => appDb.db.query('books'));
      if (stale) {
        expect(booksAfter!.single['title'], 'Tiêu đề từ bản sao lưu');
        expect(find.text(blockedMessage), findsNothing);
      } else {
        expect(booksAfter, booksBefore);
        expect(find.textContaining('Khôi phục thành công:'), findsNothing);
      }
      expect(
        await tester.runAsync(() => appDb.db.query('download_queue')),
        queueBefore,
      );
      expect(
        await tester.runAsync(() => appDb.db.query('chapter_raw')),
        rawBefore,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
