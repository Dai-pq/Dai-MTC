import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';
import 'package:open_novel_ai/core/translator/translation_prompt_codec.dart';
import 'package:open_novel_ai/core/translator/translation_quality_checker.dart';

class _ScriptedEngine implements TranslationEngine {
  _ScriptedEngine(this._handler);

  final Future<TranslationResult> Function(
    TranslationRequest request,
    int callIndex,
  ) _handler;

  final List<TranslationRequest> calls = [];

  @override
  String get engineId => 'fake:scripted';

  @override
  bool get requiresApiKey => false;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    calls.add(request);
    return _handler(request, calls.length);
  }

  @override
  Stream<String> translateStream(TranslationRequest request) async* {}
}

void main() {
  group('TranslationQualityChecker (Chặng A3)', () {
    test('detects abnormal finish_reason values and allows stop/null', () {
      expect(TranslationQualityChecker.isAbnormalFinishReason(null), isFalse);
      expect(TranslationQualityChecker.isAbnormalFinishReason(''), isFalse);
      expect(TranslationQualityChecker.isAbnormalFinishReason('stop'), isFalse);
      expect(TranslationQualityChecker.isAbnormalFinishReason('STOP'), isFalse);

      expect(
        TranslationQualityChecker.isAbnormalFinishReason('length'),
        isTrue,
      );
      expect(
        TranslationQualityChecker.isAbnormalFinishReason('content_filter'),
        isTrue,
      );
      expect(
        TranslationQualityChecker.isAbnormalFinishReason('safety'),
        isTrue,
      );
      expect(
        TranslationQualityChecker.isAbnormalFinishReason('recitation'),
        isTrue,
      );
    });

    test('detects leaked CJK, Hangul, Arabic, and replacement characters', () {
      final cjk = TranslationQualityChecker.inspectText(
        'Hắn vâng lệnh sư门 và vung cự剑 lên.',
      );
      expect(cjk.hasIssue, isTrue);
      expect(cjk.foreignScriptTokens, containsAll(['sư门', 'cự剑']));

      final arabic = TranslationQualityChecker.inspectText(
        'Trong tình thế khóيني này không thể rút lui.',
      );
      expect(arabic.hasIssue, isTrue);
      expect(arabic.foreignScriptTokens, ['khóيني']);

      final hangul = TranslationQualityChecker.inspectText(
        'Sát khí từ thanh 검기 bùng phát dữ dội.',
      );
      expect(hangul.hasIssue, isTrue);
      expect(hangul.foreignScriptTokens, ['검기']);

      final replacement = TranslationQualityChecker.inspectText(
        'Văn bản bị lỗi ký tự \uFFFD ở cuối.',
      );
      expect(replacement.hasIssue, isTrue);
      expect(replacement.foreignScriptTokens, contains('\uFFFD'));
    });

    test('detects garbled Vietnamese syllables like tiaán, nhưết, and double tones', () {
      final issue1 = TranslationQualityChecker.inspectText(
        'Đáy mắt cô lóe lên một tiaán thưởng nhẹ.',
      );
      expect(issue1.hasIssue, isTrue);
      expect(issue1.garbledVietnameseTokens, ['tiaán']);

      final issue2 = TranslationQualityChecker.inspectText(
        'Tên hắn thanh lãnh nhưết giữa mùa đông.',
      );
      expect(issue2.hasIssue, isTrue);
      expect(issue2.garbledVietnameseTokens, ['nhưết']);

      final doubleTone = TranslationQualityChecker.inspectText(
        'Ánh kiếm lóe hòá trong đêm.',
      );
      expect(doubleTone.hasIssue, isTrue);
      expect(doubleTone.garbledVietnameseTokens, ['hòá']);
    });

    test('does NOT false-positive on loanwords, romanized names, or valid Vietnamese diphthongs', () {
      const cleanSamples = [
        'Trước cổng cấp S, Kang Do-hyun và Yoon Seo-yeon chuẩn bị vào Dungeon.',
        'Đội trưởng Guild ra lệnh tấn công phòng Boss trong đợt Raid tối nay.',
        'Người thợ săn S-rank mở bảng Status, kiểm tra Skill và chỉ số Mana.',
        'Tuyết rơi trắng xóa, người thiếu niên lưu lại mưu kế cứu hữu nhân khỏi quốc nạn.',
        'Hòa khí, khóa cửa, thủy triều, cường độ, thưởng ngoạn, giữa giếng, khuỷu tay, chuyện quyền lực.',
        'Giao thức HTTP, API Key, JSON và HTML đều hoạt động ổn định.',
      ];

      for (final sample in cleanSamples) {
        final issue = TranslationQualityChecker.inspectText(sample);
        expect(
          issue.hasIssue,
          isFalse,
          reason: 'Báo nhầm trên câu sạch: "$sample" -> '
              'foreign=${issue.foreignScriptTokens}, garbled=${issue.garbledVietnameseTokens}',
        );
      }
    });
  });

  group('TranslationPromptCodec missing paragraph detection', () {
    test('reports missing 1-based paragraph indices when model skips [2]', () {
      const raw = '''
TITLE: Chương 5
[1] Đoạn một đầy đủ.
[3] Đoạn ba đầy đủ.
<<<META
{"summary":"Tóm tắt","terms":[]}
META>>>
''';
      final parsed = TranslationPromptCodec.parseResponse(
        raw,
        fallbackTitle: 'Fallback',
        expectedParagraphCount: 3,
      );
      expect(parsed.missingParagraphIndices, [2]);
      expect(parsed.paragraphs.length, 3);
      expect(parsed.paragraphs[0], 'Đoạn một đầy đủ.');
      expect(parsed.paragraphs[1], isEmpty);
      expect(parsed.paragraphs[2], 'Đoạn ba đầy đủ.');
    });
  });

  group('TranslationPipeline targeted single retry & warnings (Chặng A3)', () {
    test('retries ONLY defective/missing paragraphs once and succeeds cleanly', () async {
      final engine = _ScriptedEngine((req, callIndex) async {
        if (callIndex == 1) {
          // Đoạn 1 sạch, đoạn 2 bị thiếu (rỗng), đoạn 3 dính chữ Hán "sư门"
          return const TranslationResult(
            translatedTitle: 'Chương 10',
            paragraphs: [
              'Đoạn một dịch chuẩn xác.',
              '',
              'Hắn phụng mệnh sư门 đi điều tra.',
            ],
            newTerms: [],
            summary: 'Tóm tắt 1',
            model: 'fake',
            tokensIn: 100,
            tokensOut: 80,
            finishReason: 'stop',
            missingParagraphIndices: [2],
          );
        }
        // Lần gọi thứ 2 chỉ nhận đúng 2 đoạn lỗi (đoạn 2 và đoạn 3)
        return const TranslationResult(
          translatedTitle: 'Chương 10',
          paragraphs: [
            'Đoạn hai đã được dịch bổ sung đầy đủ.',
            'Hắn phụng mệnh sư môn đi điều tra.',
          ],
          newTerms: [],
          summary: '',
          model: 'fake',
          tokensIn: 40,
          tokensOut: 35,
          finishReason: 'stop',
        );
      });

      final pipeline = TranslationPipeline(engine: engine);
      final result = await pipeline.translateChapter(
        const TranslationRequest(
          rawTitle: '第十章',
          paragraphs: ['原文一', '原文二', '原文三'],
          sourceLang: 'zh',
        ),
      );

      expect(engine.calls.length, 2);
      // Lần retry chỉ gửi đúng 2 đoạn lỗi, KHÔNG dịch lại đoạn 1 đã sạch
      expect(engine.calls[1].paragraphs, ['原文二', '原文三']);
      expect(result.paragraphs, [
        'Đoạn một dịch chuẩn xác.',
        'Đoạn hai đã được dịch bổ sung đầy đủ.',
        'Hắn phụng mệnh sư môn đi điều tra.',
      ]);
      expect(result.warnings, isEmpty);
      expect(result.missingParagraphIndices, isEmpty);
      expect(result.tokensIn, 140);
      expect(result.tokensOut, 115);
    });

    test('caps retry at 1, keeps original translation without deleting chars, and emits warnings', () async {
      final engine = _ScriptedEngine((req, callIndex) async {
        if (callIndex == 1) {
          return const TranslationResult(
            translatedTitle: 'Chương 11',
            paragraphs: [
              'Đoạn một sạch sẽ.',
              'Đáy mắt lóe lên tiaán thưởng và khí息 lạnh lẽo.',
            ],
            newTerms: [],
            summary: 'Tóm tắt',
            model: 'fake',
            tokensIn: 90,
            tokensOut: 70,
            finishReason: 'length',
          );
        }
        // Lần dịch lại vẫn lỗi tương tự — pipeline phải dừng (không gọi lần 3) và KHÔNG tự xóa chữ!
        return const TranslationResult(
          translatedTitle: 'Chương 11',
          paragraphs: [
            'Đáy mắt lóe lên tiaán thưởng và khí息 lạnh lẽo.',
          ],
          newTerms: [],
          summary: '',
          model: 'fake',
          tokensIn: 30,
          tokensOut: 25,
          finishReason: 'content_filter',
        );
      });

      final pipeline = TranslationPipeline(engine: engine);
      final result = await pipeline.translateChapter(
        const TranslationRequest(
          rawTitle: '第十一章',
          paragraphs: ['原文一', '原文二'],
          sourceLang: 'zh',
        ),
      );

      expect(engine.calls.length, 2); // tối đa 1 lần dịch lại
      // Giữ nguyên văn bản, tuyệt đối không tự xóa ký tự "息" hay "tiaán"
      expect(
        result.paragraphs[1],
        'Đáy mắt lóe lên tiaán thưởng và khí息 lạnh lẽo.',
      );
      expect(result.finishReason, 'content_filter');
      expect(
        result.warnings.any((w) => w.contains('length')),
        isTrue,
      );
      expect(
        result.warnings.any((w) => w.contains('content_filter')),
        isTrue,
      );
      expect(
        result.warnings.any((w) => w.contains('tiaán') || w.contains('khí息')),
        isTrue,
      );
    });
  });
}
