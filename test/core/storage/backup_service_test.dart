import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/backup_service.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('Restoring sources preserves local books, cache and repo links', () async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);
    final db = appDb.db;
    await db.insert('source_repos', {
      'id': 'repo_1',
      'url': 'https://example.invalid/index.json',
      'name': 'Local repo',
    });
    for (final sourceId in ['s1', 's2']) {
      await db.insert('sources', {
        'id': sourceId,
        'repo_id': 'repo_1',
        'name': 'Local source',
        'base_url': 'https://example.invalid',
        'rule_json': '{}',
      });
    }
    await BookRepository(db).upsertBook(
      const BookRecord(
        id: 'local_only_book',
        sourceId: 's1',
        bookIdentityKey: 'local|book',
        title: 'Local book',
      ),
    );
    await db.insert('explore_cache', {
      'source_id': 's1',
      'section': 'latest',
      'payload_json': '[{"title":"Cached book"}]',
      'expires_at': 12345,
    });
    final cachedBefore = await db.query('explore_cache');

    final report = await BackupService.importBackup(db, jsonEncode({
      'backup_version': 1,
      'source_repos': [
        {
          'id': 'repo_1',
          'url': 'https://example.invalid/index.json',
          'name': 'Restored repo',
        },
      ],
      'sources': [
        {
          'id': 's1',
          'repo_id': 'repo_1',
          'name': 'Restored source',
          'base_url': 'https://example.invalid',
        },
      ],
    }));

    expect(report.sourcesRestored, 1);
    expect(report.booksRestored, 0);
    expect((await db.query('books')).single['source_id'], 's1');
    expect(await db.query('explore_cache'), cachedBefore);
    final sources = await db.query('sources', orderBy: 'id');
    expect(sources.map((row) => row['repo_id']), everyElement('repo_1'));
    expect(sources.first['name'], 'Restored source');
    expect((await db.query('source_repos')).single['name'], 'Restored repo');
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  for (final backupUrl in [
    'https://example.invalid/book/1',
    'https://EXAMPLE.invalid:443/book/1/#reader',
  ]) {
    test('Restore maps device book IDs and children for $backupUrl', () async {
      final appDb = await AppDatabase.openInMemory();
      addTearDown(appDb.close);
      final db = appDb.db;
      final repo = BookRepository(db);
      await db.insert('sources', {
        'id': 's1',
        'name': 'Source',
        'base_url': 'https://example.invalid',
        'rule_json': '{}',
      });
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_device_a',
          sourceId: 's1',
          url: 'https://example.invalid/book/1',
          bookIdentityKey: 'same|book',
          title: 'Local title',
        ),
      );
      await repo.upsertChapters('bk_device_a', const [
        ChapterRecord(
          id: 'local_chapter',
          bookId: 'bk_device_a',
          idx: 1,
          title: 'Local chapter',
          url: 'https://example.invalid/book/1/chapter/1',
        ),
      ]);

      final report = await BackupService.importBackup(db, jsonEncode({
        'backup_version': 1,
        'books': [
          {
            'id': 'bk_device_b',
            'source_id': 's1',
            'url': backupUrl,
            'title': 'Restored title',
          },
        ],
        'reading_progress': [
          {'book_id': 'bk_device_b', 'scroll_percent': 0.75},
        ],
        'glossary_terms': [
          {'id': 'g_b', 'book_id': 'bk_device_b', 'src': '山', 'vi': 'núi'},
        ],
        'replace_rules': [
          {
            'id': 'r_b',
            'book_id': 'bk_device_b',
            'pattern': 'chữ lỗi',
            'replacement': 'chữ đúng',
          },
        ],
      }));

      expect(report.booksRestored, 1);
      expect(report.progressRestored, 1);
      expect(report.glossaryRestored, 1);
      expect(report.replaceRulesRestored, 1);
      final books = await db.query('books');
      expect(books, hasLength(1));
      expect(books.single['id'], 'bk_device_a');
      expect(books.single['title'], 'Restored title');
      expect((await db.query('chapters')).single['id'], 'local_chapter');
      for (final table in ['reading_progress', 'glossary_terms', 'replace_rules']) {
        expect((await db.query(table)).single['book_id'], 'bk_device_a');
      }
      expect((await repo.getReadingProgress('bk_device_a'))?.scrollPercent, 0.75);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    });
  }

  test('Restore maps repo URLs and clears missing repo/source references', () async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);
    final db = appDb.db;
    await db.insert('source_repos', {
      'id': 'repo_device_a',
      'url': 'https://example.invalid/index.json',
      'name': 'Local repo',
    });

    final report = await BackupService.importBackup(db, jsonEncode({
      'backup_version': 1,
      'source_repos': [
        {
          'id': 'repo_device_b',
          'url': 'https://example.invalid/index.json',
          'name': 'Restored repo',
        },
      ],
      'sources': [
        {
          'id': 's1',
          'repo_id': 'repo_device_b',
          'name': 'Mapped source',
          'base_url': 'https://example.invalid',
        },
        {
          'id': 's2',
          'repo_id': 'missing_repo',
          'name': 'Source without repo',
          'base_url': 'https://example.invalid',
        },
      ],
      'books': [
        {'id': 'b1', 'source_id': 'missing_source', 'title': 'Book without source'},
      ],
    }));

    expect(report.sourcesRestored, 2);
    expect(report.booksRestored, 1);
    expect((await db.query('source_repos')).single['id'], 'repo_device_a');
    expect((await db.query('source_repos')).single['name'], 'Restored repo');
    final sources = await db.query('sources', orderBy: 'id');
    expect(sources.first['repo_id'], 'repo_device_a');
    expect(sources.last['repo_id'], isNull);
    expect((await db.query('books')).single['source_id'], isNull);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });

  test('BackupService exports full data stripping Cookie/Authorization and restores cleanly into fresh DB',
      () async {
    final db1 = await AppDatabase.openInMemory();
    addTearDown(db1.close);
    final repo1 = BookRepository(db1.db);
    final srcMgr1 = SourceRepoManager(db: db1.db);

    await srcMgr1.importFromJsonString('''
    {
      "id": "src_bk_1",
      "name": "Backup Source",
      "base_url": "https://backup.invalid",
      "headers": {
        "Referer": "https://backup.invalid/",
        "Cookie": "cf_clearance=MUST_NOT_EXPORT",
        "Authorization": "Bearer AIzaSecretToken"
      }
    }
    ''');

    await repo1.upsertBook(
      const BookRecord(
        id: 'bk_1',
        sourceId: 'src_bk_1',
        url: 'https://backup.invalid/book/1',
        bookIdentityKey: 'backup|author',
        title: 'Truyện Sao Lưu',
        author: 'Tác Giả',
        inHistory: true,
        inBookmark: true,
        lastReadChapterIdx: 42,
        totalChapters: 200,
      ),
    );
    await repo1.upsertGlossaryTermRecord(
      const GlossaryTermRecord(
        id: 'gl_bk_1',
        bookId: 'bk_1',
        src: '林风',
        vi: 'Lâm Phong',
        type: 'name',
        locked: true,
        hits: 3,
      ),
    );
    await db1.db.insert('replace_rules', {
      'id': 'rr_bk_1',
      'scope': 'book',
      'book_id': 'bk_1',
      'pattern': 'lỗi cũ',
      'replacement': 'chữ mới',
      'is_regex': 0,
      'whole_word': 1,
      'case_sensitive': 0,
      'priority': 10,
      'is_enabled': 1,
      'created_at': 1,
    });
    await repo1.setSetting('reader.font_family', 'Literata');

    final exported = await BackupService.exportBackup(db1.db);
    expect(exported.sourcesCount, 1);
    expect(exported.booksCount, 1);
    expect(exported.glossaryCount, 1);
    expect(exported.replaceRulesCount, 1);
    // Tuyệt đối không lộ cookie hoặc token nhạy cảm trong tệp JSON sao lưu!
    expect(exported.jsonText, isNot(contains('MUST_NOT_EXPORT')));
    expect(exported.jsonText, isNot(contains('AIzaSecretToken')));
    expect(exported.jsonText, isNot(contains('Authorization')));
    expect(exported.jsonText, contains('Referer'));

    // Khôi phục sang 1 DB mới hoàn toàn trống.
    final db2 = await AppDatabase.openInMemory();
    addTearDown(db2.close);
    final report = await BackupService.importBackup(db2.db, exported.jsonText);
    expect(report.sourcesRestored, 1);
    expect(report.booksRestored, 1);
    expect(report.glossaryRestored, 1);
    expect(report.replaceRulesRestored, 1);
    expect(report.settingsRestored, 1);

    final repo2 = BookRepository(db2.db);
    final restoredBook = await repo2.getBook('bk_1');
    expect(restoredBook?.title, 'Truyện Sao Lưu');
    expect(restoredBook?.lastReadChapterIdx, 42);
    expect(restoredBook?.inBookmark, isTrue);
    expect((await repo2.listGlossaryTerms('bk_1')).single.vi, 'Lâm Phong');
    expect((await repo2.listReplaceRules(bookId: 'bk_1')).single.replacement, 'chữ mới');
    expect(await repo2.getSetting('reader.font_family'), 'Literata');
  });

  test('BackupService flushes WAL checkpoint and round-trips real on-disk SQLite files cleanly', () async {
    final tempDir = await Directory.systemTemp.createTemp('wal_backup_test_');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final srcDbPath = p.join(tempDir.path, 'src.db');
    final dstDbPath = p.join(tempDir.path, 'dst.db');

    final db1 = await AppDatabase.openAtPath(srcDbPath, singleInstance: false);
    addTearDown(db1.close);
    await db1.db.rawQuery('PRAGMA journal_mode = WAL;');

    final repo1 = BookRepository(db1.db);
    await repo1.upsertBook(
      const BookRecord(
        id: 'bk_wal',
        bookIdentityKey: 'wal|book',
        title: 'Truyện WAL Test',
        author: 'Tác Giả WAL',
        inBookmark: true,
        lastReadChapterIdx: 77,
      ),
    );
    await repo1.upsertGlossaryTermRecord(
      const GlossaryTermRecord(
        id: 'gl_wal',
        bookId: 'bk_wal',
        src: '陆清羽',
        vi: 'Lục Thanh Vũ',
        type: 'char_f',
        locked: true,
      ),
    );

    final exported = await BackupService.exportBackup(db1.db);
    expect(exported.booksCount, 1);
    expect(exported.glossaryCount, 1);

    final db2 = await AppDatabase.openAtPath(dstDbPath, singleInstance: false);
    addTearDown(db2.close);
    final restored = await BackupService.importBackup(db2.db, exported.jsonText);
    expect(restored.booksRestored, 1);
    expect(restored.glossaryRestored, 1);

    final repo2 = BookRepository(db2.db);
    final bk = await repo2.getBook('bk_wal');
    expect(bk?.title, 'Truyện WAL Test');
    expect(bk?.lastReadChapterIdx, 77);
    final gl = await repo2.listGlossaryTermRecords(bookId: 'bk_wal');
    expect(gl.single.type, 'char_f');
  });
}
