import 'dart:convert';

import '../ai/translation_engine.dart';

class ParsedAiTranslation {
  const ParsedAiTranslation({
    required this.translatedTitle,
    required this.paragraphs,
    required this.summary,
    required this.newTerms,
    this.indexedParagraphs = const {},
    this.missingParagraphIndices = const [],
  });

  final String translatedTitle;
  final List<String> paragraphs;
  final String summary;
  final List<TranslationTerm> newTerms;

  /// Ánh xạ chỉ số đoạn 1-based `[k]` -> nội dung đã dịch (rỗng nếu model không đánh số `[k]`).
  final Map<int, String> indexedParagraphs;

  /// Danh sách chỉ số 1-based bị thiếu khi đối chiếu với `expectedParagraphCount`.
  final List<int> missingParagraphIndices;
}

/// Bộ mã hóa/giải mã giao thức dịch `[1]..[n]` + `<<<META` (P0-4).
/// Tuyệt đối không bọc toàn văn chương vào JSON để tránh lỗi cắt cụt token & escape ngoặc kép.
class TranslationPromptCodec {
  static String buildSystemPrompt({
    required String sourceLang,
    String? genreHint,
  }) {
    final genre = (genreHint != null && genreHint.isNotEmpty)
        ? 'Thể loại: $genreHint. '
        : '';
    return 'Bạn là dịch giả tiểu thuyết chuyên nghiệp dịch từ $sourceLang sang tiếng Việt tự nhiên, giữ đúng văn phong và xưng hô. '
        '$genre'
        'Tuân thủ nghiêm ngặt Glossary được cung cấp.\n'
        'Định dạng đầu ra BẮT BUỘC:\n'
        'TITLE: <tiêu đề chương đã dịch>\n'
        '[1] <đoạn 1 đã dịch>\n'
        '[2] <đoạn 2 đã dịch>\n'
        '...\n'
        '<<<META\n'
        '{"summary":"tóm tắt 1-2 câu diễn biến chương","terms":[{"src":"tên gốc mới","vi":"tên Việt","type":"name"}]}\n'
        'META>>>\n'
        'Không thêm lời giải thích ngoài định dạng trên.';
  }

  static String buildUserPrompt(TranslationRequest request) {
    final buf = StringBuffer();
    if (request.glossary.isNotEmpty) {
      buf.writeln('=== GLOSSARY BẮT BUỘC ===');
      for (final term in request.glossary) {
        buf.writeln('${term.src} => ${term.vi} (${term.type})');
      }
      buf.writeln();
    }
    if (request.previousSummary != null &&
        request.previousSummary!.trim().isNotEmpty) {
      buf.writeln('=== TÓM TẮT CHƯƠNG TRƯỚC ===');
      buf.writeln(request.previousSummary!.trim());
      buf.writeln();
    }
    buf.writeln('TITLE: ${request.rawTitle}');
    for (var i = 0; i < request.paragraphs.length; i++) {
      buf.writeln('[${i + 1}] ${request.paragraphs[i]}');
    }
    return buf.toString().trim();
  }

  static ParsedAiTranslation parseResponse(
    String rawOutput, {
    required String fallbackTitle,
    int? expectedParagraphCount,
  }) {
    var text = rawOutput.trim();
    // Gỡ markdown code fence nếu model tự bọc
    text = text
        .replaceAll(RegExp(r'^```[a-zA-Z]*\r?\n'), '')
        .replaceAll(RegExp(r'\r?\n```$'), '')
        .trim();

    String bodyPart = text;
    String metaPart = '';
    final metaIdx = text.indexOf('<<<META');
    if (metaIdx >= 0) {
      bodyPart = text.substring(0, metaIdx).trim();
      metaPart = text.substring(metaIdx + '<<<META'.length).trim();
      final endIdx = metaPart.indexOf('META>>>');
      if (endIdx >= 0) {
        metaPart = metaPart.substring(0, endIdx).trim();
      }
    }

    var translatedTitle = fallbackTitle;
    final indexed = <int, String>{};
    final fallbackLines = <String>[];

    for (final rawLine in bodyPart.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final titleMatch =
          RegExp(r'^TITLE\s*:\s*(.+)$', caseSensitive: false).firstMatch(line);
      if (titleMatch != null) {
        translatedTitle = titleMatch.group(1)!.trim();
        continue;
      }

      final paraMatch = RegExp(r'^\[(\d+)\]\s*(.*)$').firstMatch(line);
      if (paraMatch != null) {
        final idx = int.tryParse(paraMatch.group(1)!) ?? 0;
        final content = paraMatch.group(2)!.trim();
        if (idx > 0 && content.isNotEmpty) {
          indexed[idx] = content;
        }
        continue;
      }

      fallbackLines.add(line);
    }

    final missingIndices = <int>[];
    final List<String> paragraphs;
    if (indexed.isNotEmpty) {
      if (expectedParagraphCount != null && expectedParagraphCount > 0) {
        paragraphs = List<String>.generate(expectedParagraphCount, (i) {
          final k = i + 1;
          final val = indexed[k];
          if (val == null || val.isEmpty) {
            missingIndices.add(k);
            return '';
          }
          return val;
        });
        // Giữ thêm đoạn vượt số lượng (nếu có) ở cuối để không làm mất chữ.
        final extraKeys = indexed.keys
            .where((k) => k > expectedParagraphCount)
            .toList()
          ..sort();
        for (final k in extraKeys) {
          final val = indexed[k];
          if (val != null && val.isNotEmpty) {
            paragraphs.add(val);
          }
        }
      } else {
        paragraphs = (indexed.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key)))
            .map((e) => e.value)
            .toList();
      }
    } else {
      paragraphs = List<String>.from(fallbackLines);
      if (expectedParagraphCount != null &&
          expectedParagraphCount > paragraphs.length) {
        for (var k = paragraphs.length + 1; k <= expectedParagraphCount; k++) {
          missingIndices.add(k);
        }
      }
    }

    var summary = '';
    final newTerms = <TranslationTerm>[];
    if (metaPart.isNotEmpty) {
      try {
        final decoded = jsonDecode(metaPart);
        if (decoded is Map<String, dynamic>) {
          summary = (decoded['summary'] as String?)?.trim() ?? '';
          final rawTerms = decoded['terms'];
          if (rawTerms is List) {
            for (final item in rawTerms) {
              if (item is Map<String, dynamic>) {
                final src = (item['src'] as String?)?.trim() ?? '';
                final vi = (item['vi'] as String?)?.trim() ?? '';
                final type = (item['type'] as String?)?.trim() ?? 'term';
                if (src.isNotEmpty && vi.isNotEmpty) {
                  newTerms.add(TranslationTerm(src: src, vi: vi, type: type));
                }
              }
            }
          }
        }
      } catch (_) {
        // Nếu META bị cắt cụt do giới hạn output token, vẫn giữ nguyên toàn bộ đoạn đã dịch.
      }
    }

    return ParsedAiTranslation(
      translatedTitle: translatedTitle,
      paragraphs: paragraphs,
      summary: summary,
      newTerms: newTerms,
      indexedParagraphs: Map<int, String>.unmodifiable(indexed),
      missingParagraphIndices: List<int>.unmodifiable(missingIndices),
    );
  }
}
