import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/stable_id.dart';

void main() {
  group('stableShortHash', () {
    test('matches fixed SHA-256 vectors and supports custom lengths', () {
      expect(stableShortHash(''), 'e3b0c44298fc1c14');
      expect(stableShortHash('abc'), 'ba7816bf8f01cfea');
      expect(stableShortHash('abc', hexLength: 8), 'ba7816bf');
      expect(
        stableShortHash('abc', hexLength: 64),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });
  });

  group('normalizeUrlForId', () {
    test('normalizes host, scheme, default ports, fragment and trailing slashes',
        () {
      expect(
        normalizeUrlForId('  HTTPS://EXAMPLE.invalid:443/book/1///#part  '),
        'https://example.invalid/book/1',
      );
      expect(
        normalizeUrlForId('HTTP://EXAMPLE.invalid:80/book/1/#part'),
        'http://example.invalid/book/1',
      );
      expect(normalizeUrlForId('https://EXAMPLE.invalid/'),
          'https://example.invalid/');
      expect(normalizeUrlForId('https://EXAMPLE.invalid'),
          'https://example.invalid');
    });

    test('preserves path case, encoding, query order and non-default ports', () {
      expect(
        normalizeUrlForId(
          'https://EXAMPLE.invalid:8443/Book%20One/?b=2&a=1#part',
        ),
        'https://example.invalid:8443/Book%20One?b=2&a=1',
      );
      expect(
        normalizeUrlForId('https://example.invalid/Book?ref=A%2FB'),
        'https://example.invalid/Book?ref=A%2FB',
      );
      expect(normalizeUrlForId('https://example.invalid/book?'),
          'https://example.invalid/book?');
    });

    test('only trims malformed, relative and non-HTTP URLs', () {
      expect(normalizeUrlForId('  https://[broken  '), 'https://[broken');
      expect(normalizeUrlForId('  /book/1/#part  '), '/book/1/#part');
      expect(
        normalizeUrlForId('  ftp://EXAMPLE.invalid/book/#part  '),
        'ftp://EXAMPLE.invalid/book/#part',
      );
    });
  });

  group('stable IDs', () {
    test('book IDs match a fixed value across normalized URL variants', () {
      const expected = 'bk_s1_fd85b37ec767708a';
      expect(stableBookId('s1', 'https://example.invalid/book/1'), expected);
      expect(
        stableBookId('s1', ' HTTPS://EXAMPLE.invalid:443/book/1///#part '),
        expected,
      );
      expect(stableBookId('s2', 'https://example.invalid/book/1'),
          isNot(expected));
      expect(stableBookId('s1', 'https://example.invalid/Book/1'),
          isNot(expected));
      expect(stableBookId('s1', 'https://example.invalid/book/1?q=2'),
          isNot(expected));
    });

    test('glossary IDs use UTF-8 and trim the hash inputs', () {
      expect(stableGlossaryId('book1', '术语'), 'gl_book1_1f65f814ce678d0e');
      expect(stableGlossaryId('book1', ' 术语 '),
          stableGlossaryId('book1', '术语'));
      expect(stableGlossaryId('book2', '术语'),
          isNot(stableGlossaryId('book1', '术语')));
    });

    test('Legado IDs match a fixed value and normalize their base URL', () {
      const expected = 'legado_example_invalid_95bd8950c21c1294';
      expect(stableLegadoSourceId('example_invalid', 'https://example.invalid'),
          expected);
      expect(
        stableLegadoSourceId('example_invalid', ' HTTPS://EXAMPLE.invalid:443#x '),
        expected,
      );
    });
  });
}
