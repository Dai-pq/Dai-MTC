import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/html_rule_parser.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';

void main() {
  group('SourceRule Schema v1 & Validator', () {
    test('parses valid v1 rule JSON and works with VN fixture', () {
      const sampleJson = '''
      {
        "schema_version": 1,
        "search": {
          "url_template": "/tim-kiem/?tukhoa={query}",
          "item_selector": ".list-truyen .row",
          "title_selector": "h3.truyen-title a",
          "author_selector": ".author",
          "cover_selector": "img"
        },
        "explore": {
          "featured": {
            "url": "/",
            "item_selector": ".list-hot .item",
            "title_selector": "a"
          }
        },
        "detail": {
          "title_selector": "h3.title",
          "author_selector": "a[itemprop=\\"author\\"]",
          "status_selector": ".info span.text-primary",
          "intro_selector": ".desc-text"
        },
        "toc": {
          "item_selector": "ul.list-chapter li a",
          "next_page_selector": "ul.pagination li.active + li a",
          "max_pages": 20
        },
        "chapter": {
          "content_selector": "#chapter-c",
          "remove_selectors": ["script", "style", ".ads-responsive"],
          "max_pages": 5
        }
      }
      ''';

      final rule = SourceRule.fromJsonString(sampleJson);
      final validation = SourceRuleValidator.validate(rule);
      expect(validation.isValid, isTrue, reason: validation.errors.join('; '));
      expect(validation.warnings, isEmpty);

      // Roundtrip JSON
      final reEncoded = SourceRule.fromJsonString(jsonEncode(rule.toJson()));
      expect(reEncoded.search?.urlTemplate, '/tim-kiem/?tukhoa={query}');
      expect(reEncoded.toc.maxPages, 20);

      // Tương thích ngược với HtmlRuleParser + VN fixture
      final detailHtml = File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
          .readAsStringSync();
      final detail = HtmlRuleParser.parseDetailAndToc(
        detailHtml,
        rule.toHtmlRuleConfig(charset: 'utf-8'),
        baseUri: Uri.parse('https://vn-fixture.invalid/'),
      );
      expect(detail.title, 'Hành Trình Luyện Khí Mẫu');
      expect(detail.chapters.length, 3);
    });

    test('reports blocking errors for missing required selectors and invalid fields', () {
      const brokenJson = '''
      {
        "schema_version": 2,
        "search": {
          "url_template": "/search-no-placeholder",
          "method": "POST",
          "query_encoding": "latin1",
          "item_selector": "",
          "title_selector": ""
        },
        "explore": {
          "featured": {
            "url": "",
            "item_selector": ".item",
            "title_selector": ""
          }
        },
        "detail": {},
        "toc": { "item_selector": "", "max_pages": 500 },
        "chapter": { "content_selector": "", "max_pages": 0 }
      }
      ''';

      final result = SourceRuleValidator.validateJsonString(brokenJson);
      expect(result.isValid, isFalse);
      expect(result.errors.length, greaterThanOrEqualTo(9));
    });

    test('emits non-blocking warnings when optional search/explore are absent', () {
      const minimalJson = '''
      {
        "schema_version": 1,
        "detail": { "title_selector": "h1" },
        "toc": { "item_selector": "#list dd a" },
        "chapter": { "content_selector": "#content" }
      }
      ''';

      final result = SourceRuleValidator.validateJsonString(minimalJson);
      expect(result.isValid, isTrue);
      expect(result.warnings.length, 2);
    });
  });
}
