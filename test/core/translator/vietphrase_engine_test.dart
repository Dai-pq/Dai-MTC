import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/translator/simple_zip_reader.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';
import 'package:open_novel_ai/core/translator/vietphrase_dictionary_store.dart';
import 'package:open_novel_ai/core/translator/vietphrase_engine.dart';

/// Tạo gói ZIP hợp lệ trong bộ nhớ để test cả STORED (0) và DEFLATE (8).
Uint8List _buildTestZip(
  Map<String, List<int>> files, {
  bool deflate = false,
}) {
  final localChunks = <int>[];
  final centralChunks = <int>[];
  var entryCount = 0;

  void writeUint16(List<int> out, int v) {
    out
      ..add(v & 0xFF)
      ..add((v >> 8) & 0xFF);
  }

  void writeUint32(List<int> out, int v) {
    out
      ..add(v & 0xFF)
      ..add((v >> 8) & 0xFF)
      ..add((v >> 16) & 0xFF)
      ..add((v >> 24) & 0xFF);
  }

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final raw = entry.value;
    final payload = deflate ? ZLibCodec(raw: true).encode(raw) : raw;
    final method = deflate ? 8 : 0;
    final localOffset = localChunks.length;

    // Local File Header
    writeUint32(localChunks, 0x04034b50);
    writeUint16(localChunks, 20);
    writeUint16(localChunks, 0);
    writeUint16(localChunks, method);
    writeUint16(localChunks, 0);
    writeUint16(localChunks, 0);
    writeUint32(localChunks, 0);
    writeUint32(localChunks, payload.length);
    writeUint32(localChunks, raw.length);
    writeUint16(localChunks, nameBytes.length);
    writeUint16(localChunks, 0);
    localChunks
      ..addAll(nameBytes)
      ..addAll(payload);

    // Central Directory Header
    writeUint32(centralChunks, 0x02014b50);
    writeUint16(centralChunks, 20);
    writeUint16(centralChunks, 20);
    writeUint16(centralChunks, 0);
    writeUint16(centralChunks, method);
    writeUint16(centralChunks, 0);
    writeUint16(centralChunks, 0);
    writeUint32(centralChunks, 0);
    writeUint32(centralChunks, payload.length);
    writeUint32(centralChunks, raw.length);
    writeUint16(centralChunks, nameBytes.length);
    writeUint16(centralChunks, 0);
    writeUint16(centralChunks, 0);
    writeUint16(centralChunks, 0);
    writeUint16(centralChunks, 0);
    writeUint32(centralChunks, 0);
    writeUint32(centralChunks, localOffset);
    centralChunks.addAll(nameBytes);
    entryCount++;
  }

  final cdOffset = localChunks.length;
  final out = <int>[...localChunks, ...centralChunks];
  // End of Central Directory
  writeUint32(out, 0x06054b50);
  writeUint16(out, 0);
  writeUint16(out, 0);
  writeUint16(out, entryCount);
  writeUint16(out, entryCount);
  writeUint32(out, centralChunks.length);
  writeUint32(out, cdOffset);
  writeUint16(out, 0);
  return Uint8List.fromList(out);
}

class _FakeUrlAdapter implements HttpClientAdapter {
  _FakeUrlAdapter(this._responses);

  final Map<String, Uint8List> _responses;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = _responses[options.uri.toString()];
    if (data == null) {
      return ResponseBody.fromString('Not Found', 404);
    }
    return ResponseBody.fromBytes(data, 200);
  }
}

void main() {
  group('VietPhraseEngine Offline (GĐ 16.2 / v0.5)', () {
    test('parses standard VietPhrase key=val1/val2 format cleanly', () {
      const sample = '\uFEFF# comment line\n'
          '// another comment\n'
          '青风剑诀=Thanh Phong Kiếm Quyết/Thanh Phong Kiếm Pháp\n'
          '沧澜宗 = Thương Lan Tông\n'
          'invalid_line_without_equals\n';
      final parsed = VietPhraseDictionary.parseKeyValueText(sample);
      expect(parsed['青风剑诀'], 'Thanh Phong Kiếm Quyết');
      expect(parsed['沧澜宗'], 'Thương Lan Tông');
      expect(parsed.length, 2);
    });

    test('applies longest-match-first priority: Glossary > Names > VietPhrase > HanViet', () async {
      final dict = VietPhraseDictionary(
        names: const {'陆清羽': 'Lục Thanh Vũ'},
        vietPhrase: const {
          '青风剑诀': 'Thanh Phong Kiếm Quyết',
          '运转': 'vận chuyển',
          '大殿': 'đại điện',
        },
        hanViet: const {'内': 'nội'},
      );
      final engine = VietPhraseEngine(dictionary: dict);
      expect(engine.requiresApiKey, isFalse);
      expect(engine.engineId, 'vietphrase:offline');

      final pipeline = TranslationPipeline(engine: engine);
      final res = await pipeline.translateChapter(
        const TranslationRequest(
          rawTitle: '第一章 沧澜宗',
          paragraphs: [
            '陆清羽冷哼一声：“区区筑基初期！”',
            '他在大殿内运转灵力。',
          ],
          sourceLang: 'zh',
          glossary: [
            TranslationTerm(src: '沧澜宗', vi: 'Thương Lan Tiên Tông', type: 'org'),
            TranslationTerm(src: '陆清羽', vi: 'Lục Sư Tỷ', type: 'char_f'),
          ],
        ),
      );

      expect(res.tokensIn, 0);
      expect(res.tokensOut, 0);
      expect(res.warnings, isEmpty);
      expect(res.translatedTitle, contains('Thương Lan Tiên Tông'));
      // Glossary ("Lục Sư Tỷ") ghi đè Names ("Lục Thanh Vũ")
      expect(res.paragraphs[0], contains('Lục Sư Tỷ'));
      expect(res.paragraphs[0], contains('Trúc Cơ sơ kỳ'));
      expect(res.paragraphs[1], contains('đại điện'));
      expect(res.paragraphs[1], contains('vận chuyển'));
      expect(res.paragraphs[1], contains('linh lực'));
    });

    test('VietPhraseDictionaryStore persists and reloads user dictionary files', () async {
      final tempDir = await Directory.systemTemp.createTemp('vp_store_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = VietPhraseDictionaryStore(customDirectory: tempDir);
      final savedNames = await store.saveLayerText(
        VietPhraseLayer.names,
        '沈墨渊=Thẩm Mặc Uyên\n顾寒霜=Cố Hàn Sương\n',
      );
      expect(savedNames, 2);

      final stats = await store.loadStats();
      expect(stats.namesCount, 2);
      expect(stats.total, 2);

      final dict = await store.loadDictionary();
      expect(dict.translateText('沈墨渊'), 'Thẩm Mặc Uyên');

      await store.clearAll();
      final afterClear = await store.loadStats();
      expect(afterClear.total, 0);
    });
  });

  group('QuickTranslator Offline Filter Upgrade (LuatNhan, Grammar, RAM Cache, ZIP/URL)', () {
    test('converts Chinese numerals in chapter/volume headers cleanly', () {
      expect(VietPhraseDictionary.parseChineseNumber('十二'), 12);
      expect(VietPhraseDictionary.parseChineseNumber('一百零八'), 108);
      expect(VietPhraseDictionary.parseChineseNumber('三千五百二十一'), 3521);

      final dict = VietPhraseDictionary();
      expect(dict.translateText('第十二章 秘境'), 'Chương 12 bí cảnh');
      expect(dict.translateText('第一百零八回'), 'Hồi 108');
      expect(dict.translateText('第三卷 筑基期'), 'Quyển 3 Trúc Cơ kỳ');
    });

    test('applies LuatNhan {0}/{1} rules with recursive Trie translation and respects punctuation boundary', () {
      final dict = VietPhraseDictionary(
        luatNhan: const {
          '被{0}斩成两半': 'bị {0} chém làm hai nửa',
        },
        vietPhrase: const {
          '玄铁剑': 'Huyền Thiết Kiếm',
        },
      );

      expect(dict.translateText('最强大的'), 'Cường đại nhất');
      expect(dict.translateText('越快越强'), 'Càng nhanh càng mạnh');
      expect(dict.translateText('雷之力'), 'Chi lực lôi');
      expect(
        dict.translateText('被玄铁剑斩成两半'),
        'Bị Huyền Thiết Kiếm chém làm hai nửa',
      );
      // Không cho phép biến {0} vượt qua dấu câu.
      final bounded = dict.translateText('最，强大的');
      expect(bounded, isNot('Cường đại nhất'));
    });

    test('reorders pronoun possessive and adjusts styleLevel & metadata helper', () {
      final dict = VietPhraseDictionary();
      expect(dict.translateText('他的长剑'), 'Trường kiếm của hắn');
      expect(dict.translateText('我的丹田'), 'Đan điền của ta');
      // Ranh giới từ Unicode tiếng Việt với từ có dấu ("đã", "đang", "ở", "là").
      expect(
        dict.translateText('他的长剑已经突破'),
        'Trường kiếm của hắn đã đột phá',
      );

      // styleLevel 1 thuần Việt hơn ở các cụm Hán-Việt cơ bản.
      expect(dict.translateText('雷之力', styleLevel: 1), 'Sức mạnh lôi');
      expect(dict.translateText('雷之力', styleLevel: 2), 'Chi lực lôi');

      // translateMetadata giữ nguyên văn bản tiếng Việt thuần không chứa CJK.
      const vnTitle = 'Đấu Phá Thương Khung — Ngoại Truyện';
      expect(dict.translateMetadata(vnTitle), vnTitle);
      expect(dict.translateMetadata('沧澜宗秘境'), contains('bí cảnh'));
    });

    test('VietPhraseDictionaryStore caches Trie in RAM by (mtime, size) and invalidates on write', () async {
      final tempDir = await Directory.systemTemp.createTemp('vp_cache_test_');
      addTearDown(() async {
        VietPhraseDictionaryStore.clearGlobalRamCache();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = VietPhraseDictionaryStore(customDirectory: tempDir);
      await store.saveLayerText(VietPhraseLayer.names, '林远=Lâm Viễn\n');

      final first = await store.loadDictionary();
      final second = await store.loadDictionary();
      expect(identical(first, second), isTrue);

      await store.saveLayerText(
        VietPhraseLayer.luatNhan,
        '向{0}抱拳=ôm quyền hướng {0}\n',
      );
      final third = await store.loadDictionary();
      expect(identical(first, third), isFalse);
      expect(third.translateText('向林远抱拳'), 'Ôm quyền hướng Lâm Viễn');
    });

    test('SimpleZipReader extracts STORED and DEFLATE ZIPs and blocks path traversal', () {
      final zipStored = _buildTestZip(
        {
          'dict/Names.txt': utf8.encode('林远=Lâm Viễn\n'),
          'dict/LuatNhan.txt': utf8.encode('最{0}的={0} nhất\n'),
        },
        deflate: false,
      );
      expect(SimpleZipReader.isZipBytes(zipStored), isTrue);
      final extractedStored = SimpleZipReader.extractFiles(zipStored);
      expect(utf8.decode(extractedStored['dict/Names.txt']!), '林远=Lâm Viễn\n');

      final zipDeflate = _buildTestZip(
        {
          'VietPhrase.txt': utf8.encode('测试词=từ kiểm thử\n' * 20),
        },
        deflate: true,
      );
      final extractedDeflate = SimpleZipReader.extractFiles(zipDeflate);
      expect(
        utf8.decode(extractedDeflate['VietPhrase.txt']!),
        contains('测试词=từ kiểm thử'),
      );

      final maliciousZip = _buildTestZip({
        '../evil.txt': utf8.encode('hack'),
      });
      expect(
        () => SimpleZipReader.extractFiles(maliciousZip),
        throwsA(isA<FormatException>()),
      );
    });

    test('importFromUrl imports ZIP bundles and rejects non-HTTP(S) schemes', () async {
      final tempDir = await Directory.systemTemp.createTemp('vp_url_test_');
      addTearDown(() async {
        VietPhraseDictionaryStore.clearGlobalRamCache();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = VietPhraseDictionaryStore(customDirectory: tempDir);
      expect(
        () => store.importFromUrl('file:///etc/passwd'),
        throwsA(isA<FormatException>()),
      );

      final bundle = _buildTestZip(
        {
          'pack/Names.txt': utf8.encode('韩立=Hàn Lập\n'),
          'pack/LuatNhan.txt': utf8.encode('以{0}御剑=lấy {0} ngự kiếm\n'),
          'pack/VietPhrase.txt': utf8.encode('青竹蜂云剑=Thanh Trúc Phong Vân Kiếm\n'),
          'pack/ChinesePhienAmWords.txt': utf8.encode('立=lập\n'),
        },
        deflate: true,
      );
      const url = 'https://dict-fixture.invalid/quicktranslator-pack.zip';
      final dio = Dio()..httpClientAdapter = _FakeUrlAdapter({url: bundle});
      addTearDown(dio.close);

      final res = await store.importFromUrl(url, dio: dio);
      expect(res.importedFiles.length, 4);
      expect(res.totalEntries, 4);

      final stats = await store.loadStats();
      expect(stats.namesCount, 1);
      expect(stats.luatNhanCount, 1);
      expect(stats.vietPhraseCount, 1);
      expect(stats.hanVietCount, 1);

      final dict = await store.loadDictionary();
      expect(dict.translateText('韩立'), 'Hàn Lập');
      expect(dict.translateText('以灵力御剑'), 'Lấy linh lực ngự kiếm');
    });

    test('upsertSingleEntry appends, updates in-place preserving comments, and invalidates RAM cache',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('vp_upsert_test_');
      addTearDown(() async {
        VietPhraseDictionaryStore.clearGlobalRamCache();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final store = VietPhraseDictionaryStore(customDirectory: tempDir);
      await store.saveLayerText(
        VietPhraseLayer.names,
        '# Header comment\n韩立=Hàn Lập Cũ\n墨大夫=Mặc Đại Phu\n',
      );
      final before = await store.loadDictionary();
      expect(before.translateText('韩立'), 'Hàn Lập Cũ');

      // Cập nhật đè đúng dòng trùng key và thêm 1 dòng mới.
      await store.upsertSingleEntry(VietPhraseLayer.names, '韩立', 'Hàn Lập');
      await store.upsertSingleEntry(VietPhraseLayer.names, '南宫婉', 'Nam Cung Uyển');

      final rawFile = File('${tempDir.path}${Platform.pathSeparator}names.txt');
      final content = await rawFile.readAsString();
      expect(content, contains('# Header comment'));
      expect(content, contains('墨大夫=Mặc Đại Phu'));
      expect(content, isNot(contains('Hàn Lập Cũ')));
      expect(RegExp(r'^韩立=', multiLine: true).allMatches(content).length, 1);

      final after = await store.loadDictionary();
      expect(identical(before, after), isFalse);
      expect(after.translateText('韩立与南宫婉'), contains('Hàn Lập'));
      expect(after.translateText('韩立与南宫婉'), contains('Nam Cung Uyển'));

      // Chặn ký tự nguy hiểm & Luật Nhân sai cú pháp.
      await expectLater(
        () => store.upsertSingleEntry(VietPhraseLayer.names, 'a=b', 'x'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        () => store.upsertSingleEntry(VietPhraseLayer.luatNhan, '没有变量', 'không có biến'),
        throwsA(isA<FormatException>()),
      );
    });

    test('exports personal dictionary as ZIP pack and round-trip imports into fresh store (#3)',
        () async {
      final srcDir = await Directory.systemTemp.createTemp('vp_export_src_');
      final dstDir = await Directory.systemTemp.createTemp('vp_export_dst_');
      final outDir = await Directory.systemTemp.createTemp('vp_export_out_');
      addTearDown(() async {
        VietPhraseDictionaryStore.clearGlobalRamCache();
        for (final d in [srcDir, dstDir, outDir]) {
          if (await d.exists()) await d.delete(recursive: true);
        }
      });

      final srcStore = VietPhraseDictionaryStore(customDirectory: srcDir);
      await srcStore.saveLayerText(VietPhraseLayer.names, '韩立=Hàn Lập\n');
      await srcStore.saveLayerText(
        VietPhraseLayer.luatNhan,
        '以{0}御剑=lấy {0} ngự kiếm\n',
      );
      await srcStore.saveLayerText(
        VietPhraseLayer.vietPhrase,
        '青竹蜂云剑=Thanh Trúc Phong Vân Kiếm\n',
      );

      final exported = await srcStore.exportZipToFile(outputDir: outDir);
      expect(exported.fileCount, 3);
      expect(exported.byteLength, greaterThan(40));
      expect(File(exported.filePath).existsSync(), isTrue);

      final dstStore = VietPhraseDictionaryStore(customDirectory: dstDir);
      final imported = await dstStore.importZipFile(exported.filePath);
      expect(imported.namesCount, 1);
      expect(imported.luatNhanCount, 1);
      expect(imported.vietPhraseCount, 1);

      final dict = await dstStore.loadDictionary();
      expect(dict.translateText('韩立以青竹蜂云剑御剑'), contains('Hàn Lập'));
      expect(
        dict.translateText('韩立以青竹蜂云剑御剑'),
        contains('Thanh Trúc Phong Vân Kiếm'),
      );
    });
  });
}
