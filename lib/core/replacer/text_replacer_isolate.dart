import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'text_replacer.dart';

class BatchReplacePreview {
  const BatchReplacePreview({
    required this.totalMatches,
    required this.affectedChapters,
    required this.skippedInvalidRuleIds,
  });

  final int totalMatches;
  final int affectedChapters;
  final List<String> skippedInvalidRuleIds;
}

/// Chạy `TextReplacer` trong `Isolate` riêng kèm timeout chống treo UI/ReDoS (P1-2),
/// và tính `rules_version` ổn định cho bảng `render_cache`.
class TextReplacerIsolate {
  /// Tính mã phiên bản nguyên ổn định từ danh sách quy tắc đang bật để làm khóa `render_cache`.
  static int computeRulesVersion(List<ReplaceRule> rules) {
    final enabled = rules.where((r) => r.isEnabled).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    if (enabled.isEmpty) return 0;

    final sig = enabled
        .map(
          (r) =>
              '${r.id}|${r.scope}|${r.bookId ?? ''}|${r.pattern}|${r.replacement}|'
              '${r.isRegex}|${r.wholeWord}|${r.caseSensitive}|${r.priority}',
        )
        .join('\n');
    final digest = sha256.convert(utf8.encode(sig)).bytes;
    // Lấy 31-bit unsigned int dương để lưu gọn trong cột INTEGER SQLite
    return ((digest[0] & 0x7F) << 24) |
        (digest[1] << 16) |
        (digest[2] << 8) |
        digest[3];
  }

  static Future<ReplacePreviewResult> applyInIsolate({
    required String sourceText,
    required List<ReplaceRule> rules,
    String? bookId,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (rules.isEmpty || sourceText.isEmpty) {
      return ReplacePreviewResult(
        renderedText: sourceText,
        totalMatches: 0,
        skippedInvalidRuleIds: const [],
      );
    }

    final future = Isolate.run(
      () => TextReplacer.apply(
        sourceText: sourceText,
        rules: rules,
        bookId: bookId,
      ),
    );

    return future.timeout(
      timeout,
      onTimeout: () => ReplacePreviewResult(
        renderedText: sourceText,
        totalMatches: 0,
        skippedInvalidRuleIds: const ['timeout'],
      ),
    );
  }

  static Future<BatchReplacePreview> previewAcrossChaptersInIsolate({
    required Map<String, String> chapterTexts,
    required List<ReplaceRule> rules,
    String? bookId,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final future = Isolate.run(() {
      var totalMatches = 0;
      var affected = 0;
      final skipped = <String>{};

      for (final text in chapterTexts.values) {
        final res = TextReplacer.apply(
          sourceText: text,
          rules: rules,
          bookId: bookId,
        );
        if (res.totalMatches > 0) {
          totalMatches += res.totalMatches;
          affected++;
        }
        skipped.addAll(res.skippedInvalidRuleIds);
      }

      return BatchReplacePreview(
        totalMatches: totalMatches,
        affectedChapters: affected,
        skippedInvalidRuleIds: skipped.toList(),
      );
    });

    return future.timeout(
      timeout,
      onTimeout: () => const BatchReplacePreview(
        totalMatches: 0,
        affectedChapters: 0,
        skippedInvalidRuleIds: ['timeout'],
      ),
    );
  }
}
