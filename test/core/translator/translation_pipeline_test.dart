import 'package:flutter_test/flutter_test.dart';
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

void main() {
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
