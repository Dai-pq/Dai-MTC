import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/workers/new_chapter_checker.dart';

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

  test('detects genuine new chapter and updates DB metadata', () async {
    await repo.upsertBook(
      const BookRecord(
        id: 'b_notify_1',
        bookIdentityKey: 'kien-dao|tac-gia',
        title: 'Kiếm Đạo',
        url: '/book/kiem-dao',
        totalChapters: 120,
        latestChapterTitle: 'Chương 120: Khởi hành',
        notifyEnabled: true,
      ),
    );

    final checker = NewChapterChecker(
      db: appDb.db,
      fetcher: (book) async => const BookDetailSnapshot(
        latestChapterTitle: 'Chương 121: Đại chiến',
        totalChapters: 121,
      ),
    );

    final report = await checker.checkNotifiableBooks();
    expect(report.checkedCount, 1);
    expect(report.errorsByBookId, isEmpty);
    expect(report.updates, hasLength(1));
    expect(report.updates.first.newLatestTitle, 'Chương 121: Đại chiến');
    expect(report.updates.first.estimatedNewCount, 1);

    final updated = await repo.getBook('b_notify_1');
    expect(updated!.totalChapters, 121);
    expect(updated.latestChapterTitle, 'Chương 121: Đại chiến');
    expect(updated.lastCheckAt, isNotNull);
  });

  test('ignores Chinese & Vietnamese author notices (no false notification)', () async {
    expect(NewChapterChecker.isAuthorNotice('请假条：今天停更一天'), isTrue);
    expect(NewChapterChecker.isAuthorNotice('上架感言'), isTrue);
    expect(NewChapterChecker.isAuthorNotice('Thông báo xin nghỉ 1 hôm'), isTrue);
    expect(NewChapterChecker.isAuthorNotice('Chương 122: Đột phá'), isFalse);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_notify_2',
        bookIdentityKey: 'tu-tien|tac-gia',
        title: 'Tu Tiên Ký',
        url: '/book/tu-tien',
        totalChapters: 50,
        latestChapterTitle: 'Chương 50: Kết đan',
        notifyEnabled: true,
      ),
    );

    final checker = NewChapterChecker(
      db: appDb.db,
      fetcher: (_) async => const BookDetailSnapshot(
        latestChapterTitle: '请假一天，明天双更',
        totalChapters: 51,
      ),
    );

    final report = await checker.checkNotifiableBooks();
    expect(report.checkedCount, 1);
    expect(report.updates, isEmpty);

    // Không ghi đè latestChapterTitle bằng thông báo xin nghỉ.
    final unchanged = await repo.getBook('b_notify_2');
    expect(unchanged!.latestChapterTitle, 'Chương 50: Kết đan');
    expect(unchanged.totalChapters, 50);
  });

  test('skips pending_match books and isolates per-book network errors', () async {
    await repo.upsertBook(
      const BookRecord(
        id: 'b_pending',
        bookIdentityKey: 'pending|',
        matchStatus: 'pending_match',
        title: 'Chưa khớp nguồn',
        notifyEnabled: true,
      ),
    );
    await repo.upsertBook(
      const BookRecord(
        id: 'b_fail',
        bookIdentityKey: 'fail|',
        title: 'Truyện lỗi mạng',
        url: '/book/fail',
        totalChapters: 10,
        notifyEnabled: true,
      ),
    );
    await repo.upsertBook(
      const BookRecord(
        id: 'b_ok',
        bookIdentityKey: 'ok|',
        title: 'Truyện OK',
        url: '/book/ok',
        totalChapters: 10,
        latestChapterTitle: 'Chương 10',
        notifyEnabled: true,
      ),
    );

    final checker = NewChapterChecker(
      db: appDb.db,
      fetcher: (book) async {
        if (book.id == 'b_fail') {
          throw Exception('Timeout 15s');
        }
        return const BookDetailSnapshot(
          latestChapterTitle: 'Chương 11',
          totalChapters: 11,
        );
      },
    );

    final report = await checker.checkNotifiableBooks();
    expect(report.checkedCount, 2); // bỏ qua b_pending
    expect(report.errorsByBookId.containsKey('b_fail'), isTrue);
    expect(report.updates.map((u) => u.bookId), ['b_ok']);
  });
}
