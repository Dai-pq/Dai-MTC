import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:open_novel_ai/workers/notification_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DynamicConstraintChecker implements QueueConstraintChecker {
  _DynamicConstraintChecker(this.state);
  QueueEnvironmentState state;

  @override
  Future<QueueEnvironmentState> check() async => state;
}

Future<void> _seedBookAndChapters(AppDatabase db, List<String> chapterIds) async {
  final repo = BookRepository(db.db);
  await repo.upsertBook(
    const BookRecord(
      id: 'b_queue',
      bookIdentityKey: 'book_queue',
      title: 'Truyện Hàng Đợi',
    ),
  );
  await repo.upsertChapters(
    'b_queue',
    [
      for (var i = 0; i < chapterIds.length; i++)
        ChapterRecord(
          id: chapterIds[i],
          bookId: 'b_queue',
          idx: i + 1,
          title: 'Chương ${i + 1}',
          url: 'https://queue.invalid/${chapterIds[i]}',
        ),
    ],
  );
}

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('DownloadQueueWorker stops cleanly with constraintsNotMet when wifiOnly is violated', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    await _seedBookAndChapters(db, const ['ch_1', 'ch_2']);

    final checker = _DynamicConstraintChecker(
      const QueueEnvironmentState(isUnmeteredWifi: false, isCharging: true),
    );
    var executed = 0;
    final worker = DownloadQueueWorker(
      db: db.db,
      constraintChecker: checker,
      executor: (item) async {
        executed++;
        return const QueueStepResult();
      },
    );

    final sid = await worker.createSession(
      id: 'sess_wifi',
      wifiOnly: true,
      chargingOnly: false,
    );
    await worker.enqueueChapters(
      sessionId: sid,
      chapterIds: const ['ch_1', 'ch_2'],
    );

    final summary = await worker.runSession(sid);
    expect(summary.stopReason, QueueStopReason.constraintsNotMet);
    expect(executed, 0);

    // Khi có Wi-Fi trở lại, chạy tiếp hoàn tất toàn bộ hàng đợi.
    checker.state =
        const QueueEnvironmentState(isUnmeteredWifi: true, isCharging: true);
    final resumed = await worker.runSession(sid);
    expect(resumed.stopReason, QueueStopReason.completed);
    expect(executed, 2);
  });

  test('DownloadQueueWorker checkpoints mid-run when chargingOnly drops after chapter 1', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    await _seedBookAndChapters(db, const ['ch_1', 'ch_2', 'ch_3']);

    final checker = _DynamicConstraintChecker(
      const QueueEnvironmentState(isUnmeteredWifi: true, isCharging: true),
    );
    final worker = DownloadQueueWorker(
      db: db.db,
      constraintChecker: checker,
      executor: (item) async {
        // Giả lập rút sạc ngay sau khi xong chương 1.
        checker.state = const QueueEnvironmentState(
          isUnmeteredWifi: true,
          isCharging: false,
        );
        return const QueueStepResult(tokensUsed: 150);
      },
    );

    final sid = await worker.createSession(
      id: 'sess_charge',
      wifiOnly: false,
      chargingOnly: true,
    );
    await worker.enqueueChapters(
      sessionId: sid,
      chapterIds: const ['ch_1', 'ch_2', 'ch_3'],
    );

    final summary = await worker.runSession(sid);
    expect(summary.stopReason, QueueStopReason.constraintsNotMet);
    expect(summary.completedInRun, 1);

    final items = await worker.listSessionItems(sid);
    expect(items[0].status, 'done');
    expect(items[1].status, 'pending');
    expect(items[2].status, 'pending');
  });

  group('WorkManager background queue stopReason & retry cap (PERF-13)', () {
    const sessionId = 'sess_bg';
    late AppDatabase db;
    late BookRepository repo;
    late String retryKey;

    setUp(() async {
      db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      repo = BookRepository(db.db);
      retryKey = backgroundQueueRetrySettingKey(sessionId);
      await _seedBookAndChapters(db, const ['ch_1', 'ch_2', 'ch_3']);
    });

    DownloadQueueWorker blockedWorker() => DownloadQueueWorker(
          db: db.db,
          constraintChecker: _DynamicConstraintChecker(
            const QueueEnvironmentState(isUnmeteredWifi: false),
          ),
          executor: (_) async {
            fail('An unmet Wi-Fi constraint must prevent execution.');
          },
        );

    Future<void> createSession(
      DownloadQueueWorker worker, {
      int maxChapters = 100,
      int maxTokens = 500000,
      List<String> chapterIds = const ['ch_1', 'ch_2', 'ch_3'],
    }) async {
      await worker.createSession(
        id: sessionId,
        maxChapters: maxChapters,
        maxTokens: maxTokens,
      );
      await worker.enqueueChapters(
        sessionId: sessionId,
        chapterIds: chapterIds,
      );
    }

    Future<BackgroundQueueTaskResult> runTask(
      DownloadQueueWorker worker, {
      int maxRetries = kMaxBackgroundQueueRetries,
    }) =>
        NewChapterBackgroundScheduler.runBackgroundQueueTask(
          database: db,
          sessionId: sessionId,
          worker: worker,
          maxRetries: maxRetries,
        );

    test('retry setting is accepted by the real repository', () async {
      expect(kMaxBackgroundQueueRetries, 6);
      expect(retryKey, 'queue.bg_retry_count.$sessionId');
      await repo.setSetting(retryKey, '2');
      expect(await repo.getSetting(retryKey), '2');
    });

    test('constraints retry persists across workers and stops after the cap',
        () async {
      await createSession(blockedWorker());
      final otherRetryKey = backgroundQueueRetrySettingKey('sess_other');
      await repo.setSetting(otherRetryKey, '3');

      for (var attempt = 1; attempt <= kMaxBackgroundQueueRetries + 2; attempt++) {
        // A fresh worker models a new WorkManager isolate invocation.
        final result = await runTask(blockedWorker());
        final shouldRetry = attempt <= kMaxBackgroundQueueRetries;
        final expectedCount =
            shouldRetry ? attempt : kMaxBackgroundQueueRetries;
        expect(result.summary.stopReason, QueueStopReason.constraintsNotMet);
        expect(result.summary.completedInRun, 0);
        expect(result.pendingCount, 3);
        expect(result.shouldRetry, shouldRetry);
        expect(result.workmanagerSuccess, !shouldRetry);
        expect(result.retryCount, expectedCount);
        expect(await repo.getSetting(retryKey), '$expectedCount');
        expect(await repo.getSetting(otherRetryKey), '3');
      }
    });

    for (final storedCount in ['-8', 'invalid']) {
      test('invalid retry count "$storedCount" starts at zero', () async {
        final worker = blockedWorker();
        await createSession(worker);
        await repo.setSetting(retryKey, storedCount);

        final result = await runTask(worker);
        expect(result.retryCount, 1);
        expect(await repo.getSetting(retryKey), '1');
        expect(result.shouldRetry, isTrue);
        expect(result.workmanagerSuccess, isFalse);
      });
    }

    test('zero retry allowance stops a run without progress immediately',
        () async {
      final worker = blockedWorker();
      await createSession(worker);

      final result = await runTask(worker, maxRetries: 0);
      expect(result.pendingCount, 3);
      expect(result.retryCount, 0);
      expect(await repo.getSetting(retryKey), '0');
      expect(result.shouldRetry, isFalse);
      expect(result.workmanagerSuccess, isTrue);
    });

    test('constraints after progress reset the counter and continue', () async {
      final checker = _DynamicConstraintChecker(const QueueEnvironmentState());
      final worker = DownloadQueueWorker(
        db: db.db,
        constraintChecker: checker,
        executor: (_) async {
          checker.state = const QueueEnvironmentState(isUnmeteredWifi: false);
          return const QueueStepResult();
        },
      );
      await createSession(worker);
      await repo.setSetting(retryKey, '$kMaxBackgroundQueueRetries');

      final result = await runTask(worker);
      expect(result.summary.stopReason, QueueStopReason.constraintsNotMet);
      expect(result.summary.completedInRun, 1);
      expect(result.pendingCount, 2);
      expect(result.retryCount, 0);
      expect(await repo.getSetting(retryKey), '0');
      expect(result.shouldRetry, isTrue);
      expect(result.workmanagerSuccess, isFalse);
    });

    test('successive timeouts with progress reset the counter and continue',
        () async {
      late DownloadQueueWorker worker;
      worker = DownloadQueueWorker(
        db: db.db,
        executor: (_) async {
          worker.onSystemTimeout();
          return const QueueStepResult();
        },
      );
      await createSession(worker);
      await repo.setSetting(retryKey, '$kMaxBackgroundQueueRetries');

      // Real progress continues even with no allowance for stalled runs.
      for (var run = 1; run <= 2; run++) {
        final result = await runTask(worker, maxRetries: 0);
        expect(result.summary.stopReason, QueueStopReason.systemTimeout);
        expect(result.summary.completedInRun, 1);
        expect(result.pendingCount, 3 - run);
        expect(result.retryCount, 0);
        expect(await repo.getSetting(retryKey), '0');
        expect(result.shouldRetry, isTrue);
        expect(result.workmanagerSuccess, isFalse);
      }
    });

    test('successive timeouts without progress stop after the retry cap',
        () async {
      late DownloadQueueWorker worker;
      worker = DownloadQueueWorker(
        db: db.db,
        // Keep per-item retry exhaustion separate from the background cap.
        maxAttempts: 100,
        delayFn: (_) async {},
        executor: (_) async {
          worker.onSystemTimeout();
          throw const QueueTransientException('Connection interrupted');
        },
      );
      await createSession(worker);

      for (var attempt = 1; attempt <= kMaxBackgroundQueueRetries + 1; attempt++) {
        final result = await runTask(worker);
        final shouldRetry = attempt <= kMaxBackgroundQueueRetries;
        final expectedCount =
            shouldRetry ? attempt : kMaxBackgroundQueueRetries;
        expect(result.summary.stopReason, QueueStopReason.systemTimeout);
        expect(result.summary.completedInRun, 0);
        expect(result.pendingCount, 3);
        expect(result.retryCount, expectedCount);
        expect(await repo.getSetting(retryKey), '$expectedCount');
        expect(result.shouldRetry, shouldRetry);
        expect(result.workmanagerSuccess, !shouldRetry);
      }
    });

    for (final statusCode in [401, 403, 404]) {
      test('fatal HTTP $statusCode pauses without retrying pending chapters',
          () async {
        final worker = DownloadQueueWorker(
          db: db.db,
          executor: (_) async {
            throw QueueFatalException('Invalid key', statusCode: statusCode);
          },
        );
        await createSession(worker);
        await repo.setSetting(retryKey, '4');

        final result = await runTask(worker);
        expect(result.summary.stopReason, QueueStopReason.paused);
        expect(result.summary.failedInRun, 1);
        expect(result.pendingCount, 2);
        expect(result.retryCount, 4);
        expect(await repo.getSetting(retryKey), '4');
        expect(result.shouldRetry, isFalse);
        expect(result.workmanagerSuccess, isTrue);
      });
    }

    test('manual pause never retries even after making progress', () async {
      late DownloadQueueWorker worker;
      worker = DownloadQueueWorker(
        db: db.db,
        executor: (_) async {
          worker.requestPause();
          return const QueueStepResult();
        },
      );
      await createSession(worker);

      final result = await runTask(worker);
      expect(result.summary.stopReason, QueueStopReason.paused);
      expect(result.summary.completedInRun, 1);
      expect(result.pendingCount, 2);
      expect(result.shouldRetry, isFalse);
      expect(result.workmanagerSuccess, isTrue);
    });

    test('deleted session stays paused without recreating its retry setting',
        () async {
      final worker = blockedWorker();
      await createSession(worker);
      await repo.setSetting(retryKey, '4');
      await repo.deleteQueueSession(sessionId);

      final result = await runTask(worker);
      expect(result.summary.stopReason, QueueStopReason.paused);
      expect(result.pendingCount, 0);
      expect(result.retryCount, 0);
      expect(await repo.getSetting(retryKey), isNull);
      expect(result.shouldRetry, isFalse);
      expect(result.workmanagerSuccess, isTrue);
    });

    for (final reason in [
      QueueStopReason.completed,
      QueueStopReason.chapterBudgetReached,
      QueueStopReason.tokenBudgetReached,
    ]) {
      test('$reason stops and resets the retry counter', () async {
        final worker = DownloadQueueWorker(
          db: db.db,
          executor: (_) async => const QueueStepResult(tokensUsed: 10),
        );
        await createSession(
          worker,
          maxChapters: reason == QueueStopReason.chapterBudgetReached ? 1 : 100,
          maxTokens: reason == QueueStopReason.tokenBudgetReached ? 10 : 500000,
        );
        await repo.setSetting(retryKey, '$kMaxBackgroundQueueRetries');

        final result = await runTask(worker);
        expect(result.summary.stopReason, reason);
        expect(result.pendingCount, reason == QueueStopReason.completed ? 0 : 2);
        expect(result.retryCount, 0);
        expect(await repo.getSetting(retryKey), '0');
        expect(result.shouldRetry, isFalse);
        expect(result.workmanagerSuccess, isTrue);
      });
    }

    test('unmet constraints with no pending items reset without retrying',
        () async {
      final worker = blockedWorker();
      await createSession(worker, chapterIds: const []);
      // Pending work in another session must not trigger a retry here.
      await worker.createSession(id: 'sess_other');
      await worker.enqueueChapters(
        sessionId: 'sess_other',
        chapterIds: const ['ch_1'],
      );
      await repo.setSetting(retryKey, '4');

      final result = await runTask(worker);
      expect(result.summary.stopReason, QueueStopReason.constraintsNotMet);
      expect(result.pendingCount, 0);
      expect(result.retryCount, 0);
      expect(await repo.getSetting(retryKey), '0');
      expect(result.shouldRetry, isFalse);
      expect(result.workmanagerSuccess, isTrue);
    });

    test('timeout after the final pending item resets without retrying',
        () async {
      late DownloadQueueWorker worker;
      worker = DownloadQueueWorker(
        db: db.db,
        executor: (_) async {
          worker.onSystemTimeout();
          return const QueueStepResult();
        },
      );
      await createSession(worker, chapterIds: const ['ch_1']);
      await repo.setSetting(retryKey, '4');

      final result = await runTask(worker);
      expect(result.summary.stopReason, QueueStopReason.systemTimeout);
      expect(result.pendingCount, 0);
      expect(result.retryCount, 0);
      expect(await repo.getSetting(retryKey), '0');
      expect(result.shouldRetry, isFalse);
      expect(result.workmanagerSuccess, isTrue);
    });

    test('manual resume clears an exhausted retry allowance for this session',
        () async {
      final worker = blockedWorker();
      await createSession(worker);
      await repo.setSetting(retryKey, '$kMaxBackgroundQueueRetries');
      final otherRetryKey = backgroundQueueRetrySettingKey('sess_other');
      await repo.setSetting(otherRetryKey, '3');
      final exhausted = await runTask(worker);
      expect(exhausted.shouldRetry, isFalse);
      expect(exhausted.workmanagerSuccess, isTrue);

      await repo.resumeQueueSession(sessionId);
      expect(await repo.getSetting(retryKey), isNull);
      expect(await repo.getSetting(otherRetryKey), '3');

      final resumed = await runTask(worker);
      expect(resumed.retryCount, 1);
      expect(await repo.getSetting(retryKey), '1');
      expect(resumed.shouldRetry, isTrue);
      expect(resumed.workmanagerSuccess, isFalse);
    });

    test('delete cleans the retry setting and preserves other settings',
        () async {
      final worker = blockedWorker();
      await createSession(worker);
      await repo.setSetting(retryKey, '5');
      final otherRetryKey = backgroundQueueRetrySettingKey('sess_other');
      await repo.setSetting(otherRetryKey, '3');

      await repo.deleteQueueSession(sessionId);
      expect(await repo.getSetting(retryKey), isNull);
      expect(await repo.getSetting(otherRetryKey), '3');
      expect(await worker.listSessionItems(sessionId), isEmpty);
      expect(
        await db.db.query(
          'queue_sessions',
          where: 'id = ?',
          whereArgs: [sessionId],
        ),
        isEmpty,
      );
    });

    test('consumeErrorRetryOrStop caps unexpected background errors cleanly',
        () async {
      for (var attempt = 1; attempt <= 4; attempt++) {
        final done =
            await NewChapterBackgroundScheduler.consumeErrorRetryOrStop(
          database: db,
          sessionId: sessionId,
          maxRetries: 2,
        );
        expect(done, attempt > 2);
      }
      expect(await repo.getSetting(retryKey), '2');

      await db.close();
      expect(
        await NewChapterBackgroundScheduler.consumeErrorRetryOrStop(
          database: db,
          sessionId: sessionId,
          maxRetries: 2,
        ),
        isTrue,
      );
    });
  });
}
