import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/exporter/epub_exporter.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() => sqfliteFfiInit());

  group('EpubExporter & BookContentSearch (GĐ 16.2)', () {
    test('buildEpubBytes produces valid EPUB 3.0 ZIP with uncompressed mimetype first', () {
      final bytes = EpubExporter.buildEpubBytes(
        bookId: 'bk_epub_1',
        title: 'Thanh Phong & Kiếm Đạo <Bản Mẫu>',
        author: 'Tác Giả Giả Lập',
        description: 'Giới thiệu ngắn với ký tự "đặc biệt" & <tag>.',
        chapters: const [
          EpubChapterInput(
            title: 'Chương 1: Khởi hành',
            paragraphs: ['Đoạn 1: Kiếm khí xé gió.', 'Đoạn 2: Hắn bước ra sơn môn.'],
          ),
          EpubChapterInput(
            title: 'Chương 2: Đột phá',
            paragraphs: ['Linh lực cuộn trào trong đan điền.'],
          ),
        ],
      );

      // ZIP Local File Header signature: PK\x03\x04
      expect(bytes.length, greaterThan(200));
      expect(bytes[0], 0x50);
      expect(bytes[1], 0x4B);
      expect(bytes[2], 0x03);
      expect(bytes[3], 0x04);
      // Compression method of first entry (`mimetype`) MUST be 0 (STORE) per OCF spec
      expect(bytes[8], 0);
      expect(bytes[9], 0);
      // Filename `mimetype` starts at offset 30, followed immediately by `application/epub+zip`
      final firstEntryAscii = utf8.decode(bytes.sublist(30, 30 + 8 + 20));
      expect(firstEntryAscii, 'mimetypeapplication/epub+zip');
    });

    test('exportBookToFile applies replace_rules non-destructively and searches chapters accurately', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repo = BookRepository(db.db);

      await repo.upsertBook(
        const BookRecord(
          id: 'bk_exp',
          bookIdentityKey: 'bk_exp',
          title: 'Kiếm Đồ Thử Nghiệm',
          author: 'Tác Giả Test',
          intro: 'Văn án mẫu.',
        ),
      );
      await repo.upsertChapters('bk_exp', const [
        ChapterRecord(
          id: 'ch_exp_1',
          bookId: 'bk_exp',
          idx: 1,
          title: '第一章',
          url: 'https://example.invalid/1',
        ),
        ChapterRecord(
          id: 'ch_exp_2',
          bookId: 'bk_exp',
          idx: 2,
          title: 'Chương 2: Raw Only',
          url: 'https://example.invalid/2',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'ch_exp_1',
        rawText: '原文第一段。',
        rawHash: 'h1',
      );
      await repo.saveTranslation(
        bookId: 'bk_exp',
        chapterId: 'ch_exp_1',
        result: const TranslationResult(
          translatedTitle: 'Chương 1: Đột phá',
          paragraphs: ['Lục Thanh Vũ thi triển Thanh Phong Kiếm với tên lỗi dịch.'],
          newTerms: [],
          summary: '',
          model: 'fake',
          tokensIn: 10,
          tokensOut: 10,
        ),
      );
      await repo.saveChapterRaw(
        chapterId: 'ch_exp_2',
        rawText: 'Bí cảnh Hắc Tùng Lâm đầy sương mù.',
        rawHash: 'h2',
      );
      await db.db.insert('replace_rules', {
        'id': 'rr_exp_1',
        'scope': 'book',
        'book_id': 'bk_exp',
        'pattern': 'tên lỗi dịch',
        'replacement': 'kiếm ý sắc bén',
        'is_regex': 0,
        'whole_word': 1,
        'case_sensitive': 0,
        'priority': 1,
        'is_enabled': 1,
        'created_at': 1,
      });

      final tempDir = await Directory.systemTemp.createTemp('epub_export_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final exported = await EpubExporter.exportBookToFile(
        repo: repo,
        bookId: 'bk_exp',
        outputDir: tempDir,
      );
      expect(exported.chapterCount, 2);
      expect(exported.savedFilePath, isNotNull);
      expect(File(exported.savedFilePath!).existsSync(), isTrue);

      // Bản gốc trong SQLite KHÔNG bị sửa khi xuất EPUB
      final content1 = await repo.getChapterContent('ch_exp_1');
      expect(content1?.rawText, '原文第一段。');
      expect(
        content1?.translatedParagraphs?.first,
        contains('tên lỗi dịch'),
      );

      // Kiểm chứng tìm kiếm toàn truyện trên cả bản dịch lẫn bản gốc
      final hitTranslated = await repo.searchChaptersInBook(
        bookId: 'bk_exp',
        query: 'Thanh Phong Kiếm',
      );
      expect(hitTranslated.length, 1);
      expect(hitTranslated.first.chapterId, 'ch_exp_1');
      expect(hitTranslated.first.isFromTranslation, isTrue);

      final hitRaw = await repo.searchChaptersInBook(
        bookId: 'bk_exp',
        query: 'Hắc Tùng Lâm',
      );
      expect(hitRaw.length, 1);
      expect(hitRaw.first.chapterId, 'ch_exp_2');
      expect(hitRaw.first.isFromTranslation, isFalse);
    });
  });
}
