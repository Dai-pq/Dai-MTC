import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('SQLite Migration v1 -> v2 & Persisted ReaderSettings', () {
    test('upgrades existing v1 database to v2 without losing books data', () async {
      final tempDir = await Directory.systemTemp.createTemp('opennovel_mig_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });
      final dbPath = p.join(tempDir.path, 'legacy_v1.db');

      // Tạo DB giả lập schema v1 với 1 bộ truyện sẵn có (chưa có bảng app_settings).
      final v1Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY,
                source_id TEXT,
                url TEXT,
                book_identity_key TEXT NOT NULL,
                match_status TEXT NOT NULL DEFAULT 'matched',
                title TEXT NOT NULL,
                author TEXT NOT NULL DEFAULT '',
                cover_url TEXT,
                cover_local_path TEXT,
                intro TEXT NOT NULL DEFAULT '',
                genre TEXT NOT NULL DEFAULT '',
                tags_json TEXT NOT NULL DEFAULT '[]',
                status TEXT NOT NULL DEFAULT 'ongoing',
                rating REAL NOT NULL DEFAULT 0.0,
                total_chapters INTEGER NOT NULL DEFAULT 0,
                latest_chapter_title TEXT,
                in_history INTEGER NOT NULL DEFAULT 0,
                in_bookmark INTEGER NOT NULL DEFAULT 0,
                notify_enabled INTEGER NOT NULL DEFAULT 0,
                last_read_chapter_idx INTEGER NOT NULL DEFAULT 0,
                last_read_at INTEGER,
                bookmarked_at INTEGER,
                last_check_at INTEGER
              );
            ''');
            await db.insert('books', {
              'id': 'bk_legacy',
              'book_identity_key': 'truyen_cu',
              'title': 'Truyện Đã Lưu Từ v1',
              'last_read_chapter_idx': 55,
            });
          },
        ),
      );
      await v1Db.close();

      // Mở lại bằng AppDatabase (schemaVersion = 2) -> phải chạy onUpgrade.
      final upgraded = await AppDatabase.openAtPath(dbPath);
      addTearDown(upgraded.close);
      final repo = BookRepository(upgraded.db);

      final existingBook = await repo.getBook('bk_legacy');
      expect(existingBook?.title, 'Truyện Đã Lưu Từ v1');
      expect(existingBook?.lastReadChapterIdx, 55);

      await repo.setSetting('reader.font_size', '22.0');
      expect(await repo.getSetting('reader.font_size'), '22.0');
    });

    test('blocks saving sensitive keys into SQLite app_settings', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);

      await expectLater(
        () => repo.setSetting('gemini_api_key', 'AIza-secret'),
        throwsArgumentError,
      );
      await expectLater(
        () => repo.setSetting('auth_token', 'tok_123'),
        throwsArgumentError,
      );
    });

    test('persists and restores ReaderSettings via app_settings', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);

      final n1 = ReaderSettingsNotifier(repo);
      n1.setFontSize(24.0);
      n1.setColorTheme(2);
      n1.setFontFamily('Literata');
      n1.setFontFamily('UnbundledFontName');
      n1.setPagedMode(true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final n2 = ReaderSettingsNotifier(repo);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(n2.state.fontSize, 24.0);
      expect(n2.state.colorThemeId, 2);
      expect(n2.state.fontFamily, 'Literata');
      expect(n2.state.isPagedMode, isTrue);
    });

    test('closing background singleInstance:false handle does not close primary DB handle', () async {
      final tmpDir = await Directory.systemTemp.createTemp('opennovel_bg_');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });
      final dbPath = p.join(tmpDir.path, 'shared.db');

      final mainDb = await AppDatabase.openAtPath(dbPath);
      addTearDown(mainDb.close);
      final bgDb = await AppDatabase.openAtPath(dbPath, singleInstance: false);
      await bgDb.close();

      // Main DB phải vẫn sống và đọc/ghi bình thường sau khi background worker đóng kết nối.
      final repo = BookRepository(mainDb.db);
      await repo.setSetting('checker.auto_enabled', '1');
      expect(await repo.getSetting('checker.auto_enabled'), '1');
    });

    test('upsertBookPreservingState retains history, bookmark, notify, chapter count & reading progress', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);

      await repo.upsertBook(
        const BookRecord(
          id: 'bk_keep',
          bookIdentityKey: 'keep|author',
          title: 'Truyện Đang Đọc',
          author: 'Tác Giả A',
          totalChapters: 450,
          inHistory: true,
          inBookmark: true,
          notifyEnabled: true,
          lastReadChapterIdx: 88,
        ),
      );

      // Mô phỏng mở lại cùng truyện đó từ màn Khám Phá (metadata rút gọn, totalChapters=0)
      await repo.upsertBookPreservingState(
        const BookRecord(
          id: 'bk_keep',
          bookIdentityKey: 'keep|author',
          title: 'Truyện Đang Đọc',
          author: 'Tác Giả A',
          coverUrl: 'https://img.invalid/cover.jpg',
          totalChapters: 0,
        ),
      );

      final after = await repo.getBook('bk_keep');
      expect(after?.inHistory, isTrue);
      expect(after?.inBookmark, isTrue);
      expect(after?.notifyEnabled, isTrue);
      expect(after?.lastReadChapterIdx, 88);
      expect(after?.totalChapters, 450);
      expect(after?.coverUrl, 'https://img.invalid/cover.jpg');
    });

    test('upgrades existing v2 database to v3 without data loss and creates download_queue indexes (PERF-08)', () async {
      final tempDir = await Directory.systemTemp.createTemp('opennovel_mig_v3_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });
      final dbPath = p.join(tempDir.path, 'legacy_v2.db');

      final v2Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE books (
                id TEXT PRIMARY KEY,
                source_id TEXT,
                url TEXT,
                book_identity_key TEXT NOT NULL,
                match_status TEXT NOT NULL DEFAULT 'matched',
                title TEXT NOT NULL,
                author TEXT NOT NULL DEFAULT '',
                cover_url TEXT,
                cover_local_path TEXT,
                intro TEXT NOT NULL DEFAULT '',
                genre TEXT NOT NULL DEFAULT '',
                tags_json TEXT NOT NULL DEFAULT '[]',
                status TEXT NOT NULL DEFAULT 'ongoing',
                rating REAL NOT NULL DEFAULT 0.0,
                total_chapters INTEGER NOT NULL DEFAULT 0,
                latest_chapter_title TEXT,
                in_history INTEGER NOT NULL DEFAULT 0,
                in_bookmark INTEGER NOT NULL DEFAULT 0,
                notify_enabled INTEGER NOT NULL DEFAULT 0,
                last_read_chapter_idx INTEGER NOT NULL DEFAULT 0,
                last_read_at INTEGER,
                bookmarked_at INTEGER,
                last_check_at INTEGER
              );
            ''');
            await db.execute('''
              CREATE TABLE chapters (
                id TEXT PRIMARY KEY,
                book_id TEXT NOT NULL REFERENCES books(id) ON DELETE CASCADE,
                idx INTEGER NOT NULL,
                title TEXT NOT NULL,
                url TEXT NOT NULL,
                published_at TEXT,
                raw_hash TEXT,
                content_status TEXT NOT NULL DEFAULT 'empty',
                UNIQUE(book_id, url)
              );
            ''');
            await db.execute('''
              CREATE TABLE chapter_raw (
                chapter_id TEXT PRIMARY KEY REFERENCES chapters(id) ON DELETE CASCADE,
                raw_text TEXT NOT NULL,
                fetched_at INTEGER NOT NULL
              );
            ''');
            await db.execute('''
              CREATE TABLE translations (
                chapter_id TEXT PRIMARY KEY REFERENCES chapters(id) ON DELETE CASCADE,
                translated_title TEXT NOT NULL,
                paragraphs_json TEXT NOT NULL,
                summary TEXT NOT NULL DEFAULT '',
                model TEXT NOT NULL,
                prompt_ver INTEGER NOT NULL DEFAULT 1,
                glossary_ver INTEGER NOT NULL DEFAULT 1,
                tokens_in INTEGER NOT NULL DEFAULT 0,
                tokens_out INTEGER NOT NULL DEFAULT 0,
                created_at INTEGER NOT NULL
              );
            ''');
            await db.execute('''
              CREATE TABLE queue_sessions (
                id TEXT PRIMARY KEY,
                max_chapters INTEGER NOT NULL DEFAULT 100,
                max_tokens INTEGER NOT NULL DEFAULT 500000,
                used_tokens INTEGER NOT NULL DEFAULT 0,
                wifi_only INTEGER NOT NULL DEFAULT 1,
                charging_only INTEGER NOT NULL DEFAULT 0,
                started_at INTEGER NOT NULL
              );
            ''');
            await db.execute('''
              CREATE TABLE download_queue (
                id TEXT PRIMARY KEY,
                session_id TEXT REFERENCES queue_sessions(id) ON DELETE SET NULL,
                chapter_id TEXT NOT NULL REFERENCES chapters(id) ON DELETE CASCADE,
                action TEXT NOT NULL DEFAULT 'fetch',
                status TEXT NOT NULL DEFAULT 'pending',
                attempts INTEGER NOT NULL DEFAULT 0,
                error TEXT,
                updated_at INTEGER NOT NULL
              );
            ''');
            await db.execute(
              'CREATE INDEX idx_queue_status ON download_queue(status, id);',
            );
            await db.execute('''
              CREATE TABLE app_settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at INTEGER NOT NULL
              );
            ''');

            await db.insert('books', {
              'id': 'bk_v2',
              'book_identity_key': 'v2|book',
              'title': 'Truyện Từ v2',
              'total_chapters': 3,
              'last_read_chapter_idx': 2,
            });
            for (var i = 1; i <= 3; i++) {
              await db.insert('chapters', {
                'id': 'ch_v2_$i',
                'book_id': 'bk_v2',
                'idx': i,
                'title': 'Chương $i',
                'url': 'https://example.invalid/v2/$i',
                'content_status': i == 1 ? 'translated' : (i == 2 ? 'raw' : 'empty'),
              });
            }
            await db.insert('chapter_raw', {
              'chapter_id': 'ch_v2_1',
              'raw_text': '原文1',
              'fetched_at': 100,
            });
            await db.insert('translations', {
              'chapter_id': 'ch_v2_1',
              'translated_title': 'Chương 1 Dịch',
              'paragraphs_json': '["Đoạn dịch 1"]',
              'summary': '',
              'model': 'mock',
              'created_at': 101,
            });
            await db.insert('chapter_raw', {
              'chapter_id': 'ch_v2_2',
              'raw_text': 'Nội dung raw 2',
              'fetched_at': 102,
            });
            await db.insert('queue_sessions', {
              'id': 'qs_v2_1',
              'started_at': 200,
            });
            await db.insert('queue_sessions', {
              'id': 'qs_v2_2',
              'started_at': 300,
            });
            await db.insert('download_queue', {
              'id': 'dq_1',
              'session_id': 'qs_v2_1',
              'chapter_id': 'ch_v2_1',
              'status': 'done',
              'updated_at': 201,
            });
            await db.insert('download_queue', {
              'id': 'dq_2',
              'session_id': 'qs_v2_1',
              'chapter_id': 'ch_v2_2',
              'status': 'pending',
              'updated_at': 202,
            });
            await db.insert('download_queue', {
              'id': 'dq_3',
              'session_id': 'qs_v2_2',
              'chapter_id': 'ch_v2_3',
              'status': 'failed',
              'updated_at': 301,
            });
          },
        ),
      );
      await v2Db.close();

      // Mở lại bằng AppDatabase v3 -> phải giữ đủ dữ liệu và tạo đủ 2 index mới.
      final upgraded = await AppDatabase.openAtPath(dbPath);
      addTearDown(upgraded.close);
      final repo = BookRepository(upgraded.db);

      final indexRows =
          await upgraded.db.rawQuery("PRAGMA index_list('download_queue')");
      final indexNames =
          indexRows.map((row) => row['name'] as String).toSet();
      expect(indexNames, contains('idx_queue_session_status_id'));
      expect(indexNames, contains('idx_queue_chapter_id'));

      final book = await repo.getBook('bk_v2');
      expect(book?.title, 'Truyện Từ v2');
      expect(book?.lastReadChapterIdx, 2);

      final overviews = await repo.listQueueSessionOverviews();
      expect(overviews.map((o) => o.id), ['qs_v2_2', 'qs_v2_1']);
      expect(overviews.first.failedCount, 1);
      expect(overviews.first.doneCount, 0);
      expect(overviews.last.doneCount, 1);
      expect(overviews.last.pendingCount, 1);

      final contents = await repo.listChaptersWithContent('bk_v2');
      expect(contents.map((c) => c.chapter.id), ['ch_v2_1', 'ch_v2_2']);
      expect(contents.first.displayTitle, 'Chương 1 Dịch');
      expect(contents.first.displayText, 'Đoạn dịch 1');
      expect(contents.last.displayText, 'Nội dung raw 2');
    });
  });
}
