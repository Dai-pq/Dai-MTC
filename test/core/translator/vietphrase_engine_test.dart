import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';
import 'package:open_novel_ai/core/translator/vietphrase_dictionary_store.dart';
import 'package:open_novel_ai/core/translator/vietphrase_engine.dart';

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
}
