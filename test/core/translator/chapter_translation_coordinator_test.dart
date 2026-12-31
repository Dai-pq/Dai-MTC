import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/translator/chapter_translation_coordinator.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _result = TranslationResult(
  translatedTitle: 'Chương mẫu',
  paragraphs: ['Đoạn dịch mẫu.'],
  newTerms: [],
  summary: '',
  model: 'fake',
  tokensIn: 10,
  tokensOut: 5,
);

void main() {
  test('same chapter shares the exact future and runs one task', () async {
    final coordinator = ChapterTranslationCoordinator();
    final completion = Completer<TranslationResult>();
    var calls = 0;
    Future<TranslationResult> task() {
      calls++;
      return completion.future;
    }

    final first = coordinator.runExclusive('chapter', task);
    final second = coordinator.runExclusive('chapter', task);
    expect(identical(first, second), isTrue);
    expect(coordinator.isInFlight('chapter'), isTrue);
    completion.complete(_result);
    expect(await first, same(_result));
    expect(await second, same(_result));
    expect(calls, 1);
    expect(coordinator.isInFlight('chapter'), isFalse);
  });

  test('tracked callers distinguish the owner from a joiner', () async {
    final coordinator = ChapterTranslationCoordinator();
    final completion = Completer<TranslationResult>();
    var calls = 0;
    Future<TranslationResult> task() {
      calls++;
      return completion.future;
    }

    final owner = coordinator.runExclusiveTracked('chapter', task);
    final joiner = coordinator.runExclusiveTracked('chapter', task);
    completion.complete(_result);
    expect((await owner).joinedExisting, isFalse);
    final joined = await joiner;
    expect(joined.joinedExisting, isTrue);
    expect(joined.result, same(_result));
    expect(calls, 1);
  });

  test('different chapters run independently', () async {
    final coordinator = ChapterTranslationCoordinator();
    final pending = Completer<TranslationResult>();
    final first = coordinator.runExclusive('one', () => pending.future);
    final second = coordinator.runExclusive('two', () async => _result);

    expect(await second, same(_result));
    expect(coordinator.isInFlight('one'), isTrue);
    expect(coordinator.isInFlight('two'), isFalse);
    pending.complete(_result);
    await first;
    expect(coordinator.isInFlight('one'), isFalse);
  });

  for (final synchronous in [true, false]) {
    test('releases lock after ${synchronous ? 'sync' : 'async'} error', () async {
      final coordinator = ChapterTranslationCoordinator();
      final completion = Completer<TranslationResult>();
      var calls = 0;
      final first = coordinator.runExclusive('chapter', () {
        calls++;
        if (synchronous) throw StateError('fake failure');
        return completion.future;
      });
      final second = coordinator.runExclusive('chapter', () async {
        calls++;
        return _result;
      });
      final firstError = expectLater(first, throwsStateError);
      final secondError = expectLater(second, throwsStateError);
      if (!synchronous) completion.completeError(StateError('fake failure'));
      await Future.wait([firstError, secondError]);

      expect(calls, 1);
      expect(coordinator.isInFlight('chapter'), isFalse);
      expect(
        await coordinator.runExclusive('chapter', () async => _result),
        same(_result),
      );
      expect(coordinator.isInFlight('chapter'), isFalse);
    });
  }

  test('queue guard matches only fresh running translations of the chapter',
      () async {
    sqfliteFfiInit();
    final database = await AppDatabase.openInMemory();
    addTearDown(database.close);
    final repo = BookRepository(database.db);
    await repo.upsertBook(
      const BookRecord(
        id: 'book',
        bookIdentityKey: 'fixture-book',
        title: 'Sách mẫu',
      ),
    );
    await repo.upsertChapters('book', const [
      ChapterRecord(
        id: 'chapter',
        bookId: 'book',
        idx: 1,
        title: 'Chương mẫu',
        url: '',
      ),
    ]);
    final now = DateTime.now().millisecondsSinceEpoch;
    final stale = now -
        DownloadQueueWorker.defaultStaleRunningThreshold.inMilliseconds -
        1000;
    expect(await isChapterRunningInQueue(database.db, 'chapter'), isFalse);

    for (final scenario in [
      (action: 'translate', status: 'running', updatedAt: now, expected: true),
      (action: 'translate', status: 'running', updatedAt: stale, expected: false),
      (action: 'fetch', status: 'running', updatedAt: now, expected: false),
      (action: 'translate', status: 'pending', updatedAt: now, expected: false),
      (action: 'translate', status: 'done', updatedAt: now, expected: false),
    ]) {
      await database.db.delete('download_queue');
      await database.db.insert('download_queue', {
        'id': 'queue-item',
        'chapter_id': 'chapter',
        'action': scenario.action,
        'status': scenario.status,
        'updated_at': scenario.updatedAt,
      });
      expect(
        await isChapterRunningInQueue(database.db, 'chapter'),
        scenario.expected,
      );
      expect(await isChapterRunningInQueue(database.db, 'other'), isFalse);
    }
  });
}
