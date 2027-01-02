import 'dart:async';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../core/ai/secret_redactor.dart';
import '../core/translator/translation_pipeline.dart';

/// Interface trừu tượng giữ màn hình / CPU thức khi treo máy (Windows wakelock / Android FGS).
abstract interface class WakelockGuard {
  Future<void> acquire();
  Future<void> release();
}

class NoopWakelockGuard implements WakelockGuard {
  const NoopWakelockGuard();

  @override
  Future<void> acquire() async {}

  @override
  Future<void> release() async {}
}

/// Trạng thái điều kiện môi trường thiết bị cho hàng đợi treo máy (`wifi_only`, `charging_only`).
class QueueEnvironmentState {
  const QueueEnvironmentState({
    this.isUnmeteredWifi = true,
    this.isCharging = true,
  });

  final bool isUnmeteredWifi;
  final bool isCharging;
}

abstract interface class QueueConstraintChecker {
  Future<QueueEnvironmentState> check();
}

class AlwaysAllowConstraintChecker implements QueueConstraintChecker {
  const AlwaysAllowConstraintChecker();

  @override
  Future<QueueEnvironmentState> check() async => const QueueEnvironmentState();
}

class QueueItem {
  const QueueItem({
    required this.id,
    required this.sessionId,
    required this.chapterId,
    required this.action,
    required this.status,
    required this.attempts,
    this.error,
  });

  final String id;
  final String? sessionId;
  final String chapterId;
  final String action; // 'fetch' | 'translate'
  final String status; // 'pending' | 'running' | 'done' | 'failed' | 'paused'
  final int attempts;
  final String? error;

  factory QueueItem.fromRow(Map<String, Object?> row) {
    return QueueItem(
      id: row['id'] as String,
      sessionId: row['session_id'] as String?,
      chapterId: row['chapter_id'] as String,
      action: (row['action'] as String?) ?? 'fetch',
      status: (row['status'] as String?) ?? 'pending',
      attempts: (row['attempts'] as int?) ?? 0,
      error: row['error'] as String?,
    );
  }
}

class QueueStepResult {
  const QueueStepResult({this.tokensUsed = 0});

  final int tokensUsed;
}

/// Ngoại lệ HTTP 429 (rate limited) — kích hoạt exponential backoff.
class QueueRateLimitException implements Exception {
  const QueueRateLimitException(
    this.message, {
    this.retryAfter,
    this.partialTokensUsed = 0,
  });

  final String message;
  final Duration? retryAfter;
  final int partialTokensUsed;

  @override
  String toString() => 'QueueRateLimitException: $message';
}

/// Ngoại lệ mạng tạm thời (timeout, mất kết nối) — kích hoạt retry backoff.
class QueueTransientException implements Exception {
  const QueueTransientException(this.message, {this.partialTokensUsed = 0});

  final String message;
  final int partialTokensUsed;

  @override
  String toString() => 'QueueTransientException: $message';
}

/// Ngoại lệ nghiêm trọng không thể hồi phục tự động (API Key sai 401/403, model 404).
/// Dừng ngay toàn bộ phiên và giữ các chương chưa chạy ở trạng thái `pending`.
class QueueFatalException implements Exception {
  const QueueFatalException(
    this.message, {
    this.statusCode,
    this.partialTokensUsed = 0,
  });

  final String message;
  final int? statusCode;
  final int partialTokensUsed;

  @override
  String toString() => 'QueueFatalException: $message';
}

enum QueueStopReason {
  completed,
  chapterBudgetReached,
  tokenBudgetReached,
  paused,
  systemTimeout,
  constraintsNotMet,
}

class QueueRunProgress {
  const QueueRunProgress({
    required this.sessionId,
    required this.completedInSession,
    required this.failedInRun,
    required this.pendingCount,
    required this.usedTokens,
    required this.maxChapters,
    required this.maxTokens,
    this.currentChapterId,
  });

  final String sessionId;
  final int completedInSession;
  final int failedInRun;
  final int pendingCount;
  final int usedTokens;
  final int maxChapters;
  final int maxTokens;
  final String? currentChapterId;
}

class QueueRunSummary {
  const QueueRunSummary({
    required this.sessionId,
    required this.stopReason,
    required this.completedInRun,
    required this.failedInRun,
    required this.totalCompletedInSession,
    required this.totalUsedTokens,
  });

  final String sessionId;
  final QueueStopReason stopReason;
  final int completedInRun;
  final int failedInRun;
  final int totalCompletedInSession;
  final int totalUsedTokens;
}

typedef QueueChapterExecutor = Future<QueueStepResult> Function(QueueItem item);
typedef QueueDelayFn = Future<void> Function(Duration duration);

/// Worker hàng đợi treo máy tải & dịch nền (P0-5):
/// - Lưu checkpoint SQLite sau từng chương (`download_queue`, `queue_sessions`).
/// - Khôi phục `running` quá hạn, giữ heartbeat cho các mục đang xử lý.
/// - Chặn ngân sách `max_chapters` và `max_tokens`.
/// - Retry với exponential backoff cho HTTP 429 và lỗi mạng tạm thời.
/// - Hỗ trợ `onSystemTimeout()` cho giới hạn 6h/24h `onTimeout` của Android 15.
class DownloadQueueWorker {
  static const Duration defaultStaleRunningThreshold = Duration(seconds: 120);
  static const Duration defaultHeartbeatInterval = Duration(seconds: 30);

  DownloadQueueWorker({
    required this.db,
    required this.executor,
    this.wakelock = const NoopWakelockGuard(),
    this.constraintChecker = const AlwaysAllowConstraintChecker(),
    this.maxAttempts = 3,
    this.baseBackoff = const Duration(seconds: 2),
    this.staleRunningThreshold = defaultStaleRunningThreshold,
    this.heartbeatInterval = defaultHeartbeatInterval,
    DateTime Function()? clock,
    QueueDelayFn? delayFn,
  }) : _clock = clock ?? DateTime.now,
        _delay = delayFn ?? Future<void>.delayed;

  final Database db;
  final QueueChapterExecutor executor;
  final WakelockGuard wakelock;
  final QueueConstraintChecker constraintChecker;
  final int maxAttempts;
  final Duration baseBackoff;
  final Duration staleRunningThreshold;
  final Duration heartbeatInterval;
  final DateTime Function() _clock;
  final QueueDelayFn _delay;

  bool _pauseRequested = false;
  bool _systemTimeoutRequested = false;

  static Future<bool> hasFreshRunningItems(
    Database db, {
    String? sessionId,
    Duration staleThreshold = defaultStaleRunningThreshold,
    DateTime Function()? clock,
  }) async {
    final cutoff = (clock ?? DateTime.now)().millisecondsSinceEpoch -
        staleThreshold.inMilliseconds;
    final rows = await db.query(
      'download_queue',
      columns: ['id'],
      where: sessionId == null
          ? "status = 'running' AND updated_at > ?"
          : "status = 'running' AND updated_at > ? AND session_id = ?",
      whereArgs: [cutoff, if (sessionId != null) sessionId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  void requestPause() {
    _pauseRequested = true;
  }

  /// Hook cho `Service.onTimeout` (Android 15 6h/24h limit): dừng an toàn và giữ checkpoint.
  void onSystemTimeout() {
    _systemTimeoutRequested = true;
  }

  void resetControlFlags() {
    _pauseRequested = false;
    _systemTimeoutRequested = false;
  }

  Future<String> createSession({
    String? id,
    int maxChapters = 100,
    int maxTokens = 500000,
    bool wifiOnly = true,
    bool chargingOnly = false,
  }) async {
    final now = _clock().millisecondsSinceEpoch;
    final sessionId = id ?? 'qs_$now';
    await db.insert('queue_sessions', {
      'id': sessionId,
      'max_chapters': maxChapters,
      'max_tokens': maxTokens,
      'used_tokens': 0,
      'wifi_only': wifiOnly ? 1 : 0,
      'charging_only': chargingOnly ? 1 : 0,
      'started_at': now,
    });
    return sessionId;
  }

  Future<void> enqueueChapters({
    required String sessionId,
    required List<String> chapterIds,
    String action = 'fetch',
  }) async {
    final now = _clock().millisecondsSinceEpoch;
    final batch = db.batch();
    for (var i = 0; i < chapterIds.length; i++) {
      final padded = i.toString().padLeft(6, '0');
      batch.insert('download_queue', {
        'id': '${sessionId}_${padded}_${chapterIds[i]}',
        'session_id': sessionId,
        'chapter_id': chapterIds[i],
        'action': action,
        'status': 'pending',
        'attempts': 0,
        'error': null,
        'updated_at': now,
      });
    }
    await batch.commit(noResult: true);
  }

  Future<List<QueueItem>> listSessionItems(String sessionId) async {
    final rows = await db.query(
      'download_queue',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'id ASC',
    );
    return rows.map(QueueItem.fromRow).toList();
  }

  Future<QueueRunSummary> runSession(
    String sessionId, {
    void Function(QueueRunProgress progress)? onProgress,
  }) async {
    resetControlFlags();
    await wakelock.acquire();

    try {
      final sessionRows = await db.query(
        'queue_sessions',
        where: 'id = ?',
        whereArgs: [sessionId],
        limit: 1,
      );
      if (sessionRows.isEmpty) {
        return QueueRunSummary(
          sessionId: sessionId,
          stopReason: QueueStopReason.paused,
          completedInRun: 0,
          failedInRun: 0,
          totalCompletedInSession: 0,
          totalUsedTokens: 0,
        );
      }

      final session = sessionRows.first;
      final maxChapters = (session['max_chapters'] as int?) ?? 100;
      final maxTokens = (session['max_tokens'] as int?) ?? 500000;
      final wifiOnly = ((session['wifi_only'] as int?) ?? 0) == 1;
      final chargingOnly = ((session['charging_only'] as int?) ?? 0) == 1;
      var usedTokens = (session['used_tokens'] as int?) ?? 0;

      // Chỉ thu hồi running đã hết hạn; worker khác có thể vẫn đang xử lý.
      final now = _clock().millisecondsSinceEpoch;
      final staleCutoff = now - staleRunningThreshold.inMilliseconds;
      await _runWithBusyRetry(
        () => db.update(
          'download_queue',
          {'status': 'pending', 'updated_at': now},
          where: "session_id = ? AND (status = 'paused' OR "
              "(status = 'running' AND updated_at <= ?))",
          whereArgs: [sessionId, staleCutoff],
        ),
      );

      var totalCompleted = await _countByStatus(sessionId, 'done');
      var completedInRun = 0;
      var failedInRun = 0;
      var stopReason = QueueStopReason.completed;

      while (true) {
        if (_systemTimeoutRequested) {
          stopReason = QueueStopReason.systemTimeout;
          break;
        }
        if (_pauseRequested) {
          stopReason = QueueStopReason.paused;
          break;
        }
        if (wifiOnly || chargingOnly) {
          final env = await constraintChecker.check();
          if ((wifiOnly && !env.isUnmeteredWifi) ||
              (chargingOnly && !env.isCharging)) {
            stopReason = QueueStopReason.constraintsNotMet;
            break;
          }
        }

        final claimNow = _clock().millisecondsSinceEpoch;
        final claimStaleCutoff =
            claimNow - staleRunningThreshold.inMilliseconds;
        final claimResult = await _runWithBusyRetry(
          () => db.transaction<
              ({
                QueueItem? item,
                QueueStopReason? stopReason,
                bool retryLoop,
                int usedTokens,
                int doneCount,
              })>((txn) async {
          final currentSession = await txn.query(
            'queue_sessions',
            columns: ['used_tokens'],
            where: 'id = ?',
            whereArgs: [sessionId],
            limit: 1,
          );
          if (currentSession.isEmpty) {
            return (
              item: null,
              stopReason: QueueStopReason.paused,
              retryLoop: false,
              usedTokens: usedTokens,
              doneCount: totalCompleted,
            );
          }

          final latestUsedTokens =
              (currentSession.first['used_tokens'] as int?) ?? 0;
          final doneRows = await txn.rawQuery(
            "SELECT COUNT(*) AS cnt FROM download_queue WHERE session_id = ? AND status = 'done'",
            [sessionId],
          );
          final doneCount = (doneRows.first['cnt'] as int?) ?? 0;
          final activeRows = await txn.rawQuery(
            "SELECT COUNT(*) AS cnt FROM download_queue WHERE session_id = ? AND status = 'running' AND updated_at > ?",
            [sessionId, claimStaleCutoff],
          );
          final activeCount = (activeRows.first['cnt'] as int?) ?? 0;

          if (doneCount + activeCount >= maxChapters) {
            return (
              item: null,
              stopReason: QueueStopReason.chapterBudgetReached,
              retryLoop: false,
              usedTokens: latestUsedTokens,
              doneCount: doneCount,
            );
          }
          // maxTokens <= 0 được hiểu là không giới hạn ngân sách token
          // (phù hợp chế độ Offline VietPhrase 0 token).
          if (maxTokens > 0 && latestUsedTokens >= maxTokens) {
            return (
              item: null,
              stopReason: QueueStopReason.tokenBudgetReached,
              retryLoop: false,
              usedTokens: latestUsedTokens,
              doneCount: doneCount,
            );
          }

          final nextRows = await txn.query(
            'download_queue',
            where: "session_id = ? AND status = 'pending'",
            whereArgs: [sessionId],
            orderBy: 'id ASC',
            limit: 1,
          );
          if (nextRows.isEmpty) {
            return (
              item: null,
              stopReason: QueueStopReason.completed,
              retryLoop: false,
              usedTokens: latestUsedTokens,
              doneCount: doneCount,
            );
          }

          final candidate = QueueItem.fromRow(nextRows.first);
          final claimed = await txn.update(
            'download_queue',
            {
              'status': 'running',
              'updated_at': claimNow,
            },
            where: "id = ? AND session_id = ? AND status = 'pending'",
            whereArgs: [candidate.id, sessionId],
          );
          if (claimed != 1) {
            return (
              item: null,
              stopReason: null,
              retryLoop: true,
              usedTokens: latestUsedTokens,
              doneCount: doneCount,
            );
          }

          return (
            item: candidate,
            stopReason: null,
            retryLoop: false,
            usedTokens: latestUsedTokens,
            doneCount: doneCount,
          );
        }),
        );

        usedTokens = claimResult.usedTokens;
        totalCompleted = claimResult.doneCount;
        if (claimResult.retryLoop) continue;
        final item = claimResult.item;
        if (item == null) {
          stopReason = claimResult.stopReason ?? QueueStopReason.completed;
          break;
        }

        final pendingRemaining = await _countByStatus(sessionId, 'pending');
        onProgress?.call(
          QueueRunProgress(
            sessionId: sessionId,
            completedInSession: totalCompleted,
            failedInRun: failedInRun,
            pendingCount: pendingRemaining,
            usedTokens: usedTokens,
            maxChapters: maxChapters,
            maxTokens: maxTokens,
            currentChapterId: item.chapterId,
          ),
        );

        final outcome = await _executeWithHeartbeat(item);
        final interrupted =
            outcome.interruptedByTimeout || outcome.interruptedByPause;
        final sessionExists = await _runWithBusyRetry(
          () => db.transaction((txn) async {
            await txn.update(
              'download_queue',
              {
                'status': interrupted
                    ? 'pending'
                    : outcome.succeeded
                        ? 'done'
                        : 'failed',
                'attempts': outcome.attempts,
                if (!interrupted) 'error': outcome.error,
                'updated_at': _clock().millisecondsSinceEpoch,
              },
              where: 'id = ?',
              whereArgs: [item.id],
            );
            // Lưu chi phí cùng checkpoint kể cả khi lỗi, tạm dừng hoặc timeout.
            if (outcome.tokensUsed > 0) {
              await txn.rawUpdate(
                'UPDATE queue_sessions SET used_tokens = used_tokens + ? '
                'WHERE id = ?',
                [outcome.tokensUsed, sessionId],
              );
            }
            final rows = await txn.query(
              'queue_sessions',
              columns: ['used_tokens'],
              where: 'id = ?',
              whereArgs: [sessionId],
            );
            if (rows.isEmpty) return false;
            usedTokens = rows.first['used_tokens'] as int;
            return true;
          }),
        );
        if (!sessionExists) {
          stopReason = QueueStopReason.paused;
          break;
        }
        if (interrupted) {
          // Hoàn trả item về pending để lần sau resume không mất chương.
          stopReason = outcome.interruptedByTimeout
              ? QueueStopReason.systemTimeout
              : QueueStopReason.paused;
          break;
        }

        if (outcome.succeeded) {
          completedInRun++;
          totalCompleted = await _countByStatus(sessionId, 'done');
        } else {
          failedInRun++;
          if (outcome.fatalError) {
            stopReason = QueueStopReason.paused;
            break;
          }
        }
      }

      return QueueRunSummary(
        sessionId: sessionId,
        stopReason: stopReason,
        completedInRun: completedInRun,
        failedInRun: failedInRun,
        totalCompletedInSession: totalCompleted,
        totalUsedTokens: usedTokens,
      );
    } finally {
      await wakelock.release();
    }
  }

  Future<_AttemptOutcome> _executeWithHeartbeat(QueueItem item) async {
    Timer? heartbeatTimer;
    Future<void>? heartbeatUpdate;
    try {
      if (heartbeatInterval > Duration.zero) {
        heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
          if (heartbeatUpdate != null) return;
          final update = _refreshHeartbeat(item.id).whenComplete(() {
            heartbeatUpdate = null;
          });
          heartbeatUpdate = update;
          unawaited(update);
        });
      }
      return await _executeWithRetry(item);
    } finally {
      heartbeatTimer?.cancel();
      // Chờ ghi đang chạy xong trước checkpoint cuối và trước khi đóng DB.
      final update = heartbeatUpdate;
      if (update != null) await update;
    }
  }

  static bool _isBusyLockError(DatabaseException e) {
    final msg = e.toString().toLowerCase();
    return msg.contains('database is locked') ||
        msg.contains('sqlite_busy') ||
        msg.contains('sqlite_error 5');
  }

  Future<T> _runWithBusyRetry<T>(Future<T> Function() action) async {
    const maxRetries = 30;
    for (var attempt = 0;; attempt++) {
      try {
        return await action();
      } on DatabaseException catch (e) {
        if (!_isBusyLockError(e) || attempt >= maxRetries) rethrow;
        final waitMs = ((attempt + 1) * 15).clamp(15, 100);
        await Future<void>.delayed(Duration(milliseconds: waitMs));
      }
    }
  }

  Future<void> _refreshHeartbeat(String itemId) async {
    try {
      await db.update(
        'download_queue',
        {'updated_at': _clock().millisecondsSinceEpoch},
        where: "id = ? AND status = 'running'",
        whereArgs: [itemId],
      );
    } catch (_) {
      // Lỗi heartbeat tạm thời không được làm hỏng kết quả executor.
    }
  }

  Future<_AttemptOutcome> _executeWithRetry(QueueItem item) async {
    var attempts = item.attempts;
    var spentTokens = 0;
    while (attempts < maxAttempts) {
      if (_systemTimeoutRequested) {
        return _AttemptOutcome(
          succeeded: false,
          attempts: attempts,
          interruptedByTimeout: true,
          tokensUsed: spentTokens,
        );
      }
      if (_pauseRequested) {
        return _AttemptOutcome(
          succeeded: false,
          attempts: attempts,
          interruptedByPause: true,
          tokensUsed: spentTokens,
        );
      }

      attempts++;
      try {
        final result = await executor(item);
        return _AttemptOutcome(
          succeeded: true,
          attempts: attempts,
          tokensUsed: spentTokens + result.tokensUsed,
        );
      } on QueueFatalException catch (e) {
        spentTokens += e.partialTokensUsed;
        return _AttemptOutcome(
          succeeded: false,
          attempts: attempts,
          tokensUsed: spentTokens,
          error: SecretRedactor.redact(e.toString()),
          fatalError: true,
        );
      } on QueueRateLimitException catch (e) {
        spentTokens += e.partialTokensUsed;
        if (attempts >= maxAttempts) {
          return _AttemptOutcome(
            succeeded: false,
            attempts: attempts,
            tokensUsed: spentTokens,
            error: SecretRedactor.redact(e.toString()),
          );
        }
        final backoff =
            e.retryAfter ?? baseBackoff * (1 << (attempts - 1));
        await _delay(backoff);
      } on QueueTransientException catch (e) {
        spentTokens += e.partialTokensUsed;
        if (attempts >= maxAttempts) {
          return _AttemptOutcome(
            succeeded: false,
            attempts: attempts,
            tokensUsed: spentTokens,
            error: SecretRedactor.redact(e.toString()),
          );
        }
        final backoff = baseBackoff * (1 << (attempts - 1));
        await _delay(backoff);
      } catch (e) {
        if (e is PartialTranslationException) {
          spentTokens += e.totalTokens;
        }
        return _AttemptOutcome(
          succeeded: false,
          attempts: attempts,
          tokensUsed: spentTokens,
          error: SecretRedactor.redact(e.toString()),
        );
      }
    }

    return _AttemptOutcome(
      succeeded: false,
      attempts: attempts,
      error: 'Max attempts reached',
      tokensUsed: spentTokens,
    );
  }

  Future<int> _countByStatus(String sessionId, String status) async {
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM download_queue WHERE session_id = ? AND status = ?',
      [sessionId, status],
    );
    return (rows.first['cnt'] as int?) ?? 0;
  }
}

class _AttemptOutcome {
  const _AttemptOutcome({
    required this.succeeded,
    required this.attempts,
    this.tokensUsed = 0,
    this.error,
    this.fatalError = false,
    this.interruptedByPause = false,
    this.interruptedByTimeout = false,
  });

  final bool succeeded;
  final int attempts;
  final int tokensUsed;
  final String? error;
  final bool fatalError;
  final bool interruptedByPause;
  final bool interruptedByTimeout;
}
