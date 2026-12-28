import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/replacer/text_replacer.dart';

void main() {
  group('TextReplacer — Vietnamese Unicode & Non-destructive (P1-2)', () {
    test('whole_word does not corrupt Vietnamese diacritic words (vi vs việc/vì)', () {
      const original = 'Công việc vì tu vi mà cố gắng, vi diệu thay!';
      final res = TextReplacer.apply(
        sourceText: original,
        rules: const [
          ReplaceRule(
            id: 'r1',
            scope: 'global',
            pattern: 'vi',
            replacement: 'VI',
            wholeWord: true,
          ),
        ],
      );

      expect(res.renderedText, 'Công việc vì tu VI mà cố gắng, VI diệu thay!');
      expect(res.totalMatches, 2);
      // Original string remains untouched
      expect(original, contains('tu vi'));
    });

    test('fixes "tu 6" to "tu vi" without breaking "tù 6 năm"', () {
      const original = 'Hắn tăng tu 6 sau khi ngồi tù 6 năm.';
      final res = TextReplacer.apply(
        sourceText: original,
        rules: const [
          ReplaceRule(
            id: 'r_tu6',
            scope: 'global',
            pattern: r'tu\s+6',
            replacement: 'tu vi',
            isRegex: true,
            wholeWord: true,
          ),
        ],
      );

      expect(res.renderedText, 'Hắn tăng tu vi sau khi ngồi tù 6 năm.');
      expect(res.totalMatches, 1);
    });

    test('applies book rules before global rules and safely skips invalid regex', () {
      const original = 'Lý Mộ dùng kiếm pháp.';
      final res = TextReplacer.apply(
        sourceText: original,
        bookId: 'b1',
        rules: const [
          ReplaceRule(
            id: 'g1',
            scope: 'global',
            pattern: 'Lý Mộ',
            replacement: 'Lý Mỗ',
          ),
          ReplaceRule(
            id: 'b1_rule',
            scope: 'book',
            bookId: 'b1',
            pattern: 'Lý Mộ',
            replacement: 'Lý Mục',
          ),
          ReplaceRule(
            id: 'bad_regex',
            scope: 'global',
            pattern: '[unclosed',
            replacement: 'x',
            isRegex: true,
          ),
        ],
      );

      expect(res.renderedText, 'Lý Mục dùng kiếm pháp.');
      expect(res.skippedInvalidRuleIds, ['bad_regex']);
    });
  });
}
