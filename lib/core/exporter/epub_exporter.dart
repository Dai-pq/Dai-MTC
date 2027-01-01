import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../storage/book_repository.dart';

class EpubChapterInput {
  const EpubChapterInput({
    required this.title,
    required this.paragraphs,
  });

  final String title;
  final List<String> paragraphs;
}

class EpubExportResult {
  const EpubExportResult({
    required this.bytes,
    required this.chapterCount,
    required this.suggestedFileName,
    this.savedFilePath,
  });

  final Uint8List bytes;
  final int chapterCount;
  final String suggestedFileName;
  final String? savedFilePath;
}

/// Bộ xuất EPUB 3.0 thuần Dart (0 dependency ngoài, tương thích GPL-3.0):
/// - Tuân thủ chuẩn OCF EPUB 3.0 (`mimetype` không nén ở entry đầu tiên + `DEFLATE` cho XHTML/OPF).
/// - Áp `replace_rules` non-destructive khi xuất mà không sửa `chapter_raw` hay `translations`.
class EpubExporter {
  /// Xuất trực tiếp một bộ truyện từ [BookRepository] thành mảng byte `.epub`.
  static Future<EpubExportResult> exportBookToBytes({
    required BookRepository repo,
    required String bookId,
    bool applyReplaceRules = true,
    int replaceBatchSize = 250,
    void Function(int batchCount)? onReplaceIsolateBatchRun,
  }) async {
    final book = await repo.getBook(bookId);
    if (book == null) {
      throw StateError('Không tìm thấy truyện ($bookId) để xuất EPUB.');
    }

    final contents = await repo.listChaptersWithContent(bookId);
    final rawItems = <({ChapterRecord chapter, String title, String text})>[];
    final sourceMap = <String, String>{};
    for (final content in contents) {
      final baseText = content.displayText.trim();
      if (baseText.isEmpty) continue;
      final title = content.displayTitle.trim().isNotEmpty
          ? content.displayTitle.trim()
          : content.chapter.title;
      rawItems.add((chapter: content.chapter, title: title, text: baseText));
      sourceMap[content.chapter.id] = baseText;
    }

    final renderedMap = applyReplaceRules
        ? await repo.getRenderedChapterTextsBatch(
            chapterSourceTexts: sourceMap,
            bookId: bookId,
            batchSize: replaceBatchSize,
            onIsolateBatchRun: onReplaceIsolateBatchRun,
          )
        : sourceMap;

    final epubChapters = <EpubChapterInput>[];
    for (final item in rawItems) {
      final finalText = renderedMap[item.chapter.id] ?? item.text;
      final paras = finalText
          .split(RegExp(r'\r?\n+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (paras.isEmpty) continue;

      epubChapters.add(
        EpubChapterInput(
          title: item.title,
          paragraphs: paras,
        ),
      );
    }

    if (epubChapters.isEmpty) {
      throw StateError(
        'Truyện chưa có chương nào đã tải/dịch để xuất EPUB.',
      );
    }

    // Giải phóng các bản sao trung gian trước khi nén ZIP trên Isolate nền (PERF-14).
    rawItems.clear();
    sourceMap.clear();

    final bytes = await buildEpubBytesInIsolate(
      bookId: book.id,
      title: book.title,
      author: book.author.isNotEmpty ? book.author : 'Khuyết danh',
      description: book.intro,
      chapters: epubChapters,
    );

    final safeName = sanitizeFileName(book.title);
    return EpubExportResult(
      bytes: bytes,
      chapterCount: epubChapters.length,
      suggestedFileName: '$safeName.epub',
    );
  }

  /// Dựng và nén tệp EPUB 3.0 trong background Isolate (`Isolate.run`) để không khóa UI thread (PERF-14).
  static Future<Uint8List> buildEpubBytesInIsolate({
    required String bookId,
    required String title,
    required String author,
    required List<EpubChapterInput> chapters,
    String description = '',
    String language = 'vi',
  }) {
    return Isolate.run(
      () => buildEpubBytes(
        bookId: bookId,
        title: title,
        author: author,
        chapters: chapters,
        description: description,
        language: language,
      ),
    );
  }

  /// Xuất truyện thành tệp `.epub` trên bộ nhớ cục bộ.
  static Future<EpubExportResult> exportBookToFile({
    required BookRepository repo,
    required String bookId,
    Directory? outputDir,
    bool applyReplaceRules = true,
  }) async {
    final result = await exportBookToBytes(
      repo: repo,
      bookId: bookId,
      applyReplaceRules: applyReplaceRules,
    );
    final dir = await _resolveExportDir(outputDir);
    final outFile = File(p.join(dir.path, result.suggestedFileName));
    final tmpFile =
        File('${outFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}');
    try {
      await tmpFile.writeAsBytes(result.bytes, flush: true);
      // Dart thay thế tệp đích khi rename; một số hệ thống Windows cần xóa trước.
      try {
        await tmpFile.rename(outFile.path);
      } on FileSystemException {
        if (!await outFile.exists()) rethrow;
        await outFile.delete();
        await tmpFile.rename(outFile.path);
      }
    } catch (_) {
      if (await tmpFile.exists()) await tmpFile.delete();
      rethrow;
    }
    return EpubExportResult(
      bytes: result.bytes,
      chapterCount: result.chapterCount,
      suggestedFileName: result.suggestedFileName,
      savedFilePath: outFile.path,
    );
  }

  /// Tạo byte EPUB 3.0 hợp lệ từ metadata & danh sách chương (thuần Dart, dễ unit test).
  static Uint8List buildEpubBytes({
    required String bookId,
    required String title,
    required String author,
    required List<EpubChapterInput> chapters,
    String description = '',
    String language = 'vi',
  }) {
    final nowIso =
        '${DateTime.now().toUtc().toIso8601String().split('.').first}Z';
    final safeId = 'urn:opennovelai:${_xmlEscape(bookId)}';

    final entries = <_ZipEntry>[
      // Theo chuẩn OCF EPUB 3.0: `mimetype` BẮT BUỘC là entry đầu tiên và KHÔNG nén (STORE).
      _ZipEntry(
        name: 'mimetype',
        data: Uint8List.fromList(utf8.encode('application/epub+zip')),
        compress: false,
      ),
      _ZipEntry(
        name: 'META-INF/container.xml',
        data: Uint8List.fromList(
          utf8.encode('''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
'''),
        ),
      ),
      _ZipEntry(
        name: 'OEBPS/style.css',
        data: Uint8List.fromList(
          utf8.encode('''body { font-family: serif; line-height: 1.65; margin: 1em; }
h1 { font-size: 1.35em; margin-bottom: 1em; }
p { text-indent: 1.2em; margin: 0 0 0.8em 0; }
'''),
        ),
      ),
    ];

    final manifestBuf = StringBuffer()
      ..writeln(
        '    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
      )
      ..writeln(
        '    <item id="css" href="style.css" media-type="text/css"/>',
      );
    final spineBuf = StringBuffer();
    final navItemsBuf = StringBuffer();

    for (var i = 0; i < chapters.length; i++) {
      final ch = chapters[i];
      final numStr = '${i + 1}'.padLeft(4, '0');
      final fileName = 'ch_$numStr.xhtml';
      final itemId = 'ch_$numStr';

      manifestBuf.writeln(
        '    <item id="$itemId" href="$fileName" media-type="application/xhtml+xml"/>',
      );
      spineBuf.writeln('    <itemref idref="$itemId"/>');
      navItemsBuf.writeln(
        '      <li><a href="$fileName">${_xmlEscape(ch.title)}</a></li>',
      );

      final bodyParas = ch.paragraphs
          .map((para) => '  <p>${_xmlEscape(para)}</p>')
          .join('\n');
      final xhtml = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="${_xmlEscape(language)}">
<head>
  <meta charset="utf-8"/>
  <title>${_xmlEscape(ch.title)}</title>
  <link rel="stylesheet" type="text/css" href="style.css"/>
</head>
<body>
  <h1>${_xmlEscape(ch.title)}</h1>
$bodyParas
</body>
</html>
''';
      entries.add(
        _ZipEntry(
          name: 'OEBPS/$fileName',
          data: Uint8List.fromList(utf8.encode(xhtml)),
        ),
      );
    }

    final navXhtml = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="${_xmlEscape(language)}">
<head>
  <meta charset="utf-8"/>
  <title>Mục lục — ${_xmlEscape(title)}</title>
  <link rel="stylesheet" type="text/css" href="style.css"/>
</head>
<body>
  <nav epub:type="toc" id="toc">
    <h1>${_xmlEscape(title)}</h1>
    <ol>
$navItemsBuf    </ol>
  </nav>
</body>
</html>
''';
    entries.add(
      _ZipEntry(
        name: 'OEBPS/nav.xhtml',
        data: Uint8List.fromList(utf8.encode(navXhtml)),
      ),
    );

    final descTag = description.trim().isNotEmpty
        ? '    <dc:description>${_xmlEscape(description.trim())}</dc:description>\n'
        : '';
    final opf = '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="bookid">$safeId</dc:identifier>
    <dc:title>${_xmlEscape(title)}</dc:title>
    <dc:creator>${_xmlEscape(author)}</dc:creator>
    <dc:language>${_xmlEscape(language)}</dc:language>
$descTag    <meta property="dcterms:modified">$nowIso</meta>
  </metadata>
  <manifest>
$manifestBuf  </manifest>
  <spine>
$spineBuf  </spine>
</package>
''';
    entries.add(
      _ZipEntry(
        name: 'OEBPS/content.opf',
        data: Uint8List.fromList(utf8.encode(opf)),
      ),
    );

    return _encodeZip(entries);
  }

  static Future<Directory> _resolveExportDir(Directory? customDir) async {
    if (customDir != null) {
      if (!await customDir.exists()) {
        await customDir.create(recursive: true);
      }
      return customDir;
    }
    final String baseDir;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      baseDir = await databaseFactoryFfi.getDatabasesPath();
    } else {
      baseDir = await sqflite.getDatabasesPath();
    }
    final dir = Directory(p.join(baseDir, 'exports'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Tên tệp tương thích Windows, kể cả tên thiết bị có phần mở rộng.
  static String sanitizeFileName(String raw) {
    var cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'^[._\s]+|[._\s]+$'), '');
    if (cleaned.length > 64) cleaned = cleaned.substring(0, 64);
    cleaned = cleaned.replaceAll(RegExp(r'[._\s]+$'), '');
    if (cleaned.isEmpty) return 'opennovelai_book';
    final base = cleaned.split('.').first.toUpperCase();
    if (RegExp(r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$').hasMatch(base)) {
      cleaned = 'book_$cleaned';
    }
    if (cleaned.length > 64) cleaned = cleaned.substring(0, 64);
    return cleaned.replaceAll(RegExp(r'[._\s]+$'), '');
  }

  static String _xmlEscape(String input) {
    return input
        .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'), '')
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static Uint8List _encodeZip(List<_ZipEntry> entries) {
    final out = BytesBuilder(copy: false);
    final centralDir = BytesBuilder(copy: false);
    final deflate = ZLibCodec(raw: true);
    var offset = 0;

    for (final entry in entries) {
      final nameBytes = Uint8List.fromList(utf8.encode(entry.name));
      final uncompressed = entry.data;
      final crc = _crc32(uncompressed);
      final compressed = entry.compress
          ? Uint8List.fromList(deflate.encode(uncompressed))
          : uncompressed;
      final method = entry.compress ? 8 : 0;

      // Local File Header (30 bytes + name)
      final lfh = ByteData(30);
      lfh.setUint32(0, 0x04034b50, Endian.little);
      lfh.setUint16(4, 20, Endian.little); // version needed: 2.0
      lfh.setUint16(6, 0x0800, Endian.little); // UTF-8 filename flag
      lfh.setUint16(8, method, Endian.little);
      lfh.setUint16(10, 0, Endian.little); // mod time
      lfh.setUint16(12, 0, Endian.little); // mod date
      lfh.setUint32(14, crc, Endian.little);
      lfh.setUint32(18, compressed.length, Endian.little);
      lfh.setUint32(22, uncompressed.length, Endian.little);
      lfh.setUint16(26, nameBytes.length, Endian.little);
      lfh.setUint16(28, 0, Endian.little); // extra len

      out.add(lfh.buffer.asUint8List());
      out.add(nameBytes);
      out.add(compressed);

      // Central Directory Header (46 bytes + name)
      final cdh = ByteData(46);
      cdh.setUint32(0, 0x02014b50, Endian.little);
      cdh.setUint16(4, 20, Endian.little); // version made by
      cdh.setUint16(6, 20, Endian.little); // version needed
      cdh.setUint16(8, 0x0800, Endian.little); // UTF-8 flag
      cdh.setUint16(10, method, Endian.little);
      cdh.setUint16(12, 0, Endian.little);
      cdh.setUint16(14, 0, Endian.little);
      cdh.setUint32(16, crc, Endian.little);
      cdh.setUint32(20, compressed.length, Endian.little);
      cdh.setUint32(24, uncompressed.length, Endian.little);
      cdh.setUint16(28, nameBytes.length, Endian.little);
      cdh.setUint16(30, 0, Endian.little);
      cdh.setUint16(32, 0, Endian.little);
      cdh.setUint16(34, 0, Endian.little);
      cdh.setUint16(36, 0, Endian.little);
      cdh.setUint32(38, 0, Endian.little);
      cdh.setUint32(42, offset, Endian.little);

      centralDir.add(cdh.buffer.asUint8List());
      centralDir.add(nameBytes);

      offset += 30 + nameBytes.length + compressed.length;
    }

    final cdBytes = centralDir.toBytes();
    out.add(cdBytes);

    // End of Central Directory Record (22 bytes)
    final eocd = ByteData(22);
    eocd.setUint32(0, 0x06054b50, Endian.little);
    eocd.setUint16(4, 0, Endian.little);
    eocd.setUint16(6, 0, Endian.little);
    eocd.setUint16(8, entries.length, Endian.little);
    eocd.setUint16(10, entries.length, Endian.little);
    eocd.setUint32(12, cdBytes.length, Endian.little);
    eocd.setUint32(16, offset, Endian.little);
    eocd.setUint16(20, 0, Endian.little);
    out.add(eocd.buffer.asUint8List());

    return out.toBytes();
  }

  static final List<int> _crcTable = List<int>.generate(256, (i) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    return c & 0xFFFFFFFF;
  });

  static int _crc32(Uint8List data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc = _crcTable[(crc ^ byte) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

class _ZipEntry {
  const _ZipEntry({
    required this.name,
    required this.data,
    this.compress = true,
  });

  final String name;
  final Uint8List data;
  final bool compress;
}
