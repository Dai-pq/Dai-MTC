import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/settings/settings_screen.dart';
import 'package:open_novel_ai/workers/queue_executor.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _now = DateTime.utc(2027, 1, 1);
final _nowMs = _now.millisecondsSinceEpoch;
final _oldMs = _now.subtract(const Duration(days: 31)).millisecondsSinceEpoch;
final _cutoffMs = _now.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
const _cleanupLabel = 'Dọn bộ nhớ đệm & Tối ưu DB (VACUUM)';

Future<void> _seedBooks(Database db) async {
  final batch = db.batch();
  batch.insert('sources', {
    'id': 'source',
    'name': 'Nguồn mẫu',
    'base_url': 'https://cache.invalid',
    'rule_json': '{}',
  });
  for (final id in ['a', 'b', 'c']) {
    batch.insert('books', {
      'id': id,
      'book_identity_key': 'sample-$id',
      'title': 'Truyện mẫu $id',
    });
    for (var idx = 1; idx <= 2; idx++) {
      batch.insert('chapters', {
        'id': '$id$idx',
        'book_id': id,
        'idx': idx,
        'title': 'Chương mẫu $idx',
        'url': '/$id/$idx',
      });
    }
  }
  batch.insert('chapter_raw', {
    'chapter_id': 'a1',
    'raw_text': 'Văn bản gốc mẫu.',
    'fetched_at': 1,
  });
  batch.insert('translations', {
    'chapter_id': 'a1',
    'translated_title': 'Tiêu đề mẫu',
    'paragraphs_json': '["Bản dịch mẫu."]',
    'model': 'sample',
    'created_at': 1,
  });
  await batch.commit(noResult: true);
}

Future<void> _seedRenderCache(Database db) async {
  final batch = db.batch();
  for (final id in ['a1', 'a2', 'b1', 'b2', 'c1', 'c2']) {
    for (var version = 1; version <= 2; version++) {
      batch.insert('render_cache', {
        'chapter_id': id,
        'rules_version': version,
        'rendered_text': 'Bộ nhớ đệm $id/$version',
      });
    }
  }
  await batch.commit(noResult: true);
}

Future<void> _seedSession(Database db, String id, int startedAt) async {
  await db.insert('queue_sessions', {'id': id, 'started_at': startedAt});
}

Future<void> _seedQueue(
  Database db,
  String id,
  String status,
  int updatedAt, {
  String? sessionId,
}) async {
  await db.insert('download_queue', {
    'id': id,
    'chapter_id': 'a1',
    'session_id': sessionId,
    'status': status,
    'updated_at': updatedAt,
  });
}

Future<Set<String>> _cachedChapters(Database db) async {
  final rows = await db.query('render_cache');
  return rows.map((row) => row['chapter_id']! as String).toSet();
}

ReplaceRule _rule(String scope, [String? bookId]) => ReplaceRule(
      id: 'rule',
      scope: scope,
      bookId: bookId,
      pattern: 'mẫu',
      replacement: 'đã sửa',
    );

// Delegate real SQLite operations while injecting platform errors at VACUUM.
class _MaintenanceDatabase implements Database {
  _MaintenanceDatabase(
    this.delegate, {
    this.vacuumError,
    this.failCheckpoint = false,
  });

  final Database delegate;
  final String? vacuumError;
  final bool failCheckpoint;
  bool inTransaction = false;
  int vacuumCalls = 0;
  int checkpointCalls = 0;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) async {
    inTransaction = true;
    try {
      return await delegate.transaction(action, exclusive: exclusive);
    } finally {
      inTransaction = false;
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) =>
      delegate.query(
        table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset,
      );

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    expect(inTransaction, isFalse);
    checkpointCalls++;
    if (failCheckpoint) throw _MaintenanceDbError('checkpoint unsupported');
    return delegate.rawQuery(sql, arguments);
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    expect(inTransaction, isFalse);
    expect(sql, 'VACUUM;');
    vacuumCalls++;
    if (vacuumError != null) {
      throw _MaintenanceDbError('$vacuumError /private/database.db');
    }
    await delegate.execute(sql, arguments);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MaintenanceDbError implements DatabaseException {
  _MaintenanceDbError(this.message);
  final String message;

  @override
  int? getResultCode() {
    if (message.contains('SQLITE_FULL')) return 13;
    if (message.contains('SQLITE_BUSY')) return 5;
    if (message.contains('SQLITE_LOCKED')) return 6;
    return null;
  }

  @override
  String toString() => message;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _BusyCoordinator extends QueueSessionCoordinator {
  _BusyCoordinator({required super.bookRepo, required super.executor});

  @override
  bool get isRunning => true;
}

Future<void> _waitForSnackBar(WidgetTester tester) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await tester.pump();
    if (find.byType(SnackBar).evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
  }
  expect(find.byType(SnackBar), findsOneWidget);
}

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);
    await _seedBooks(appDb.db);
  });

  tearDown(() async {
    await appDb.close();
  });

  for (final scope in ['book', 'global']) {
    test('$scope rule insert, update and delete invalidate every cache version',
        () async {
      final rule = _rule(scope, scope == 'book' ? 'a' : null);
      final expected = scope == 'book' ? {'b1', 'b2', 'c1', 'c2'} : <String>{};
      await _seedRenderCache(appDb.db);
      final original = await appDb.db.query('chapter_raw');
      final translations = await appDb.db.query('translations');
      for (final operation in ['insert', 'update', 'delete']) {
        if (operation == 'delete') {
          await repo.deleteReplaceRule(rule.id);
        } else {
          await repo.upsertReplaceRule(rule);
        }
        expect(await _cachedChapters(appDb.db), expected, reason: operation);
        expect(await appDb.db.query('chapter_raw'), original);
        expect(await appDb.db.query('translations'), translations);
        await appDb.db.delete('render_cache');
        await _seedRenderCache(appDb.db);
      }
    });
  }

  for (final transition in [
    (from: 'book', fromBook: 'a', to: 'global', toBook: null),
    (from: 'global', fromBook: null, to: 'book', toBook: 'a'),
    (from: 'book', fromBook: 'a', to: 'book', toBook: 'b'),
  ]) {
    test('rule moves from ${transition.from}/${transition.fromBook} '
        'to ${transition.to}/${transition.toBook}', () async {
      await repo.upsertReplaceRule(_rule(transition.from, transition.fromBook));
      await _seedRenderCache(appDb.db);
      await repo.upsertReplaceRule(_rule(transition.to, transition.toBook));
      expect(
        await _cachedChapters(appDb.db),
        transition.from == 'global' || transition.to == 'global'
            ? <String>{}
            : {'c1', 'c2'},
      );
    });
  }

  test('deleting a missing rule leaves caches intact', () async {
    await _seedRenderCache(appDb.db);
    await repo.deleteReplaceRule('missing');
    expect((await appDb.db.query('render_cache')).length, 12);
  });

  test('failed rule update rolls back without dropping the old rule or cache',
      () async {
    await repo.upsertReplaceRule(_rule('book', 'a'));
    await _seedRenderCache(appDb.db);
    await expectLater(
      repo.upsertReplaceRule(_rule('book', 'missing-book')),
      throwsA(isA<DatabaseException>()),
    );
    expect((await appDb.db.query('replace_rules')).single['book_id'], 'a');
    expect((await appDb.db.query('render_cache')).length, 12);
  });

  test('cleanup respects expiry, terminal status, age and session references',
      () async {
    await _seedRenderCache(appDb.db);
    final expirations = {
      'expired': _nowMs - 1,
      'equal': _nowMs,
      'fresh': _nowMs + 1,
    };
    for (final entry in expirations.entries) {
      await appDb.db.insert('explore_cache', {
        'source_id': 'source',
        'section': entry.key,
        'payload_json': '[]',
        'expires_at': entry.value,
      });
    }
    await _seedSession(appDb.db, 'old-empty', _oldMs);
    await _seedSession(appDb.db, 'old-terminal', _oldMs);
    await _seedSession(appDb.db, 'old-active', _oldMs);
    await _seedSession(appDb.db, 'old-fresh-terminal', _oldMs);
    await _seedSession(appDb.db, 'new-empty', _nowMs);
    await _seedSession(appDb.db, 'equal-empty', _cutoffMs);
    const terminal = ['done', 'completed', 'failed', 'cancelled'];
    for (final status in terminal) {
      await _seedQueue(appDb.db, 'old-$status', status, _oldMs,
          sessionId: 'old-terminal');
      await _seedQueue(appDb.db, 'new-$status', status, _nowMs,
          sessionId: 'old-fresh-terminal');
      await _seedQueue(appDb.db, 'equal-$status', status, _cutoffMs);
    }
    for (final status in ['pending', 'running', 'paused', 'unknown']) {
      await _seedQueue(appDb.db, 'old-$status', status, _oldMs,
          sessionId: 'old-active');
    }
    final original = await appDb.db.query('chapter_raw');
    final translations = await appDb.db.query('translations');
    final result = await repo.cleanupCachesAndVacuum(clock: () => _now);
    expect(result.renderCacheDeleted, 12);
    expect(result.exploreCacheDeleted, 1);
    expect(result.downloadQueueDeleted, 4);
    expect(result.queueSessionsDeleted, 2);
    expect(result.vacuumCompleted, isTrue);
    expect(result.vacuumError, isNull);
    expect(await appDb.db.query('render_cache'), isEmpty);
    expect(
      (await appDb.db.query('explore_cache')).map((row) => row['section']),
      unorderedEquals(['equal', 'fresh']),
    );
    expect(
      (await appDb.db.query('download_queue')).map((row) => row['id']),
      unorderedEquals([
        for (final status in terminal) ...['new-$status', 'equal-$status'],
        'old-pending',
        'old-running',
        'old-paused',
        'old-unknown',
      ]),
    );
    expect(
      (await appDb.db.query('queue_sessions')).map((row) => row['id']),
      unorderedEquals([
        'old-active',
        'old-fresh-terminal',
        'new-empty',
        'equal-empty',
      ]),
    );
    expect(await appDb.db.query('chapter_raw'), original);
    expect(await appDb.db.query('translations'), translations);
    expect((await appDb.db.query('books')).length, 3);
    expect((await appDb.db.query('chapters')).length, 6);
  });

  for (final inProcess in [false, true]) {
    test('maintenance blocks before deleting data (in-process: $inProcess)',
        () async {
      await _seedRenderCache(appDb.db);
      if (!inProcess) {
        await _seedQueue(appDb.db, 'fresh', 'running', _nowMs - 119999);
      }
      final db = _MaintenanceDatabase(appDb.db);
      await expectLater(
        BookRepository(db).cleanupCachesAndVacuum(
          clock: () => _now,
          isQueueRunningInProcess: inProcess,
        ),
        throwsA(isA<QueueBusyForMaintenanceException>()),
      );
      expect((await appDb.db.query('render_cache')).length, 12);
      expect(db.vacuumCalls, 0);
      expect(db.checkpointCalls, 0);
    });
  }

  for (final age in [120000, 120001]) {
    test('stale running item at age $age ms allows maintenance and survives',
        () async {
      await _seedQueue(appDb.db, 'stale', 'running', _nowMs - age);
      final result = await repo.cleanupCachesAndVacuum(clock: () => _now);
      expect(result.vacuumCompleted, isTrue);
      expect((await appDb.db.query('download_queue')).single['id'], 'stale');
    });
  }

  test('options preserve render cache and skip checkpoint/VACUUM', () async {
    await _seedRenderCache(appDb.db);
    final db = _MaintenanceDatabase(appDb.db);
    final result = await BookRepository(db).cleanupCachesAndVacuum(
      clock: () => _now,
      clearRenderCache: false,
      runVacuum: false,
    );
    expect(result.renderCacheDeleted, 0);
    expect((await appDb.db.query('render_cache')).length, 12);
    expect(result.vacuumCompleted, isFalse);
    expect(result.vacuumError, isNull);
    expect(db.vacuumCalls, 0);
    expect(db.checkpointCalls, 0);
  });

  test('unsupported checkpoint still runs VACUUM outside transaction', () async {
    final db = _MaintenanceDatabase(appDb.db, failCheckpoint: true);
    final result = await BookRepository(db).cleanupCachesAndVacuum();
    expect(result.vacuumCompleted, isTrue);
    expect(db.vacuumCalls, 1);
    expect(db.checkpointCalls, 2);
  });

  for (final failure in [
    (error: 'SQLITE_FULL', message: 'ổ đĩa đầy'),
    (error: 'database or disk is full', message: 'ổ đĩa đầy'),
    (error: 'SQLITE_BUSY', message: 'DB đang bận'),
    (error: 'database is locked', message: 'DB đang bận'),
  ]) {
    test('VACUUM ${failure.error} returns counts and a sanitized message',
        () async {
      await _seedRenderCache(appDb.db);
      final db = _MaintenanceDatabase(appDb.db, vacuumError: failure.error);
      final result = await BookRepository(db).cleanupCachesAndVacuum();
      expect(result.renderCacheDeleted, 12);
      expect(result.vacuumCompleted, isFalse);
      expect(result.vacuumError, contains(failure.message));
      expect(result.vacuumError, isNot(contains('/private/')));
      expect(db.vacuumCalls, 1);
      expect(db.checkpointCalls, 1);
      expect(await appDb.db.query('render_cache'), isEmpty);
    });
  }

  test('on-disk benchmark: VACUUM actually shrinks the SQLite file', () async {
    final directory = await Directory.systemTemp.createTemp('perf_16_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}${Platform.pathSeparator}cache.db');
    final diskDb = await AppDatabase.openAtPath(file.path, singleInstance: false);
    addTearDown(diskDb.close);
    await _seedBooks(diskDb.db);
    await _seedSession(diskDb.db, 'old', _oldMs);
    const rowCount = 256;
    final payload = List.filled(32768, 'x').join();
    final batch = diskDb.db.batch();
    for (var index = 0; index < rowCount; index++) {
      batch.insert('render_cache', {
        'chapter_id': 'a1',
        'rules_version': index,
        'rendered_text': payload,
      });
      batch.insert('explore_cache', {
        'source_id': 'source',
        'section': 'expired-$index',
        'payload_json': '["$payload"]',
        'expires_at': _nowMs - 1,
      });
      batch.insert('download_queue', {
        'id': 'old-$index',
        'session_id': 'old',
        'chapter_id': 'a1',
        'status': 'done',
        'error': payload,
        'updated_at': _oldMs,
      });
    }
    await batch.commit(noResult: true);
    await diskDb.db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE);');
    final before = await file.length();
    expect(before, greaterThan(16 * 1024 * 1024));
    final stopwatch = Stopwatch()..start();
    final result = await BookRepository(diskDb.db).cleanupCachesAndVacuum(
      clock: () => _now,
      runVacuum: true,
    );
    stopwatch.stop();
    final after = await file.length();
    debugPrint('PERF-16: $rowCount rows/table, DB $before -> $after bytes, '
        '${stopwatch.elapsedMilliseconds} ms');
    expect(result.renderCacheDeleted, rowCount);
    expect(result.exploreCacheDeleted, rowCount);
    expect(result.downloadQueueDeleted, rowCount);
    expect(result.queueSessionsDeleted, 1);
    expect(result.vacuumCompleted, isTrue);
    expect(result.vacuumError, isNull);
    expect(after, lessThan(before ~/ 2));
    expect(await diskDb.db.rawQuery('PRAGMA integrity_check;'), [
      {'integrity_check': 'ok'},
    ]);
    expect(await diskDb.db.rawQuery('PRAGMA foreign_key_check;'), isEmpty);
    expect((await diskDb.db.query('chapter_raw')).single['raw_text'],
        'Văn bản gốc mẫu.');
    expect((await diskDb.db.query('translations')).length, 1);
  });

  for (final scenario in ['success', 'queue', 'full', 'busy']) {
    testWidgets('Settings cleanup shows $scenario SnackBar', (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => _seedRenderCache(appDb.db));
      final maintenanceDb = _MaintenanceDatabase(
        appDb.db,
        vacuumError: scenario == 'full'
            ? 'SQLITE_FULL'
            : (scenario == 'busy' ? 'SQLITE_BUSY' : null),
      );
      final maintenanceRepo = BookRepository(maintenanceDb);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          bookRepositoryProvider.overrideWithValue(maintenanceRepo),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          if (scenario == 'queue')
            queueCoordinatorProvider.overrideWith((ref) => _BusyCoordinator(
                  bookRepo: maintenanceRepo,
                  executor: RealQueueExecutor(
                    bookRepo: maintenanceRepo,
                    sourceRepoManager: ref.read(sourceRepoManagerProvider),
                    sourceService: ref.read(sourceServiceProvider),
                    aiKeyStore: ref.read(secureAiKeyStoreProvider),
                  ),
                )),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ));
      await tester.pump();
      final button = find.text(_cleanupLabel);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await _waitForSnackBar(tester);
      final message = switch (scenario) {
        'queue' => 'Hàng đợi đang chạy',
        'full' => 'ổ đĩa đầy',
        'busy' => 'DB đang bận',
        _ => 'VACUUM thành công',
      };
      expect(find.textContaining(message), findsOneWidget);
      if (scenario != 'queue') {
        expect(
          find.textContaining('render_cache 12, explore_cache 0, '
              'download_queue 0 dòng.'),
          findsOneWidget,
        );
      }
      expect(maintenanceDb.vacuumCalls, scenario == 'queue' ? 0 : 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('cleanup preserves old done items belonging to an unfinished session',
      () async {
    await _seedSession(appDb.db, 'mixed-session', _oldMs);
    await _seedQueue(appDb.db, 'mixed-done', 'done', _oldMs,
        sessionId: 'mixed-session');
    await _seedQueue(appDb.db, 'mixed-paused', 'paused', _oldMs,
        sessionId: 'mixed-session');
    await _seedSession(appDb.db, 'finished-session', _oldMs);
    await _seedQueue(appDb.db, 'finished-done', 'done', _oldMs,
        sessionId: 'finished-session');

    final result = await repo.cleanupCachesAndVacuum(
      clock: () => _now,
      runVacuum: false,
    );
    expect(result.downloadQueueDeleted, 1);
    expect(result.queueSessionsDeleted, 1);
    expect(
      (await appDb.db.query('download_queue')).map((row) => row['id']),
      unorderedEquals(['mixed-done', 'mixed-paused']),
    );
    expect(
      (await appDb.db.query('queue_sessions')).map((row) => row['id']),
      ['mixed-session'],
    );
  });
}
