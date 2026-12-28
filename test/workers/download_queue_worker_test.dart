import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';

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
