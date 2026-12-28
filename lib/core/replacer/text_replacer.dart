/// Quy tắc thay thế chữ lỗi không phá hủy bản gốc (Non-destructive, Mục 2.4 & P1-2).
class ReplaceRule {
  const ReplaceRule({
    required this.id,
    required this.scope, // 'book' | 'global'
    required this.pattern,
    required this.replacement,
    this.bookId,
    this.isRegex = false,
    this.wholeWord = true,
    this.caseSensitive = false,
    this.priority = 100,
    this.isEnabled = true,
  });

  final String id;
  final String scope;
  final String? bookId;
  final String pattern;
  final String replacement;
  final bool isRegex;
  final bool wholeWord;
  final bool caseSensitive;
  final int priority;
  final bool isEnabled;
}

class ReplacePreviewResult {
  const ReplacePreviewResult({
    required this.renderedText,
    required this.totalMatches,
    required this.skippedInvalidRuleIds,
  });

  final String renderedText;
  final int totalMatches;
  final List<String> skippedInvalidRuleIds;
}

class TextReplacer {
  /// Áp dụng danh sách quy tắc theo thứ tự: `book` trước → `global` sau, tiếp theo theo `priority` tăng dần.
  /// Không làm thay đổi chuỗi gốc truyền vào.
  static ReplacePreviewResult apply({
    required String sourceText,
    required List<ReplaceRule> rules,
    String? bookId,
  }) {
    final active = rules.where((r) {
      if (!r.isEnabled || r.pattern.isEmpty) return false;
      if (r.scope == 'global') return true;
      return r.scope == 'book' && bookId != null && r.bookId == bookId;
    }).toList();

    active.sort((a, b) {
      final scopeCmp = (a.scope == 'book' ? 0 : 1).compareTo(b.scope == 'book' ? 0 : 1);
      if (scopeCmp != 0) return scopeCmp;
      return a.priority.compareTo(b.priority);
    });

    var current = sourceText;
    var totalMatches = 0;
    final skippedInvalid = <String>[];

    for (final rule in active) {
      final regex = _compileSafe(rule);
      if (regex == null) {
        skippedInvalid.add(rule.id);
        continue;
      }

      final matches = regex.allMatches(current).length;
      if (matches > 0) {
        totalMatches += matches;
        current = current.replaceAll(regex, rule.replacement);
      }
    }

    return ReplacePreviewResult(
      renderedText: current,
      totalMatches: totalMatches,
      skippedInvalidRuleIds: skippedInvalid,
    );
  }

  static RegExp? _compileSafe(ReplaceRule rule) {
    try {
      if (rule.isRegex) {
        // Validate raw user regex in isolation before wrapping with wholeWord lookarounds
        RegExp(rule.pattern, caseSensitive: rule.caseSensitive, unicode: true);
      }
      final core = rule.isRegex ? rule.pattern : RegExp.escape(rule.pattern);
      // Khớp nguyên từ chuẩn Unicode cho tiếng Việt có dấu (P1-2)
      final expr = rule.wholeWord
          ? r'(?<![\p{L}\p{N}_])(?:' + core + r')(?![\p{L}\p{N}_])'
          : core;
      return RegExp(
        expr,
        caseSensitive: rule.caseSensitive,
        unicode: true,
      );
    } on FormatException {
      return null;
    }
  }
}
