import '../ai/openai_compatible_engine.dart';
import '../ai/translation_engine.dart';
import 'glossary_matcher.dart';
import 'translation_prompt_codec.dart';
import 'translation_quality_checker.dart';
import 'vietphrase_engine.dart';

/// Giữ chi phí đã phát sinh khi một chunk tiếp theo thất bại.
class PartialTranslationException implements Exception {
  const PartialTranslationException({
    required this.cause,
    required this.tokensIn,
    required this.tokensOut,
  });

  final Object cause;
  final int tokensIn;
  final int tokensOut;

  int get totalTokens => tokensIn + tokensOut;
}

/// Pipeline dịch 3 tầng theo SPEC.md & Chặng A3:
/// 1. Tầng 1: Lọc Glossary chỉ giữ thuật ngữ xuất hiện trong chunk hiện tại (tiết kiệm token).
/// 2. Tầng 2: Chia chunk ≤ `maxCharsPerChunk` (mặc định 2.600 ký tự) theo ranh giới đoạn + gọi `TranslationEngine`.
/// 3. Tầng 3: Kiểm tra toàn vẹn (thiếu đoạn, `finish_reason`, chữ ngoại lai sót, âm tiết Việt hỏng),
///    dịch lại ĐÚNG các đoạn lỗi tối đa 1 lần, vẫn lỗi thì giữ nguyên bản dịch và gắn cảnh báo (không tự xóa ký tự),
///    cùng hậu xử lý Regex làm sạch dấu câu & tag thừa.
class TranslationPipeline {
  const TranslationPipeline({
    required this.engine,
    this.maxCharsPerChunk = 2600,
    this.maxDefectRetries = 1,
  });

  final TranslationEngine engine;
  final int maxCharsPerChunk;

  /// Số lần dịch lại tối đa cho các đoạn bị thiếu/lỗi ký tự (mặc định 1).
  final int maxDefectRetries;

  /// Chia danh sách đoạn thành nhiều chunk không vượt quá `maxCharsPerChunk`.
  List<List<String>> splitIntoChunks(List<String> paragraphs) {
    if (maxCharsPerChunk <= 0) {
      throw ArgumentError.value(maxCharsPerChunk, 'maxCharsPerChunk');
    }
    final chunks = <List<String>>[];
    var current = <String>[];
    var currentLen = 0;

    for (final p in paragraphs) {
      final trimmed = p.trim();
      if (trimmed.isEmpty) continue;

      for (final part in _splitLongParagraph(trimmed)) {
        if (current.isNotEmpty && currentLen + part.length > maxCharsPerChunk) {
          chunks.add(current);
          current = <String>[];
          currentLen = 0;
        }
        current.add(part);
        currentLen += part.length;
      }
    }

    if (current.isNotEmpty) {
      chunks.add(current);
    }
    return chunks;
  }

  Iterable<String> _splitLongParagraph(String text) sync* {
    var offset = 0;
    while (text.length - offset > maxCharsPerChunk) {
      final window = text.substring(offset, offset + maxCharsPerChunk);
      final sentences = RegExp(r'[。！？.!?；;]').allMatches(window);
      final spaces = RegExp(r'\s+').allMatches(window);
      final end = sentences.isNotEmpty
          ? sentences.last.end
          : spaces.isNotEmpty
              ? spaces.last.end
              : maxCharsPerChunk;
      final part = window.substring(0, end).trim();
      if (part.isNotEmpty) yield part;
      offset += end;
    }
    final tail = text.substring(offset).trim();
    if (tail.isNotEmpty) yield tail;
  }

  static bool _isRefusalFinishReason(String? reason) => const {
        'content_filter',
        'safety',
        'recitation',
        'prohibited_content',
        'blocklist',
      }.contains(reason?.trim().toLowerCase());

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

  /// Tầng 3: Hậu xử lý Regex làm sạch văn bản dịch (không bao giờ tự xóa ký tự nội dung).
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
    void Function(String statusMessage)? onStatusUpdate,
    void Function()? onGlossaryMatcherRebuilt,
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
    final chapterActiveCharacters = <String, TranslationTerm>{};
    final warnings = <String>[];
    final missingGlobalIndices = <int>[];
    String? lastAbnormalFinishReason;
    var runningSummary = request.previousSummary;
    var lastSummary = '';
    var totalTokensIn = 0;
    var totalTokensOut = 0;
    var usedModel = engine.engineId;
    var globalParaOffset = 0;

    // Cache Aho-Corasick Trie giữa các chunk & vòng retry, chỉ dựng lại khi
    // `runningGlossary` có thêm thuật ngữ mới (PERF-11).
    GlossaryAhoCorasickMatcher? cachedGlossaryMatcher;
    var cachedGlossaryLen = -1;
    List<TranslationTerm> matchRunningGlossary(String text) {
      if (runningGlossary.isEmpty || text.isEmpty) return const [];
      if (cachedGlossaryMatcher == null ||
          cachedGlossaryLen != runningGlossary.length) {
        cachedGlossaryMatcher = GlossaryAhoCorasickMatcher(runningGlossary);
        cachedGlossaryLen = runningGlossary.length;
        onGlossaryMatcherRebuilt?.call();
      }
      return cachedGlossaryMatcher!.findMatches(text);
    }

    for (var i = 0; i < chunks.length; i++) {
      final chunkParagraphs = chunks[i];
      final joinedRaw =
          '${i == 0 ? request.rawTitle : ''}\n${chunkParagraphs.join('\n')}';
      final matchedGlossary = matchRunningGlossary(joinedRaw);

      // Ghi nhận nhân vật xuất hiện trong chương và giữ xuyên suốt các chunk sau (Chặng C1)
      // để khi chunk 2 chỉ gọi tên tắt hoặc đại từ "他/她" AI vẫn khóa đúng giới tính.
      for (final term in matchedGlossary) {
        if (TranslationPromptCodec.isCharacterGlossaryType(term.type)) {
          chapterActiveCharacters[term.src] = term;
        }
      }
      final relevantGlossary = <TranslationTerm>[...matchedGlossary];
      if (i > 0 && chapterActiveCharacters.isNotEmpty) {
        final seenSrc = relevantGlossary.map((t) => t.src).toSet();
        for (final chTerm in chapterActiveCharacters.values) {
          if (seenSrc.add(chTerm.src)) {
            relevantGlossary.add(chTerm);
          }
        }
      }

      // Chặng C1: truyền tối đa 2 đoạn dịch cuối của chunk trước qua ranh giới chunk.
      final trailingContext = i > 0 && allParagraphs.isNotEmpty
          ? (allParagraphs.length <= 2
              ? List<String>.from(allParagraphs)
              : allParagraphs.sublist(allParagraphs.length - 2))
          : request.trailingContextParagraphs;

      final chunkReq = TranslationRequest(
        rawTitle: i == 0 ? request.rawTitle : translatedTitle,
        paragraphs: chunkParagraphs,
        sourceLang: request.sourceLang,
        genreHint: request.genreHint,
        previousSummary: runningSummary,
        glossary: relevantGlossary,
        styleLevel: request.styleLevel,
        trailingContextParagraphs: trailingContext,
        customInstruction: request.customInstruction,
      );

      final TranslationResult chunkRes;
      try {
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
      } catch (e) {
        if (totalTokensIn + totalTokensOut > 0) {
          throw PartialTranslationException(
            cause: e,
            tokensIn: totalTokensIn,
            tokensOut: totalTokensOut,
          );
        }
        rethrow;
      }

      totalTokensIn += chunkRes.tokensIn;
      totalTokensOut += chunkRes.tokensOut;
      usedModel = chunkRes.model;

      if (TranslationQualityChecker.isAbnormalFinishReason(
          chunkRes.finishReason)) {
        lastAbnormalFinishReason = chunkRes.finishReason;
        warnings.add(
          'AI dừng bất thường (${chunkRes.finishReason}) ở phần ${i + 1}/${chunks.length}.',
        );
      }

      if (i == 0 && chunkRes.translatedTitle.isNotEmpty) {
        translatedTitle = postProcessParagraph(chunkRes.translatedTitle);
      }

      // Chuẩn hóa danh sách đoạn đầu ra khớp 1-1 với chunkParagraphs để phát hiện thiếu & lỗi từng đoạn.
      final slots = List<String>.generate(chunkParagraphs.length, (slotIdx) {
        if (slotIdx < chunkRes.paragraphs.length) {
          return postProcessParagraph(chunkRes.paragraphs[slotIdx]);
        }
        return '';
      });
      // Giữ thêm đoạn dư (nếu model tách thêm đoạn ngoài chỉ số) để không làm mất nội dung.
      final extraTrailing = <String>[];
      if (chunkRes.paragraphs.length > chunkParagraphs.length) {
        for (var k = chunkParagraphs.length; k < chunkRes.paragraphs.length; k++) {
          final cleaned = postProcessParagraph(chunkRes.paragraphs[k]);
          if (cleaned.isNotEmpty) extraTrailing.add(cleaned);
        }
      }

      // Xác định chỉ số đoạn (0-based trong chunk) bị thiếu hoặc lỗi chữ ngoại lai/âm tiết hỏng.
      List<int> findDefectiveLocalIndices() {
        final bad = <int>[];
        for (var idx = 0; idx < slots.length; idx++) {
          final text = slots[idx];
          if (text.isEmpty ||
              TranslationQualityChecker.inspectText(text).hasIssue) {
            bad.add(idx);
          }
        }
        return bad;
      }

      final defectiveIndices =
          engine is VietPhraseEngine ? const <int>[] : findDefectiveLocalIndices();
      var titleIssue = (i == 0 && engine is! VietPhraseEngine)
          ? TranslationQualityChecker.inspectText(translatedTitle)
          : const TextIntegrityIssue();
      final skipRetry = _isRefusalFinishReason(chunkRes.finishReason) ||
          (TranslationQualityChecker.isAbnormalFinishReason(
                chunkRes.finishReason,
              ) &&
              slots.where((text) => text.isEmpty).length > slots.length * 0.7);
      if (skipRetry) {
        warnings.add(
          'AI từ chối hoặc dừng bất thường với quá nhiều đoạn trống ở phần '
          '${i + 1}/${chunks.length}; không tự dịch lại để tránh tốn thêm token. '
          'Hãy kiểm tra nội dung và cấu hình AI.',
        );
      }

      // Dịch lại ĐÚNG các đoạn bị thiếu/lỗi tối đa `maxDefectRetries` lần (mặc định 1).
      if (maxDefectRetries > 0 &&
          !skipRetry &&
          (defectiveIndices.isNotEmpty || titleIssue.hasIssue)) {
        final retryLocalIndices = List<int>.from(defectiveIndices);
        final retryRawParagraphs = retryLocalIndices.isNotEmpty
            ? [for (final idx in retryLocalIndices) chunkParagraphs[idx]]
            : const ['(chỉ dịch tiêu đề)'];

        onStatusUpdate?.call(
          'Đang dịch lại ${retryLocalIndices.length} đoạn lỗi/thiếu (tối đa 1 lần)...',
        );

        try {
          final retryRawJoin =
              '${titleIssue.hasIssue ? request.rawTitle : ''}\n${retryRawParagraphs.join('\n')}';
          final retryGlossary = matchRunningGlossary(retryRawJoin);

          final retryRes = await engine.translate(
            TranslationRequest(
              rawTitle: titleIssue.hasIssue ? request.rawTitle : translatedTitle,
              paragraphs: retryRawParagraphs,
              sourceLang: request.sourceLang,
              genreHint: request.genreHint,
              previousSummary: runningSummary,
              glossary: retryGlossary,
              styleLevel: request.styleLevel,
              trailingContextParagraphs: trailingContext,
              customInstruction: request.customInstruction,
            ),
          );
          totalTokensIn += retryRes.tokensIn;
          totalTokensOut += retryRes.tokensOut;

          if (TranslationQualityChecker.isAbnormalFinishReason(
              retryRes.finishReason)) {
            lastAbnormalFinishReason = retryRes.finishReason;
            warnings.add(
              'Lần dịch lại đoạn lỗi dừng bất thường (${retryRes.finishReason}).',
            );
          }

          if (titleIssue.hasIssue && retryRes.translatedTitle.isNotEmpty) {
            final candidateTitle =
                postProcessParagraph(retryRes.translatedTitle);
            if (candidateTitle.isNotEmpty &&
                !TranslationQualityChecker.inspectText(candidateTitle).hasIssue) {
              translatedTitle = candidateTitle;
              titleIssue = const TextIntegrityIssue();
            }
          }

          for (var j = 0; j < retryLocalIndices.length; j++) {
            if (j >= retryRes.paragraphs.length) break;
            final candidate = postProcessParagraph(retryRes.paragraphs[j]);
            if (candidate.isEmpty) continue;

            final targetSlot = retryLocalIndices[j];
            final oldText = slots[targetSlot];
            final oldIssue = TranslationQualityChecker.inspectText(oldText);
            final newIssue = TranslationQualityChecker.inspectText(candidate);

            // Chấp nhận bản dịch lại nếu lấp được đoạn thiếu, hết lỗi, hoặc ít token lỗi hơn.
            if (oldText.isEmpty ||
                !newIssue.hasIssue ||
                newIssue.allSampleTokens.length <
                    oldIssue.allSampleTokens.length) {
              slots[targetSlot] = candidate;
            }
          }

          // Cập nhật lại live preview (chế độ streaming) ngay khi vừa vá xong đoạn lỗi.
          if (onStreamPreview != null) {
            final mergedPreview = [
              ...allParagraphs,
              ...slots.where((s) => s.isNotEmpty),
              ...extraTrailing,
            ].join('\n\n');
            if (mergedPreview.isNotEmpty) {
              onStreamPreview(mergedPreview);
            }
          }
        } catch (e) {
          warnings.add(
            'Không thể dịch lại đoạn lỗi (giữ nguyên bản dịch hiện có): $e',
          );
        }
      }

      // Kiểm tra lại sau 1 lần dịch lại — TUYỆT ĐỐI KHÔNG tự xóa ký tự, chỉ giữ bản dịch & cảnh báo.
      final stillMissing = <int>[];
      final stillCorruptedParas = <int>[];
      final corruptedSamples = <String>[];

      if (i == 0 && titleIssue.hasIssue) {
        corruptedSamples.addAll(titleIssue.allSampleTokens.take(3));
        warnings.add(
          'Tiêu đề chương vẫn còn ký tự ngoại lai/âm tiết lỗi '
          '(${titleIssue.allSampleTokens.take(3).join(', ')}).',
        );
      }

      for (var idx = 0; idx < slots.length; idx++) {
        final globalIdx = globalParaOffset + idx + 1;
        final text = slots[idx];
        if (text.isEmpty) {
          stillMissing.add(globalIdx);
          missingGlobalIndices.add(globalIdx);
          continue;
        }
        final issue = engine is VietPhraseEngine
            ? const TextIntegrityIssue()
            : TranslationQualityChecker.inspectText(text);
        if (issue.hasIssue) {
          stillCorruptedParas.add(globalIdx);
          for (final tok in issue.allSampleTokens) {
            if (corruptedSamples.length < 5 && !corruptedSamples.contains(tok)) {
              corruptedSamples.add(tok);
            }
          }
        }
        allParagraphs.add(text);
      }
      allParagraphs.addAll(extraTrailing);

      if (stillMissing.isNotEmpty) {
        warnings.add(
          'Thiếu ${stillMissing.length} đoạn (đoạn ${stillMissing.join(', ')})'
          '${skipRetry || maxDefectRetries <= 0 ? '.' : ' sau khi thử dịch lại 1 lần.'}',
        );
      }
      if (stillCorruptedParas.isNotEmpty) {
        final sampleNote = corruptedSamples.isNotEmpty
            ? ' (vd: ${corruptedSamples.join(', ')})'
            : '';
        warnings.add(
          'Đoạn ${stillCorruptedParas.join(', ')} còn chữ sót hoặc âm tiết lỗi$sampleNote — đã giữ nguyên bản dịch để bạn tự kiểm tra.',
        );
      }

      for (final term in chunkRes.newTerms) {
        if (!discoveredTerms.containsKey(term.src)) {
          discoveredTerms[term.src] = term;
          runningGlossary.add(term);
          if (TranslationPromptCodec.isCharacterGlossaryType(term.type)) {
            chapterActiveCharacters[term.src] = term;
          }
        }
      }
      if (chunkRes.summary.isNotEmpty) {
        lastSummary = chunkRes.summary;
        runningSummary = chunkRes.summary;
      }
      globalParaOffset += chunkParagraphs.length;
    }

    return TranslationResult(
      translatedTitle: translatedTitle,
      paragraphs: allParagraphs,
      newTerms: discoveredTerms.values.toList(),
      summary: lastSummary,
      model: usedModel,
      tokensIn: totalTokensIn,
      tokensOut: totalTokensOut,
      finishReason: lastAbnormalFinishReason ?? 'stop',
      missingParagraphIndices: missingGlobalIndices,
      warnings: warnings,
    );
  }

  /// Chặng C3: Dịch lại ĐÚNG 1 đoạn văn bản với ±1 đoạn lân cận làm ngữ cảnh
  /// và tùy chọn ghi chú sửa đại từ/văn phong từ người đọc.
  Future<TranslationResult> retranslateSingleParagraph({
    required String rawTitle,
    required String rawParagraph,
    required String sourceLang,
    String? genreHint,
    int styleLevel = 2,
    List<TranslationTerm> glossary = const [],
    String? prevTranslatedParagraph,
    String? nextTranslatedParagraph,
    String? userNote,
  }) async {
    final contextLines = <String>[
      if (prevTranslatedParagraph != null &&
          prevTranslatedParagraph.trim().isNotEmpty)
        '(Đoạn trước): ${prevTranslatedParagraph.trim()}',
      if (nextTranslatedParagraph != null &&
          nextTranslatedParagraph.trim().isNotEmpty)
        '(Đoạn sau): ${nextTranslatedParagraph.trim()}',
    ];
    final relevantGlossary = <TranslationTerm>[
      ...filterRelevantGlossary(rawParagraph, glossary),
    ];
    final seen = relevantGlossary.map((t) => t.src).toSet();
    for (final term in glossary) {
      if (TranslationPromptCodec.isGenderedCharacterType(term.type) &&
          seen.add(term.src)) {
        relevantGlossary.add(term);
      }
    }

    return translateChapter(
      TranslationRequest(
        rawTitle: rawTitle,
        paragraphs: [rawParagraph],
        sourceLang: sourceLang,
        genreHint: genreHint,
        glossary: relevantGlossary,
        styleLevel: styleLevel,
        trailingContextParagraphs: contextLines,
        customInstruction: userNote,
      ),
    );
  }
}
