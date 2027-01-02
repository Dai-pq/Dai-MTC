import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _boundaryBookId = 'perf_08_boundary';
const _boundaryText = 'Guild Master 上古灵剑 Đột Phá';

// Insert in reverse order so idx alone cannot guarantee the expected ID order.
// Positions 100 through 104 share idx = 100 across the default page boundary.
Future<List<ChapterRecord>> _seedBoundaryChapters(
  AppDatabase appDb,
  BookRepository repo,
) async {
  await repo.upsertBook(
    const BookRecord(
      id: _boundaryBookId,
      bookIdentityKey: 'perf_08|boundary',
      title: 'Truyện mẫu ranh giới trang',
    ),
  );
  final chapters = List<ChapterRecord>.generate(250, (i) {
    final number = i + 1;
    return ChapterRecord(
      id: 'boundary_${number.toString().padLeft(4, '0')}',
      bookId: _boundaryBookId,
      idx: number >= 100 && number <= 104 ? 100 : number,
      title: number % 4 == 3 ? 'Chương $number: $_boundaryText' : 'Chương $number',
      url: 'https://example.invalid/perf-08/$number',
    );
  });

  await appDb.db.transaction((txn) async {
    final batch = txn.batch();
    for (var i = chapters.length - 1; i >= 0; i--) {
      final chapter = chapters[i];
      final variant = (i + 1) % 4;
      batch.insert('chapters', {
        'id': chapter.id,
        'book_id': chapter.bookId,
        'idx': chapter.idx,
        'title': chapter.title,
        'url': chapter.url,
      });
      batch.insert('chapter_raw', {
        'chapter_id': chapter.id,
        'raw_text': variant == 0 ? _boundaryText : 'Nội dung gốc mẫu.',
        'fetched_at': 0,
      });
      if (variant == 1 || variant == 2) {
        batch.insert('translations', {
          'chapter_id': chapter.id,
          'translated_title': variant == 2 ? _boundaryText : 'Tiêu đề bản dịch',
          'paragraphs_json': jsonEncode([
            variant == 1 ? _boundaryText : 'Nội dung bản dịch mẫu.',
          ]),
          'model': 'test',
          'created_at': 0,
        });
      }
    }
    await batch.commit(noResult: true);
  });

  chapters.sort((a, b) {
    final byIdx = a.idx.compareTo(b.idx);
    return byIdx != 0 ? byIdx : a.id.compareTo(b.id);
  });
  return chapters;
}

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);
  });

  tearDown(() async {
    await appDb.close();
  });

  test('Vietnamese search keeps all duplicate indices across page 100/101',
      () async {
    final expected = await _seedBoundaryChapters(appDb, repo);
    final hits = await repo.searchChaptersInBook(
      bookId: _boundaryBookId,
      query: 'đột phá',
      limit: 300,
    );

    expect(hits, hasLength(250));
    expect(hits.map((hit) => hit.chapterId).toSet(), hasLength(250));
    expect(hits.map((hit) => hit.chapterId), expected.map((c) => c.id));
    expect(hits.map((hit) => hit.chapterIdx), expected.map((c) => c.idx));
    expect(
      hits.where((hit) => hit.chapterIdx == 100).map((hit) => hit.chapterId),
      [
        'boundary_0100',
        'boundary_0101',
        'boundary_0102',
        'boundary_0103',
        'boundary_0104',
      ],
    );
    for (var i = 1; i < hits.length; i++) {
      final previous = hits[i - 1];
      final current = hits[i];
      expect(
        previous.chapterIdx < current.chapterIdx ||
            (previous.chapterIdx == current.chapterIdx &&
                previous.chapterId.compareTo(current.chapterId) < 0),
        isTrue,
      );
    }
    expect(
      hits.every((hit) => hit.snippet.toLowerCase().contains('đột phá')),
      isTrue,
    );
    expect(hits[99].isFromTranslation, isFalse); // Raw body.
    expect(hits[100].isFromTranslation, isTrue); // Translated body.
    expect(hits[100].chapterTitle, 'Tiêu đề bản dịch');
    expect(hits[101].isFromTranslation, isTrue); // Translated title.
    expect(hits[101].chapterTitle, _boundaryText);
    expect(hits[102].isFromTranslation, isFalse); // Raw title.
  });

  test('LIKE and Vietnamese branches respect ordering and partial-page limits',
      () async {
    final expected = await _seedBoundaryChapters(appDb, repo);
    for (final query in ['guild master', '上古灵剑', 'đột phá']) {
      final allHits = await repo.searchChaptersInBook(
        bookId: _boundaryBookId,
        query: query,
        limit: 300,
      );
      expect(
        allHits.map((hit) => hit.chapterId),
        expected.map((c) => c.id),
        reason: query,
      );
      expect(
        allHits.map((hit) => hit.chapterId).toSet(),
        hasLength(250),
        reason: query,
      );

      final defaultHits = await repo.searchChaptersInBook(
        bookId: _boundaryBookId,
        query: query,
      );
      expect(
        defaultHits.map((hit) => hit.chapterId),
        expected.take(60).map((c) => c.id),
        reason: query,
      );

      for (final limit in [1, 100, 101, 103, 205]) {
        final hits = await repo.searchChaptersInBook(
          bookId: _boundaryBookId,
          query: query,
          limit: limit,
        );
        expect(hits, hasLength(limit), reason: '$query, limit=$limit');
        expect(
          hits.map((hit) => hit.chapterId),
          expected.take(limit).map((c) => c.id),
          reason: '$query, limit=$limit',
        );
      }
    }
  });

  test('benchmark Vietnamese keyset search across 5000 chapters', () async {
    const bookId = 'perf_08_5000';
    const matchingIndices = [50, 2500, 4999];
    await repo.upsertBook(
      const BookRecord(
        id: bookId,
        bookIdentityKey: 'perf_08|5000',
        title: 'Truyện mẫu 5000 chương',
      ),
    );
    await appDb.db.transaction((txn) async {
      final batch = txn.batch();
      for (var idx = 1; idx <= 5000; idx++) {
        final chapterId = 'bench_${idx.toString().padLeft(4, '0')}';
        batch.insert('chapters', {
          'id': chapterId,
          'book_id': bookId,
          'idx': idx,
          'title': 'Chương $idx',
          'url': 'https://example.invalid/perf-08/bench/$idx',
        });
        batch.insert('chapter_raw', {
          'chapter_id': chapterId,
          'raw_text': matchingIndices.contains(idx)
              ? 'Chương $idx: Cửu Thiên Huyền Công.'
              : 'Nội dung mẫu chương $idx.',
          'fetched_at': 0,
        });
      }
      await batch.commit(noResult: true);
    });

    final sw = Stopwatch()..start();
    final hits = await repo.searchChaptersInBook(
      bookId: bookId,
      query: 'cửu thiên huyền công',
    );
    sw.stop();
    debugPrint(
      '[BENCH PERF-08] 5000 chapters VN keyset search: '
      '${sw.elapsedMilliseconds} ms, hits=${hits.length}',
    );
    expect(hits.map((hit) => hit.chapterIdx), [50, 2500, 4999]);
    expect(hits.map((hit) => hit.chapterId).toSet(), hasLength(3));
  });
}
