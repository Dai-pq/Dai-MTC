import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  group('AppDatabase connection configuration (CON-05)', () {
    AppDatabase? appDb;
    Directory? tempDir;

    tearDown(() async {
      await appDb?.close();
      appDb = null;
      final directory = tempDir;
      if (directory != null) await directory.delete(recursive: true);
      tempDir = null;
    });

    test('file database enables foreign keys, busy timeout and WAL', () async {
      final directory = Directory.systemTemp.createTempSync('queue_wal_');
      tempDir = directory;
      final database = await AppDatabase.openAtPath(
        p.join(directory.path, 'app.db'),
      );
      appDb = database;

      final foreignKeys = await database.db.rawQuery('PRAGMA foreign_keys;');
      final busyTimeout = await database.db.rawQuery('PRAGMA busy_timeout;');
      final journalMode = await database.db.rawQuery('PRAGMA journal_mode;');
      expect(foreignKeys.single['foreign_keys'], 1);
      expect(busyTimeout.single['timeout'], greaterThanOrEqualTo(5000));
      expect(journalMode.single['journal_mode'], 'wal');
    });

    test('in-memory database keeps foreign keys and busy timeout', () async {
      final database = await AppDatabase.openInMemory();
      appDb = database;

      final foreignKeys = await database.db.rawQuery('PRAGMA foreign_keys;');
      final busyTimeout = await database.db.rawQuery('PRAGMA busy_timeout;');
      final journalMode = await database.db.rawQuery('PRAGMA journal_mode;');
      expect(foreignKeys.single['foreign_keys'], 1);
      expect(busyTimeout.single['timeout'], greaterThanOrEqualTo(5000));
      expect(journalMode.single['journal_mode'], 'memory');
      await database.db.insert('app_settings', {
        'key': 'configuration_test',
        'value': 'ok',
        'updated_at': 0,
      });
      expect(await database.db.query('app_settings'), hasLength(1));
    });

    test('openAtPath also supports the in-memory path without WAL', () async {
      final database = await AppDatabase.openAtPath(inMemoryDatabasePath);
      appDb = database;

      final journalMode = await database.db.rawQuery('PRAGMA journal_mode;');
      final busyTimeout = await database.db.rawQuery('PRAGMA busy_timeout;');
      expect(journalMode.single['journal_mode'], 'memory');
      expect(busyTimeout.single['timeout'], greaterThanOrEqualTo(5000));
    });
  });

  group('AppDatabase schema v1 (P0-3)', () {
    late AppDatabase appDb;

    setUp(() async {
      appDb = await AppDatabase.openInMemory();
    });

    tearDown(() async {
      await appDb.close();
    });

    test('creates all core tables', () async {
      final rows = await appDb.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
      );
      final names = rows.map((r) => r['name'] as String).toSet();
      expect(
        names,
        containsAll(<String>{
          'source_repos',
          'sources',
          'books',
          'chapters',
          'chapter_raw',
          'translations',
          'glossary_terms',
          'replace_rules',
          'render_cache',
          'reading_progress',
          'queue_sessions',
          'download_queue',
          'explore_cache',
        }),
      );
    });

    test('supports split chapters (1/2) and (2/2) with UNIQUE(book_id, url)', () async {
      await appDb.db.insert('books', {
        'id': 'b1',
        'book_identity_key': 'co_tien_thi_co_danh',
        'match_status': 'matched',
        'title': 'Có Tiên Thì Có Danh',
      });

      await appDb.db.insert('chapters', {
        'id': 'c1',
        'book_id': 'b1',
        'idx': 1,
        'title': 'Chương 1: Linh khí khôi phục (1/2)',
        'url': 'https://example.invalid/b1/ch-1-part-1',
      });
      await appDb.db.insert('chapters', {
        'id': 'c2',
        'book_id': 'b1',
        'idx': 2,
        'title': 'Chương 1: Linh khí khôi phục (2/2)',
        'url': 'https://example.invalid/b1/ch-1-part-2',
      });

      final countRows = await appDb.db.rawQuery(
        'SELECT COUNT(*) AS cnt FROM chapters WHERE book_id = ?',
        ['b1'],
      );
      expect(countRows.first['cnt'], 2);

      // Duplicate (book_id, url) must fail
      await expectLater(
        () => appDb.db.insert('chapters', {
          'id': 'c3',
          'book_id': 'b1',
          'idx': 3,
          'title': 'Duplicate URL',
          'url': 'https://example.invalid/b1/ch-1-part-1',
        }),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('supports pending_match imported books without source_id', () async {
      await appDb.db.insert('books', {
        'id': 'imp_1',
        'book_identity_key': 'toan_chuc_phap_su',
        'match_status': 'pending_match',
        'title': 'Toàn Chức Pháp Sư: Khai Quan Có Thưởng',
        'in_history': 1,
        'last_read_chapter_idx': 372,
      });

      final rows = await appDb.db.query('books', where: 'match_status = ?', whereArgs: ['pending_match']);
      expect(rows.length, 1);
      expect(rows.first['last_read_chapter_idx'], 372);
    });
  });

  group('Theme & AI Presets compliance (P0-6 & Onboarding)', () {
    test('Gemini is default #1 and DeepSeek is #2', () {
      expect(AiProviderPreset.onboardingPresets[0].kind, AiProviderKind.gemini);
      expect(AiProviderPreset.onboardingPresets[1].kind, AiProviderKind.deepseek);
    });

    test('Reader has 8 color palettes and 3 bundled SIL OFL Vietnamese fonts', () {
      expect(ReaderColorTheme.presets.length, 8);
      expect(
        ReaderFonts.openVietnameseFonts,
        const ['Noto Serif', 'Literata', 'Noto Sans'],
      );
      expect(ReaderFonts.openVietnameseFonts, isNot(contains('Avenir Next')));
      expect(ReaderFonts.openVietnameseFonts, isNot(contains('Bookerly')));
    });
  });
}
