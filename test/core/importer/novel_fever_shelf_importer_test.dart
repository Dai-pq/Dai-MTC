import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/importer/novel_fever_shelf_importer.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';

void main() {
  group('NovelFeverShelfImporter (MVP-1)', () {
    test('parses pipe, dash, ratio, and title-only formats & deduplicates', () {
      const raw = '''
Toàn Chức Pháp Sư: Khai Quan Có Thưởng | 372/1257
Mộng Cảnh Npc, Từ Hoàng Dung Bắt Đầu - Đã đọc 93/100
Cứu Mạng Nha! Ta Bị Tà Thần Người Chơi Khống Chế! - 910
Truyện Chưa Đọc Chương Nào
Toàn Chức Pháp Sư: Khai Quan Có Thưởng | 372
''';

      final items = NovelFeverShelfImporter.parseText(raw);
      expect(items.length, 4);
      expect(items[0].title, 'Toàn Chức Pháp Sư: Khai Quan Có Thưởng');
      expect(items[0].lastReadChapter, 372);
      expect(items[0].totalChapters, 1257);

      expect(items[1].lastReadChapter, 93);
      expect(items[1].totalChapters, 100);

      expect(items[2].lastReadChapter, 910);
      expect(items[3].lastReadChapter, 0);
    });

    test('saves imported books as pending_match into SQLite without duplicates', () async {
      final appDb = await AppDatabase.openInMemory();
      addTearDown(appDb.close);

      final items = NovelFeverShelfImporter.parseText(
        'Có Tiên Thì Có Danh | 12/157\nTa Có Thể Hoạt Hoá Nghề Nghiệp - 1',
      );
      final count1 = await NovelFeverShelfImporter.savePendingBooks(appDb.db, items);
      final count2 = await NovelFeverShelfImporter.savePendingBooks(appDb.db, items);

      expect(count1, 2);
      expect(count2, 0);

      final rows = await appDb.db.query('books');
      expect(rows.length, 2);
      expect(rows.every((r) => r['match_status'] == 'pending_match'), isTrue);
    });
  });
}
