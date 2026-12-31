import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/exporter/epub_exporter.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, String> _readEpubTextEntries(Uint8List bytes) {
  final entries = <String, String>{};
  final data = ByteData.sublistView(bytes);
  var offset = 0;
  while (data.getUint32(offset, Endian.little) == 0x04034b50) {
    final method = data.getUint16(offset + 8, Endian.little);
    final compressedSize = data.getUint32(offset + 18, Endian.little);
    final nameLength = data.getUint16(offset + 26, Endian.little);
    final extraLength = data.getUint16(offset + 28, Endian.little);
    final nameStart = offset + 30;
    final name = utf8.decode(bytes.sublist(nameStart, nameStart + nameLength));
    final contentStart = nameStart + nameLength + extraLength;
    final compressed = bytes.sublist(contentStart, contentStart + compressedSize);
    final content =
        method == 0 ? compressed : ZLibCodec(raw: true).decode(compressed);
    entries[name] = utf8.decode(content);
    offset = contentStart + compressedSize;
  }
  return entries;
}

void main() {
  setUpAll(() => sqfliteFfiInit());

  group('EpubExporter & BookContentSearch (GĐ 16.2)', () {
    test('removes forbidden XML characters while preserving tab/newline/CR', () {
      const unsafe = '\x00\x08\x0B\x0C\x1F\uFFFE\uFFFF';
      const valid = 'A\tB\nC\rD & < > " \'';
      final entries = _readEpubTextEntries(EpubExporter.buildEpubBytes(
        bookId: 'id$unsafe',
        title: '$unsafe$valid',
        author: '$unsafe$valid',
        description: '$unsafe$valid',
        chapters: const [
          EpubChapterInput(
            title: '$unsafe$valid',
            paragraphs: ['$unsafe$valid'],
          ),
        ],
      ));
      final forbidden = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]');
      final xmlEntries = entries.entries.where((entry) =>
          entry.key.endsWith('.xhtml') ||
          entry.key.endsWith('.opf') ||
          entry.key.endsWith('.xml'));
      expect(xmlEntries, hasLength(4));
      for (final entry in xmlEntries) {
        expect(forbidden.hasMatch(entry.value), isFalse, reason: entry.key);
      }
      for (final name in [
        'OEBPS/ch_0001.xhtml',
        'OEBPS/nav.xhtml',
        'OEBPS/content.opf',
      ]) {
        expect(entries[name], contains('A\tB\nC\rD'));
        expect(entries[name], contains('&amp; &lt; &gt; &quot; &apos;'));
      }
    });

    for (final entry in {
      'CON': 'book_CON',
      'con': 'book_con',
      'NUL.txt': 'book_NUL.txt',
      'Com1.backup': 'book_Com1.backup',
      'lpt9.epub': 'book_lpt9.epub',
      'Truyen...': 'Truyen',
      '   ...   ': 'opennovelai_book',
      '.._Truyện mẫu_.. ': 'Truyện_mẫu',
      'a\x00/b:c*?"<>|d': 'a_b_c_d',
    }.entries) {
      test('sanitizes Windows filename ${entry.key}', () {
        expect(EpubExporter.sanitizeFileName(entry.key), entry.value);
      });
    }

    test('prefixes all Windows device basenames, including extensions', () {
      final devices = [
        'CON',
        'PRN',
        'AUX',
        'NUL',
        for (var i = 1; i <= 9; i++) 'COM$i',
        for (var i = 1; i <= 9; i++) 'LPT$i',
      ];
      for (final device in devices) {
        for (final name in [device, '${device.toLowerCase()}.txt']) {
          expect(EpubExporter.sanitizeFileName(name), 'book_$name');
        }
      }
      expect(EpubExporter.sanitizeFileName('COM10.txt'), 'COM10.txt');
      expect(EpubExporter.sanitizeFileName('CONtext'), 'CONtext');
    });

    test('removes dots introduced at the end by the 64-character limit', () {
      final prefix = List.filled(63, 'a').join();
      final raw = '$prefix.backup';

      final sanitized = EpubExporter.sanitizeFileName(raw);

      expect(sanitized, prefix);
      expect(sanitized.length, lessThanOrEqualTo(64));
    });

    test('checks device names again after truncation removes a suffix', () {
      final padding = List.filled(70, '_').join();

      expect(EpubExporter.sanitizeFileName('CON${padding}x'), 'book_CON');
    });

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

      // Xuất lại cùng đường dẫn phải ghi đè an toàn cả trên Windows.
      await File(exported.savedFilePath!).writeAsString('old incomplete file');
      final overwritten = await EpubExporter.exportBookToFile(
        repo: repo,
        bookId: 'bk_exp',
        outputDir: tempDir,
      );
      expect(overwritten.savedFilePath, exported.savedFilePath);
      final entries = _readEpubTextEntries(
        await File(overwritten.savedFilePath!).readAsBytes(),
      );
      expect(entries['mimetype'], 'application/epub+zip');
      expect(entries['OEBPS/content.opf'], contains('Kiếm Đồ Thử Nghiệm'));
      expect(entries['OEBPS/ch_0001.xhtml'], contains('kiếm ý sắc bén'));
      expect(entries['OEBPS/ch_0002.xhtml'], contains('Hắc Tùng Lâm'));
      final remainingFiles = await tempDir.list().toList();
      expect(remainingFiles, hasLength(1));
      expect(
        remainingFiles.where((entry) => entry.path.contains('.tmp_')),
        isEmpty,
      );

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

    test('buildEpubBytesInIsolate builds valid EPUB 3.0 off the main isolate (PERF-14)', () async {
      final chapters = List<EpubChapterInput>.generate(
        120,
        (i) => EpubChapterInput(
          title: 'Chương ${i + 1}: Hành trình',
          paragraphs: List<String>.filled(
            12,
            'Lâm Phong đứng trên đỉnh núi nhìn mây trôi, kiếm khí cuồn cuộn giữa trời đất.',
          ),
        ),
      );

      final bytes = await EpubExporter.buildEpubBytesInIsolate(
        bookId: 'bk_iso_epub',
        title: 'Truyện Xuất Isolate',
        author: 'Tác Giả Isolate',
        description: 'Kiểm chứng đóng gói EPUB trong background Isolate.',
        chapters: chapters,
      );

      final entries = _readEpubTextEntries(bytes);
      expect(entries['mimetype'], 'application/epub+zip');
      expect(entries['OEBPS/content.opf'], contains('Truyện Xuất Isolate'));
      expect(entries['OEBPS/ch_0001.xhtml'], contains('Chương 1: Hành trình'));
      expect(entries['OEBPS/ch_0120.xhtml'], contains('Chương 120: Hành trình'));
    });
  });
}
