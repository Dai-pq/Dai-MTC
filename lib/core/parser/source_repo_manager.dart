import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../source/legado_source_importer.dart';
import '../source/source_rule.dart';

class SourceRepoRecord {
  const SourceRepoRecord({
    required this.id,
    required this.url,
    required this.name,
    this.trusted = false,
    this.lastSyncAt,
  });

  final String id;
  final String url;
  final String name;
  final bool trusted;
  final int? lastSyncAt;

  factory SourceRepoRecord.fromRow(Map<String, Object?> row) {
    return SourceRepoRecord(
      id: row['id'] as String,
      url: row['url'] as String,
      name: row['name'] as String,
      trusted: (row['trusted'] as int? ?? 0) == 1,
      lastSyncAt: row['last_sync_at'] as int?,
    );
  }
}

class SourcePluginRecord {
  const SourcePluginRecord({
    required this.id,
    this.repoId,
    required this.name,
    required this.baseUrl,
    this.mirrorUrls = const [],
    this.lang = 'vi',
    this.type = 'rule',
    this.charset = 'auto',
    this.headers = const {},
    this.requiresWebviewCookie = false,
    this.timeoutMs = 15000,
    this.ruleJson = '{}',
    this.version = 1,
    this.enabled = true,
    this.healthStatus = 'unknown',
  });

  final String id;
  final String? repoId;
  final String name;
  final String baseUrl;
  final List<String> mirrorUrls;
  final String lang;
  final String type;
  final String charset;
  final Map<String, String> headers;
  final bool requiresWebviewCookie;
  final int timeoutMs;
  final String ruleJson;
  final int version;
  final bool enabled;
  final String healthStatus;

  factory SourcePluginRecord.fromRow(Map<String, Object?> row) {
    final mirrorsRaw = (row['mirror_urls_json'] as String?) ?? '[]';
    final headersRaw = (row['headers_json'] as String?) ?? '{}';
    final mirrors = (jsonDecode(mirrorsRaw) as List<dynamic>)
        .map((e) => e.toString())
        .toList();
    final headersMap = (jsonDecode(headersRaw) as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, v.toString()),
    );
    return SourcePluginRecord(
      id: row['id'] as String,
      repoId: row['repo_id'] as String?,
      name: row['name'] as String,
      baseUrl: row['base_url'] as String,
      mirrorUrls: mirrors,
      lang: (row['lang'] as String?) ?? 'vi',
      type: (row['type'] as String?) ?? 'rule',
      charset: (row['charset'] as String?) ?? 'auto',
      headers: headersMap,
      requiresWebviewCookie: (row['requires_webview_cookie'] as int? ?? 0) == 1,
      timeoutMs: (row['timeout_ms'] as int?) ?? 15000,
      ruleJson: (row['rule_json'] as String?) ?? '{}',
      version: (row['version'] as int?) ?? 1,
      enabled: (row['enabled'] as int? ?? 1) == 1,
      healthStatus: (row['health_status'] as String?) ?? 'unknown',
    );
  }
}

/// Metadata truyện cho màn Khám Phá / Xếp Hạng (P0-1: chỉ metadata, 0 token AI lúc mở app).
class ExploreBookItem {
  const ExploreBookItem({
    required this.sourceId,
    required this.url,
    required this.title,
    this.author = '',
    this.coverUrl,
    this.genre = '',
    this.status = 'ongoing',
    this.rating = 0.0,
    this.totalChapters = 0,
    this.intro = '',
  });

  final String sourceId;
  final String url;
  final String title;
  final String author;
  final String? coverUrl;
  final String genre;
  final String status;
  final double rating;
  final int totalChapters;
  final String intro;

  Map<String, Object?> toJson() => {
        'source_id': sourceId,
        'url': url,
        'title': title,
        'author': author,
        'cover_url': coverUrl,
        'genre': genre,
        'status': status,
        'rating': rating,
        'total_chapters': totalChapters,
        'intro': intro,
      };

  factory ExploreBookItem.fromJson(Map<String, dynamic> json) {
    return ExploreBookItem(
      sourceId: (json['source_id'] as String?) ?? '',
      url: (json['url'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      author: (json['author'] as String?) ?? '',
      coverUrl: json['cover_url'] as String?,
      genre: (json['genre'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'ongoing',
      rating: (json['rating'] as num?)?.toDouble() ?? 0.0,
      totalChapters: (json['total_chapters'] as num?)?.toInt() ?? 0,
      intro: (json['intro'] as String?) ?? '',
    );
  }
}

class ExploreCacheEntry {
  const ExploreCacheEntry({
    required this.sourceId,
    required this.section,
    required this.items,
    required this.expiresAt,
    required this.isExpired,
  });

  final String sourceId;
  final String section;
  final List<ExploreBookItem> items;
  final int expiresAt;
  final bool isExpired;
}

class SourceIndexImportResult {
  const SourceIndexImportResult({
    required this.repoId,
    required this.repoName,
    required this.importedCount,
    this.skippedCount = 0,
    this.skippedReasons = const [],
  });

  final String repoId;
  final String repoName;
  final int importedCount;
  final int skippedCount;
  final List<String> skippedReasons;
}

typedef RemoteTextFetcher = Future<String> Function(String url);

/// Quản lý Remote Source Index (`source_repos`, `sources`) và `explore_cache` (6–24h TTL).
/// Tuyệt đối không hardcode tên miền web truyện nào trong mã nguồn.
class SourceRepoManager {
  SourceRepoManager({
    required this.db,
    RemoteTextFetcher? fetcher,
    DateTime Function()? clock,
  })  : _fetcher = fetcher ?? _defaultFetchText,
        _clock = clock ?? DateTime.now;

  final Database db;
  final RemoteTextFetcher _fetcher;
  final DateTime Function() _clock;

  static const int _maxResponseBytes = 10 * 1024 * 1024;

  static Future<String> _defaultFetchText(String url) async {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        responseType: ResponseType.stream,
      ),
    );
    try {
      final res = await dio.get<ResponseBody>(url);
      final body = res.data;
      if (res.statusCode != 200 || body == null) {
        if (body != null) await body.stream.listen(null).cancel();
        throw FormatException('HTTP ${res.statusCode} khi tải kho nguồn');
      }
      final contentLength = int.tryParse(
        res.headers.value(Headers.contentLengthHeader) ?? '',
      );
      if (contentLength != null && contentLength > _maxResponseBytes) {
        await body.stream.listen(null).cancel();
        throw const FormatException('Kho nguồn vượt quá giới hạn 10 MB.');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in body.stream) {
        if (bytes.length + chunk.length > _maxResponseBytes) {
          throw const FormatException('Kho nguồn vượt quá giới hạn 10 MB.');
        }
        bytes.add(chunk);
      }
      return utf8.decode(bytes.takeBytes());
    } finally {
      dio.close(force: true);
    }
  }

  static bool _isHttpUrl(String url) {
    try {
      final uri = Uri.tryParse(url);
      return uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty;
    } on FormatException {
      return false;
    }
  }

  /// Tải và nhập Remote Source Index từ URL do người dùng cung cấp.
  Future<SourceIndexImportResult> importFromUrl(String repoUrl) async {
    final trimmed = repoUrl.trim();
    if (!_isHttpUrl(trimmed)) {
      throw const FormatException('URL kho nguồn phải bắt đầu bằng http:// hoặc https://');
    }
    final rawJson = await _fetcher(trimmed);
    return importFromJsonString(rawJson, repoUrl: trimmed);
  }

  /// Phân tích và lưu JSON nguồn do người dùng dán trực tiếp hoặc tải từ URL.
  Future<SourceIndexImportResult> importFromJsonString(
    String rawJson, {
    String? repoUrl,
    String? fallbackRepoName,
  }) async {
    if (utf8.encode(rawJson).length > _maxResponseBytes) {
      throw const FormatException('Kho nguồn vượt quá giới hạn 10 MB.');
    }
    final dynamic decoded = jsonDecode(rawJson);
    final now = _clock().millisecondsSinceEpoch;

    String repoName = fallbackRepoName ?? 'Kho nguồn tùy chỉnh';
    List<dynamic> rawSources;
    var skippedCount = 0;
    var skippedReasons = const <String>[];

    if (LegadoSourceImporter.isLegadoPayload(decoded)) {
      final outcome = LegadoSourceImporter.convert(decoded);
      rawSources = outcome.sources;
      skippedCount = outcome.skippedCount;
      skippedReasons = outcome.skippedReasons;
      repoName = fallbackRepoName ?? 'Legado Book Sources';
      if (rawSources.isEmpty) {
        final detail = skippedReasons.isNotEmpty
            ? skippedReasons.take(3).join('; ')
            : 'không có nguồn HTML tĩnh tương thích';
        throw FormatException(
          'Không thể nhập nguồn Legado nào ($skippedCount bỏ qua: $detail).',
        );
      }
    } else if (decoded is Map<String, dynamic>) {
      if (decoded['sources'] is List<dynamic>) {
        repoName = (decoded['repo_name'] as String?)?.trim().isNotEmpty == true
            ? (decoded['repo_name'] as String).trim()
            : repoName;
        rawSources = decoded['sources'] as List<dynamic>;
      } else if (decoded.containsKey('id') && decoded.containsKey('base_url')) {
        // Cho phép dán trực tiếp 1 object nguồn đơn lẻ.
        rawSources = [decoded];
        repoName = (decoded['name'] as String?)?.trim().isNotEmpty == true
            ? 'Nguồn: ${(decoded['name'] as String).trim()}'
            : repoName;
      } else {
        throw const FormatException('JSON không hợp lệ: thiếu mảng "sources" hoặc "id"/"base_url".');
      }
    } else if (decoded is List<dynamic>) {
      rawSources = decoded;
    } else {
      throw const FormatException('JSON nguồn phải là Object hoặc Array.');
    }

    final normalizedUrl = (repoUrl != null && repoUrl.trim().isNotEmpty)
        ? repoUrl.trim()
        : 'local://manual-$now';
    final repoId = _buildRepoId(normalizedUrl);

    final parsedSources = <Map<String, Object?>>[];
    for (final entry in rawSources) {
      if (entry is! Map<String, dynamic>) continue;
      final id = (entry['id'] as String?)?.trim() ?? '';
      final name = (entry['name'] as String?)?.trim() ?? '';
      final baseUrl = (entry['base_url'] as String?)?.trim() ?? '';
      if (id.isEmpty || name.isEmpty || baseUrl.isEmpty) {
        throw FormatException(
          'Nguồn thiếu trường bắt buộc (id/name/base_url): ${entry['id'] ?? 'unknown'}',
        );
      }
      if (!_isHttpUrl(baseUrl)) {
        throw const FormatException(
          'base_url phải dùng http:// hoặc https:// và có host hợp lệ.',
        );
      }

      final mirrors = (entry['mirror_urls'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where(_isHttpUrl)
          .toList();
      final headers = <String, String>{};
      final rawHeaders = entry['headers'];
      if (rawHeaders is Map<String, dynamic>) {
        for (final h in rawHeaders.entries) {
          headers[h.key] = h.value.toString();
        }
      }
      final ruleObj = entry['rule'] ?? const <String, dynamic>{};
      final ruleJson = ruleObj is String ? ruleObj : jsonEncode(ruleObj);

      parsedSources.add({
        'id': id,
        'repo_id': repoId,
        'name': name,
        'base_url': baseUrl,
        'mirror_urls_json': jsonEncode(mirrors),
        'lang': (entry['lang'] as String?)?.trim().isNotEmpty == true
            ? (entry['lang'] as String).trim()
            : 'vi',
        'type': (entry['type'] as String?)?.trim().isNotEmpty == true
            ? (entry['type'] as String).trim()
            : 'rule',
        'charset': (entry['charset'] as String?)?.trim().isNotEmpty == true
            ? (entry['charset'] as String).trim()
            : 'auto',
        'headers_json': jsonEncode(headers),
        'requires_webview_cookie': (entry['requires_webview_cookie'] == true) ? 1 : 0,
        'timeout_ms': (entry['timeout_ms'] as num?)?.toInt() ?? 15000,
        'rule_json': ruleJson,
        'version': (entry['version'] as num?)?.toInt() ?? 1,
        'enabled': 1,
        'health_status': 'unknown',
      });
    }

    if (parsedSources.isEmpty) {
      throw const FormatException('Không tìm thấy nguồn hợp lệ nào trong JSON.');
    }

    final importedRepoId = await db.transaction((txn) async {
      var effectiveRepoId = repoId;
      final repoValues = <String, Object?>{
        'url': normalizedUrl,
        'name': repoName,
        'last_sync_at': now,
      };
      final updatedRepo = await txn.update(
        'source_repos',
        repoValues,
        where: 'id = ?',
        whereArgs: [repoId],
      );
      if (updatedRepo == 0) {
        final matchingRepos = await txn.query(
          'source_repos',
          columns: ['id'],
          where: 'url = ?',
          whereArgs: [normalizedUrl],
          limit: 1,
        );
        if (matchingRepos.isNotEmpty) {
          effectiveRepoId = matchingRepos.first['id'] as String;
          await txn.update(
            'source_repos',
            repoValues,
            where: 'url = ?',
            whereArgs: [normalizedUrl],
          );
        } else {
          await txn.insert('source_repos', {
            'id': repoId,
            ...repoValues,
            'trusted': 0,
          });
        }
      }
      for (final src in parsedSources) {
        final sourceValues = <String, Object?>{
          ...src,
          'repo_id': effectiveRepoId,
        };
        final updates = Map<String, Object?>.from(sourceValues)
          ..remove('id')
          ..remove('enabled')
          ..remove('health_status');
        // A locally detected cookie requirement must survive a repo refresh.
        if (src['requires_webview_cookie'] == 0) {
          updates.remove('requires_webview_cookie');
        }
        final updatedSource = await txn.update(
          'sources',
          updates,
          where: 'id = ?',
          whereArgs: [src['id']],
        );
        if (updatedSource == 0) {
          await txn.insert('sources', sourceValues);
        }
      }
      return effectiveRepoId;
    });

    return SourceIndexImportResult(
      repoId: importedRepoId,
      repoName: repoName,
      importedCount: parsedSources.length,
      skippedCount: skippedCount,
      skippedReasons: skippedReasons,
    );
  }

  Future<List<SourceRepoRecord>> listRepos() async {
    final rows = await db.query('source_repos', orderBy: 'last_sync_at DESC');
    return rows.map(SourceRepoRecord.fromRow).toList();
  }

  Future<List<SourcePluginRecord>> listSources({bool enabledOnly = false}) async {
    final rows = await db.query(
      'sources',
      where: enabledOnly ? 'enabled = 1' : null,
      orderBy: 'name ASC',
    );
    return rows.map(SourcePluginRecord.fromRow).toList();
  }

  Future<SourcePluginRecord?> getSourceById(String sourceId) async {
    final rows = await db.query(
      'sources',
      where: 'id = ?',
      whereArgs: [sourceId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SourcePluginRecord.fromRow(rows.first);
  }

  Future<void> toggleSourceEnabled(String sourceId, bool enabled) async {
    await db.update(
      'sources',
      {'enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [sourceId],
    );
  }

  Future<void> updateSourceHealth(String sourceId, String healthStatus) async {
    await db.update(
      'sources',
      {'health_status': healthStatus},
      where: 'id = ?',
      whereArgs: [sourceId],
    );
  }

  /// Cập nhật cấu hình nguồn đã lưu từ trình chỉnh sửa nguồn (SEC-02: chỉ chấp nhận http/https
  /// và kiểm tra hợp lệ `SourceRule v1` trước khi ghi SQLite).
  Future<void> updateSourceConfig({
    required String sourceId,
    required String name,
    required String baseUrl,
    required String lang,
    required String charset,
    required String ruleJson,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const FormatException('Tên nguồn không được để trống.');
    }
    final trimmedBase = baseUrl.trim();
    final parsedUri = Uri.tryParse(trimmedBase);
    if (parsedUri == null ||
        parsedUri.host.isEmpty ||
        (parsedUri.scheme.toLowerCase() != 'http' &&
            parsedUri.scheme.toLowerCase() != 'https')) {
      throw const FormatException(
        'Base URL không hợp lệ (chỉ chấp nhận http:// hoặc https://).',
      );
    }
    final validation = SourceRuleValidator.validateJsonString(ruleJson);
    if (!validation.isValid) {
      throw FormatException(
        'Rule JSON không hợp lệ: ${validation.errors.join('; ')}',
      );
    }

    final updated = await db.update(
      'sources',
      {
        'name': trimmedName,
        'base_url': trimmedBase,
        'lang': lang.trim().isNotEmpty ? lang.trim() : 'vi',
        'charset': charset.trim().isNotEmpty ? charset.trim() : 'auto',
        'rule_json': ruleJson,
      },
      where: 'id = ?',
      whereArgs: [sourceId],
    );
    if (updated == 0) {
      throw StateError('Không tìm thấy nguồn $sourceId để cập nhật.');
    }
  }

  /// Hợp nhất header mới (ví dụ `Cookie`, `User-Agent` sau khi người dùng tự xác minh Cloudflare)
  /// vào `sources.headers_json` mà không xóa các header sẵn có (như `Referer`).
  Future<void> updateSourceHeaders(
    String sourceId,
    Map<String, String> headersToMerge, {
    bool markRequiresWebviewCookie = true,
  }) async {
    final existing = await getSourceById(sourceId);
    if (existing == null) {
      throw StateError('Không tìm thấy nguồn $sourceId.');
    }
    final merged = <String, String>{...existing.headers};
    for (final entry in headersToMerge.entries) {
      final value = entry.value.trim();
      if (value.isNotEmpty) {
        merged[entry.key] = value;
      }
    }
    await db.update(
      'sources',
      {
        'headers_json': jsonEncode(merged),
        if (markRequiresWebviewCookie) 'requires_webview_cookie': 1,
      },
      where: 'id = ?',
      whereArgs: [sourceId],
    );
  }

  /// Đánh dấu nguồn cần cookie xác minh Cloudflare và xóa mọi `Cookie` plain-text cũ khỏi
  /// `sources.headers_json` (Cookie thật được lưu mã hóa trong `SecureSourceCookieStore`, GĐ 14.4).
  Future<void> markRequiresWebviewCookieStrippingPlainCookies(
    String sourceId,
  ) async {
    final existing = await getSourceById(sourceId);
    if (existing == null) {
      throw StateError('Không tìm thấy nguồn $sourceId.');
    }
    final sanitized = <String, String>{};
    for (final entry in existing.headers.entries) {
      if (entry.key.toLowerCase() != 'cookie') {
        sanitized[entry.key] = entry.value;
      }
    }
    await db.update(
      'sources',
      {
        'headers_json': jsonEncode(sanitized),
        'requires_webview_cookie': 1,
      },
      where: 'id = ?',
      whereArgs: [sourceId],
    );
  }

  Future<void> deleteSource(String sourceId) async {
    await db.delete('sources', where: 'id = ?', whereArgs: [sourceId]);
  }

  Future<void> deleteRepoAndSources(String repoId) async {
    await db.transaction((txn) async {
      await txn.delete('sources', where: 'repo_id = ?', whereArgs: [repoId]);
      await txn.delete('source_repos', where: 'id = ?', whereArgs: [repoId]);
    });
  }

  /// Lưu cache metadata cho Khám Phá / Xếp Hạng (TTL mặc định 12h, giới hạn 6–24h theo SPEC).
  Future<void> saveExploreSection({
    required String sourceId,
    required String section,
    required List<ExploreBookItem> items,
    Duration ttl = const Duration(hours: 12),
  }) async {
    final clampedHours = ttl.inHours.clamp(6, 24);
    final expiresAt =
        _clock().add(Duration(hours: clampedHours)).millisecondsSinceEpoch;
    final payload = jsonEncode(items.map((e) => e.toJson()).toList());
    await db.insert(
      'explore_cache',
      {
        'source_id': sourceId,
        'section': section,
        'payload_json': payload,
        'expires_at': expiresAt,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<ExploreCacheEntry?> getExploreSection({
    required String sourceId,
    required String section,
  }) async {
    final rows = await db.query(
      'explore_cache',
      where: 'source_id = ? AND section = ?',
      whereArgs: [sourceId, section],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final expiresAt = (row['expires_at'] as int?) ?? 0;
    final payloadRaw = (row['payload_json'] as String?) ?? '[]';
    final decoded = jsonDecode(payloadRaw) as List<dynamic>;
    final items = decoded
        .whereType<Map<String, dynamic>>()
        .map(ExploreBookItem.fromJson)
        .toList();
    final isExpired = _clock().millisecondsSinceEpoch >= expiresAt;

    return ExploreCacheEntry(
      sourceId: sourceId,
      section: section,
      items: items,
      expiresAt: expiresAt,
      isExpired: isExpired,
    );
  }

  Future<int> clearExpiredExploreCache() async {
    final now = _clock().millisecondsSinceEpoch;
    return db.delete(
      'explore_cache',
      where: 'expires_at <= ?',
      whereArgs: [now],
    );
  }

  static String _buildRepoId(String url) {
    var hash = 0x811c9dc5;
    for (final unit in url.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return 'repo_${hash.toRadixString(16)}';
  }
}
