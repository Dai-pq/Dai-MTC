import 'dart:convert';

import 'secure_ai_key_store.dart';

/// Lưu trữ Cookie phiên xác minh Cloudflare (`cf_clearance`, `User-Agent`) trong
/// `flutter_secure_storage` thay vì lưu plain-text trong SQLite `sources.headers_json` (GĐ 14.4).
class SecureSourceCookieStore {
  SecureSourceCookieStore(this._store);

  final SecretStore _store;

  static String _keyForSource(String sourceId) =>
      'open_novel_ai.source_cookie.$sourceId';

  Future<void> saveSessionCookie(
    String sourceId, {
    required String cookie,
    String? userAgent,
  }) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) return;
    final payload = <String, String>{
      'Cookie': trimmedCookie,
      if (userAgent != null && userAgent.trim().isNotEmpty)
        'User-Agent': userAgent.trim(),
    };
    await _store.write(_keyForSource(sourceId), jsonEncode(payload));
  }

  Future<Map<String, String>> loadSessionHeaders(String sourceId) async {
    final raw = await _store.read(_keyForSource(sourceId));
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded.map((k, v) => MapEntry(k, v.toString()));
      }
    } catch (_) {}
    return const {};
  }

  Future<void> clearSessionCookie(String sourceId) async {
    await _store.delete(_keyForSource(sourceId));
  }
}
