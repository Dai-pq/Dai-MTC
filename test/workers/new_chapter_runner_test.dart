import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/core/storage/secure_source_cookie_store.dart';
import 'package:open_novel_ai/workers/new_chapter_checker.dart';
import 'package:open_novel_ai/workers/notification_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

class _FakeNotificationDriver implements AppNotificationDriver {
  bool initialized = false;
  final List<NewChapterUpdate> sent = [];

  @override
  Future<void> initialize() async {
    initialized = true;
  }

  @override
  Future<void> showNewChapterNotification(NewChapterUpdate update) async {
    sent.add(update);
  }
}

class _ThrowingSecretStore extends InMemorySecretStore {
  int readCalls = 0;

  @override
  Future<String?> read(String key) async {
    readCalls++;
    throw PlatformException(code: 'keystore_error');
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Windows startup chapter check (PERF-01)', () {
    late AppDatabase database;
    late BookRepository repo;
    late InMemorySecretStore secrets;
    late SourceHttpClient httpClient;
    late _FakeNotificationDriver driver;
    late DateTime now;
    final requests = <RequestOptions>[];
    final delays = <Duration>[];
    final reports = <NewChapterCheckReport>[];

    SourceService createSourceService(SecureSourceCookieStore? cookieStore) =>
        SourceService(httpClient: httpClient, cookieStore: cookieStore);

    Future<NewChapterCheckReport> runCheck(NewChapterCheckRunner runner) async {
      final report = await runner.runOnce();
      reports.add(report);
      return report;
    }

    Future<bool> runStartupCheck({
      Future<void> Function(Duration)? delayFn,
      SecretStore? secretStore,
      Duration windowsCooldown = const Duration(hours: 6),
    }) =>
        NewChapterBackgroundScheduler.runWindowsStartupCheckIfDue(
          database,
          clock: () => now,
          delayFn: (duration) async {
            delays.add(duration);
            if (delayFn != null) await delayFn(duration);
          },
          windowsCooldown: windowsCooldown,
          notificationDriver: driver,
          secretStore: secretStore ?? secrets,
          sourceServiceFactory: createSourceService,
          runCheck: runCheck,
        );

    setUp(() async {
      requests.clear();
      delays.clear();
      reports.clear();
      now = DateTime.utc(2027, 1, 1, 12);
      secrets = InMemorySecretStore();
      driver = _FakeNotificationDriver();
      database = await AppDatabase.openInMemory();
      addTearDown(() async {
        if (database.db.isOpen) await database.close();
      });
      repo = BookRepository(database.db);
      await database.db.insert('sources', {
        'id': 'src_startup',
        'name': 'Startup Test Source',
        'base_url': 'https://startup-check.invalid',
        'lang': 'vi',
        'charset': 'utf-8',
        'rule_json': '''
        {
          "schema_version": 1,
          "detail": { "title_selector": "h1" },
          "toc": { "item_selector": "#list a" },
          "chapter": { "content_selector": "#content" }
        }
        ''',
      });
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_startup',
          sourceId: 'src_startup',
          url: 'https://startup-check.invalid/book/1',
          bookIdentityKey: 'startup|test',
          title: 'Truyện mẫu kiểm tra',
          totalChapters: 1,
          latestChapterTitle: 'Chương 1',
          notifyEnabled: true,
        ),
      );
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.httpClientAdapter = _MockAdapter((options) async {
        requests.add(options);
        return ResponseBody.fromBytes(
          utf8.encode('''
            <html><body><h1>Truyện mẫu kiểm tra</h1>
            <div id="list">
              <a href="/c1">Chương 1</a>
              <a href="/c2">Chương 2</a>
            </div></body></html>
          '''),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });
      httpClient = SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      );
    });

    test('skips a check from two hours ago without delay or HTTP', () async {
      final lastMs = now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch;
      await repo.setSetting(kWindowsStartupLastCheckKey, lastMs.toString());

      expect(await runStartupCheck(), isFalse);

      expect(delays, isEmpty);
      expect(requests, isEmpty);
      expect(reports, isEmpty);
      expect(driver.initialized, isFalse);
      expect(await repo.getSetting(kWindowsStartupLastCheckKey), '$lastMs');
    });

    for (final lastCheck in <String, Duration?>{
      'missing timestamp': null,
      'expired cooldown': const Duration(hours: 7),
      'exactly six hours': const Duration(hours: 6),
    }.entries) {
      test('delays 10s and sends secure cookies with ${lastCheck.key}', () async {
        final age = lastCheck.value;
        if (age != null) {
          await repo.setSetting(
            kWindowsStartupLastCheckKey,
            now.subtract(age).millisecondsSinceEpoch.toString(),
          );
        }
        await SecureSourceCookieStore(secrets).saveSessionCookie(
          'src_startup',
          cookie: 'cf_clearance=test_session',
          userAgent: 'Startup Test Agent',
        );

        final ran = await runStartupCheck(delayFn: (_) async {
          expect(requests, isEmpty);
          expect(reports, isEmpty);
          now = now.add(const Duration(seconds: 10));
        });

        expect(ran, isTrue);
        expect(delays, [const Duration(seconds: 10)]);
        expect(requests, hasLength(1));
        expect(requests.single.headers['Cookie'], 'cf_clearance=test_session');
        expect(requests.single.headers['User-Agent'], 'Startup Test Agent');
        expect(reports.single.checkedCount, 1);
        expect(reports.single.errorsByBookId, isEmpty);
        expect(driver.sent, hasLength(1));
        expect(
          await repo.getSetting(kWindowsStartupLastCheckKey),
          now.millisecondsSinceEpoch.toString(),
        );
      });
    }

    test('recovers from a timestamp 24 hours in the future', () async {
      await repo.setSetting(
        kWindowsStartupLastCheckKey,
        now.add(const Duration(hours: 24)).millisecondsSinceEpoch.toString(),
      );

      expect(await runStartupCheck(), isTrue);

      expect(delays, [const Duration(seconds: 10)]);
      expect(requests, hasLength(1));
      expect(reports.single.errorsByBookId, isEmpty);
      expect(
        await repo.getSetting(kWindowsStartupLastCheckKey),
        now.millisecondsSinceEpoch.toString(),
      );
    });

    test('continues HTTP checks when secure storage throws PlatformException',
        () async {
      final throwingStore = _ThrowingSecretStore();

      expect(await runStartupCheck(secretStore: throwingStore), isTrue);

      expect(throwingStore.readCalls, greaterThan(0));
      expect(requests, hasLength(1));
      expect(requests.single.headers.containsKey('Cookie'), isFalse);
      expect(reports.single.checkedCount, 1);
      expect(reports.single.errorsByBookId, isEmpty);
      expect(driver.sent, hasLength(1));
      expect(
        await repo.getSetting(kWindowsStartupLastCheckKey),
        now.millisecondsSinceEpoch.toString(),
      );
    });

    test('returns false safely when the database closes during the delay',
        () async {
      expect(
        await runStartupCheck(delayFn: (_) => database.close()),
        isFalse,
      );

      expect(database.db.isOpen, isFalse);
      expect(delays, [const Duration(seconds: 10)]);
      expect(requests, isEmpty);
      expect(reports, isEmpty);
      expect(driver.initialized, isFalse);
    });

    test('skips immediately when automatic checking is disabled', () async {
      await repo.setSetting(kAutoCheckSettingKey, '0');

      expect(await runStartupCheck(), isFalse);

      expect(delays, isEmpty);
      expect(requests, isEmpty);
      expect(await repo.getSetting(kWindowsStartupLastCheckKey), isNull);
    });

    test('rechecks automatic checking after the delay', () async {
      expect(
        await runStartupCheck(delayFn: (_) async {
          await repo.setSetting(kAutoCheckSettingKey, '0');
        }),
        isFalse,
      );

      expect(delays, [const Duration(seconds: 10)]);
      expect(requests, isEmpty);
      expect(await repo.getSetting(kWindowsStartupLastCheckKey), isNull);
    });

    test('rechecks cooldown after the delay', () async {
      final recentMs =
          now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch;

      expect(
        await runStartupCheck(delayFn: (_) async {
          await repo.setSetting(kWindowsStartupLastCheckKey, '$recentMs');
        }),
        isFalse,
      );

      expect(delays, [const Duration(seconds: 10)]);
      expect(requests, isEmpty);
      expect(await repo.getSetting(kWindowsStartupLastCheckKey), '$recentMs');
    });

    test('ignores malformed timestamps and honors a custom cooldown', () async {
      await repo.setSetting(kWindowsStartupLastCheckKey, 'invalid');
      expect(await runStartupCheck(), isTrue);
      requests.clear();
      delays.clear();
      now = now.add(const Duration(hours: 2));

      expect(
        await runStartupCheck(windowsCooldown: const Duration(hours: 1)),
        isTrue,
      );
      expect(delays, [const Duration(seconds: 10)]);
      expect(requests, hasLength(1));
    });

    test('contains errors thrown during the startup delay', () async {
      expect(
        await runStartupCheck(delayFn: (_) async {
          throw StateError('Delay failed');
        }),
        isFalse,
      );

      expect(requests, isEmpty);
      expect(await repo.getSetting(kWindowsStartupLastCheckKey), isNull);
    });

    test('records cooldown before containing a runner failure', () async {
      String? timestampAtRun;
      final ran = await NewChapterBackgroundScheduler.runWindowsStartupCheckIfDue(
        database,
        clock: () => now,
        delayFn: (_) async {},
        notificationDriver: driver,
        secretStore: secrets,
        sourceServiceFactory: createSourceService,
        runCheck: (_) async {
          timestampAtRun = await repo.getSetting(kWindowsStartupLastCheckKey);
          throw StateError('Check failed');
        },
      );

      expect(ran, isFalse);
      expect(timestampAtRun, now.millisecondsSinceEpoch.toString());
      expect(await runStartupCheck(), isFalse);
      expect(delays, isEmpty);
      expect(requests, isEmpty);
    });

    test('initializeOnStartup returns while the Windows delay is pending',
        () async {
      final delayStarted = Completer<Duration>();
      final releaseDelay = Completer<void>();
      final checkFinished = Completer<NewChapterCheckReport>();
      addTearDown(() {
        if (!releaseDelay.isCompleted) releaseDelay.complete();
      });

      await NewChapterBackgroundScheduler.initializeOnStartup(
        database,
        platformOverride: TargetPlatform.windows,
        windowsStartupDelay: const Duration(seconds: 12),
        windowsCooldown: const Duration(hours: 1),
        clock: () => now,
        delayFn: (duration) {
          delayStarted.complete(duration);
          return releaseDelay.future;
        },
        notificationDriver: driver,
        secretStore: secrets,
        sourceServiceFactory: createSourceService,
        runCheck: (runner) async {
          final report = await runCheck(runner);
          checkFinished.complete(report);
          return report;
        },
      );
      expect(await delayStarted.future, const Duration(seconds: 12));
      expect(checkFinished.isCompleted, isFalse);
      expect(requests, isEmpty);
      expect(driver.initialized, isFalse);

      releaseDelay.complete();
      final report = await checkFinished.future;
      expect(report.checkedCount, 1);
      expect(report.errorsByBookId, isEmpty);
      expect(requests, hasLength(1));
    });
  });

  group('NewChapterCheckRunner (GĐ 10.3)', () {
    test('notifies only genuine updates on notify_enabled books and filters author notices', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);

      const ruleJson = '''
      {
        "schema_version": 1,
        "detail": { "title_selector": "h1" },
        "toc": { "item_selector": "#list a" },
        "chapter": { "content_selector": "#content" }
      }
      ''';

      await db.db.insert('sources', {
        'id': 'src_check',
        'name': 'Mock Check Source',
        'base_url': 'https://mock-check.invalid',
        'lang': 'vi',
        'charset': 'utf-8',
        'rule_json': ruleJson,
      });

      final repo = BookRepository(db.db);
      // Book 1: notify enabled, has genuine new chapter
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_notify_ok',
          sourceId: 'src_check',
          url: 'https://mock-check.invalid/book/1',
          bookIdentityKey: 'b1|a1',
          title: 'Kiếm Đạo Độc Tôn',
          totalChapters: 2,
          latestChapterTitle: 'Chương 2: Khởi đầu',
          notifyEnabled: true,
        ),
      );
      // Book 2: notify enabled, latest is author notice (must NOT notify)
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_notice',
          sourceId: 'src_check',
          url: 'https://mock-check.invalid/book/2',
          bookIdentityKey: 'b2|a2',
          title: 'Truyện Xin Nghỉ',
          totalChapters: 2,
          latestChapterTitle: 'Chương 2: Chiến đấu',
          notifyEnabled: true,
        ),
      );
      // Book 3: notify disabled (must NOT even be checked)
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_muted',
          sourceId: 'src_check',
          url: 'https://mock-check.invalid/book/3',
          bookIdentityKey: 'b3|a3',
          title: 'Truyện Tắt Chuông',
          totalChapters: 1,
          latestChapterTitle: 'Chương 1',
          notifyEnabled: false,
        ),
      );

      final dio = Dio();
      dio.httpClientAdapter = _MockAdapter((options) async {
        final path = options.uri.path;
        if (path == '/book/1') {
          const html = '''
          <html><body><h1>Kiếm Đạo Độc Tôn</h1>
          <div id="list">
            <a href="/c1">Chương 1</a>
            <a href="/c2">Chương 2: Khởi đầu</a>
            <a href="/c3">Chương 3: Đột phá</a>
          </div></body></html>
          ''';
          return ResponseBody.fromBytes(
            utf8.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        if (path == '/book/2') {
          const html = '''
          <html><body><h1>Truyện Xin Nghỉ</h1>
          <div id="list">
            <a href="/c1">Chương 1</a>
            <a href="/c2">Thông báo tác giả xin nghỉ hôm nay</a>
          </div></body></html>
          ''';
          return ResponseBody.fromBytes(
            utf8.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(const [], 404);
      });

      final driver = _FakeNotificationDriver();
      final runner = NewChapterCheckRunner(
        bookRepo: repo,
        sourceRepoManager: SourceRepoManager(db: db.db),
        sourceService: SourceService(
          httpClient: SourceHttpClient(
            dio: dio,
            minIntervalPerDomain: Duration.zero,
          ),
        ),
        notificationDriver: driver,
      );

      final report = await runner.runOnce();
      expect(report.checkedCount, 2); // bk_muted skipped
      expect(report.errorsByBookId, isEmpty);
      expect(report.updates.length, 1);
      expect(report.updates.first.bookId, 'bk_notify_ok');
      expect(report.updates.first.newLatestTitle, 'Chương 3: Đột phá');

      expect(driver.initialized, isTrue);
      expect(driver.sent.length, 1);
      expect(driver.sent.first.bookTitle, 'Kiếm Đạo Độc Tôn');
    });
  });
}
