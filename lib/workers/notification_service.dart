import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../core/parser/source_repo_manager.dart';
import '../core/source/source_service.dart';
import '../core/storage/app_database.dart';
import '../core/storage/book_repository.dart';
import '../core/storage/secure_ai_key_store.dart';
import '../core/storage/secure_source_cookie_store.dart';
import 'download_queue_worker.dart';
import 'new_chapter_checker.dart';
import 'queue_executor.dart';

const String kNewChapterTaskUniqueName = 'opennovel_new_chapter_check';
const String kNewChapterTaskName = 'checkNewChapters';
const String kBackgroundQueueTaskName = 'runDownloadQueueSession';
const int kMaxBackgroundQueueRetries = 6;
const String kAutoCheckSettingKey = 'checker.auto_enabled';
const String kWindowsStartupLastCheckKey =
    'checker.windows_last_startup_check_at';

String backgroundQueueRetrySettingKey(String sessionId) =>
    'queue.bg_retry_count.$sessionId';

@immutable
class BackgroundQueueTaskResult {
  const BackgroundQueueTaskResult({
    required this.summary,
    required this.pendingCount,
    required this.retryCount,
    required this.shouldRetry,
  });

  final QueueRunSummary summary;
  final int pendingCount;
  final int retryCount;
  final bool shouldRetry;

  // false asks WorkManager to retry the same unique work with its OS constraints.
  bool get workmanagerSuccess => !shouldRetry;
}

/// Driver trừu tượng cho thông báo cục bộ (Android & Windows), dễ mock trong unit test.
abstract interface class AppNotificationDriver {
  Future<void> initialize();
  Future<void> showNewChapterNotification(NewChapterUpdate update);
}

class NoopNotificationDriver implements AppNotificationDriver {
  const NoopNotificationDriver();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> showNewChapterNotification(NewChapterUpdate update) async {}
}

class FlutterLocalNotificationDriver implements AppNotificationDriver {
  FlutterLocalNotificationDriver({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;

  static const String _androidChannelId = 'opennovel_new_chapters';
  static const String _androidChannelName = 'Chương truyện mới';

  @override
  Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        windows: WindowsInitializationSettings(
          appName: 'OpenNovelAI',
          appUserModelId: 'OpenNovelAI.Desktop.App',
          guid: 'b7e3c4a1-8c2d-4f5e-9a1b-3c4d5e6f7a8b',
        ),
      );
      await _plugin.initialize(settings: settings);
      _initialized = true;
    } catch (_) {
      // Môi trường test hoặc nền tảng chưa hỗ trợ sẽ bỏ qua an toàn.
    }
  }

  @override
  Future<void> showNewChapterNotification(NewChapterUpdate update) async {
    if (kIsWeb) return;
    if (!_initialized) {
      await initialize();
    }
    try {
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          _androidChannelId,
          _androidChannelName,
          channelDescription: 'Thông báo khi truyện theo dõi có chương mới.',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
        windows: WindowsNotificationDetails(),
      );
      final body = update.newLatestTitle != null &&
              update.newLatestTitle!.trim().isNotEmpty
          ? update.newLatestTitle!.trim()
          : '+${update.estimatedNewCount} chương mới';
      await _plugin.show(
        id: update.bookId.hashCode & 0x7fffffff,
        title: 'Chương mới: ${update.bookTitle}',
        body: body,
        notificationDetails: details,
        payload: '/book/${update.bookId}',
      );
    } catch (_) {
      // Không làm crash tiến trình nền nếu người dùng từ chối quyền thông báo.
    }
  }
}

/// Điều phối kiểm tra chương mới cho toàn bộ truyện bật `notify_enabled = 1`:
/// - Chỉ tải nhẹ trang chi tiết/mục lục đầu tiên (`maxTocPages: 1`).
/// - Lọc thông báo tác giả (`NewChapterChecker.isAuthorNotice`) trước khi báo.
class NewChapterCheckRunner {
  NewChapterCheckRunner({
    required this.bookRepo,
    required this.sourceRepoManager,
    required this.sourceService,
    required this.notificationDriver,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final BookRepository bookRepo;
  final SourceRepoManager sourceRepoManager;
  final SourceService sourceService;
  final AppNotificationDriver notificationDriver;
  final DateTime Function() _clock;

  Future<NewChapterCheckReport> runOnce({bool sendNotifications = true}) async {
    final checker = NewChapterChecker(
      db: bookRepo.db,
      clock: _clock,
      fetcher: (book) async {
        final sourceId = book.sourceId;
        final url = book.url;
        if (sourceId == null || url == null || url.isEmpty) {
          throw StateError('Truyện chưa gắn nguồn hoặc thiếu URL.');
        }
        final source = await sourceRepoManager.getSourceById(sourceId);
        if (source == null) {
          throw StateError('Không tìm thấy cấu hình nguồn $sourceId.');
        }
        final detail = await sourceService.fetchBookDetailAndToc(
          source,
          url,
          maxTocPages: 1,
        );
        return BookDetailSnapshot(
          latestChapterTitle:
              detail.chapters.isNotEmpty ? detail.chapters.last.title : null,
          totalChapters: detail.chapters.isNotEmpty
              ? (detail.chapters.length > book.totalChapters
                  ? detail.chapters.length
                  : book.totalChapters)
              : book.totalChapters,
          status: detail.status,
        );
      },
    );

    final report = await checker.checkNotifiableBooks();
    if (sendNotifications && report.updates.isNotEmpty) {
      await notificationDriver.initialize();
      for (final update in report.updates) {
        await notificationDriver.showNewChapterNotification(update);
      }
    }
    return report;
  }
}

/// Top-level callback cho Android WorkManager chạy nền độc lập UI Isolate:
/// - `checkNewChapters`: kiểm tra chương mới định kỳ (6 giờ/lần).
/// - `runDownloadQueueSession`: chạy tiếp hàng đợi tải/dịch chương trong background isolate
///   với điều kiện hệ điều hành (`wifi_only`, `charging_only`) và checkpoint SQLite an toàn (GĐ 15.3).
@pragma('vm:entry-point')
void openNovelWorkmanagerDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName == kBackgroundQueueTaskName) {
      final sessionId = inputData?['session_id']?.toString().trim() ?? '';
      if (sessionId.isEmpty) return true;
      AppDatabase? database;
      try {
        database = await AppDatabase.openDefault(singleInstance: false);
        final bookRepo = BookRepository(database.db);
        final sourceRepoManager = SourceRepoManager(db: database.db);
        final secretStore = FlutterSecureSecretStore();
        final sourceService = SourceService(
          cookieStore: SecureSourceCookieStore(secretStore),
        );
        final executor = RealQueueExecutor(
          bookRepo: bookRepo,
          sourceRepoManager: sourceRepoManager,
          sourceService: sourceService,
          aiKeyStore: SecureAiKeyStore(secretStore),
        );
        final worker = DownloadQueueWorker(
          db: database.db,
          executor: executor.execute,
        );
        final result = await NewChapterBackgroundScheduler.runBackgroundQueueTask(
          database: database,
          sessionId: sessionId,
          worker: worker,
        );
        return result.workmanagerSuccess;
      } catch (_) {
        // Nếu DB đã mở, dùng chung bộ đếm retry bền vững để thử lại có giới hạn
        // (vd lỗi SQLITE_BUSY/mạng bất ngờ) thay vì dừng ngay hoặc lặp vô hạn.
        if (database != null && database.db.isOpen) {
          return NewChapterBackgroundScheduler.consumeErrorRetryOrStop(
            database: database,
            sessionId: sessionId,
          );
        }
        // DB không mở được (thiếu/hỏng file): dừng an toàn tránh đốt pin vô hạn.
        return true;
      } finally {
        await database?.close();
      }
    }

    if (taskName != kNewChapterTaskName) return true;
    AppDatabase? database;
    try {
      // Dùng singleInstance: false để đóng kết nối nền KHÔNG làm đóng DB của UI chính.
      database = await AppDatabase.openDefault(singleInstance: false);
      final runner = NewChapterCheckRunner(
        bookRepo: BookRepository(database.db),
        sourceRepoManager: SourceRepoManager(db: database.db),
        sourceService: SourceService(
          cookieStore: SecureSourceCookieStore(FlutterSecureSecretStore()),
        ),
        notificationDriver: FlutterLocalNotificationDriver(),
      );
      await runner.runOnce();
      return true;
    } catch (_) {
      return false;
    } finally {
      await database?.close();
    }
  });
}

/// Khởi tạo lịch kiểm tra chương mới theo nền tảng:
/// - Android: đăng ký `Workmanager` định kỳ 6 giờ (chỉ chạy khi có mạng).
/// - Windows: chờ 10 giây rồi kiểm tra nếu đã qua cooldown 6 giờ, không chặn UI.
class NewChapterBackgroundScheduler {
  static bool _wmInitialized = false;

  static Future<BackgroundQueueTaskResult> runBackgroundQueueTask({
    required AppDatabase database,
    required String sessionId,
    required DownloadQueueWorker worker,
    int maxRetries = kMaxBackgroundQueueRetries,
  }) async {
    final summary = await worker.runSession(sessionId);
    final rows = await database.db.rawQuery(
      "SELECT COUNT(*) AS cnt FROM download_queue WHERE session_id = ? AND status = 'pending'",
      [sessionId],
    );
    final pendingCount = (rows.first['cnt'] as int?) ?? 0;
    final repo = BookRepository(database.db);
    final retryKey = backgroundQueueRetrySettingKey(sessionId);
    final storedRetry = int.tryParse(await repo.getSetting(retryKey) ?? '') ?? 0;
    var retryCount = storedRetry < 0 ? 0 : storedRetry;
    var shouldRetry = false;

    switch (summary.stopReason) {
      case QueueStopReason.completed:
      case QueueStopReason.chapterBudgetReached:
      case QueueStopReason.tokenBudgetReached:
        retryCount = 0;
        await repo.setSetting(retryKey, '0');
        break;
      case QueueStopReason.paused:
        // Fatal errors, manual pauses and deleted sessions never auto-resume.
        break;
      case QueueStopReason.constraintsNotMet:
      case QueueStopReason.systemTimeout:
        if (pendingCount <= 0 || summary.completedInRun > 0) {
          // Only consecutive runs without progress consume the retry allowance.
          retryCount = 0;
          shouldRetry = pendingCount > 0;
        } else {
          final retryLimit = maxRetries < 0 ? 0 : maxRetries;
          final nextRetry = retryCount + 1;
          shouldRetry = nextRetry <= retryLimit;
          retryCount = shouldRetry ? nextRetry : retryLimit;
        }
        await repo.setSetting(retryKey, retryCount.toString());
        break;
    }

    return BackgroundQueueTaskResult(
      summary: summary,
      pendingCount: pendingCount,
      retryCount: retryCount,
      shouldRetry: shouldRetry,
    );
  }

  /// Tiêu thụ 1 lượt retry bền vững khi tác vụ nền gặp ngoại lệ bất ngờ sau khi mở DB.
  /// Trả `false` để WorkManager retry khi còn hạn mức; trả `true` (dừng) khi chạm trần
  /// hoặc khi không thể cập nhật bộ đếm (DB hỏng/đã đóng).
  static Future<bool> consumeErrorRetryOrStop({
    required AppDatabase database,
    required String sessionId,
    int maxRetries = kMaxBackgroundQueueRetries,
  }) async {
    try {
      if (!database.db.isOpen) return true;
      final repo = BookRepository(database.db);
      final retryKey = backgroundQueueRetrySettingKey(sessionId);
      final storedRetry =
          int.tryParse(await repo.getSetting(retryKey) ?? '') ?? 0;
      final current = storedRetry < 0 ? 0 : storedRetry;
      final retryLimit = maxRetries < 0 ? 0 : maxRetries;
      final nextRetry = current + 1;
      final shouldRetry = nextRetry <= retryLimit;
      final persisted = shouldRetry ? nextRetry : retryLimit;
      await repo.setSetting(retryKey, persisted.toString());
      return !shouldRetry;
    } catch (_) {
      return true;
    }
  }

  static Future<void> initializeOnStartup(
    AppDatabase database, {
    TargetPlatform? platformOverride,
    Duration windowsStartupDelay = const Duration(seconds: 10),
    Duration windowsCooldown = const Duration(hours: 6),
    DateTime Function()? clock,
    Future<void> Function(Duration)? delayFn,
    AppNotificationDriver? notificationDriver,
    SecretStore? secretStore,
    SourceService Function(SecureSourceCookieStore? cookieStore)?
        sourceServiceFactory,
    Future<NewChapterCheckReport> Function(NewChapterCheckRunner runner)? runCheck,
  }) async {
    if (kIsWeb) return;
    final platform = platformOverride ?? defaultTargetPlatform;
    if (platform == TargetPlatform.windows) {
      unawaited(runWindowsStartupCheckIfDue(
        database,
        windowsStartupDelay: windowsStartupDelay,
        windowsCooldown: windowsCooldown,
        clock: clock,
        delayFn: delayFn,
        notificationDriver: notificationDriver,
        secretStore: secretStore,
        sourceServiceFactory: sourceServiceFactory,
        runCheck: runCheck,
      ));
      return;
    }

    final repo = BookRepository(database.db);
    final enabledRaw = await repo.getSetting(kAutoCheckSettingKey);
    final enabled = enabledRaw == null ? true : enabledRaw == '1';

    final driver = notificationDriver ?? FlutterLocalNotificationDriver();
    await driver.initialize();

    if (!enabled) {
      await cancelPeriodicCheck();
      return;
    }

    if (platform == TargetPlatform.android) {
      await schedulePeriodicCheck();
    }
  }

  /// Có thể await trong test; mọi lỗi khởi động/nền đều được bỏ qua an toàn.
  /// Trả false nếu bị bỏ qua hoặc lỗi trước khi hoàn tất lượt kiểm tra.
  static Future<bool> runWindowsStartupCheckIfDue(
    AppDatabase database, {
    Duration windowsStartupDelay = const Duration(seconds: 10),
    Duration windowsCooldown = const Duration(hours: 6),
    DateTime Function()? clock,
    Future<void> Function(Duration)? delayFn,
    AppNotificationDriver? notificationDriver,
    SecretStore? secretStore,
    SourceService Function(SecureSourceCookieStore? cookieStore)?
        sourceServiceFactory,
    Future<NewChapterCheckReport> Function(NewChapterCheckRunner runner)? runCheck,
  }) async {
    try {
      if (!database.db.isOpen) return false;
      final repo = BookRepository(database.db);
      final nowFn = clock ?? DateTime.now;
      if (!await _windowsStartupCheckIsDue(repo, nowFn, windowsCooldown)) {
        return false;
      }

      final delay = delayFn ?? ((duration) => Future<void>.delayed(duration));
      await delay(windowsStartupDelay);
      if (!database.db.isOpen) return false;
      if (!await _windowsStartupCheckIsDue(repo, nowFn, windowsCooldown)) {
        return false;
      }

      SecureSourceCookieStore? cookieStore;
      try {
        cookieStore = SecureSourceCookieStore(
          secretStore ?? FlutterSecureSecretStore(),
        );
      } catch (_) {
        // Không để lỗi khởi tạo secure storage làm gián đoạn mở app.
        cookieStore = null;
      }
      final driver = notificationDriver ?? FlutterLocalNotificationDriver();
      await driver.initialize();
      final runner = NewChapterCheckRunner(
        bookRepo: repo,
        sourceRepoManager: SourceRepoManager(db: database.db),
        // SourceService cũng bắt lỗi đọc cookie (kể cả PlatformException).
        sourceService: sourceServiceFactory != null
            ? sourceServiceFactory(cookieStore)
            : SourceService(cookieStore: cookieStore),
        notificationDriver: driver,
        clock: nowFn,
      );
      // Ghi trước khi gọi mạng để cả lượt kiểm tra thất bại cũng có cooldown.
      await repo.setSetting(
        kWindowsStartupLastCheckKey,
        nowFn().millisecondsSinceEpoch.toString(),
      );
      if (runCheck != null) {
        await runCheck(runner);
      } else {
        await runner.runOnce();
      }
      return true;
    } catch (_) {
      // Bao gồm DB đóng trong lúc await, lỗi plugin và lỗi kiểm tra nền.
      return false;
    }
  }

  static Future<bool> _windowsStartupCheckIsDue(
    BookRepository repo,
    DateTime Function() nowFn,
    Duration windowsCooldown,
  ) async {
    final enabledRaw = await repo.getSetting(kAutoCheckSettingKey);
    if (enabledRaw != null && enabledRaw != '1') return false;
    final lastRaw = await repo.getSetting(kWindowsStartupLastCheckKey);
    final lastMs = int.tryParse(lastRaw ?? '');
    final nowMs = nowFn().millisecondsSinceEpoch;
    // Mốc ở tương lai không được khóa kiểm tra khi đồng hồ bị chỉnh lùi.
    return !(lastMs != null &&
        lastMs <= nowMs &&
        (nowMs - lastMs) < windowsCooldown.inMilliseconds);
  }

  static Future<void> schedulePeriodicCheck({
    Duration frequency = const Duration(hours: 6),
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      if (!_wmInitialized) {
        await Workmanager().initialize(openNovelWorkmanagerDispatcher);
        _wmInitialized = true;
      }
      await Workmanager().registerPeriodicTask(
        kNewChapterTaskUniqueName,
        kNewChapterTaskName,
        frequency: frequency,
        initialDelay: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (_) {
      // Bỏ qua trong môi trường test không có plugin WorkManager.
    }
  }

  static Future<void> cancelPeriodicCheck() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Workmanager().cancelByUniqueName(kNewChapterTaskUniqueName);
    } catch (_) {}
  }

  /// Lên lịch chạy 1 phiên hàng đợi trong background isolate độc lập UI (Android WorkManager),
  /// áp dụng trực tiếp ràng buộc hệ điều hành `wifiOnly` (unmetered) và `chargingOnly` (GĐ 15.3).
  static Future<bool> scheduleBackgroundQueueSession({
    required String sessionId,
    required bool wifiOnly,
    required bool chargingOnly,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      if (!_wmInitialized) {
        await Workmanager().initialize(openNovelWorkmanagerDispatcher);
        _wmInitialized = true;
      }
      await Workmanager().registerOneOffTask(
        'opennovel_queue_$sessionId',
        kBackgroundQueueTaskName,
        inputData: {'session_id': sessionId},
        constraints: Constraints(
          networkType:
              wifiOnly ? NetworkType.unmetered : NetworkType.connected,
          requiresCharging: chargingOnly,
        ),
        existingWorkPolicy: ExistingWorkPolicy.replace,
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
