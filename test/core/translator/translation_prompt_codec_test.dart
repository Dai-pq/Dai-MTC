import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/translator/translation_prompt_codec.dart';

void main() {
  group('TranslationPromptCodec ([1]..[n] + <<<META)', () {
    test('builds prompt with glossary and previous summary', () {
      final userPrompt = TranslationPromptCodec.buildUserPrompt(
        const TranslationRequest(
          rawTitle: '第一章 初入仙途',
          paragraphs: ['韩立走出山村。', '他回头看了一眼。'],
          sourceLang: 'zh',
          previousSummary: 'Hàn Lập rời quê nhà.',
          glossary: [
            TranslationTerm(src: '韩立', vi: 'Hàn Lập', type: 'name'),
          ],
        ),
      );
      expect(userPrompt, contains('韩立 => Hàn Lập (name)'));
      expect(userPrompt, contains('Hàn Lập rời quê nhà.'));
      expect(userPrompt, contains('[1] 韩立走出山村。'));
      expect(userPrompt, contains('[2] 他回头看了一眼。'));
    });

    test('parses valid [1]..[n] + <<<META response', () {
      const output = '''
TITLE: Chương 1: Bước vào tiên đồ
[1] Hàn Lập bước ra khỏi sơn thôn.
[2] Hắn quay đầu nhìn lại một cái.
<<<META
{"summary":"Hàn Lập rời làng bắt đầu tu tiên.","terms":[{"src":"七玄门","vi":"Thất Huyền Môn","type":"place"}]}
META>>>
''';
      final parsed = TranslationPromptCodec.parseResponse(
        output,
        fallbackTitle: 'Fallback',
      );
      expect(parsed.translatedTitle, 'Chương 1: Bước vào tiên đồ');
      expect(parsed.paragraphs, [
        'Hàn Lập bước ra khỏi sơn thôn.',
        'Hắn quay đầu nhìn lại một cái.',
      ]);
      expect(parsed.summary, 'Hàn Lập rời làng bắt đầu tu tiên.');
      expect(parsed.newTerms.length, 1);
      expect(parsed.newTerms.first.vi, 'Thất Huyền Môn');
    });

    test('gracefully recovers paragraphs even when <<<META JSON is truncated', () {
      const truncated = '''
TITLE: Chương 2: Thử thách
[1] Đoạn một vẫn nguyên vẹn.
[2] Đoạn hai vẫn nguyên vẹn.
<<<META
{"summary":"Bị cắt cụt giữa chừng...
''';
      final parsed = TranslationPromptCodec.parseResponse(
        truncated,
        fallbackTitle: 'Fallback',
      );
      expect(parsed.translatedTitle, 'Chương 2: Thử thách');
      expect(parsed.paragraphs.length, 2);
      expect(parsed.summary, isEmpty);
      expect(parsed.newTerms, isEmpty);
    });
  });
}
