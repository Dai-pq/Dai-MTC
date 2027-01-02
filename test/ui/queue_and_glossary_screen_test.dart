import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:open_novel_ai/workers/queue_executor.dart';

class _RecordingCoordinator extends QueueSessionCoordinator {
  _RecordingCoordinator({required super.bookRepo, required super.executor});

  int runCalls = 0;

  @override
  Future<QueueRunSummary> runSession(
    String sessionId, {
    void Function(QueueRunProgress progress)? onProgress,
  }) {
    runCalls++;
    return DownloadQueueWorker(
      db: bookRepo.db,
      executor: (_) async => const QueueStepResult(),
    ).runSession(sessionId, onProgress: onProgress);
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
  }
}

/// Gỡ cây widget và xả sạch tác vụ SQLite/Future còn tồn trước khi `tearDown`
/// đóng `AppDatabase`, tránh deadlock `sqflite_common_ffi` khi chạy song song trên Windows.
Future<void> _unmountAndDrain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);
  });

  tearDown(() async {
    await appDb.close();
  });

  for (final scenario in [
    (status: 'pending', button: 'Chạy', wifiOnly: true, chargingOnly: false),
    (status: 'paused', button: 'Tiếp tục', wifiOnly: false, chargingOnly: true),
    (status: 'failed', button: 'Thử lại lỗi', wifiOnly: true, chargingOnly: false),
  ]) {
    testWidgets('${scenario.button} confirms bypassing Wi-Fi/charging conditions',
        (tester) async {
      await tester.runAsync(() async {
        await repo.upsertBook(const BookRecord(
          id: 'b_confirm',
          bookIdentityKey: 'confirm|author',
          title: 'Truyện mẫu',
        ));
        await repo.upsertChapters('b_confirm', const [
          ChapterRecord(
            id: 'c_confirm',
            bookId: 'b_confirm',
            idx: 1,
            title: 'Chương mẫu',
            url: '/sample/1',
          ),
        ]);
        final worker = DownloadQueueWorker(
          db: appDb.db,
          executor: (_) async => const QueueStepResult(),
        );
        await worker.createSession(
          id: 'qs_confirm',
          wifiOnly: scenario.wifiOnly,
          chargingOnly: scenario.chargingOnly,
        );
        await worker.enqueueChapters(
          sessionId: 'qs_confirm',
          chapterIds: const ['c_confirm'],
        );
        await appDb.db.update(
          'download_queue',
          {'status': scenario.status},
        );
      });

      late _RecordingCoordinator coordinator;
      final router = createAppRouter(initialLocation: '/queue');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          queueCoordinatorProvider.overrideWith((ref) {
            coordinator = _RecordingCoordinator(
              bookRepo: repo,
              executor: RealQueueExecutor(
                bookRepo: repo,
                sourceRepoManager: ref.read(sourceRepoManagerProvider),
                sourceService: ref.read(sourceServiceProvider),
                aiKeyStore: ref.read(secureAiKeyStoreProvider),
              ),
            );
            return coordinator;
          }),
        ],
        child: MaterialApp.router(routerConfig: router),
      ));
      await _waitFor(tester, find.text('Phiên qs_confirm'));
      expect(
        find.text('Lưu ý: điều kiện Wi-Fi/Sạc chỉ tự động áp dụng '
            'khi bấm "Chạy nền" (WorkManager Android).'),
        findsOneWidget,
      );

      await tester.ensureVisible(find.text(scenario.button));
      await tester.tap(find.text(scenario.button));
      await _waitFor(tester, find.byType(AlertDialog));
      expect(find.text('Chạy trực tiếp bỏ qua điều kiện Wi-Fi / Sạc?'),
          findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final items = await appDb.db.query('download_queue');
        expect(items.single['status'], scenario.status);
        expect(items.single['attempts'], 0);
      });

      await tester.ensureVisible(find.text(scenario.button));
      await tester.tap(find.text(scenario.button));
      await _waitFor(tester, find.byType(AlertDialog));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vẫn chạy ngay'));
      await _waitFor(tester, find.text('Xong: 1'));

      expect(find.text('Xong: 1'), findsOneWidget);
      expect(coordinator.runCalls, 1);
      await tester.runAsync(() async {
        final items = await appDb.db.query('download_queue');
        expect(items.single['status'], 'done');
        expect(items.single['attempts'], 1);
      });
      expect(tester.takeException(), isNull);
      await _unmountAndDrain(tester);
    }, timeout: const Timeout(Duration(seconds: 45)));
  }

  testWidgets('GlossaryScreen lists terms and toggles lock state in SQLite',
      (tester) async {
    await tester.runAsync(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'b_gl',
          bookIdentityKey: 'gl|author',
          title: 'Truyện Glossary',
        ),
      );
      await repo.upsertGlossaryTermRecord(
        const GlossaryTermRecord(
          id: 'gl_1',
          bookId: 'b_gl',
          src: '林风',
          vi: 'Lâm Phong',
          type: 'character',
          locked: false,
          hits: 5,
        ),
      );
    });

    final router = createAppRouter(initialLocation: '/glossary/b_gl');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await _waitFor(tester, find.text('林风 → Lâm Phong'));
    expect(find.text('林风 → Lâm Phong'), findsOneWidget);
    expect(find.byIcon(Icons.lock_open), findsOneWidget);

    // Chạm nút khóa -> lưu `locked = true` trong SQLite.
    await tester.tap(find.byIcon(Icons.lock_open));
    await _waitFor(tester, find.byIcon(Icons.lock));
    expect(find.byIcon(Icons.lock), findsOneWidget);
    await _unmountAndDrain(tester);
  }, timeout: const Timeout(Duration(seconds: 45)));

  testWidgets('DownloadQueueScreen shows session progress and pauses pending items',
      (tester) async {
    await tester.runAsync(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'b_q',
          bookIdentityKey: 'q|author',
          title: 'Truyện Hàng Đợi',
        ),
      );
      await repo.upsertChapters('b_q', const [
        ChapterRecord(id: 'c1', bookId: 'b_q', idx: 1, title: 'C1', url: '/1'),
        ChapterRecord(id: 'c2', bookId: 'b_q', idx: 2, title: 'C2', url: '/2'),
      ]);
      final worker = DownloadQueueWorker(
        db: appDb.db,
        executor: (_) async => const QueueStepResult(),
      );
      await worker.createSession(
        id: 'qs_ui_1',
        maxChapters: 50,
        maxTokens: 200000,
      );
      await worker.enqueueChapters(
        sessionId: 'qs_ui_1',
        chapterIds: const ['c1', 'c2'],
      );
    });

    final router = createAppRouter(initialLocation: '/queue');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await _waitFor(tester, find.text('Phiên qs_ui_1'));
    expect(find.text('Phiên qs_ui_1'), findsOneWidget);
    expect(find.text('Chờ: 2'), findsOneWidget);

    await tester.tap(find.text('Tạm dừng'));
    await _waitFor(tester, find.text('Tạm dừng: 2'));
    expect(find.text('Tạm dừng: 2'), findsOneWidget);
    expect(find.text('Tiếp tục'), findsOneWidget);
    await _unmountAndDrain(tester);
  }, timeout: const Timeout(Duration(seconds: 45)));

  testWidgets('DownloadQueueScreen blocks deleting a fresh running session',
      (tester) async {
    await tester.runAsync(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'b_running',
          bookIdentityKey: 'running|author',
          title: 'Sample queue book',
        ),
      );
      await repo.upsertChapters('b_running', const [
        ChapterRecord(
          id: 'c_running',
          bookId: 'b_running',
          idx: 1,
          title: 'Sample chapter',
          url: '/sample/1',
        ),
      ]);
      final worker = DownloadQueueWorker(
        db: appDb.db,
        executor: (_) async => const QueueStepResult(),
      );
      await worker.createSession(id: 'qs_running');
      await worker.enqueueChapters(
        sessionId: 'qs_running',
        chapterIds: const ['c_running'],
      );
      await appDb.db.update(
        'download_queue',
        {
          'status': 'running',
          'updated_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'session_id = ?',
        whereArgs: ['qs_running'],
      );
    });

    final router = createAppRouter(initialLocation: '/queue');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await _waitFor(tester, find.text('Phiên qs_running'));
    expect(find.text('Đang chạy: 1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await _waitFor(tester, find.text('Hãy tạm dừng phiên trước khi xóa.'));

    expect(find.text('Hãy tạm dừng phiên trước khi xóa.'), findsOneWidget);
    expect(find.text('Phiên qs_running'), findsOneWidget);
    await tester.runAsync(() async {
      expect(await appDb.db.query('queue_sessions'), hasLength(1));
      final items = await appDb.db.query('download_queue');
      expect(items.single['session_id'], 'qs_running');
      expect(items.single['status'], 'running');
    });
    expect(tester.takeException(), isNull);
    await _unmountAndDrain(tester);
  }, timeout: const Timeout(Duration(seconds: 45)));

  testWidgets('DownloadQueueScreen displays "Thử lại lỗi" button for failed items (BUG-FT-9)',
      (tester) async {
    await tester.runAsync(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'b_fail',
          bookIdentityKey: 'fail|author',
          title: 'Truyện Lỗi Mạng',
        ),
      );
      await repo.upsertChapters('b_fail', const [
        ChapterRecord(id: 'cf1', bookId: 'b_fail', idx: 1, title: 'C1', url: '/1'),
      ]);
      final worker = DownloadQueueWorker(
        db: appDb.db,
        executor: (_) async => throw StateError('network down'),
      );
      await worker.createSession(id: 'qs_fail_1', maxChapters: 10);
      await worker.enqueueChapters(
        sessionId: 'qs_fail_1',
        chapterIds: const ['cf1'],
      );
      await appDb.db.update(
        'download_queue',
        {'status': 'failed', 'error': 'offline'},
        where: 'session_id = ?',
        whereArgs: ['qs_fail_1'],
      );
    });

    final router = createAppRouter(initialLocation: '/queue');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await _waitFor(tester, find.text('Lỗi: 1'));
    expect(find.text('Lỗi: 1'), findsOneWidget);
    expect(find.text('Thử lại lỗi'), findsOneWidget);
    await _unmountAndDrain(tester);
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('AutoConvertMetadataNotifier persists toggle state in app_settings',
      () async {
    final notifier = AutoConvertMetadataNotifier(repo);
    expect(notifier.state, isTrue);

    notifier.setEnabled(false);
    expect(notifier.state, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      await repo.getSetting(AutoConvertMetadataNotifier.settingKey),
      '0',
    );

    final restored = AutoConvertMetadataNotifier(repo);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(restored.state, isFalse);

    restored.setEnabled(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      await repo.getSetting(AutoConvertMetadataNotifier.settingKey),
      '1',
    );
    notifier.dispose();
    restored.dispose();
  });
}
