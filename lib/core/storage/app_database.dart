import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// SQLite Schema v3 theo SPEC.md, REVIEW_AND_NEXT_PLAN.md & PERF_REVIEW.md.
class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static const int schemaVersion = 3;

  static Future<AppDatabase> openDefault({bool singleInstance = true}) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      final factory = databaseFactoryFfi;
      final dir = await factory.getDatabasesPath();
      return openAtPath(
        p.join(dir, 'open_novel_ai.db'),
        singleInstance: singleInstance,
      );
    }
    final dir = await sqflite.getDatabasesPath();
    final db = await sqflite.openDatabase(
      p.join(dir, 'open_novel_ai.db'),
      version: schemaVersion,
      singleInstance: singleInstance,
      onConfigure: (db) => _configureDatabase(db, enableWal: true),
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return AppDatabase._(db);
  }

  static Future<AppDatabase> openInMemory() async {
    sqfliteFfiInit();
    final factory = databaseFactoryFfi;
    final db = await factory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) => _configureDatabase(db, enableWal: false),
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return AppDatabase._(db);
  }

  static Future<AppDatabase> openAtPath(
    String path, {
    bool singleInstance = true,
  }) async {
    sqfliteFfiInit();
    final factory = databaseFactoryFfi;
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        singleInstance: singleInstance,
        onConfigure: (db) => _configureDatabase(
          db,
          enableWal: path != inMemoryDatabasePath,
        ),
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return AppDatabase._(db);
  }

  static Future<void> _configureDatabase(
    Database db, {
    required bool enableWal,
  }) async {
    await db.execute('PRAGMA foreign_keys = ON;');
    await db.rawQuery('PRAGMA busy_timeout = 5000;');
    if (enableWal) {
      try {
        await db.rawQuery('PRAGMA journal_mode = WAL;');
      } catch (_) {
        // Some environments cannot enable WAL; keep the busy timeout in place.
      }
    }
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await _createAppSettingsTable(db);
    }
    if (oldVersion < 3) {
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'download_queue'",
      );
      if (tables.isNotEmpty) {
        await _createDownloadQueueIndexes(db);
      }
    }
  }

  static Future<void> _createDownloadQueueIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_queue_session_status_id '
      'ON download_queue(session_id, status, id);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_queue_chapter_id '
      'ON download_queue(chapter_id);',
    );
  }

  static Future<void> _createAppSettingsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE source_repos (
        id TEXT PRIMARY KEY,
        url TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        trusted INTEGER NOT NULL DEFAULT 0,
        last_sync_at INTEGER
      );
    ''');

    await db.execute('''
      CREATE TABLE sources (
        id TEXT PRIMARY KEY,
        repo_id TEXT REFERENCES source_repos(id) ON DELETE SET NULL,
        name TEXT NOT NULL,
        base_url TEXT NOT NULL,
        mirror_urls_json TEXT NOT NULL DEFAULT '[]',
        lang TEXT NOT NULL DEFAULT 'vi',
        type TEXT NOT NULL DEFAULT 'rule',
        charset TEXT NOT NULL DEFAULT 'auto',
        headers_json TEXT NOT NULL DEFAULT '{}',
        requires_webview_cookie INTEGER NOT NULL DEFAULT 0,
        timeout_ms INTEGER NOT NULL DEFAULT 15000,
        rule_json TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        enabled INTEGER NOT NULL DEFAULT 1,
        health_status TEXT NOT NULL DEFAULT 'unknown'
      );
    ''');

    await db.execute('''
      CREATE TABLE books (
        id TEXT PRIMARY KEY,
        source_id TEXT REFERENCES sources(id) ON DELETE SET NULL,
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
        last_check_at INTEGER,
        UNIQUE(source_id, url)
      );
    ''');
    await db.execute('CREATE INDEX idx_books_history ON books(in_history, last_read_at);');
    await db.execute('CREATE INDEX idx_books_bookmark ON books(in_bookmark, bookmarked_at);');
    await db.execute('CREATE INDEX idx_books_identity ON books(book_identity_key);');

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
    await db.execute('CREATE INDEX idx_chapters_book_idx ON chapters(book_id, idx);');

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
      CREATE TABLE glossary_terms (
        id TEXT PRIMARY KEY,
        book_id TEXT REFERENCES books(id) ON DELETE CASCADE,
        src TEXT NOT NULL,
        vi TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'term',
        locked INTEGER NOT NULL DEFAULT 1,
        hits INTEGER NOT NULL DEFAULT 0
      );
    ''');
    await db.execute('CREATE INDEX idx_glossary_book_src ON glossary_terms(book_id, src);');

    await db.execute('''
      CREATE TABLE replace_rules (
        id TEXT PRIMARY KEY,
        scope TEXT NOT NULL DEFAULT 'book',
        book_id TEXT REFERENCES books(id) ON DELETE CASCADE,
        pattern TEXT NOT NULL,
        replacement TEXT NOT NULL,
        is_regex INTEGER NOT NULL DEFAULT 0,
        whole_word INTEGER NOT NULL DEFAULT 1,
        case_sensitive INTEGER NOT NULL DEFAULT 0,
        priority INTEGER NOT NULL DEFAULT 100,
        is_enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      );
    ''');
    await db.execute('CREATE INDEX idx_replace_scope_book ON replace_rules(scope, book_id, priority);');

    await db.execute('''
      CREATE TABLE render_cache (
        chapter_id TEXT NOT NULL REFERENCES chapters(id) ON DELETE CASCADE,
        rules_version INTEGER NOT NULL,
        rendered_text TEXT NOT NULL,
        PRIMARY KEY(chapter_id, rules_version)
      );
    ''');

    await db.execute('''
      CREATE TABLE reading_progress (
        book_id TEXT PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
        chapter_id TEXT REFERENCES chapters(id) ON DELETE SET NULL,
        scroll_percent REAL NOT NULL DEFAULT 0.0,
        scroll_offset REAL NOT NULL DEFAULT 0.0,
        updated_at INTEGER NOT NULL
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
    await db.execute('CREATE INDEX idx_queue_status ON download_queue(status, id);');
    await _createDownloadQueueIndexes(db);

    await db.execute('''
      CREATE TABLE explore_cache (
        source_id TEXT NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
        section TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        expires_at INTEGER NOT NULL,
        PRIMARY KEY(source_id, section)
      );
    ''');

    await _createAppSettingsTable(db);
  }

  Future<void> close() => db.close();
}
