import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../workers/download_queue_worker.dart';
import '../ai/translation_engine.dart';

/// Shares one translation, including its database save, per chapter in-process.
class ChapterTranslationCoordinator {
  final Map<String, Future<TranslationResult>> _inFlight = {};

  bool isInFlight(String chapterId) => _inFlight.containsKey(chapterId);

  Future<TranslationResult> runExclusive(
    String chapterId,
    Future<TranslationResult> Function() task,
  ) {
    final existing = _inFlight[chapterId];
    if (existing != null) return existing;

    // Schedule after registering the future; synchronous errors also release it.
    final future = Future<TranslationResult>.microtask(task).whenComplete(() {
      _inFlight.remove(chapterId);
    });
    _inFlight[chapterId] = future;
    return future;
  }

  Future<({TranslationResult result, bool joinedExisting})> runExclusiveTracked(
    String chapterId,
    Future<TranslationResult> Function() task,
  ) {
    final joinedExisting = isInFlight(chapterId);
    return runExclusive(chapterId, task).then(
      (result) => (result: result, joinedExisting: joinedExisting),
    );
  }
}

/// Detects a live translation owned by a worker in another isolate/process.
Future<bool> isChapterRunningInQueue(Database db, String chapterId) async {
  final staleCutoff = DateTime.now().millisecondsSinceEpoch -
      DownloadQueueWorker.defaultStaleRunningThreshold.inMilliseconds;
  final rows = await db.query(
    'download_queue',
    columns: ['id'],
    where: "chapter_id = ? AND action = 'translate' AND status = 'running' "
        'AND updated_at > ?',
    whereArgs: [chapterId, staleCutoff],
    limit: 1,
  );
  return rows.isNotEmpty;
}
