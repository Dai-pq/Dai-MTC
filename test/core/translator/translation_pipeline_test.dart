import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/openai_compatible_engine.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';

class _FakeEngine implements TranslationEngine {
  final List<TranslationRequest> calls = [];

  @override
  String get engineId => 'fake:test';

  @override
  bool get requiresApiKey => false;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    calls.add(request);
    final idx = calls.length;
    return TranslationResult(
      translatedTitle: 'Chương 1 (Dịch)',
      paragraphs: request.paragraphs
          .map((p) => '[99] Đã dịch ($idx) : đoạn ${p.length} ký tự.')
          .toList(),
      newTerms: idx == 1
          ? const [TranslationTerm(src: '灵剑', vi: 'Linh Kiếm', type: 'term')]
          : const [],
      summary: 'Tóm tắt chunk $idx',
      model: 'fake-model',
      tokensIn: 100,
      tokensOut: 60,
    );
  }

  @override
  Stream<String> translateStream(TranslationRequest request) async* {}
}

class _ScriptedEngine extends _FakeEngine {
  _ScriptedEngine(this.respond);

  final TranslationResult Function(TranslationRequest, int) respond;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    calls.add(request);
    return respond(request, calls.length);
  }
}

TranslationResult _result({
  String title = 'Chương mẫu',
  List<String> paragraphs = const ['Nội dung mẫu.'],
  String finishReason = 'stop',
  int tokensIn = 1000,
  int tokensOut = 500,
}) =>
    TranslationResult(
      translatedTitle: title,
      paragraphs: paragraphs,
      newTerms: const [],
      summary: '',
      model: 'fake',
      tokensIn: tokensIn,
      tokensOut: tokensOut,
      finishReason: finishReason,
    );

void main() {
  test('splits a single 6000-character paragraph at sentence boundaries', () {
    final pipeline = TranslationPipeline(
      engine: _FakeEngine(),
      maxCharsPerChunk: 2000,
    );
    final paragraph = '${'文' * 999}。' * 6;

    final chunks = pipeline.splitIntoChunks([paragraph]);

    expect(chunks.length, greaterThanOrEqualTo(3));
    expect(chunks.expand((chunk) => chunk).join(), paragraph);
    for (final chunk in chunks) {
      expect(chunk.join().length, lessThanOrEqualTo(2000));
      for (final part in chunk) {
        expect(part.length, lessThanOrEqualTo(2000));
        expect(part, endsWith('。'));
      }
    }
  });

  test('splits at whitespace and falls back to a hard limit', () {
    final pipeline = TranslationPipeline(
      engine: _FakeEngine(),
      maxCharsPerChunk: 20,
    );
    expect(
      pipeline.splitIntoChunks(['${'a' * 18} ${'b' * 20}']),
      [['a' * 18], ['b' * 20]],
    );
    expect(
      pipeline.splitIntoChunks(['文' * 45]),
      [['文' * 20], ['文' * 20], ['文' * 5]],
    );
  });

  for (final reason in [
    'content_filter',
    'SAFETY',
    'recitation',
    'prohibited_content',
    'blocklist',
    'length',
  ]) {
    test('does not retry empty output with finish reason $reason', () async {
      final engine = _ScriptedEngine((_, __) => _result(
            paragraphs: const [],
            finishReason: reason,
          ));
      final result = await TranslationPipeline(engine: engine).translateChapter(
        TranslationRequest(
          rawTitle: 'Tiêu đề',
          paragraphs: List.filled(30, '文'),
          sourceLang: 'zh',
        ),
      );

      expect(engine.calls, hasLength(1));
      expect(result.warnings, isNotEmpty);
      expect(result.warnings.join(), contains('không tự dịch lại'));
      expect(result.missingParagraphIndices, hasLength(30));
      expect(result.tokensIn + result.tokensOut, 1500);
    });
  }

  test('title-only retry sends a short placeholder and preserves the body',
      () async {
    final body = 'a' * 500;
    final engine = _ScriptedEngine((_, call) => _result(
          title: call == 1 ? '第一章' : 'Chương một',
          paragraphs: call == 1 ? [body] : const ['Giữ nguyên.'],
        ));

    final result = await TranslationPipeline(engine: engine).translateChapter(
      TranslationRequest(
        rawTitle: '第一章',
        paragraphs: [body],
        sourceLang: 'zh',
      ),
    );

    expect(engine.calls, hasLength(2));
    expect(engine.calls.last.paragraphs, hasLength(1));
    expect(engine.calls.last.paragraphs.single.length, lessThanOrEqualTo(20));
    expect(result.translatedTitle, 'Chương một');
    expect(result.paragraphs, [body]);
    expect(result.tokensIn + result.tokensOut, 3000);
  });

  for (final missingCount in [7, 8]) {
    test('skips abnormal output retries only above 70% empty ($missingCount/10)',
        () async {
      final engine = _ScriptedEngine((request, call) => _result(
            paragraphs: List.filled(
              call == 1 ? 10 - missingCount : request.paragraphs.length,
              'Đoạn mẫu.',
            ),
            finishReason: call == 1 ? 'length' : 'stop',
          ));

      final result = await TranslationPipeline(engine: engine).translateChapter(
        TranslationRequest(
          rawTitle: 'Tiêu đề',
          paragraphs: List.filled(10, '文'),
          sourceLang: 'zh',
        ),
      );

      expect(engine.calls, hasLength(missingCount == 7 ? 2 : 1));
      expect(result.paragraphs, hasLength(missingCount == 7 ? 10 : 2));
    });
  }

  test('preserves 1500 spent tokens when the second chunk fails', () async {
    const cause = AiEngineException('rate limit', statusCode: 429);
    final engine = _ScriptedEngine((_, call) {
      if (call == 2) throw cause;
      return _result();
    });

    await expectLater(
      TranslationPipeline(engine: engine, maxCharsPerChunk: 10)
          .translateChapter(TranslationRequest(
        rawTitle: 'Tiêu đề',
        paragraphs: ['文' * 10, '字' * 10],
        sourceLang: 'zh',
      )),
      throwsA(isA<PartialTranslationException>()
          .having((e) => e.cause, 'cause', same(cause))
          .having((e) => e.tokensIn, 'tokensIn', 1000)
          .having((e) => e.tokensOut, 'tokensOut', 500)
          .having((e) => e.totalTokens, 'totalTokens', 1500)),
    );
    expect(engine.calls, hasLength(2));
  });

  test('rethrows the original error if no tokens have been spent', () async {
    const cause = AiEngineException('rate limit', statusCode: 429);
    final engine = _ScriptedEngine((_, __) => throw cause);
    await expectLater(
      TranslationPipeline(engine: engine).translateChapter(
        const TranslationRequest(
          rawTitle: 'Tiêu đề',
          paragraphs: ['文'],
          sourceLang: 'zh',
        ),
      ),
      throwsA(same(cause)),
    );
  });

  test('chunks long 5,800-char CN chapter, filters glossary, and post-processes output',
      () async {
    final engine = _FakeEngine();
    final pipeline = TranslationPipeline(engine: engine, maxCharsPerChunk: 2600);

    // Tạo chương dài ~5.800 chữ Hán (mô phỏng chương piaotia.com)
    final p1 = '韩立' * 600; // 1.200 ký tự (chunk 1 cùng p2 = 2.400 <= 2.600)
    final p2 = '修仙' * 600; // 1.200 ký tự
    final p3 = '灵剑' * 850; // 1.700 ký tự (chunk 2)
    final p4 = '大帝' * 850; // 1.700 ký tự (chunk 3)

    final result = await pipeline.translateChapter(
      TranslationRequest(
        rawTitle: '第一章 长章测试',
        paragraphs: [p1, p2, p3, p4],
        sourceLang: 'zh',
        glossary: const [
          TranslationTerm(src: '韩立', vi: 'Hàn Lập', type: 'name'),
          TranslationTerm(src: '不存在的词', vi: 'Từ Không Có', type: 'term'),
        ],
      ),
    );

    // Phải chia làm 3 chunk vì mỗi đoạn 1.400-1.500 ký tự (max 2.600)
    expect(engine.calls.length, 3);
    // Chunk 1 chỉ nhận glossary có mặt ('韩立'), bỏ '不存在的词'
    expect(engine.calls.first.glossary.map((g) => g.src), ['韩立']);
    // Chunk 2 nhận term mới ('灵剑') được phát hiện từ chunk 1!
    expect(engine.calls[1].glossary.map((g) => g.src), contains('灵剑'));
    // Post-process gỡ `[99]` và khoảng trắng trước dấu `:`
    expect(result.paragraphs.first, startsWith('Đã dịch (1): '));
    expect(result.tokensIn, 300);
    expect(result.tokensOut, 180);
    expect(result.summary, 'Tóm tắt chunk 3');
  });

  test('postProcessParagraph fixes "tu 6" -> "tu vi" without mutating accented words or real numbers', () {
    final pipeline = TranslationPipeline(engine: _FakeEngine());

    expect(
      pipeline.postProcessParagraph('Dưới đây là bản dịch: Hắn đột phá tu 6 cảnh giới.'),
      'Hắn đột phá tu vi cảnh giới.',
    );
    expect(
      pipeline.postProcessParagraph('Tu 6 tăng mạnh sau bế quan.'),
      'Tu vi tăng mạnh sau bế quan.',
    );
    // Không được sửa nhầm từ có dấu hoặc số thật
    expect(
      pipeline.postProcessParagraph('Hắn bị giam tù 6 năm trong ngục.'),
      'Hắn bị giam tù 6 năm trong ngục.',
    );
    expect(
      pipeline.postProcessParagraph('Chiếc tủ 6 ngăn đặt góc phòng.'),
      'Chiếc tủ 6 ngăn đặt góc phòng.',
    );
  });
}
