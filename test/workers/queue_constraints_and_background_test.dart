import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _DynamicConstraintChecker implements QueueConstraintChecker {
  _DynamicConstraintChecker(this.state);
  QueueEnvironmentState state;

  @override
  Future<QueueEnvironmentState> check() async => state;
}

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('DownloadQueueWorker stops cleanly with constraintsNotMet when wifiOnly is violated', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);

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
}
