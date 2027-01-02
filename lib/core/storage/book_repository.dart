import 'dart:convert';
import 'dart:math';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../workers/download_queue_worker.dart';
import '../ai/translation_engine.dart';
import '../importer/novel_fever_shelf_importer.dart';
import '../replacer/text_replacer.dart';
import '../replacer/text_replacer_isolate.dart';
import 'stable_id.dart';

enum ShelfSortOrder {
  lastReadDesc('Mới đọc gần đây'),
  bookmarkedDesc('Mới đánh dấu'),
  titleAsc('Tên truyện A → Z'),
  totalChaptersDesc('Nhiều chương nhất');

  const ShelfSortOrder(this.label);
  final String label;
}

class BookRecord {
  const BookRecord({
    required this.id,
    required this.bookIdentityKey,
    required this.title,
    this.sourceId,
    this.url,
    this.matchStatus = 'matched',
    this.author = '',
    this.coverUrl,
    this.intro = '',
    this.genre = '',
    this.status = 'ongoing',
    this.rating = 0.0,
    this.totalChapters = 0,
    this.latestChapterTitle,
    this.inHistory = false,
    this.inBookmark = false,
    this.notifyEnabled = false,
    this.lastReadChapterIdx = 0,
    this.lastReadAt,
    this.bookmarkedAt,
    this.lastCheckAt,
  });

  final String id;
  final String? sourceId;
  final String? url;
  final String bookIdentityKey;
  final String matchStatus; // 'matched' | 'pending_match'
  final String title;
  final String author;
  final String? coverUrl;
  final String intro;
  final String genre;
  final String status;
  final double rating;
  final int totalChapters;
  final String? latestChapterTitle;
  final bool inHistory;
  final bool inBookmark;
  final bool notifyEnabled;
  final int lastReadChapterIdx;
  final int? lastReadAt;
  final int? bookmarkedAt;
  final int? lastCheckAt;

  bool get isPendingMatch => matchStatus == 'pending_match';

  factory BookRecord.fromMap(Map<String, Object?> map) {
    return BookRecord(
      id: map['id']! as String,
      sourceId: map['source_id'] as String?,
      url: map['url'] as String?,
      bookIdentityKey: map['book_identity_key']! as String,
      matchStatus: (map['match_status'] as String?) ?? 'matched',
      title: map['title']! as String,
      author: (map['author'] as String?) ?? '',
      coverUrl: map['cover_url'] as String?,
      intro: (map['intro'] as String?) ?? '',
      genre: (map['genre'] as String?) ?? '',
      status: (map['status'] as String?) ?? 'ongoing',
      rating: ((map['rating'] as num?) ?? 0.0).toDouble(),
      totalChapters: (map['total_chapters'] as int?) ?? 0,
      latestChapterTitle: map['latest_chapter_title'] as String?,
      inHistory: ((map['in_history'] as int?) ?? 0) == 1,
      inBookmark: ((map['in_bookmark'] as int?) ?? 0) == 1,
      notifyEnabled: ((map['notify_enabled'] as int?) ?? 0) == 1,
      lastReadChapterIdx: (map['last_read_chapter_idx'] as int?) ?? 0,
      lastReadAt: map['last_read_at'] as int?,
      bookmarkedAt: map['bookmarked_at'] as int?,
      lastCheckAt: map['last_check_at'] as int?,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'source_id': sourceId,
        'url': url,
        'book_identity_key': bookIdentityKey,
        'match_status': matchStatus,
        'title': title,
        'author': author,
        'cover_url': coverUrl,
        'intro': intro,
        'genre': genre,
        'status': status,
        'rating': rating,
        'total_chapters': totalChapters,
        'latest_chapter_title': latestChapterTitle,
        'in_history': inHistory ? 1 : 0,
        'in_bookmark': inBookmark ? 1 : 0,
        'notify_enabled': notifyEnabled ? 1 : 0,
        'last_read_chapter_idx': lastReadChapterIdx,
        'last_read_at': lastReadAt,
        'bookmarked_at': bookmarkedAt,
        'last_check_at': lastCheckAt,
      };
}

class ChapterRecord {
  const ChapterRecord({
    required this.id,
    required this.bookId,
    required this.idx,
    required this.title,
    required this.url,
    this.publishedAt,
    this.rawHash,
    this.contentStatus = 'empty',
  });

  final String id;
  final String bookId;
  final int idx;
  final String title;
  final String url;
  final String? publishedAt;
  final String? rawHash;
  final String contentStatus;

  factory ChapterRecord.fromMap(Map<String, Object?> map) {
    return ChapterRecord(
      id: map['id']! as String,
      bookId: map['book_id']! as String,
      idx: map['idx']! as int,
      title: map['title']! as String,
      url: map['url']! as String,
      publishedAt: map['published_at'] as String?,
      rawHash: map['raw_hash'] as String?,
      contentStatus: (map['content_status'] as String?) ?? 'empty',
    );
  }
}

class ChapterContentRecord {
  const ChapterContentRecord({
    required this.chapter,
    required this.rawText,
    this.translatedTitle,
    this.translatedParagraphs,
  });

  final ChapterRecord chapter;
  final String rawText;
  final String? translatedTitle;
  final List<String>? translatedParagraphs;

  String get displayTitle =>
      (translatedTitle != null && translatedTitle!.isNotEmpty)
          ? translatedTitle!
          : chapter.title;

  String get displayText =>
      (translatedParagraphs != null && translatedParagraphs!.isNotEmpty)
          ? translatedParagraphs!.join('\n\n')
          : rawText;

  bool get hasTranslation =>
      translatedParagraphs != null && translatedParagraphs!.isNotEmpty;
}

class ReadingProgressRecord {
  const ReadingProgressRecord({
    required this.bookId,
    this.chapterId,
    this.scrollPercent = 0.0,
    this.scrollOffset = 0.0,
    this.updatedAt = 0,
  });

  final String bookId;
  final String? chapterId;
  final double scrollPercent;
  final double scrollOffset;
  final int updatedAt;

  factory ReadingProgressRecord.fromMap(Map<String, Object?> map) {
    return ReadingProgressRecord(
      bookId: map['book_id']! as String,
      chapterId: map['chapter_id'] as String?,
      scrollPercent: ((map['scroll_percent'] as num?) ?? 0.0).toDouble(),
      scrollOffset: ((map['scroll_offset'] as num?) ?? 0.0).toDouble(),
      updatedAt: (map['updated_at'] as int?) ?? 0,
    );
  }
}

class BookChapterSearchHit {
  const BookChapterSearchHit({
    required this.chapterId,
    required this.chapterIdx,
    required this.chapterTitle,
    required this.snippet,
    required this.isFromTranslation,
  });

  final String chapterId;
  final int chapterIdx;
  final String chapterTitle;
  final String snippet;
  final bool isFromTranslation;
}

class QueueBusyForMaintenanceException implements Exception {
  const QueueBusyForMaintenanceException();

  @override
  String toString() =>
      'Hàng đợi đang chạy. Hãy tạm dừng và chờ hàng đợi dừng trước khi tối ưu DB.';
}

class DatabaseMaintenanceException implements Exception {
  const DatabaseMaintenanceException(this.message);

  final String message;

  @override
  String toString() => message;
}

class CacheCleanupResult {
  const CacheCleanupResult({
    required this.renderCacheDeleted,
    required this.exploreCacheDeleted,
    required this.downloadQueueDeleted,
    required this.queueSessionsDeleted,
    this.vacuumCompleted = false,
    this.vacuumError,
  });

  final int renderCacheDeleted;
  final int exploreCacheDeleted;
  final int downloadQueueDeleted;
  final int queueSessionsDeleted;
  final bool vacuumCompleted;
  final String? vacuumError;
}

class BookRepository {
  BookRepository(this.db);

  final Database db;

  String _orderByClause(ShelfSortOrder sort) {
    switch (sort) {
      case ShelfSortOrder.lastReadDesc:
        return 'COALESCE(last_read_at, 0) DESC, title ASC';
      case ShelfSortOrder.bookmarkedDesc:
        return 'COALESCE(bookmarked_at, 0) DESC, title ASC';
      case ShelfSortOrder.titleAsc:
        return 'title COLLATE NOCASE ASC';
      case ShelfSortOrder.totalChaptersDesc:
        return 'total_chapters DESC, title ASC';
    }
  }

  Future<List<BookRecord>> listHistoryBooks({
    ShelfSortOrder sort = ShelfSortOrder.lastReadDesc,
  }) async {
    final rows = await db.query(
      'books',
      where: 'in_history = 1',
      orderBy: _orderByClause(sort),
    );
    return rows.map(BookRecord.fromMap).toList();
  }

  Future<List<BookRecord>> listBookmarkedBooks({
    ShelfSortOrder sort = ShelfSortOrder.bookmarkedDesc,
  }) async {
    final rows = await db.query(
      'books',
      where: 'in_bookmark = 1',
      orderBy: _orderByClause(sort),
    );
    return rows.map(BookRecord.fromMap).toList();
  }

  Future<BookRecord?> getBook(String bookId) async {
    final rows = await db.query(
      'books',
      where: 'id = ?',
      whereArgs: [bookId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return BookRecord.fromMap(rows.first);
  }

  Future<BookRecord?> getBookBySourceAndUrl(String sourceId, String url) async {
    final rows = await db.query(
      'books',
      where: 'source_id = ? AND url = ?',
      whereArgs: [sourceId, url],
      limit: 1,
    );
    if (rows.isNotEmpty) return BookRecord.fromMap(rows.first);

    final normalizedUrl = normalizeUrlForId(url);
    final sourceRows = await db.query(
      'books',
      where: 'source_id = ?',
      whereArgs: [sourceId],
    );
    for (final row in sourceRows) {
      final storedUrl = row['url'] as String?;
      if (storedUrl != null && normalizeUrlForId(storedUrl) == normalizedUrl) {
        return BookRecord.fromMap(row);
      }
    }
    return null;
  }

  /// Cập nhật hoặc thêm mới truyện mà KHÔNG dùng `INSERT OR REPLACE`
  /// (tránh kích hoạt `ON DELETE CASCADE` làm mất `chapters`, `translations`, `glossary_terms`).
  Future<void> upsertBook(BookRecord book) async {
    final values = book.toMap();
    final updated = await db.update(
      'books',
      values,
      where: 'id = ?',
      whereArgs: [book.id],
    );
    if (updated == 0) {
      await db.insert('books', values);
    }
  }

  /// Cập nhật metadata truyện khi mở từ Khám Phá / Xếp Hạng / Tìm Kiếm nhưng
  /// LUÔN giữ nguyên tiến độ đọc, lịch sử, đánh dấu, chuông và tổng chương đã đồng bộ.
  /// Trả về ID đang lưu, kể cả ID cũ tìm được theo nguồn và URL.
  Future<String> upsertBookPreservingState(BookRecord incoming) async {
    var existing = await getBook(incoming.id);
    if (existing == null &&
        incoming.sourceId != null &&
        incoming.sourceId!.isNotEmpty &&
        incoming.url != null &&
        incoming.url!.isNotEmpty) {
      existing = await getBookBySourceAndUrl(incoming.sourceId!, incoming.url!);
    }
    if (existing == null) {
      await upsertBook(incoming);
      return incoming.id;
    }
    await upsertBook(
      BookRecord(
        id: existing.id,
        sourceId: incoming.sourceId ?? existing.sourceId,
        url: (incoming.url != null && incoming.url!.isNotEmpty)
            ? incoming.url
            : existing.url,
        bookIdentityKey: existing.bookIdentityKey,
        matchStatus: existing.matchStatus,
        title: incoming.title.isNotEmpty ? incoming.title : existing.title,
        author: incoming.author.isNotEmpty ? incoming.author : existing.author,
        coverUrl: incoming.coverUrl ?? existing.coverUrl,
        intro: incoming.intro.isNotEmpty ? incoming.intro : existing.intro,
        genre: incoming.genre.isNotEmpty ? incoming.genre : existing.genre,
        status: incoming.status.isNotEmpty ? incoming.status : existing.status,
        rating: incoming.rating > 0 ? incoming.rating : existing.rating,
        totalChapters: existing.totalChapters > incoming.totalChapters
            ? existing.totalChapters
            : incoming.totalChapters,
        latestChapterTitle:
            existing.latestChapterTitle ?? incoming.latestChapterTitle,
        inHistory: existing.inHistory,
        inBookmark: existing.inBookmark,
        notifyEnabled: existing.notifyEnabled,
        lastReadChapterIdx: existing.lastReadChapterIdx,
        lastReadAt: existing.lastReadAt,
        bookmarkedAt: existing.bookmarkedAt,
        lastCheckAt: existing.lastCheckAt,
      ),
    );
    return existing.id;
  }

  Future<void> toggleBookmark(String bookId, bool enabled) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'books',
      {
        'in_bookmark': enabled ? 1 : 0,
        'bookmarked_at': enabled ? now : null,
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<void> toggleNotify(String bookId, bool enabled) async {
    await db.update(
      'books',
      {'notify_enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<void> removeFromShelf(String bookId) async {
    await db.update(
      'books',
      {'in_history': 0, 'in_bookmark': 0, 'notify_enabled': 0},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<int> importNovelFeverShelf(String rawText) async {
    final entries = NovelFeverShelfImporter.parseText(rawText);
    return NovelFeverShelfImporter.savePendingBooks(db, entries);
  }

  /// Ghép truyện `pending_match` hoặc đổi sang nguồn khác (`P0-3` / `P2-3`):
  /// LUÔN giữ nguyên `last_read_chapter_idx`, `in_history`, `in_bookmark`, `notify_enabled`,
  /// `glossary_terms` và `replace_rules`. Nếu đổi sang nguồn/URL khác, xóa danh sách chương cũ
  /// của nguồn cũ để `BookDetailScreen` tự đồng bộ mục lục mới sạch sẽ.
  /// Nếu sách đích đã tồn tại, gộp vào ID đó và giữ nội dung đã tải của nguồn đích.
  /// Trả về ID sách sau khi ghép để caller mở đúng màn chi tiết.
  Future<String> bindPendingBook({
    required String bookId,
    required String sourceId,
    required String url,
    String? title,
    String? author,
    String? coverUrl,
    String? genre,
    String? status,
    String? intro,
  }) async {
    return db.transaction((txn) async {
      final existingRows = await txn.query(
        'books',
        where: 'id = ?',
        whereArgs: [bookId],
        limit: 1,
      );
      if (existingRows.isEmpty) return bookId;
      final existing = BookRecord.fromMap(existingRows.first);
      final conflictRows = await txn.query(
        'books',
        where: 'source_id = ? AND url = ? AND id != ?',
        whereArgs: [sourceId, url, bookId],
        limit: 1,
      );
      final metadata = <String, Object?>{
        'match_status': 'matched',
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (author != null && author.trim().isNotEmpty) 'author': author.trim(),
        if (coverUrl != null && coverUrl.trim().isNotEmpty)
          'cover_url': coverUrl.trim(),
        if (genre != null && genre.trim().isNotEmpty) 'genre': genre.trim(),
        if (status != null && status.trim().isNotEmpty) 'status': status.trim(),
        if (intro != null && intro.trim().isNotEmpty) 'intro': intro.trim(),
      };

      if (conflictRows.isNotEmpty) {
        final conflict = BookRecord.fromMap(conflictRows.first);
        final conflictId = conflict.id;

        int? newerTimestamp(int? first, int? second) {
          if (first == null) return second;
          if (second == null) return first;
          return max(first, second);
        }

        await txn.update(
          'books',
          {
            ...metadata,
            'last_read_chapter_idx':
                max(existing.lastReadChapterIdx, conflict.lastReadChapterIdx),
            'in_history': (existing.inHistory || conflict.inHistory) ? 1 : 0,
            'in_bookmark': (existing.inBookmark || conflict.inBookmark) ? 1 : 0,
            'notify_enabled':
                (existing.notifyEnabled || conflict.notifyEnabled) ? 1 : 0,
            'last_read_at':
                newerTimestamp(existing.lastReadAt, conflict.lastReadAt),
            'bookmarked_at':
                newerTimestamp(existing.bookmarkedAt, conflict.bookmarkedAt),
          },
          where: 'id = ?',
          whereArgs: [conflictId],
        );

        final terms = await txn.query(
          'glossary_terms',
          where: 'book_id = ?',
          whereArgs: [bookId],
        );
        for (final term in terms) {
          final targetTerms = await txn.query(
            'glossary_terms',
            where: 'book_id = ? AND src = ?',
            whereArgs: [conflictId, term['src']],
            limit: 1,
          );
          if (targetTerms.isEmpty) {
            await txn.update(
              'glossary_terms',
              {'book_id': conflictId},
              where: 'id = ?',
              whereArgs: [term['id']],
            );
          } else if (term['locked'] == 1 && targetTerms.first['locked'] == 0) {
            await txn.update(
              'glossary_terms',
              {
                'vi': term['vi'],
                'type': term['type'],
                'locked': 1,
                'hits': term['hits'],
              },
              where: 'id = ?',
              whereArgs: [targetTerms.first['id']],
            );
          }
        }

        final rules = await txn.query(
          'replace_rules',
          where: "scope = 'book' AND book_id = ?",
          whereArgs: [bookId],
        );
        for (final rule in rules) {
          final targetRules = await txn.query(
            'replace_rules',
            columns: ['id'],
            where: "scope = 'book' AND book_id = ? AND pattern = ?",
            whereArgs: [conflictId, rule['pattern']],
            limit: 1,
          );
          if (targetRules.isEmpty) {
            await txn.update(
              'replace_rules',
              {'book_id': conflictId},
              where: 'id = ?',
              whereArgs: [rule['id']],
            );
          }
        }

        await txn.delete('books', where: 'id = ?', whereArgs: [bookId]);
        return conflictId;
      }

      final switchedSource = (existing.sourceId != null &&
              existing.sourceId!.isNotEmpty &&
              existing.sourceId != sourceId) ||
          (existing.url != null &&
              existing.url!.isNotEmpty &&
              existing.url != url);

      if (switchedSource) {
        await txn.delete(
          'chapters',
          where: 'book_id = ?',
          whereArgs: [bookId],
        );
        await txn.update(
          'reading_progress',
          {'chapter_id': null},
          where: 'book_id = ?',
          whereArgs: [bookId],
        );
      }

      await txn.update(
        'books',
        {
          'source_id': sourceId,
          'url': url,
          ...metadata,
          if (switchedSource) 'total_chapters': 0,
          if (switchedSource) 'latest_chapter_title': null,
        },
        where: 'id = ?',
        whereArgs: [bookId],
      );
      return bookId;
    });
  }

  Future<List<ChapterRecord>> listChapters(String bookId) async {
    final rows = await db.query(
      'chapters',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'idx ASC',
    );
    return rows.map(ChapterRecord.fromMap).toList();
  }

  Future<void> upsertChapters(
    String bookId,
    List<ChapterRecord> chapters,
  ) async {
    await db.transaction((txn) async {
      final books = await txn.query(
        'books',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [bookId],
        limit: 1,
      );
      if (books.isEmpty) return;

      final existing = await txn.query(
        'chapters',
        columns: ['id', 'url', 'idx', 'title', 'published_at'],
        where: 'book_id = ?',
        whereArgs: [bookId],
      );
      final existingByUrl = {
        for (final row in existing) row['url']! as String: row,
      };
      final existingIds = existing.map((row) => row['id']! as String).toSet();

      for (final ch in chapters) {
        final stored = existingByUrl[ch.url];
        if (stored != null) {
          if (stored['idx'] != ch.idx ||
              stored['title'] != ch.title ||
              (ch.publishedAt != null &&
                  stored['published_at'] != ch.publishedAt)) {
            final values = <String, Object?>{
              'idx': ch.idx,
              'title': ch.title,
              if (ch.publishedAt != null) 'published_at': ch.publishedAt,
            };
            // Preserve the stored ID and content to avoid cascading deletes.
            await txn.update(
              'chapters',
              values,
              where: 'book_id = ? AND url = ?',
              whereArgs: [bookId, ch.url],
            );
            existingByUrl[ch.url] = {...stored, ...values};
          }
          continue;
        }

        if (existingIds.contains(ch.id)) continue;
        final values = <String, Object?>{
          'id': ch.id,
          'book_id': bookId,
          'idx': ch.idx,
          'title': ch.title,
          'url': ch.url,
          'published_at': ch.publishedAt,
          'raw_hash': ch.rawHash,
          'content_status': ch.contentStatus,
        };
        await txn.insert(
          'chapters',
          values,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        // IDs can belong to another book. Ignored inserts keep last_insert_rowid.
        final changes = await txn.rawQuery('SELECT changes() AS cnt');
        if (changes.single['cnt'] == 0) continue;
        existingByUrl[ch.url] = values;
        existingIds.add(ch.id);
      }

      final countRows = await txn.rawQuery(
        'SELECT COUNT(*) AS cnt FROM chapters WHERE book_id = ?',
        [bookId],
      );
      final totalCount = (countRows.first['cnt'] as int?) ?? 0;
      await txn.rawUpdate(
        'UPDATE books SET total_chapters = MAX(total_chapters, ?) WHERE id = ?',
        [totalCount, bookId],
      );
    });
  }

  Future<void> saveChapterRaw({
    required String chapterId,
    required String rawText,
    required String rawHash,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final chapters = await txn.query(
        'chapters',
        columns: ['id', 'raw_hash', 'content_status'],
        where: 'id = ?',
        whereArgs: [chapterId],
        limit: 1,
      );
      if (chapters.isEmpty) return;

      final translations = await txn.query(
        'translations',
        columns: ['chapter_id'],
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
        limit: 1,
      );
      final hasTranslation = translations.isNotEmpty;
      final existingRawHash = chapters.first['raw_hash'] as String?;
      final existingStatus = chapters.first['content_status'] as String;
      final String nextStatus;
      if (!hasTranslation) {
        nextStatus = 'raw';
      } else if (existingStatus == 'stale' ||
          (existingRawHash != null && existingRawHash != rawHash)) {
        // Refetching cannot make an outdated translation current again.
        nextStatus = 'stale';
      } else {
        nextStatus = 'translated';
      }

      await txn.insert(
        'chapter_raw',
        {
          'chapter_id': chapterId,
          'raw_text': rawText,
          'fetched_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.update(
        'chapters',
        {'raw_hash': rawHash, 'content_status': nextStatus},
        where: 'id = ?',
        whereArgs: [chapterId],
      );
    });
  }

  Future<ChapterContentRecord?> getChapterContent(String chapterId) async {
    final chRows = await db.query(
      'chapters',
      where: 'id = ?',
      whereArgs: [chapterId],
      limit: 1,
    );
    if (chRows.isEmpty) return null;
    final chapter = ChapterRecord.fromMap(chRows.first);

    final rawRows = await db.query(
      'chapter_raw',
      where: 'chapter_id = ?',
      whereArgs: [chapterId],
      limit: 1,
    );
    final rawText =
        rawRows.isNotEmpty ? (rawRows.first['raw_text']! as String) : '';

    final trRows = await db.query(
      'translations',
      where: 'chapter_id = ?',
      whereArgs: [chapterId],
      limit: 1,
    );
    String? translatedTitle;
    List<String>? translatedParagraphs;
    if (trRows.isNotEmpty) {
      translatedTitle = trRows.first['translated_title'] as String?;
      final jsonStr = trRows.first['paragraphs_json'] as String?;
      if (jsonStr != null && jsonStr.isNotEmpty) {
        final decoded = jsonDecode(jsonStr);
        if (decoded is List) {
          translatedParagraphs = decoded.map((e) => e.toString()).toList();
        }
      }
    }

    return ChapterContentRecord(
      chapter: chapter,
      rawText: rawText,
      translatedTitle: translatedTitle,
      translatedParagraphs: translatedParagraphs,
    );
  }

  /// Tải toàn bộ chương đã có nội dung (`chapter_raw` hoặc `translations`) của 1 bộ truyện
  /// trong 1 truy vấn `LEFT JOIN` duy nhất thay vì vòng lặp N+1 `getChapterContent` (PERF-08).
  Future<List<ChapterContentRecord>> listChaptersWithContent(
    String bookId,
  ) async {
    final rows = await db.rawQuery(
      '''
      SELECT c.id, c.book_id, c.idx, c.title, c.url, c.published_at,
             c.raw_hash, c.content_status,
             r.raw_text,
             t.translated_title, t.paragraphs_json
      FROM chapters c
      LEFT JOIN chapter_raw r ON r.chapter_id = c.id
      LEFT JOIN translations t ON t.chapter_id = c.id
      WHERE c.book_id = ?
        AND (r.chapter_id IS NOT NULL OR t.chapter_id IS NOT NULL)
      ORDER BY c.idx ASC
      ''',
      [bookId],
    );
    final result = <ChapterContentRecord>[];
    for (final row in rows) {
      final chapter = ChapterRecord.fromMap(row);
      final rawText = (row['raw_text'] as String?) ?? '';
      final translatedTitle = row['translated_title'] as String?;
      List<String>? translatedParagraphs;
      final jsonStr = row['paragraphs_json'] as String?;
      if (jsonStr != null && jsonStr.isNotEmpty) {
        try {
          final decoded = jsonDecode(jsonStr);
          if (decoded is List) {
            translatedParagraphs = decoded.map((e) => e.toString()).toList();
          }
        } catch (_) {}
      }
      result.add(
        ChapterContentRecord(
          chapter: chapter,
          rawText: rawText,
          translatedTitle: translatedTitle,
          translatedParagraphs: translatedParagraphs,
        ),
      );
    }
    return result;
  }

  /// Lấy tóm tắt (`translations.summary`) của chương đã dịch gần nhất trước `currentChapterIdx`
  /// để giữ mạch truyện và xưng hô liên chương khi dịch AI (GĐ 12.3).
  Future<String?> getPreviousChapterSummary(
    String bookId,
    int currentChapterIdx,
  ) async {
    if (currentChapterIdx <= 1) return null;
    final rows = await db.rawQuery(
      '''
      SELECT t.summary
      FROM translations t
      INNER JOIN chapters c ON c.id = t.chapter_id
      WHERE c.book_id = ? AND c.idx < ? AND TRIM(t.summary) != ''
      ORDER BY c.idx DESC
      LIMIT 1
      ''',
      [bookId, currentChapterIdx],
    );
    if (rows.isEmpty) return null;
    final summary = (rows.first['summary'] as String?)?.trim();
    return (summary != null && summary.isNotEmpty) ? summary : null;
  }

  Future<ReadingProgressRecord?> getReadingProgress(String bookId) async {
    final rows = await db.query(
      'reading_progress',
      where: 'book_id = ?',
      whereArgs: [bookId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ReadingProgressRecord.fromMap(rows.first);
  }

  static final _forbiddenSettingKey = RegExp(
    r'(api.?key|secret|password|token)',
    caseSensitive: false,
  );

  /// Lưu cài đặt UI không nhạy cảm vào `app_settings` (chặn tuyệt đối API key / secret).
  Future<void> setSetting(String key, String value) async {
    if (_forbiddenSettingKey.hasMatch(key)) {
      throw ArgumentError(
        'Không được phép lưu dữ liệu nhạy cảm ("$key") vào SQLite app_settings.',
      );
    }
    await db.insert(
      'app_settings',
      {
        'key': key,
        'value': value,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSetting(String key) async {
    final rows = await db.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<Map<String, String>> getAllSettings() async {
    final rows = await db.query('app_settings');
    return {
      for (final r in rows) r['key']! as String: r['value']! as String,
    };
  }

  Future<void> saveReadingProgress({
    required String bookId,
    required String chapterId,
    required int chapterIdx,
    required double scrollPercent,
    double scrollOffset = 0.0,
    bool markInHistory = true,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final books = await txn.query(
        'books',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [bookId],
        limit: 1,
      );
      if (books.isEmpty) return;

      final chapters = await txn.query(
        'chapters',
        columns: ['id'],
        where: 'id = ? AND book_id = ?',
        whereArgs: [chapterId, bookId],
        limit: 1,
      );
      await txn.insert(
        'reading_progress',
        {
          'book_id': bookId,
          'chapter_id': chapters.isEmpty ? null : chapterId,
          'scroll_percent': scrollPercent,
          'scroll_offset': scrollOffset,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.update(
        'books',
        {
          if (markInHistory) 'in_history': 1,
          'last_read_chapter_idx': chapterIdx,
          'last_read_at': now,
        },
        where: 'id = ?',
        whereArgs: [bookId],
      );
    });
  }

  Future<List<ReplaceRule>> listReplaceRules({String? bookId}) async {
    final rows = bookId == null
        ? await db.query(
            'replace_rules',
            where: "scope = 'global' AND is_enabled = 1",
            orderBy: 'priority ASC',
          )
        : await db.query(
            'replace_rules',
            where: "(scope = 'global' OR (scope = 'book' AND book_id = ?)) AND is_enabled = 1",
            whereArgs: [bookId],
            orderBy: 'priority ASC',
          );

    return rows
        .map(
          (r) => ReplaceRule(
            id: r['id']! as String,
            scope: r['scope']! as String,
            bookId: r['book_id'] as String?,
            pattern: r['pattern']! as String,
            replacement: r['replacement']! as String,
            isRegex: ((r['is_regex'] as int?) ?? 0) == 1,
            wholeWord: ((r['whole_word'] as int?) ?? 1) == 1,
            caseSensitive: ((r['case_sensitive'] as int?) ?? 0) == 1,
            priority: (r['priority'] as int?) ?? 100,
            isEnabled: ((r['is_enabled'] as int?) ?? 1) == 1,
          ),
        )
        .toList();
  }

  Future<void> upsertReplaceRule(ReplaceRule rule) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final previous = await txn.query(
        'replace_rules',
        columns: ['scope', 'book_id'],
        where: 'id = ?',
        whereArgs: [rule.id],
      );
      await txn.insert(
        'replace_rules',
        {
          'id': rule.id,
          'scope': rule.scope,
          'book_id': rule.bookId,
          'pattern': rule.pattern,
          'replacement': rule.replacement,
          'is_regex': rule.isRegex ? 1 : 0,
          'whole_word': rule.wholeWord ? 1 : 0,
          'case_sensitive': rule.caseSensitive ? 1 : 0,
          'priority': rule.priority,
          'is_enabled': rule.isEnabled ? 1 : 0,
          'created_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _invalidateRuleCaches(txn, [
        ...previous,
        {'scope': rule.scope, 'book_id': rule.bookId},
      ]);
    });
  }

  Future<void> deleteReplaceRule(String ruleId) async {
    await db.transaction((txn) async {
      final previous = await txn.query(
        'replace_rules',
        columns: ['scope', 'book_id'],
        where: 'id = ?',
        whereArgs: [ruleId],
      );
      await txn.delete('replace_rules', where: 'id = ?', whereArgs: [ruleId]);
      await _invalidateRuleCaches(txn, previous);
    });
  }

  Future<void> _invalidateRuleCaches(
    Transaction txn,
    List<Map<String, Object?>> rules,
  ) async {
    if (rules.any((rule) => rule['scope'] == 'global' || rule['book_id'] == null)) {
      await txn.delete('render_cache');
      return;
    }
    final bookIds = rules
        .where((rule) => rule['scope'] == 'book')
        .map((rule) => rule['book_id'])
        .whereType<String>()
        .toSet();
    for (final bookId in bookIds) {
      await txn.delete(
        'render_cache',
        where: 'chapter_id IN (SELECT id FROM chapters WHERE book_id = ?)',
        whereArgs: [bookId],
      );
    }
  }

  /// Dọn dữ liệu tái tạo được; giữ nguyên bản gốc và hàng đợi chưa kết thúc.
  /// Checkpoint và VACUUM chỉ chạy sau khi transaction dọn dẹp đã đóng.
  Future<CacheCleanupResult> cleanupCachesAndVacuum({
    bool clearRenderCache = true,
    bool runVacuum = true,
    bool isQueueRunningInProcess = false,
    DateTime Function()? clock,
  }) async {
    Future<void> ensureQueueIdle() async {
      if (isQueueRunningInProcess ||
          await DownloadQueueWorker.hasFreshRunningItems(db, clock: clock)) {
        throw const QueueBusyForMaintenanceException();
      }
    }

    if (runVacuum) await ensureQueueIdle();
    final now = (clock ?? DateTime.now)().millisecondsSinceEpoch;
    final cutoff = now - const Duration(days: 30).inMilliseconds;
    late CacheCleanupResult deleted;
    try {
      deleted = await db.transaction((txn) async {
        final renderCount =
            clearRenderCache ? await txn.delete('render_cache') : 0;
        final exploreCount = await txn.delete(
          'explore_cache',
          where: 'expires_at < ?',
          whereArgs: [now],
        );
        final queueCount = await txn.delete(
          'download_queue',
          where: "updated_at < ? AND status IN "
              "('done', 'completed', 'failed', 'cancelled') "
              "AND (session_id IS NULL OR NOT EXISTS ("
              "SELECT 1 FROM download_queue q2 "
              "WHERE q2.session_id = download_queue.session_id "
              "AND q2.status IN ('pending', 'running', 'paused')))",
          whereArgs: [cutoff],
        );
        final sessionCount = await txn.delete(
          'queue_sessions',
          where: 'started_at < ? AND NOT EXISTS '
              '(SELECT 1 FROM download_queue '
              'WHERE download_queue.session_id = queue_sessions.id)',
          whereArgs: [cutoff],
        );
        return CacheCleanupResult(
          renderCacheDeleted: renderCount,
          exploreCacheDeleted: exploreCount,
          downloadQueueDeleted: queueCount,
          queueSessionsDeleted: sessionCount,
        );
      });
    } on DatabaseException catch (error) {
      throw DatabaseMaintenanceException(_maintenanceErrorMessage(error));
    }
    if (!runVacuum) return deleted;

    await ensureQueueIdle();
    String? vacuumError;
    var vacuumCompleted = false;
    try {
      await _checkpointForMaintenance();
      await db.execute('VACUUM;');
      vacuumCompleted = true;
      // WAL có thể chứa các trang VACUUM vừa viết; thu hồi cả tệp chính lẫn WAL.
      await _checkpointForMaintenance();
    } on DatabaseException catch (error) {
      vacuumError = _maintenanceErrorMessage(error);
    }
    return CacheCleanupResult(
      renderCacheDeleted: deleted.renderCacheDeleted,
      exploreCacheDeleted: deleted.exploreCacheDeleted,
      downloadQueueDeleted: deleted.downloadQueueDeleted,
      queueSessionsDeleted: deleted.queueSessionsDeleted,
      vacuumCompleted: vacuumCompleted,
      vacuumError: vacuumError,
    );
  }

  Future<void> _checkpointForMaintenance() async {
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE);');
    } on DatabaseException {
      // DB trong bộ nhớ hoặc không dùng WAL có thể không hỗ trợ checkpoint.
      // VACUUM bên ngoài transaction vẫn được thử và báo lỗi riêng nếu thất bại.
    }
  }

  String _maintenanceErrorMessage(DatabaseException error) {
    final code = error.getResultCode();
    final message = error.toString().toLowerCase();
    if (code == 13 ||
        message.contains('sqlite_full') ||
        message.contains('database or disk is full')) {
      return 'Không thể tối ưu DB vì ổ đĩa đầy. Hãy giải phóng dung lượng rồi thử lại.';
    }
    if (code == 5 ||
        code == 6 ||
        message.contains('sqlite_busy') ||
        message.contains('sqlite_locked') ||
        message.contains('database is locked') ||
        message.contains('database table is locked') ||
        message.contains('database is busy')) {
      return 'DB đang bận hoặc bị khóa. Hãy chờ các tác vụ kết thúc rồi thử lại.';
    }
    return 'Không thể dọn hoặc tối ưu DB. Hãy kiểm tra dung lượng và thử lại.';
  }

  /// Trả về văn bản đã áp `replace_rules` thông qua `Isolate` + bảng `render_cache`.
  /// Tuyệt đối không sửa đổi `chapter_raw` hay `translations`.
  Future<String> getRenderedChapterText({
    required String chapterId,
    required String sourceText,
    String? bookId,
    Duration isolateTimeout = const Duration(seconds: 3),
  }) async {
    final rules = await listReplaceRules(bookId: bookId);
    if (rules.isEmpty) return sourceText;

    final version = TextReplacerIsolate.computeRulesVersion(rules);
    final cached = await db.query(
      'render_cache',
      columns: ['rendered_text'],
      where: 'chapter_id = ? AND rules_version = ?',
      whereArgs: [chapterId, version],
      limit: 1,
    );
    if (cached.isNotEmpty) {
      return cached.first['rendered_text']! as String;
    }

    final result = await TextReplacerIsolate.applyInIsolate(
      sourceText: sourceText,
      rules: rules,
      bookId: bookId,
      timeout: isolateTimeout,
    );

    if (result.skippedInvalidRuleIds.contains('timeout') ||
        result.skippedInvalidRuleIds.contains('error')) {
      return result.renderedText;
    }

    await db.insert(
      'render_cache',
      {
        'chapter_id': chapterId,
        'rules_version': version,
        'rendered_text': result.renderedText,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return result.renderedText;
  }

  /// Áp `replace_rules` theo lô cho nhiều chương (ví dụ khi xuất EPUB truyện dài),
  /// chỉ spawn 1 Isolate cho mỗi lô [batchSize] chương thay vì 1 Isolate/chương (SEC-05).
  Future<Map<String, String>> getRenderedChapterTextsBatch({
    required Map<String, String> chapterSourceTexts,
    String? bookId,
    int batchSize = 250,
    Duration isolateTimeout = const Duration(seconds: 15),
    void Function(int batchCount)? onIsolateBatchRun,
  }) async {
    if (chapterSourceTexts.isEmpty) return const {};
    final rules = await listReplaceRules(bookId: bookId);
    if (rules.isEmpty) return Map<String, String>.from(chapterSourceTexts);

    final version = TextReplacerIsolate.computeRulesVersion(rules);
    final rendered = <String, String>{};
    final uncached = <String, String>{};
    final allIds = chapterSourceTexts.keys.toList();

    // Đọc render_cache theo từng cụm 400 ID để không vượt giới hạn bind parameter SQLite (999).
    const queryChunkSize = 400;
    for (var i = 0; i < allIds.length; i += queryChunkSize) {
      final chunkIds = allIds.sublist(
        i,
        min(i + queryChunkSize, allIds.length),
      );
      final placeholders = List.filled(chunkIds.length, '?').join(',');
      final rows = await db.rawQuery(
        'SELECT chapter_id, rendered_text FROM render_cache '
        'WHERE rules_version = ? AND chapter_id IN ($placeholders)',
        [version, ...chunkIds],
      );
      for (final row in rows) {
        rendered[row['chapter_id']! as String] = row['rendered_text']! as String;
      }
    }

    for (final entry in chapterSourceTexts.entries) {
      if (!rendered.containsKey(entry.key)) {
        uncached[entry.key] = entry.value;
      }
    }
    if (uncached.isEmpty) return rendered;

    final safeBatchSize = batchSize.clamp(1, 500);
    final uncachedEntries = uncached.entries.toList();
    var batchesRun = 0;
    for (var i = 0; i < uncachedEntries.length; i += safeBatchSize) {
      final slice = Map<String, String>.fromEntries(
        uncachedEntries.sublist(
          i,
          min(i + safeBatchSize, uncachedEntries.length),
        ),
      );
      batchesRun++;
      final batchRes = await TextReplacerIsolate.applyBatchInIsolate(
        chapterTexts: slice,
        rules: rules,
        bookId: bookId,
        timeout: isolateTimeout,
      );
      rendered.addAll(batchRes.renderedTexts);
      if (!batchRes.hadTimeoutOrError) {
        await db.transaction((txn) async {
          for (final entry in batchRes.renderedTexts.entries) {
            await txn.insert(
              'render_cache',
              {
                'chapter_id': entry.key,
                'rules_version': version,
                'rendered_text': entry.value,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        });
      }
    }
    onIsolateBatchRun?.call(batchesRun);
    return rendered;
  }

  /// Áp `replace_rules` theo từng đoạn trong 1 Isolate duy nhất để bảo toàn
  /// chỉ số 1-1 với `translations.paragraphs_json` ngay cả khi quy tắc chèn `\n\n`
  /// hoặc xóa rỗng một đoạn (USR-02).
  /// Khi có [chapterId], cache danh sách JSON bằng rules_version âm để tách khỏi văn bản phẳng.
  Future<List<String>> getRenderedTranslatedParagraphs({
    required List<String> paragraphs,
    String? bookId,
    String? chapterId,
    Duration isolateTimeout = const Duration(seconds: 3),
    void Function()? onIsolateRun,
  }) async {
    if (paragraphs.isEmpty) return const [];
    final rules = await listReplaceRules(bookId: bookId);
    if (rules.isEmpty) return List<String>.from(paragraphs);

    final int? cacheVersion;
    if (chapterId != null && chapterId.isNotEmpty) {
      final version = TextReplacerIsolate.computeRulesVersion(rules);
      cacheVersion = -(version + 1);
      final cached = await db.query(
        'render_cache',
        columns: ['rendered_text'],
        where: 'chapter_id = ? AND rules_version = ?',
        whereArgs: [chapterId, cacheVersion],
        limit: 1,
      );
      if (cached.isNotEmpty) {
        try {
          final decoded = jsonDecode(cached.first['rendered_text']! as String);
          if (decoded is List && decoded.length == paragraphs.length) {
            return decoded.map((e) => e.toString()).toList();
          }
        } on FormatException {
          // Cache JSON hỏng: tính lại và thay thế sau khi Isolate thành công.
        }
      }
    } else {
      cacheVersion = null;
    }

    // PERF-09 CAS race guard: chụp snapshot `translations.paragraphs_json` TRƯỚC khi
    // spawn Isolate để sau khi Isolate trả về chỉ ghi cache nếu bản dịch chưa bị ghi đè.
    String? translationSnapshotBefore;
    if (cacheVersion != null) {
      final snapRows = await db.query(
        'translations',
        columns: ['paragraphs_json'],
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
        limit: 1,
      );
      if (snapRows.isNotEmpty) {
        translationSnapshotBefore = snapRows.first['paragraphs_json'] as String?;
      }
    }

    final indexed = <String, String>{
      for (var i = 0; i < paragraphs.length; i++) '$i': paragraphs[i],
    };
    onIsolateRun?.call();
    final res = await TextReplacerIsolate.applyBatchInIsolate(
      chapterTexts: indexed,
      rules: rules,
      bookId: bookId,
      timeout: isolateTimeout,
    );
    final renderedList = [
      for (var i = 0; i < paragraphs.length; i++)
        res.renderedTexts['$i'] ?? paragraphs[i],
    ];
    if (cacheVersion != null && !res.hadTimeoutOrError) {
      if (translationSnapshotBefore == null) {
        await db.rawInsert(
          'INSERT OR REPLACE INTO render_cache '
          '(chapter_id, rules_version, rendered_text) '
          'SELECT c.id, ?, ? FROM chapters c '
          'WHERE c.id = ? '
          'AND NOT EXISTS (SELECT 1 FROM translations t WHERE t.chapter_id = c.id)',
          [cacheVersion, jsonEncode(renderedList), chapterId],
        );
      } else {
        await db.rawInsert(
          'INSERT OR REPLACE INTO render_cache '
          '(chapter_id, rules_version, rendered_text) '
          'SELECT c.id, ?, ? FROM chapters c '
          'WHERE c.id = ? '
          'AND EXISTS (SELECT 1 FROM translations t WHERE t.chapter_id = c.id AND t.paragraphs_json = ?)',
          [
            cacheVersion,
            jsonEncode(renderedList),
            chapterId,
            translationSnapshotBefore,
          ],
        );
      }
    }
    return renderedList;
  }

  /// Tìm kiếm toàn văn trong các chương đã tải/dịch của 1 bộ truyện (GĐ 16.2 / SEC-05, 0 đổi DB).
  /// Dùng lọc SQLite `LIKE` cho truy vấn ASCII/CJK không phân biệt hoa-thường Unicode,
  /// và phân trang theo lô nhỏ (100 chương/lượt) cho truy vấn tiếng Việt có dấu để tránh OOM.
  Future<List<BookChapterSearchHit>> searchChaptersInBook({
    required String bookId,
    required String query,
    int limit = 60,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];
    final lowerQuery = trimmed.toLowerCase();

    final isPureAscii = RegExp(r'^[\x00-\x7F]+$').hasMatch(trimmed);
    final isCaseInvariant = lowerQuery == trimmed.toUpperCase();
    final hasJsonEscapeRisk = trimmed.contains('"') || trimmed.contains(r'\');
    final canUseSqliteLike =
        (isPureAscii || isCaseInvariant) && !hasJsonEscapeRisk;

    final escapedLike = trimmed
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    final likePattern = '%$escapedLike%';

    final hits = <BookChapterSearchHit>[];
    const pageSize = 100;
    int? lastIdx;
    String? lastChapterId;

    while (hits.length < limit) {
      final cursorFilter = lastIdx == null
          ? ''
          : 'AND (c.idx > ? OR (c.idx = ? AND c.id > ?))';
      final cursorArgs = <Object?>[
        if (lastIdx != null) ...[lastIdx, lastIdx, lastChapterId],
      ];
      final List<Map<String, Object?>> rows;
      if (canUseSqliteLike) {
        rows = await db.rawQuery(
          '''
          SELECT c.id, c.idx, c.title,
                 t.translated_title, t.paragraphs_json,
                 r.raw_text
          FROM chapters c
          LEFT JOIN translations t ON t.chapter_id = c.id
          LEFT JOIN chapter_raw r ON r.chapter_id = c.id
          WHERE c.book_id = ?
            AND (t.chapter_id IS NOT NULL OR r.chapter_id IS NOT NULL)
            AND (
              c.title LIKE ? ESCAPE '\\'
              OR t.translated_title LIKE ? ESCAPE '\\'
              OR t.paragraphs_json LIKE ? ESCAPE '\\'
              OR r.raw_text LIKE ? ESCAPE '\\'
            )
          $cursorFilter
          ORDER BY c.idx ASC, c.id ASC LIMIT ?
          ''',
          [
            bookId,
            likePattern,
            likePattern,
            likePattern,
            likePattern,
            ...cursorArgs,
            pageSize,
          ],
        );
      } else {
        rows = await db.rawQuery(
          '''
          SELECT c.id, c.idx, c.title,
                 t.translated_title, t.paragraphs_json,
                 r.raw_text
          FROM chapters c
          LEFT JOIN translations t ON t.chapter_id = c.id
          LEFT JOIN chapter_raw r ON r.chapter_id = c.id
          WHERE c.book_id = ?
            AND (t.chapter_id IS NOT NULL OR r.chapter_id IS NOT NULL)
          $cursorFilter
          ORDER BY c.idx ASC, c.id ASC LIMIT ?
          ''',
          [bookId, ...cursorArgs, pageSize],
        );
      }

      if (rows.isEmpty) break;
      for (final row in rows) {
        if (hits.length >= limit) break;
        final chapterId = row['id']! as String;
        final idx = (row['idx'] as int?) ?? 0;
        final rawTitle = (row['title'] as String?) ?? '';
        final trTitle = (row['translated_title'] as String?)?.trim();
        final displayTitle =
            (trTitle != null && trTitle.isNotEmpty) ? trTitle : rawTitle;

        String? translatedBody;
        final paraJson = row['paragraphs_json'] as String?;
        if (paraJson != null && paraJson.isNotEmpty) {
          try {
            final decoded = jsonDecode(paraJson);
            if (decoded is List) {
              translatedBody = decoded.map((e) => e.toString()).join('\n');
            }
          } catch (_) {}
        }

        if (translatedBody != null &&
            translatedBody.toLowerCase().contains(lowerQuery)) {
          hits.add(
            BookChapterSearchHit(
              chapterId: chapterId,
              chapterIdx: idx,
              chapterTitle: displayTitle,
              snippet: _buildSearchSnippet(translatedBody, lowerQuery),
              isFromTranslation: true,
            ),
          );
          continue;
        }

        final rawBody = (row['raw_text'] as String?) ?? '';
        if (rawBody.isNotEmpty && rawBody.toLowerCase().contains(lowerQuery)) {
          hits.add(
            BookChapterSearchHit(
              chapterId: chapterId,
              chapterIdx: idx,
              chapterTitle: displayTitle,
              snippet: _buildSearchSnippet(rawBody, lowerQuery),
              isFromTranslation: false,
            ),
          );
          continue;
        }

        if (displayTitle.toLowerCase().contains(lowerQuery)) {
          hits.add(
            BookChapterSearchHit(
              chapterId: chapterId,
              chapterIdx: idx,
              chapterTitle: displayTitle,
              snippet: displayTitle,
              isFromTranslation: trTitle != null && trTitle.isNotEmpty,
            ),
          );
        }
      }
      lastIdx = (rows.last['idx'] as int?) ?? 0;
      lastChapterId = rows.last['id']! as String;
      if (rows.length < pageSize) break;
    }
    return hits;
  }

  static String _buildSearchSnippet(String body, String lowerQuery) {
    final normalized = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    final pos = normalized.toLowerCase().indexOf(lowerQuery);
    if (pos < 0) {
      return normalized.length > 120
          ? '${normalized.substring(0, 120)}...'
          : normalized;
    }
    final start = (pos - 45).clamp(0, normalized.length);
    final end = (pos + lowerQuery.length + 75).clamp(0, normalized.length);
    final prefix = start > 0 ? '...' : '';
    final suffix = end < normalized.length ? '...' : '';
    return '$prefix${normalized.substring(start, end)}$suffix';
  }

  Future<Map<String, String>> listTranslatedTitlesByBookId(String bookId) async {
    final rows = await db.rawQuery(
      '''
      SELECT t.chapter_id, t.translated_title
      FROM translations t
      INNER JOIN chapters c ON c.id = t.chapter_id
      WHERE c.book_id = ?
      ''',
      [bookId],
    );
    final result = <String, String>{};
    for (final r in rows) {
      final id = r['chapter_id'] as String?;
      final title = (r['translated_title'] as String?)?.trim();
      if (id != null && title != null && title.isNotEmpty) {
        result[id] = title;
      }
    }
    return result;
  }

  Future<int> getTranslationStyleLevel() async {
    final raw = await getSetting('ai.translation_style_level');
    final parsed = int.tryParse(raw ?? '');
    if (parsed == null) return 2;
    return parsed.clamp(1, 3);
  }

  Future<void> setTranslationStyleLevel(int level) async {
    await setSetting('ai.translation_style_level', '${level.clamp(1, 3)}');
  }

  /// Chặng C3: Cập nhật đúng 1 đoạn đã dịch trong `translations.paragraphs_json`
  /// mà không chạm vào `chapter_raw`, đồng thời xóa `render_cache` chương đó.
  Future<void> updateTranslatedParagraph({
    required String chapterId,
    required int paragraphIndex,
    required String newParagraphText,
    int extraTokensIn = 0,
    int extraTokensOut = 0,
  }) async {
    await db.transaction((txn) async {
      final rows = await txn.query(
        'translations',
        columns: ['paragraphs_json', 'tokens_in', 'tokens_out'],
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('Chưa có bản dịch cho chương $chapterId.');
      }
      final rawJson = rows.first['paragraphs_json']! as String;
      final decoded = jsonDecode(rawJson);
      final paras = decoded is List
          ? decoded.map((e) => e.toString()).toList()
          : <String>[];
      if (paragraphIndex < 0 || paragraphIndex >= paras.length) {
        throw RangeError.index(paragraphIndex, paras, 'paragraphIndex');
      }
      paras[paragraphIndex] = newParagraphText.trim();
      final oldIn = (rows.first['tokens_in'] as int?) ?? 0;
      final oldOut = (rows.first['tokens_out'] as int?) ?? 0;

      await txn.update(
        'translations',
        {
          'paragraphs_json': jsonEncode(paras),
          'tokens_in': oldIn + extraTokensIn,
          'tokens_out': oldOut + extraTokensOut,
        },
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
      );
      await txn.delete(
        'render_cache',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
      );
    });
  }

  /// Lưu kết quả dịch AI vào bảng `translations`, cập nhật `glossary_terms` mới phát hiện
  /// và xóa `render_cache` cũ của chương (tuyệt đối giữ nguyên `chapter_raw`).
  Future<void> saveTranslation({
    required String bookId,
    required String chapterId,
    required TranslationResult result,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final chapters = await txn.query(
        'chapters',
        columns: ['id'],
        where: 'id = ? AND book_id = ?',
        whereArgs: [chapterId, bookId],
        limit: 1,
      );
      if (chapters.isEmpty) return;

      await txn.insert(
        'translations',
        {
          'chapter_id': chapterId,
          'translated_title': result.translatedTitle,
          'paragraphs_json': jsonEncode(result.paragraphs),
          'summary': result.summary,
          'model': result.model,
          'prompt_ver': 1,
          'glossary_ver': 1,
          'tokens_in': result.tokensIn,
          'tokens_out': result.tokensOut,
          'created_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.update(
        'chapters',
        {'content_status': 'translated'},
        where: 'id = ?',
        whereArgs: [chapterId],
      );
      await txn.delete(
        'render_cache',
        where: 'chapter_id = ?',
        whereArgs: [chapterId],
      );

      for (final term in result.newTerms) {
        final src = term.src.trim();
        final vi = term.vi.trim();
        if (src.isEmpty || vi.isEmpty) continue;
        final existing = await txn.query(
          'glossary_terms',
          columns: ['id', 'type', 'locked'],
          where: 'book_id = ? AND src = ?',
          whereArgs: [bookId, src],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert(
            'glossary_terms',
            {
              'id': stableGlossaryId(bookId, src),
              'book_id': bookId,
              'src': src,
              'vi': vi,
              'type': term.type,
              'locked': 0,
              'hits': 1,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        } else {
          final isLocked = ((existing.first['locked'] as int?) ?? 0) == 1;
          final oldType = ((existing.first['type'] as String?) ?? '').toLowerCase();
          final newType = term.type.trim().toLowerCase();
          // Nâng cấp từ nhãn chung ('name'/'character'/'term') sang nhãn giới tính cụ thể ('char_m'/'char_f'/'char_n')
          // nếu người dùng chưa khóa thủ công (Chặng C2, 0 đổi DB).
          if (!isLocked &&
              (oldType == 'name' || oldType == 'character' || oldType == 'term') &&
              (newType == 'char_m' || newType == 'char_f' || newType == 'char_n')) {
            await txn.update(
              'glossary_terms',
              {'type': newType},
              where: 'id = ?',
              whereArgs: [existing.first['id']],
            );
          }
        }
      }
    });
  }

  Future<List<TranslationTerm>> listGlossaryTerms(String bookId) async {
    final rows = await db.query(
      'glossary_terms',
      where: 'book_id = ?',
      whereArgs: [bookId],
      orderBy: 'locked DESC, hits DESC',
    );
    return rows
        .map(
          (r) => TranslationTerm(
            src: r['src']! as String,
            vi: r['vi']! as String,
            type: (r['type'] as String?) ?? 'term',
          ),
        )
        .toList();
  }

  Future<List<GlossaryTermRecord>> listGlossaryTermRecords({
    String? bookId,
  }) async {
    final rows = bookId == null
        ? await db.query(
            'glossary_terms',
            orderBy: 'locked DESC, hits DESC, src ASC',
          )
        : await db.query(
            'glossary_terms',
            where: 'book_id = ?',
            whereArgs: [bookId],
            orderBy: 'locked DESC, hits DESC, src ASC',
          );
    return rows.map(GlossaryTermRecord.fromMap).toList();
  }

  Future<void> upsertGlossaryTermRecord(GlossaryTermRecord term) async {
    await db.insert(
      'glossary_terms',
      term.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> toggleGlossaryLock(String termId, bool locked) async {
    await db.update(
      'glossary_terms',
      {'locked': locked ? 1 : 0},
      where: 'id = ?',
      whereArgs: [termId],
    );
  }

  Future<void> deleteGlossaryTerm(String termId) async {
    await db.delete('glossary_terms', where: 'id = ?', whereArgs: [termId]);
  }

  Future<List<QueueSessionOverview>> listQueueSessionOverviews() async {
    final sessions = await db.query(
      'queue_sessions',
      orderBy: 'started_at DESC',
    );
    if (sessions.isEmpty) return const [];

    final counts = await db.rawQuery(
      'SELECT session_id, status, COUNT(*) AS cnt '
      'FROM download_queue '
      'WHERE session_id IS NOT NULL '
      'GROUP BY session_id, status',
    );
    final countsBySession = <String, Map<String, int>>{};
    for (final row in counts) {
      final sid = row['session_id'] as String?;
      final status = row['status'] as String?;
      if (sid == null || status == null) continue;
      final bucket = countsBySession.putIfAbsent(sid, () => <String, int>{});
      bucket[status] = (row['cnt'] as int?) ?? 0;
    }

    return [
      for (final s in sessions)
        () {
          final id = s['id']! as String;
          final map = countsBySession[id] ?? const <String, int>{};
          return QueueSessionOverview(
            id: id,
            maxChapters: (s['max_chapters'] as int?) ?? 100,
            maxTokens: (s['max_tokens'] as int?) ?? 500000,
            usedTokens: (s['used_tokens'] as int?) ?? 0,
            wifiOnly: ((s['wifi_only'] as int?) ?? 1) == 1,
            chargingOnly: ((s['charging_only'] as int?) ?? 0) == 1,
            startedAt: (s['started_at'] as int?) ?? 0,
            pendingCount: map['pending'] ?? 0,
            runningCount: map['running'] ?? 0,
            doneCount: map['done'] ?? 0,
            failedCount: map['failed'] ?? 0,
            pausedCount: map['paused'] ?? 0,
          );
        }(),
    ];
  }

  Future<void> pauseQueueSession(String sessionId) async {
    // Chỉ tạm dừng các mục chưa chạy để không làm mất dấu executor đang giữ mục `running`.
    await db.update(
      'download_queue',
      {
        'status': 'paused',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: "session_id = ? AND status = 'pending'",
      whereArgs: [sessionId],
    );
  }

  Future<void> resumeQueueSession(String sessionId) async {
    await db.update(
      'download_queue',
      {
        'status': 'pending',
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: "session_id = ? AND status IN ('paused', 'failed')",
      whereArgs: [sessionId],
    );
    await db.delete(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['queue.bg_retry_count.$sessionId'],
    );
  }

  Future<void> deleteQueueSession(String sessionId) async {
    await db.transaction((txn) async {
      await txn.delete(
        'app_settings',
        where: 'key = ?',
        whereArgs: ['queue.bg_retry_count.$sessionId'],
      );
      await txn.delete(
        'download_queue',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'queue_sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
  }

  /// Thống kê tổng token & phân bổ theo từng truyện / theo ngày từ bảng `translations`
  /// bằng SQL `GROUP BY` trực tiếp (PERF-08 Q5: tránh kéo hàng chục nghìn dòng Map về Dart).
  Future<TokenUsageSummary> getTokenUsageSummary({int recentDays = 7}) async {
    final safeRecentDays = recentDays.clamp(1, 365);

    // 1) Tổng chương & tổng token theo model (chỉ trả ~1–5 dòng).
    final modelRows = await db.rawQuery('''
      SELECT COALESCE(NULLIF(TRIM(t.model), ''), 'unknown') AS model_key,
             COUNT(*) AS ch_cnt,
             COALESCE(SUM(t.tokens_in), 0) AS sum_in,
             COALESCE(SUM(t.tokens_out), 0) AS sum_out
      FROM translations t
      INNER JOIN chapters c ON c.id = t.chapter_id
      GROUP BY model_key
    ''');

    var translatedChapters = 0;
    var totalIn = 0;
    var totalOut = 0;
    final byModel = <String, ({int tokensIn, int tokensOut})>{};
    for (final r in modelRows) {
      final model = (r['model_key'] as String?) ?? 'unknown';
      final cnt = (r['ch_cnt'] as int?) ?? 0;
      final sIn = (r['sum_in'] as int?) ?? 0;
      final sOut = (r['sum_out'] as int?) ?? 0;
      translatedChapters += cnt;
      totalIn += sIn;
      totalOut += sOut;
      byModel[model] = (tokensIn: sIn, tokensOut: sOut);
    }

    if (translatedChapters == 0) {
      return const TokenUsageSummary(
        translatedChapters: 0,
        totalTokensIn: 0,
        totalTokensOut: 0,
        byModel: {},
        byBook: [],
        recentDays: [],
      );
    }

    // 2) Phân bổ theo truyện (bare column `t.model` lấy đúng dòng đạt MAX(t.created_at) trong SQLite).
    final bookRows = await db.rawQuery('''
      SELECT c.book_id,
             COALESCE(b.title, c.book_id) AS book_title,
             COUNT(*) AS ch_cnt,
             COALESCE(SUM(t.tokens_in), 0) AS sum_in,
             COALESCE(SUM(t.tokens_out), 0) AS sum_out,
             COALESCE(NULLIF(TRIM(t.model), ''), 'unknown') AS last_model,
             MAX(t.created_at) AS latest_at
      FROM translations t
      INNER JOIN chapters c ON c.id = t.chapter_id
      LEFT JOIN books b ON b.id = c.book_id
      GROUP BY c.book_id
      ORDER BY (COALESCE(SUM(t.tokens_in), 0) + COALESCE(SUM(t.tokens_out), 0)) DESC
    ''');

    final bookList = <BookTokenUsage>[
      for (final r in bookRows)
        BookTokenUsage(
          bookId: (r['book_id'] as String?) ?? 'unknown',
          title: (r['book_title'] as String?) ??
              ((r['book_id'] as String?) ?? 'unknown'),
          translatedChapters: (r['ch_cnt'] as int?) ?? 0,
          tokensIn: (r['sum_in'] as int?) ?? 0,
          tokensOut: (r['sum_out'] as int?) ?? 0,
          lastModel: (r['last_model'] as String?) ?? 'unknown',
        ),
    ];

    // 3) Phân bổ theo ngày gần nhất (chỉ trả đúng `safeRecentDays` dòng).
    final dayRows = await db.rawQuery(
      '''
      SELECT strftime('%Y-%m-%d', t.created_at / 1000, 'unixepoch', 'localtime') AS day_key,
             COUNT(*) AS ch_cnt,
             COALESCE(SUM(t.tokens_in), 0) AS sum_in,
             COALESCE(SUM(t.tokens_out), 0) AS sum_out
      FROM translations t
      INNER JOIN chapters c ON c.id = t.chapter_id
      WHERE t.created_at > 0
      GROUP BY day_key
      ORDER BY day_key DESC
      LIMIT ?
      ''',
      [safeRecentDays],
    );

    final dayList = <DailyTokenUsage>[
      for (final r in dayRows)
        if ((r['day_key'] as String?) != null)
          DailyTokenUsage(
            dateKey: r['day_key']! as String,
            translatedChapters: (r['ch_cnt'] as int?) ?? 0,
            tokensIn: (r['sum_in'] as int?) ?? 0,
            tokensOut: (r['sum_out'] as int?) ?? 0,
          ),
    ];

    return TokenUsageSummary(
      translatedChapters: translatedChapters,
      totalTokensIn: totalIn,
      totalTokensOut: totalOut,
      byModel: byModel,
      byBook: bookList,
      recentDays: dayList,
    );
  }
}

class GlossaryTermRecord {
  const GlossaryTermRecord({
    required this.id,
    this.bookId,
    required this.src,
    required this.vi,
    this.type = 'term',
    this.locked = true,
    this.hits = 0,
  });

  final String id;
  final String? bookId;
  final String src;
  final String vi;
  final String type;
  final bool locked;
  final int hits;

  factory GlossaryTermRecord.fromMap(Map<String, Object?> map) {
    return GlossaryTermRecord(
      id: map['id']! as String,
      bookId: map['book_id'] as String?,
      src: map['src']! as String,
      vi: map['vi']! as String,
      type: (map['type'] as String?) ?? 'term',
      locked: ((map['locked'] as int?) ?? 1) == 1,
      hits: (map['hits'] as int?) ?? 0,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'book_id': bookId,
        'src': src,
        'vi': vi,
        'type': type,
        'locked': locked ? 1 : 0,
        'hits': hits,
      };
}

class QueueSessionOverview {
  const QueueSessionOverview({
    required this.id,
    required this.maxChapters,
    required this.maxTokens,
    required this.usedTokens,
    required this.wifiOnly,
    required this.chargingOnly,
    required this.startedAt,
    required this.pendingCount,
    required this.runningCount,
    required this.doneCount,
    required this.failedCount,
    required this.pausedCount,
  });

  final String id;
  final int maxChapters;
  final int maxTokens;
  final int usedTokens;
  final bool wifiOnly;
  final bool chargingOnly;
  final int startedAt;
  final int pendingCount;
  final int runningCount;
  final int doneCount;
  final int failedCount;
  final int pausedCount;

  int get totalItems =>
      pendingCount + runningCount + doneCount + failedCount + pausedCount;

  bool get hasActiveOrPending => pendingCount > 0 || runningCount > 0;
  bool get hasPausedOrFailed => pausedCount > 0 || failedCount > 0;
}

class BookTokenUsage {
  const BookTokenUsage({
    required this.bookId,
    required this.title,
    required this.translatedChapters,
    required this.tokensIn,
    required this.tokensOut,
    required this.lastModel,
  });

  final String bookId;
  final String title;
  final int translatedChapters;
  final int tokensIn;
  final int tokensOut;
  final String lastModel;

  int get totalTokens => tokensIn + tokensOut;
}

class DailyTokenUsage {
  const DailyTokenUsage({
    required this.dateKey,
    required this.translatedChapters,
    required this.tokensIn,
    required this.tokensOut,
  });

  final String dateKey;
  final int translatedChapters;
  final int tokensIn;
  final int tokensOut;

  int get totalTokens => tokensIn + tokensOut;
}

class TokenUsageSummary {
  const TokenUsageSummary({
    required this.translatedChapters,
    required this.totalTokensIn,
    required this.totalTokensOut,
    required this.byModel,
    required this.byBook,
    required this.recentDays,
  });

  final int translatedChapters;
  final int totalTokensIn;
  final int totalTokensOut;
  final Map<String, ({int tokensIn, int tokensOut})> byModel;
  final List<BookTokenUsage> byBook;
  final List<DailyTokenUsage> recentDays;

  int get totalTokens => totalTokensIn + totalTokensOut;
}
