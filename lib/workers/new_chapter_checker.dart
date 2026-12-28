import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../core/storage/book_repository.dart';

/// Ảnh chụp metadata nhẹ từ trang chi tiết truyện (không tải toàn bộ mục lục).
class BookDetailSnapshot {
  const BookDetailSnapshot({
    this.latestChapterTitle,
    this.totalChapters,
    this.status,
  });

  final String? latestChapterTitle;
  final int? totalChapters;
  final String? status;
}

class NewChapterUpdate {
  const NewChapterUpdate({
    required this.bookId,
    required this.bookTitle,
    required this.previousLatestTitle,
    required this.newLatestTitle,
    required this.previousTotalChapters,
    required this.newTotalChapters,
  });

  final String bookId;
  final String bookTitle;
  final String? previousLatestTitle;
  final String? newLatestTitle;
  final int previousTotalChapters;
  final int newTotalChapters;

  int get estimatedNewCount {
    final diff = newTotalChapters - previousTotalChapters;
    return diff > 0 ? diff : 1;
  }
}

class NewChapterCheckReport {
  const NewChapterCheckReport({
    required this.checkedCount,
    required this.updates,
    required this.errorsByBookId,
  });

  final int checkedCount;
  final List<NewChapterUpdate> updates;
  final Map<String, String> errorsByBookId;
}

typedef BookDetailSnapshotFetcher = Future<BookDetailSnapshot> Function(
  BookRecord book,
);

/// Bộ kiểm tra chương mới tối ưu băng thông (SPEC.md & PLAN_REVIEW.md):
/// - Chỉ tải trang chi tiết/metadata (không tải full TOC nếu chưa có thay đổi).
/// - Lọc thông báo tác giả / xin nghỉ (`请假`, `感言`, `单章`, `Thông báo`, ...) để tránh báo giả.
class NewChapterChecker {
  NewChapterChecker({
    required this.db,
    required this.fetcher,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Database db;
  final BookDetailSnapshotFetcher fetcher;
  final DateTime Function() _clock;

  static final RegExp _authorNoticePattern = RegExp(
    r'(请假|感言|单章|推书|新书|通告|通知|公告|致歉|说明|'
    r'thông báo|tác giả nói|xin nghỉ|cáo lỗi|lảm nhảm|tâm sự)',
    caseSensitive: false,
  );

  /// Nhận diện tiêu đề chương đặc biệt / thông báo tác giả (không phải chương truyện thật).
  static bool isAuthorNotice(String? title) {
    if (title == null) return false;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return false;
    return _authorNoticePattern.hasMatch(trimmed);
  }

  static String _normalizeTitle(String? title) {
    if (title == null) return '';
    return title.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  }

  /// Kiểm tra 1 bộ truyện cụ thể và cập nhật `last_check_at`, `latest_chapter_title`, `total_chapters`.
  Future<NewChapterUpdate?> checkBook(BookRecord book) async {
    final snapshot = await fetcher(book);
    final now = _clock().millisecondsSinceEpoch;

    final fetchedTitle = snapshot.latestChapterTitle?.trim();
    final fetchedTotal = snapshot.totalChapters ?? book.totalChapters;
    final fetchedStatus = snapshot.status?.trim();

    final isNotice = isAuthorNotice(fetchedTitle);
    final prevNorm = _normalizeTitle(book.latestChapterTitle);
    final nextNorm = _normalizeTitle(fetchedTitle);

    final titleChanged = nextNorm.isNotEmpty && nextNorm != prevNorm;
    final countIncreased = fetchedTotal > book.totalChapters;
    final hasGenuineUpdate = !isNotice && (titleChanged || countIncreased);

    final updateFields = <String, Object?>{
      'last_check_at': now,
    };
    if (fetchedStatus != null && fetchedStatus.isNotEmpty) {
      updateFields['status'] = fetchedStatus;
    }
    if (!isNotice) {
      if (fetchedTitle != null && fetchedTitle.isNotEmpty) {
        updateFields['latest_chapter_title'] = fetchedTitle;
      }
      if (fetchedTotal > book.totalChapters) {
        updateFields['total_chapters'] = fetchedTotal;
      }
    }

    await db.update(
      'books',
      updateFields,
      where: 'id = ?',
      whereArgs: [book.id],
    );

    if (!hasGenuineUpdate) return null;

    return NewChapterUpdate(
      bookId: book.id,
      bookTitle: book.title,
      previousLatestTitle: book.latestChapterTitle,
      newLatestTitle: fetchedTitle ?? book.latestChapterTitle,
      previousTotalChapters: book.totalChapters,
      newTotalChapters: fetchedTotal,
    );
  }

  /// Kiểm tra toàn bộ truyện đã bật thông báo (`notify_enabled = 1`) và đã khớp nguồn (`matched`).
  Future<NewChapterCheckReport> checkNotifiableBooks() async {
    final rows = await db.query(
      'books',
      where: "notify_enabled = 1 AND match_status = 'matched' AND url IS NOT NULL",
      orderBy: 'COALESCE(last_check_at, 0) ASC',
    );
    final books = rows.map(BookRecord.fromMap).toList();
    final updates = <NewChapterUpdate>[];
    final errors = <String, String>{};

    for (final book in books) {
      try {
        final update = await checkBook(book);
        if (update != null) {
          updates.add(update);
        }
      } catch (e) {
        errors[book.id] = e.toString();
      }
    }

    return NewChapterCheckReport(
      checkedCount: books.length,
      updates: updates,
      errorsByBookId: errors,
    );
  }
}
