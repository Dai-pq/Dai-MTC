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
  });
}
