import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:path/path.dart' as p;

class _SpyWakelock implements WakelockGuard {
  int acquireCount = 0;
  int releaseCount = 0;

  @override
  Future<void> acquire() async => acquireCount++;

  @override
  Future<void> release() async => releaseCount++;
}

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  Future<List<String>> seedChapters(int count) async {
    await repo.upsertBook(
      const BookRecord(
        id: 'book_q1',
        bookIdentityKey: 'truyen-q1|tac-gia',
        title: 'Truyện Treo Máy',
      ),
    );
    final ids = <String>[];
    final chapters = <ChapterRecord>[];
    for (var i = 1; i <= count; i++) {
      final id = 'ch_$i';
      ids.add(id);
      chapters.add(
        ChapterRecord(
          id: id,
          bookId: 'book_q1',
          idx: i,
          title: 'Chương $i',
          url: '/book/q1/ch-$i',
        ),
      );
    }
    await repo.upsertChapters('book_q1', chapters);
    return ids;
  }

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);
  });

  tearDown(() async {
    await appDb.close();
  });

  for (final error in [
    const QueueTransientException('err', partialTokensUsed: 1200),
    const QueueRateLimitException('err', partialTokensUsed: 1200),
    const QueueFatalException('err', partialTokensUsed: 1200),
  ]) {
    test('accounts for partial tokens after exhausted $error', () async {
      final chapterIds = await seedChapters(1);
      var calls = 0;
      final worker = DownloadQueueWorker(
        db: appDb.db,
        executor: (_) async {
          calls++;
          throw error;
        },
        delayFn: (_) async {},
      );
      final sessionId = await worker.createSession(id: 'qs_partial');
      await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);

      final summary = await worker.runSession(sessionId);

      expect(calls, error is QueueFatalException ? 1 : 3);
      expect(summary.failedInRun, 1);
      expect(summary.completedInRun, 0);
      expect(summary.totalUsedTokens, calls * 1200);
      final sessions = await appDb.db.query('queue_sessions');
      expect(sessions.single['used_tokens'], calls * 1200);
      final items = await worker.listSessionItems(sessionId);
      expect(items.single.status, 'failed');
    });
  }

  test('includes failed attempts and the successful attempt in the token budget',
      () async {
    final chapterIds = await seedChapters(2);
    var calls = 0;
    final worker = DownloadQueueWorker(
      db: appDb.db,
      executor: (_) async {
        calls++;
        if (calls < 3) {
          throw const QueueTransientException('err', partialTokensUsed: 1200);
        }
        return const QueueStepResult(tokensUsed: 50);
      },
      delayFn: (_) async {},
    );
    final sessionId = await worker.createSession(
      id: 'qs_partial_success',
      maxTokens: 2400,
    );
    await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);

    final summary = await worker.runSession(sessionId);

    expect(calls, 3);
    expect(summary.completedInRun, 1);
    expect(summary.totalUsedTokens, 2450);
    expect(summary.stopReason, QueueStopReason.tokenBudgetReached);
    final sessions = await appDb.db.query('queue_sessions');
    expect(sessions.single['used_tokens'], 2450);
    final items = await worker.listSessionItems(sessionId);
    expect(items.map((item) => item.status), ['done', 'pending']);
  });

  for (final timeout in [false, true]) {
    test('keeps partial tokens when interrupted during backoff (timeout=$timeout)',
        () async {
      final chapterIds = await seedChapters(1);
      var calls = 0;
      late DownloadQueueWorker worker;
      worker = DownloadQueueWorker(
        db: appDb.db,
        executor: (_) async {
          calls++;
          throw const QueueRateLimitException('err', partialTokensUsed: 1200);
        },
        delayFn: (_) async {
          if (timeout) {
            worker.onSystemTimeout();
          } else {
            worker.requestPause();
          }
        },
      );
      final sessionId = await worker.createSession(id: 'qs_partial_interrupted');
      await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);

      final summary = await worker.runSession(sessionId);

      expect(calls, 1);
      expect(summary.totalUsedTokens, 1200);
      expect(summary.failedInRun, 0);
      expect(
        summary.stopReason,
        timeout ? QueueStopReason.systemTimeout : QueueStopReason.paused,
      );
      final sessions = await appDb.db.query('queue_sessions');
      expect(sessions.single['used_tokens'], 1200);
      final items = await worker.listSessionItems(sessionId);
      expect(items.single.status, 'pending');
      expect(items.single.attempts, 1);
    });
  }

  test('stops safely if the session was deleted before starting', () async {
    final wakelock = _SpyWakelock();
    var calls = 0;
    final worker = DownloadQueueWorker(
      db: appDb.db,
      wakelock: wakelock,
      executor: (_) async {
        calls++;
        return const QueueStepResult();
      },
    );
    final sessionId = await worker.createSession(id: 'qs_deleted');
    await repo.deleteQueueSession(sessionId);

    final summary = await worker.runSession(sessionId);

    expect(summary.stopReason, QueueStopReason.paused);
    expect(summary.completedInRun, 0);
    expect(summary.failedInRun, 0);
    expect(summary.totalUsedTokens, 0);
    expect(calls, 0);
    expect(wakelock.acquireCount, 1);
    expect(wakelock.releaseCount, 1);
  });

  for (final fail in [false, true]) {
    test('stops when the session is deleted during item 1, fail=$fail',
        () async {
      final chapterIds = await seedChapters(2);
      final processed = <String>[];
      final wakelock = _SpyWakelock();
      final worker = DownloadQueueWorker(
        db: appDb.db,
        wakelock: wakelock,
        executor: (item) async {
          processed.add(item.chapterId);
          // Simulate deletion while the first in-flight executor is awaiting I/O.
          await appDb.db.delete(
            'queue_sessions',
            where: 'id = ?',
            whereArgs: [item.sessionId],
          );
          if (fail) throw StateError('executor failed after deletion');
          return const QueueStepResult(tokensUsed: 100);
        },
      );
      final sessionId = await worker.createSession(id: 'qs_deleted_in_flight');
      await worker.enqueueChapters(
        sessionId: sessionId,
        chapterIds: chapterIds,
      );

      final summary = await worker.runSession(sessionId);

      expect(summary.stopReason, QueueStopReason.paused);
      expect(summary.totalUsedTokens, 0);
      expect(processed, [chapterIds.first]);
      expect(await appDb.db.query('queue_sessions'), isEmpty);
      final secondItem = (await appDb.db.query(
        'download_queue',
        where: 'chapter_id = ?',
        whereArgs: [chapterIds.last],
      )).single;
      expect(secondItem['status'], 'pending');
      expect(secondItem['attempts'], 0);
      expect(wakelock.acquireCount, 1);
      expect(wakelock.releaseCount, 1);
    });
  }

  test('two file connections claim each chapter once without SQLITE_BUSY',
      () async {
    final directory = Directory.systemTemp.createTempSync('queue_claim_');
    addTearDown(() async {
      await directory.delete(recursive: true);
    });
    final path = p.join(directory.path, 'queue.db');
    final firstDb = await AppDatabase.openAtPath(path, singleInstance: false);
    addTearDown(firstDb.close);
    final secondDb = await AppDatabase.openAtPath(path, singleInstance: false);
    addTearDown(secondDb.close);
    expect(identical(firstDb.db, secondDb.db), isFalse);

    repo = BookRepository(firstDb.db);
    final chapterIds = await seedChapters(4);
    final calls = <String, int>{};
    Future<QueueStepResult> execute(QueueItem item) async {
      calls.update(item.chapterId, (count) => count + 1, ifAbsent: () => 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return const QueueStepResult(tokensUsed: 10);
    }

    final firstWorker = DownloadQueueWorker(db: firstDb.db, executor: execute);
    final secondWorker = DownloadQueueWorker(db: secondDb.db, executor: execute);
    final sessionId = await firstWorker.createSession(id: 'qs_parallel');
    await firstWorker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: chapterIds,
      action: 'translate',
    );

    // Future.wait must complete without a database-is-locked exception.
    final summaries = await Future.wait([
      firstWorker.runSession(sessionId),
      secondWorker.runSession(sessionId),
    ]);
    expect(
      summaries.every((s) => s.stopReason == QueueStopReason.completed),
      isTrue,
    );
    expect(summaries.fold<int>(0, (sum, s) => sum + s.completedInRun), 4);
    expect(summaries.fold<int>(0, (sum, s) => sum + s.failedInRun), 0);
    expect(calls, {for (final id in chapterIds) id: 1});
    final items = await firstWorker.listSessionItems(sessionId);
    expect(items.every((item) => item.status == 'done'), isTrue);
    expect(items.every((item) => item.error == null), isTrue);
    final sessions = await firstDb.db.query('queue_sessions');
    expect(sessions.single['used_tokens'], 40);
  });

  test('does not reclaim fresh running items from another worker', () async {
    final chapterIds = await seedChapters(1);
    final now = DateTime.utc(2026);
    const threshold = Duration(seconds: 5);
    final freshTimestamp =
        now.millisecondsSinceEpoch - threshold.inMilliseconds + 1;
    var calls = 0;
    final worker = DownloadQueueWorker(
      db: appDb.db,
      clock: () => now,
      staleRunningThreshold: threshold,
      executor: (_) async {
        calls++;
        return const QueueStepResult();
      },
    );
    final sessionId = await worker.createSession(id: 'qs_fresh');
    await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);
    await appDb.db.update('download_queue', {
      'status': 'running',
      'updated_at': freshTimestamp,
    });

    final summary = await worker.runSession(sessionId);
    expect(summary.stopReason, QueueStopReason.completed);
    expect(summary.completedInRun, 0);
    expect(calls, 0);
    final items = await appDb.db.query('download_queue');
    expect(items.single['status'], 'running');
    expect(items.single['updated_at'], freshTimestamp);
    expect(
      await DownloadQueueWorker.hasFreshRunningItems(
        appDb.db,
        sessionId: sessionId,
        staleThreshold: threshold,
        clock: () => now,
      ),
      isTrue,
    );
    expect(
      await DownloadQueueWorker.hasFreshRunningItems(
        appDb.db,
        staleThreshold: threshold,
        clock: () => now,
      ),
      isTrue,
    );
    expect(
      await DownloadQueueWorker.hasFreshRunningItems(
        appDb.db,
        sessionId: 'another_session',
        staleThreshold: threshold,
        clock: () => now,
      ),
      isFalse,
    );
  });

  for (final ageOffset in [0, 1]) {
    test('reclaims running items at stale cutoff minus ${ageOffset}ms', () async {
      final chapterIds = await seedChapters(1);
      final now = DateTime.utc(2026);
      final cutoff = now.millisecondsSinceEpoch -
          DownloadQueueWorker.defaultStaleRunningThreshold.inMilliseconds;
      final processed = <String>[];
      final worker = DownloadQueueWorker(
        db: appDb.db,
        clock: () => now,
        executor: (item) async {
          processed.add(item.chapterId);
          return const QueueStepResult();
        },
      );
      final sessionId = await worker.createSession(id: 'qs_stale');
      await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);
      await appDb.db.update('download_queue', {
        'status': 'running',
        'updated_at': cutoff - ageOffset,
      });
      expect(
        await DownloadQueueWorker.hasFreshRunningItems(
          appDb.db,
          clock: () => now,
        ),
        isFalse,
      );

      final summary = await worker.runSession(sessionId);
      expect(summary.completedInRun, 1);
      expect(processed, chapterIds);
      final items = await worker.listSessionItems(sessionId);
      expect(items.single.status, 'done');
    });
  }

  test('recovers paused checkpoints even when their timestamp is fresh',
      () async {
    final chapterIds = await seedChapters(1);
    final worker = DownloadQueueWorker(
      db: appDb.db,
      executor: (_) async => const QueueStepResult(),
    );
    final sessionId = await worker.createSession(id: 'qs_paused');
    await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);
    await appDb.db.update('download_queue', {'status': 'paused'});

    final summary = await worker.runSession(sessionId);
    expect(summary.completedInRun, 1);
    expect((await worker.listSessionItems(sessionId)).single.status, 'done');
  });

  for (final fail in [false, true]) {
    test('heartbeat refreshes running item and stops after fail=$fail', () async {
      final chapterIds = await seedChapters(1);
      final entered = Completer<void>();
      final release = Completer<void>();
      final now = DateTime.utc(2026);
      var clockCalls = 0;
      final worker = DownloadQueueWorker(
        db: appDb.db,
        heartbeatInterval: const Duration(milliseconds: 40),
        clock: () => now.add(Duration(milliseconds: clockCalls++)),
        executor: (_) async {
          entered.complete();
          await release.future;
          if (fail) throw StateError('executor failed');
          return const QueueStepResult();
        },
      );
      final sessionId = await worker.createSession(id: 'qs_heartbeat');
      await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);
      Future<void> observeHeartbeat() async {
        try {
          await entered.future.timeout(const Duration(seconds: 2));
          final claimedRows = await appDb.db.query('download_queue');
          final claimedAt = claimedRows.single['updated_at'] as int;
          await Future<void>.delayed(const Duration(milliseconds: 130));
          var heartbeatRows = await appDb.db.query('download_queue');
          final deadline = DateTime.now().add(const Duration(seconds: 2));
          while ((heartbeatRows.single['updated_at'] as int) <= claimedAt &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            heartbeatRows = await appDb.db.query('download_queue');
          }
          expect(heartbeatRows.single['status'], 'running');
          expect(heartbeatRows.single['updated_at'], greaterThan(claimedAt));
        } finally {
          release.complete();
        }
      }

      late QueueRunSummary summary;
      await Future.wait<void>([
        worker.runSession(sessionId).then((result) {
          summary = result;
        }),
        observeHeartbeat(),
      ]);
      expect(summary.completedInRun, fail ? 0 : 1);
      expect(summary.failedInRun, fail ? 1 : 0);
      final finalRows = await appDb.db.query('download_queue');
      expect(finalRows.single['status'], fail ? 'failed' : 'done');
      final callsAtCompletion = clockCalls;
      await Future<void>.delayed(const Duration(milliseconds: 130));
      // Counting clock reads detects a leaked timer even with the status guard.
      expect(clockCalls, callsAtCompletion);
      expect(await appDb.db.query('download_queue'), finalRows);
    });
  }

  for (final interval in [Duration.zero, const Duration(milliseconds: -1)]) {
    test('does not start a heartbeat for interval $interval', () async {
      final chapterIds = await seedChapters(1);
      final now = DateTime.utc(2026);
      var clockCalls = 0;
      final worker = DownloadQueueWorker(
        db: appDb.db,
        heartbeatInterval: interval,
        clock: () => now.add(Duration(milliseconds: clockCalls++)),
        executor: (_) async {
          final callsAtStart = clockCalls;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(clockCalls, callsAtStart);
          return const QueueStepResult();
        },
      );
      final sessionId = await worker.createSession(id: 'qs_no_heartbeat');
      await worker.enqueueChapters(sessionId: sessionId, chapterIds: chapterIds);
      expect((await worker.runSession(sessionId)).completedInRun, 1);
    });
  }

  test('enforces max_chapters budget and releases wakelock', () async {
    final chapterIds = await seedChapters(5);
    final wakelock = _SpyWakelock();
    final processed = <String>[];

    final worker = DownloadQueueWorker(
      db: appDb.db,
      wakelock: wakelock,
      executor: (item) async {
        processed.add(item.chapterId);
        return const QueueStepResult(tokensUsed: 100);
      },
      delayFn: (_) async {},
    );

    final sessionId = await worker.createSession(
      id: 'qs_cap_ch',
      maxChapters: 3,
      maxTokens: 10000,
    );
    await worker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: chapterIds,
      action: 'translate',
    );

    final summary = await worker.runSession(sessionId);
    expect(summary.stopReason, QueueStopReason.chapterBudgetReached);
    expect(summary.completedInRun, 3);
    expect(summary.totalUsedTokens, 300);
    expect(processed, ['ch_1', 'ch_2', 'ch_3']);
    expect(wakelock.acquireCount, 1);
    expect(wakelock.releaseCount, 1);

    final items = await worker.listSessionItems(sessionId);
    expect(items.where((i) => i.status == 'done').length, 3);
    expect(items.where((i) => i.status == 'pending').length, 2);
  });

  test('enforces max_tokens budget cap accurately', () async {
    final chapterIds = await seedChapters(4);

    final worker = DownloadQueueWorker(
      db: appDb.db,
      executor: (item) async => const QueueStepResult(tokensUsed: 600),
      delayFn: (_) async {},
    );

    final sessionId = await worker.createSession(
      id: 'qs_cap_tok',
      maxChapters: 10,
      maxTokens: 1000,
    );
    await worker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: chapterIds,
      action: 'translate',
    );

    final summary = await worker.runSession(sessionId);
    // Sau 2 chương = 1200 >= 1000 -> dừng trước chương 3.
    expect(summary.stopReason, QueueStopReason.tokenBudgetReached);
    expect(summary.completedInRun, 2);
    expect(summary.totalUsedTokens, 1200);
  });

  test('treats max_tokens == 0 as unlimited (offline 0-token queue)', () async {
    final chapterIds = await seedChapters(3);

    final worker = DownloadQueueWorker(
      db: appDb.db,
      executor: (item) async => const QueueStepResult(tokensUsed: 0),
      delayFn: (_) async {},
    );

    final sessionId = await worker.createSession(
      id: 'qs_offline_unlimited',
      maxChapters: 10,
      maxTokens: 0,
    );
    await worker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: chapterIds,
      action: 'translate',
    );

    final summary = await worker.runSession(sessionId);
    expect(summary.stopReason, QueueStopReason.completed);
    expect(summary.completedInRun, 3);
    expect(summary.totalUsedTokens, 0);
  });

  test('retries HTTP 429 with exponential backoff and succeeds', () async {
    final chapterIds = await seedChapters(1);
    final delays = <Duration>[];
    var calls = 0;

    final worker = DownloadQueueWorker(
      db: appDb.db,
      baseBackoff: const Duration(seconds: 2),
      delayFn: (d) async => delays.add(d),
      executor: (item) async {
        calls++;
        if (calls < 3) {
          throw const QueueRateLimitException('HTTP 429');
        }
        return const QueueStepResult(tokensUsed: 50);
      },
    );

    final sessionId = await worker.createSession(id: 'qs_429');
    await worker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: chapterIds,
    );

    final summary = await worker.runSession(sessionId);
    expect(summary.stopReason, QueueStopReason.completed);
    expect(summary.completedInRun, 1);
    expect(calls, 3);
    expect(delays, const [Duration(seconds: 2), Duration(seconds: 4)]);
  });

  for (final scenario in [
    (
      name: 'fatal',
      error: const QueueFatalException(
        'Invalid API key sk-secret1234567890',
        statusCode: 401,
      ),
      attempts: 1,
      fatal: true,
    ),
    (
      name: 'rate limit exhausted',
      error: const QueueRateLimitException('Quota sk-secret1234567890'),
      attempts: 3,
      fatal: false,
    ),
    (
      name: 'transient exhausted',
      error: const QueueTransientException('Connection sk-secret1234567890'),
      attempts: 3,
      fatal: false,
    ),
    (
      name: 'unexpected',
      error: StateError('Unexpected sk-secret1234567890'),
      attempts: 1,
      fatal: false,
    ),
  ]) {
    test('redacts ${scenario.name} errors before the SQLite checkpoint',
        () async {
      final chapterIds = await seedChapters(5);
      final wakelock = _SpyWakelock();
      final delays = <Duration>[];
      final processed = <String>[];
      final worker = DownloadQueueWorker(
        db: appDb.db,
        wakelock: wakelock,
        delayFn: (duration) async => delays.add(duration),
        executor: (item) async {
          processed.add(item.chapterId);
          if (item.chapterId == chapterIds.first) throw scenario.error;
          return const QueueStepResult(tokensUsed: 50);
        },
      );
      final sessionId = await worker.createSession(id: 'qs_redact');
      await worker.enqueueChapters(
        sessionId: sessionId,
        chapterIds: chapterIds,
      );

      final summary = await worker.runSession(sessionId);

      expect(summary.failedInRun, 1);
      expect(summary.completedInRun, scenario.fatal ? 0 : 4);
      expect(summary.totalUsedTokens, scenario.fatal ? 0 : 200);
      expect(
        summary.stopReason,
        scenario.fatal ? QueueStopReason.paused : QueueStopReason.completed,
      );
      expect(
        processed.where((id) => id == chapterIds.first),
        hasLength(scenario.attempts),
      );
      expect(delays, hasLength(scenario.attempts - 1));
      final items = await worker.listSessionItems(sessionId);
      expect(items.first.status, 'failed');
      expect(items.first.attempts, scenario.attempts);
      expect(items.first.error, contains('[REDACTED]'));
      expect(items.first.error, isNot(contains('sk-secret1234567890')));
      for (final item in items.skip(1)) {
        expect(item.status, scenario.fatal ? 'pending' : 'done');
        expect(item.attempts, scenario.fatal ? 0 : 1);
        expect(item.error, isNull);
      }
      expect(wakelock.acquireCount, 1);
      expect(wakelock.releaseCount, 1);
    });
  }

  test('recovers checkpoint after Android 15 onSystemTimeout and resumes cleanly', () async {
    final chapterIds = await seedChapters(3);
    final processed = <String>[];
    late DownloadQueueWorker worker;

    worker = DownloadQueueWorker(
      db: appDb.db,
      delayFn: (_) async {},
      executor: (item) async {
        processed.add(item.chapterId);
        if (item.chapterId == 'ch_1') {
          worker.onSystemTimeout();
        }
        return const QueueStepResult(tokensUsed: 100);
      },
    );

    final sessionId = await worker.createSession(
      id: 'qs_timeout',
      maxChapters: 10,
      maxTokens: 10000,
    );
    await worker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: chapterIds,
    );

    final firstRun = await worker.runSession(sessionId);
    expect(firstRun.stopReason, QueueStopReason.systemTimeout);
    expect(firstRun.completedInRun, 1);

    // Chạy lại phiên mới trên cùng session -> tự resume từ ch_2 và ch_3.
    final resumeWorker = DownloadQueueWorker(
      db: appDb.db,
      delayFn: (_) async {},
      executor: (item) async {
        processed.add(item.chapterId);
        return const QueueStepResult(tokensUsed: 100);
      },
    );

    final secondRun = await resumeWorker.runSession(sessionId);
    expect(secondRun.stopReason, QueueStopReason.completed);
    expect(secondRun.completedInRun, 2);
    expect(secondRun.totalCompletedInSession, 3);
    expect(secondRun.totalUsedTokens, 300);
    expect(processed, ['ch_1', 'ch_2', 'ch_3']);
  });
}
