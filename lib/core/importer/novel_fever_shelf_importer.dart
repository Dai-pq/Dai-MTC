import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class ImportedShelfEntry {
  const ImportedShelfEntry({
    required this.title,
    required this.lastReadChapter,
    this.totalChapters = 0,
  });

  final String title;
  final int lastReadChapter;
  final int totalChapters;
}

/// Bộ nhập nhanh kệ sách từ Novel Fever (MVP-1 / GĐ 2).
/// Hỗ trợ các định dạng phổ biến:
/// - `Tên truyện | 372` hoặc `Tên truyện | 372/1257`
/// - `Tên truyện - 93` hoặc `Tên truyện - Đã đọc 93/100`
/// - `Tên truyện` (chương mặc định = 0)
class NovelFeverShelfImporter {
  static List<ImportedShelfEntry> parseText(String input) {
    final entries = <ImportedShelfEntry>[];
    final seen = <String>{};

    for (final rawLine in input.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      String title = line;
      int lastRead = 0;
      int total = 0;

      // Ưu tiên tách bằng dấu `|` hoặc ` - ` ở cuối dòng
      final pipeMatch = RegExp(
        r'^(.*?)\s*\|\s*(?:Đã\s*đọc\s*|Chương\s*)?(\d+)(?:\s*/\s*(\d+))?\s*$',
        caseSensitive: false,
      ).firstMatch(line);

      final dashMatch = pipeMatch == null
          ? RegExp(
              r'^(.*?)\s+-\s+(?:Đã\s*đọc\s*|Chương\s*)?(\d+)(?:\s*/\s*(\d+))?\s*$',
              caseSensitive: false,
            ).firstMatch(line)
          : null;

      final m = pipeMatch ?? dashMatch;
      if (m != null) {
        title = m.group(1)!.trim();
        lastRead = int.tryParse(m.group(2) ?? '0') ?? 0;
        total = int.tryParse(m.group(3) ?? '0') ?? 0;
      }

      if (title.isEmpty) continue;
      final key = normalizeIdentityKey(title);
      if (seen.add(key)) {
        entries.add(
          ImportedShelfEntry(
            title: title,
            lastReadChapter: lastRead,
            totalChapters: total,
          ),
        );
      }
    }
    return entries;
  }

  /// Chuẩn hóa khóa định danh truyện để hỗ trợ đối chiếu / đổi nguồn.
  static String normalizeIdentityKey(String title) {
    return title
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  /// Lưu danh sách đã parse vào SQLite với trạng thái `pending_match`.
  static Future<int> savePendingBooks(
    Database db,
    List<ImportedShelfEntry> entries,
  ) async {
    var inserted = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final e in entries) {
      final identityKey = normalizeIdentityKey(e.title);
      final id = 'imp_${sha256.convert(utf8.encode(identityKey)).toString().substring(0, 16)}';

      final existing = await db.query(
        'books',
        columns: ['id'],
        where: 'book_identity_key = ?',
        whereArgs: [identityKey],
        limit: 1,
      );
      if (existing.isNotEmpty) continue;

      await db.insert('books', {
        'id': id,
        'source_id': null,
        'url': null,
        'book_identity_key': identityKey,
        'match_status': 'pending_match',
        'title': e.title,
        'total_chapters': e.totalChapters,
        'in_history': e.lastReadChapter > 0 ? 1 : 0,
        'in_bookmark': 1,
        'last_read_chapter_idx': e.lastReadChapter,
        'last_read_at': e.lastReadChapter > 0 ? now : null,
        'bookmarked_at': now,
      });
      inserted++;
    }
    return inserted;
  }
}
