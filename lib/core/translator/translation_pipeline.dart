import '../ai/openai_compatible_engine.dart';
import '../ai/translation_engine.dart';
import 'glossary_matcher.dart';

/// Pipeline dịch 3 tầng theo SPEC.md & P0-4:
/// 1. Tầng 1: Lọc Glossary chỉ giữ thuật ngữ xuất hiện trong chunk hiện tại (tiết kiệm token).
/// 2. Tầng 2: Chia chunk ≤ `maxCharsPerChunk` (mặc định 2.600 ký tự) theo ranh giới đoạn + gọi `TranslationEngine`.
/// 3. Tầng 3: Hậu xử lý Regex làm sạch dấu câu & tag thừa.
class TranslationPipeline {
  const TranslationPipeline({
    required this.engine,
    this.maxCharsPerChunk = 2600,
  });

  final TranslationEngine engine;
  final int maxCharsPerChunk;

  /// Chia danh sách đoạn thành nhiều chunk không vượt quá `maxCharsPerChunk`.
  List<List<String>> splitIntoChunks(List<String> paragraphs) {
    final chunks = <List<String>>[];
    var current = <String>[];
    var currentLen = 0;

    for (final p in paragraphs) {
      final trimmed = p.trim();
      if (trimmed.isEmpty) continue;

      if (current.isNotEmpty && currentLen + trimmed.length > maxCharsPerChunk) {
        chunks.add(current);
        current = <String>[];
        currentLen = 0;
      }
      current.add(trimmed);
      currentLen += trimmed.length;
    }

    if (current.isNotEmpty) {
      chunks.add(current);
    }
    return chunks;
  }

  /// Tầng 1: Chỉ truyền các mục Glossary thực sự có mặt trong văn bản nguồn.
  /// Sử dụng Aho-Corasick Trie cho độ phức tạp tuyến tính `O(L + matches)` với truyện dài >3.000 chương.
  List<TranslationTerm> filterRelevantGlossary(
    String rawText,
    List<TranslationTerm> allTerms,
  ) {
    if (allTerms.isEmpty || rawText.isEmpty) return const [];
    return GlossaryAhoCorasickMatcher(allTerms).findMatches(rawText);
  }

  static final RegExp _preambleRegex = RegExp(
    r'^(?:dưới đây là bản dịch[^:\n]*:|bản dịch\s*:)\s*',
    caseSensitive: false,
  );

  /// Sửa lỗi dịch số La Mã "VI" -> "6" theo đúng ngữ cảnh tiếng Việt ("tu 6" -> "tu vi"),
  /// không chạm các từ có dấu như "tù 6 năm" hay "tủ 6 ngăn" (SPEC.md / P1-3).
  static final RegExp _tuSixRegex = RegExp(
    r'(?<![\p{L}\p{N}_])(t|T)u\s+6(?![\p{L}\p{N}_])',
    unicode: true,
  );

  /// Tầng 3: Hậu xử lý Regex làm sạch văn bản dịch.
  String postProcessParagraph(String text) {
    return text
        .replaceAll(RegExp(r'^\[\d+\]\s*'), '')
        .replaceFirst(_preambleRegex, '')
        .replaceAllMapped(_tuSixRegex, (m) => '${m.group(1)}u vi')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m.group(1)!)
        .trim();
  }

  Future<TranslationResult> translateChapter(
    TranslationRequest request, {
    void Function(String livePreviewText)? onStreamPreview,
  }) async {
    final chunks = splitIntoChunks(request.paragraphs);
    if (chunks.isEmpty) {
      return TranslationResult(
        translatedTitle: request.rawTitle,
        paragraphs: const [],
        newTerms: const [],
        summary: '',
        model: engine.engineId,
        tokensIn: 0,
        tokensOut: 0,
      );
    }

    var translatedTitle = request.rawTitle;
    final allParagraphs = <String>[];
    final discoveredTerms = <String, TranslationTerm>{};
    final runningGlossary = List<TranslationTerm>.from(request.glossary);
    var runningSummary = request.previousSummary;
    var lastSummary = '';
    var totalTokensIn = 0;
    var totalTokensOut = 0;
    var usedModel = engine.engineId;

    for (var i = 0; i < chunks.length; i++) {
      final chunkParagraphs = chunks[i];
      final joinedRaw = '${i == 0 ? request.rawTitle : ''}\n${chunkParagraphs.join('\n')}';
      final relevantGlossary = filterRelevantGlossary(joinedRaw, runningGlossary);

      final chunkReq = TranslationRequest(
        rawTitle: i == 0 ? request.rawTitle : translatedTitle,
        paragraphs: chunkParagraphs,
        sourceLang: request.sourceLang,
        genreHint: request.genreHint,
        previousSummary: runningSummary,
        glossary: relevantGlossary,
      );

      final TranslationResult chunkRes;
      if (onStreamPreview != null && engine is OpenAiCompatibleEngine) {
        final donePrefix = allParagraphs.join('\n\n');
        chunkRes = await (engine as OpenAiCompatibleEngine).translateWithStream(
          chunkReq,
          onDelta: (chunkPreview) {
            final combined = donePrefix.isEmpty
                ? chunkPreview
                : '$donePrefix\n\n$chunkPreview';
            onStreamPreview(combined);
          },
        );
      } else {
        chunkRes = await engine.translate(chunkReq);
      }

      if (i == 0 && chunkRes.translatedTitle.isNotEmpty) {
        translatedTitle = postProcessParagraph(chunkRes.translatedTitle);
      }
      for (final p in chunkRes.paragraphs) {
        final cleaned = postProcessParagraph(p);
        if (cleaned.isNotEmpty) allParagraphs.add(cleaned);
      }
      for (final term in chunkRes.newTerms) {
        if (!discoveredTerms.containsKey(term.src)) {
          discoveredTerms[term.src] = term;
          runningGlossary.add(term);
        }
      }
      if (chunkRes.summary.isNotEmpty) {
        lastSummary = chunkRes.summary;
        runningSummary = chunkRes.summary;
      }
      totalTokensIn += chunkRes.tokensIn;
      totalTokensOut += chunkRes.tokensOut;
      usedModel = chunkRes.model;
    }

    return TranslationResult(
      translatedTitle: translatedTitle,
      paragraphs: allParagraphs,
      newTerms: discoveredTerms.values.toList(),
      summary: lastSummary,
      model: usedModel,
      tokensIn: totalTokensIn,
      tokensOut: totalTokensOut,
    );
  }
}
