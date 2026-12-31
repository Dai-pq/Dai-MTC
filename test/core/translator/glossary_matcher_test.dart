import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/translator/glossary_matcher.dart';

void main() {
  test('GlossaryAhoCorasickMatcher matches overlapping CJK/VN terms preserving original order', () {
    const terms = [
      TranslationTerm(src: '大荒', vi: 'Đại Hoang', type: 'location'),
      TranslationTerm(src: '石村', vi: 'Thạch Thôn', type: 'location'),
      TranslationTerm(src: '石', vi: 'Thạch', type: 'person'),
      TranslationTerm(src: '青铜鼎', vi: 'Thanh Đồng Đỉnh', type: 'item'),
      TranslationTerm(src: '未出现', vi: 'Không Xuất Hiện', type: 'term'),
    ];

    final matcher = GlossaryAhoCorasickMatcher(terms);
    final found = matcher.findMatches('夜幕降临，大荒深处的石村亮起微弱灯火。');

    expect(found.map((t) => t.src).toList(), ['大荒', '石村', '石']);
  });

  test('GlossaryAhoCorasickMatcher handles 3,000+ terms quickly on long chapter text', () {
    final terms = List.generate(
      3200,
      (i) => TranslationTerm(
        src: '宗门秘境${i.toString().padLeft(4, '0')}',
        vi: 'Tông Môn Bí Cảnh $i',
        type: 'location',
      ),
    );
    final chapter = StringBuffer();
    for (var i = 0; i < 40; i++) {
      chapter.write('少年踏入云雾缭绕的山谷，探寻远古遗迹中的灵石与功法。');
    }
    chapter.write('传说中的宗门秘境0042与宗门秘境3199在此现世。');

    final sw = Stopwatch()..start();
    final matcher = GlossaryAhoCorasickMatcher(terms);
    final found = matcher.findMatches(chapter.toString());
    sw.stop();

    expect(found.map((t) => t.src).toList(), ['宗门秘境0042', '宗门秘境3199']);
    expect(sw.elapsedMilliseconds, lessThan(500));
  });
}
