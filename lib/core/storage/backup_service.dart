import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class BackupExportSummary {
  const BackupExportSummary({
    required this.jsonText,
    required this.sourcesCount,
    required this.booksCount,
    required this.glossaryCount,
    required this.replaceRulesCount,
  });

  final String jsonText;
  final int sourcesCount;
  final int booksCount;
  final int glossaryCount;
  final int replaceRulesCount;
}

class BackupRestoreReport {
  const BackupRestoreReport({
    required this.sourcesRestored,
    required this.booksRestored,
    required this.progressRestored,
    required this.glossaryRestored,
    required this.replaceRulesRestored,
    required this.settingsRestored,
  });

  final int sourcesRestored;
  final int booksRestored;
  final int progressRestored;
  final int glossaryRestored;
  final int replaceRulesRestored;
  final int settingsRestored;
}

/// Sao lưu & Khôi phục dữ liệu cục bộ (JSON) an toàn (GĐ 14.4):
/// - Tuyệt đối KHÔNG xuất API Key (`flutter_secure_storage`) và Cookie/Authorization header.
/// - Giữ nguyên toàn bộ Tủ Truyện, tiến độ đọc, Glossary, Replace Rules, Kho nguồn & Cài đặt trình đọc.
class BackupService {
  static const int currentBackupVersion = 1;

  static final RegExp _sensitiveHeaderKey = RegExp(
    r'(cookie|authorization|token|api.?key|secret)',
    caseSensitive: false,
  );

  static final RegExp _sensitiveSettingKey = RegExp(
    r'(api.?key|secret|password|token|cookie)',
    caseSensitive: false,
  );

  /// Lọc bỏ mọi header nhạy cảm (`Cookie`, `Authorization`, ...) khỏi `headers_json`.
  static String sanitizeHeadersJson(String rawHeadersJson) {
    try {
      final decoded = jsonDecode(rawHeadersJson);
      if (decoded is Map<String, dynamic>) {
        final safe = <String, dynamic>{};
        for (final entry in decoded.entries) {
          if (!_sensitiveHeaderKey.hasMatch(entry.key)) {
            safe[entry.key] = entry.value;
          }
        }
        return jsonEncode(safe);
      }
    } catch (_) {}
    return '{}';
  }

  /// Đẩy toàn bộ dữ liệu đang nằm trong tệp WAL (nếu SQLite chạy chế độ WAL) về tệp chính
  /// trước khi sao lưu hoặc kiểm tra toàn vẹn tệp DB.
  static Future<void> checkpointWal(Database db) async {
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE);');
    } catch (_) {
      // Bỏ qua an toàn trên in-memory DB hoặc nền tảng không bật WAL.
    }
  }

  static Future<BackupExportSummary> exportBackup(Database db) async {
    await checkpointWal(db);
    final repos = await db.query('source_repos');
    final rawSources = await db.query('sources');
    final sanitizedSources = rawSources.map((row) {
      final copy = Map<String, Object?>.from(row);
      copy['headers_json'] = sanitizeHeadersJson(
        (row['headers_json'] as String?) ?? '{}',
      );
      return copy;
    }).toList();

    final books = await db.query('books');
    final progress = await db.query('reading_progress');
    final glossary = await db.query('glossary_terms');
    final replaceRules = await db.query('replace_rules');
    final rawSettings = await db.query('app_settings');
    final safeSettings = rawSettings
        .where((r) => !_sensitiveSettingKey.hasMatch((r['key'] as String?) ?? ''))
        .toList();

    final payload = <String, Object?>{
      'app': 'OpenNovelAI',
      'backup_version': currentBackupVersion,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'contains_secrets': false,
      'source_repos': repos,
      'sources': sanitizedSources,
      'books': books,
      'reading_progress': progress,
      'glossary_terms': glossary,
      'replace_rules': replaceRules,
      'app_settings': safeSettings,
    };

    const encoder = JsonEncoder.withIndent('  ');
    return BackupExportSummary(
      jsonText: encoder.convert(payload),
      sourcesCount: sanitizedSources.length,
      booksCount: books.length,
      glossaryCount: glossary.length,
      replaceRulesCount: replaceRules.length,
    );
  }

  static Future<BackupRestoreReport> importBackup(
    Database db,
    String rawJson,
  ) async {
    final dynamic decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Tệp sao lưu phải là đối tượng JSON hợp lệ.');
    }
    final version = (decoded['backup_version'] as num?)?.toInt();
    if (version == null || version < 1 || version > currentBackupVersion) {
      throw const FormatException(
        'Phiên bản tệp sao lưu không hợp lệ hoặc chưa được hỗ trợ.',
      );
    }

    final repos = _listOfMaps(decoded['source_repos']);
    final sources = _listOfMaps(decoded['sources']);
    final books = _listOfMaps(decoded['books']);
    final progress = _listOfMaps(decoded['reading_progress']);
    final glossary = _listOfMaps(decoded['glossary_terms']);
    final replaceRules = _listOfMaps(decoded['replace_rules']);
    final settings = _listOfMaps(decoded['app_settings']);

    var sourcesRestored = 0;
    var booksRestored = 0;
    var progressRestored = 0;
    var glossaryRestored = 0;
    var replaceRulesRestored = 0;
    var settingsRestored = 0;

    await db.transaction((txn) async {
      for (final r in repos) {
        if (r['id'] == null || r['url'] == null || r['name'] == null) continue;
        await txn.insert(
          'source_repos',
          {
            'id': r['id'].toString(),
            'url': r['url'].toString(),
            'name': r['name'].toString(),
            'trusted': (r['trusted'] as num?)?.toInt() ?? 0,
            'last_sync_at': (r['last_sync_at'] as num?)?.toInt(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      for (final s in sources) {
        if (s['id'] == null || s['name'] == null || s['base_url'] == null) {
          continue;
        }
        final safeHeaders = sanitizeHeadersJson(
          (s['headers_json'] as String?) ?? '{}',
        );
        await txn.insert(
          'sources',
          {
            'id': s['id'].toString(),
            'repo_id': s['repo_id']?.toString(),
            'name': s['name'].toString(),
            'base_url': s['base_url'].toString(),
            'mirror_urls_json': (s['mirror_urls_json'] as String?) ?? '[]',
            'lang': (s['lang'] as String?) ?? 'vi',
            'type': (s['type'] as String?) ?? 'rule',
            'charset': (s['charset'] as String?) ?? 'auto',
            'headers_json': safeHeaders,
            'requires_webview_cookie':
                (s['requires_webview_cookie'] as num?)?.toInt() ?? 0,
            'timeout_ms': (s['timeout_ms'] as num?)?.toInt() ?? 15000,
            'rule_json': (s['rule_json'] as String?) ?? '{}',
            'version': (s['version'] as num?)?.toInt() ?? 1,
            'enabled': (s['enabled'] as num?)?.toInt() ?? 1,
            'health_status': (s['health_status'] as String?) ?? 'unknown',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        sourcesRestored++;
      }

      for (final b in books) {
        final id = b['id']?.toString();
        final title = b['title']?.toString();
        if (id == null || id.isEmpty || title == null || title.isEmpty) {
          continue;
        }
        final values = <String, Object?>{
          'id': id,
          'source_id': b['source_id']?.toString(),
          'url': b['url']?.toString(),
          'book_identity_key':
              (b['book_identity_key'] as String?) ?? title.toLowerCase(),
          'match_status': (b['match_status'] as String?) ?? 'matched',
          'title': title,
          'author': (b['author'] as String?) ?? '',
          'cover_url': b['cover_url']?.toString(),
          'cover_local_path': b['cover_local_path']?.toString(),
          'intro': (b['intro'] as String?) ?? '',
          'genre': (b['genre'] as String?) ?? '',
          'tags_json': (b['tags_json'] as String?) ?? '[]',
          'status': (b['status'] as String?) ?? 'ongoing',
          'rating': ((b['rating'] as num?) ?? 0.0).toDouble(),
          'total_chapters': (b['total_chapters'] as num?)?.toInt() ?? 0,
          'latest_chapter_title': b['latest_chapter_title']?.toString(),
          'in_history': (b['in_history'] as num?)?.toInt() ?? 0,
          'in_bookmark': (b['in_bookmark'] as num?)?.toInt() ?? 0,
          'notify_enabled': (b['notify_enabled'] as num?)?.toInt() ?? 0,
          'last_read_chapter_idx':
              (b['last_read_chapter_idx'] as num?)?.toInt() ?? 0,
          'last_read_at': (b['last_read_at'] as num?)?.toInt(),
          'bookmarked_at': (b['bookmarked_at'] as num?)?.toInt(),
          'last_check_at': (b['last_check_at'] as num?)?.toInt(),
        };
        // UPDATE trước rồi mới INSERT để không kích hoạt ON DELETE CASCADE trên chapters.
        final updated = await txn.update(
          'books',
          values,
          where: 'id = ?',
          whereArgs: [id],
        );
        if (updated == 0) {
          await txn.insert(
            'books',
            values,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        booksRestored++;
      }

      for (final p in progress) {
        final bookId = p['book_id']?.toString();
        if (bookId == null || bookId.isEmpty) continue;
        await txn.insert(
          'reading_progress',
          {
            'book_id': bookId,
            'chapter_id': null, // chapter_id có thể chưa tải về trên máy mới
            'scroll_percent': ((p['scroll_percent'] as num?) ?? 0.0).toDouble(),
            'scroll_offset': ((p['scroll_offset'] as num?) ?? 0.0).toDouble(),
            'updated_at': (p['updated_at'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        progressRestored++;
      }

      for (final g in glossary) {
        final id = g['id']?.toString();
        final src = g['src']?.toString();
        final vi = g['vi']?.toString();
        if (id == null || src == null || vi == null) continue;
        await txn.insert(
          'glossary_terms',
          {
            'id': id,
            'book_id': g['book_id']?.toString(),
            'src': src,
            'vi': vi,
            'type': (g['type'] as String?) ?? 'term',
            'locked': (g['locked'] as num?)?.toInt() ?? 1,
            'hits': (g['hits'] as num?)?.toInt() ?? 0,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        glossaryRestored++;
      }

      for (final rr in replaceRules) {
        final id = rr['id']?.toString();
        final pattern = rr['pattern']?.toString();
        if (id == null || pattern == null) continue;
        await txn.insert(
          'replace_rules',
          {
            'id': id,
            'scope': (rr['scope'] as String?) ?? 'book',
            'book_id': rr['book_id']?.toString(),
            'pattern': pattern,
            'replacement': (rr['replacement'] as String?) ?? '',
            'is_regex': (rr['is_regex'] as num?)?.toInt() ?? 0,
            'whole_word': (rr['whole_word'] as num?)?.toInt() ?? 1,
            'case_sensitive': (rr['case_sensitive'] as num?)?.toInt() ?? 0,
            'priority': (rr['priority'] as num?)?.toInt() ?? 100,
            'is_enabled': (rr['is_enabled'] as num?)?.toInt() ?? 1,
            'created_at': (rr['created_at'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        replaceRulesRestored++;
      }

      for (final st in settings) {
        final key = st['key']?.toString();
        final val = st['value']?.toString();
        if (key == null || val == null || _sensitiveSettingKey.hasMatch(key)) {
          continue;
        }
        await txn.insert(
          'app_settings',
          {
            'key': key,
            'value': val,
            'updated_at': (st['updated_at'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        settingsRestored++;
      }
    });

    return BackupRestoreReport(
      sourcesRestored: sourcesRestored,
      booksRestored: booksRestored,
      progressRestored: progressRestored,
      glossaryRestored: glossaryRestored,
      replaceRulesRestored: replaceRulesRestored,
      settingsRestored: settingsRestored,
    );
  }

  static List<Map<String, dynamic>> _listOfMaps(Object? raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }
}
