import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/html_rule_parser.dart';

void main() {
  group('HtmlRuleParser — Fixtures & Encoding (P0-2)', () {
    test('decodes undeclared GBK from raw bytes for Chinese sources', () {
      const html = '<html><body>中文测试页面，第一章开始。</body></html>';
      final bytes = Uint8List.fromList(gbk.encode(html));

      final decoded = HtmlRuleParser.decodeHtmlBytes(
        bytes,
        configuredCharset: 'auto',
        sourceLang: 'zh',
      );

      expect(decoded, html);
      expect(decoded, isNot(contains('\uFFFD')));
    });

    test('preserves valid UTF-8 for Chinese and Vietnamese sources', () {
      const html = '<p>中文测试 — Tiếng Việt có dấu.</p>';
      final bytes = Uint8List.fromList(utf8.encode(html));
      for (final lang in ['zh', 'vi', null]) {
        expect(
          HtmlRuleParser.decodeHtmlBytes(bytes, sourceLang: lang),
          html,
        );
      }
    });

    test('respects explicit UTF-8 configuration, header and meta charset', () {
      const body = '<p>中文测试页面，第一章开始。</p>';
      final bytes = Uint8List.fromList(gbk.encode(body));
      final expected = utf8.decode(bytes, allowMalformed: true);
      expect(
        HtmlRuleParser.decodeHtmlBytes(
          bytes,
          configuredCharset: 'utf-8',
          sourceLang: 'zh',
        ),
        expected,
      );
      expect(
        HtmlRuleParser.decodeHtmlBytes(
          bytes,
          contentTypeHeader: 'text/html; charset=utf-8',
          sourceLang: 'zh',
        ),
        expected,
      );
      final metaBytes = Uint8List.fromList(gbk.encode(
        '<meta charset="utf-8">$body',
      ));
      expect(
        HtmlRuleParser.decodeHtmlBytes(metaBytes, sourceLang: 'zh'),
        utf8.decode(metaBytes, allowMalformed: true),
      );
    });

    test('parses VN UTF-8 detail, TOC (preserving 1/2 & 2/2), and strips ads', () {
      const rule = SourceRuleConfig(
        charset: 'utf-8',
        titleSelector: 'h3.title',
        authorSelector: 'a[itemprop="author"]',
        statusSelector: '.info span.text-primary',
        introSelector: '.desc-text',
        tocItemSelector: 'ul.list-chapter li a',
        contentSelector: '#chapter-c',
      );

      final detailHtml = File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
          .readAsStringSync();
      final detail = HtmlRuleParser.parseDetailAndToc(
        detailHtml,
        rule,
        baseUri: Uri.parse('https://vn-fixture.invalid/'),
      );

      expect(detail.title, 'Hành Trình Luyện Khí Mẫu');
      expect(detail.author, 'Tác Giả Mẫu');
      expect(detail.status, 'Đang ra');
      expect(detail.chapters.length, 3);
      expect(detail.chapters[0].title, contains('(1/2)'));
      expect(detail.chapters[1].title, contains('(2/2)'));
      expect(detail.chapters[0].url, isNot(detail.chapters[1].url));

      final chHtml = File('test/fixtures/vn_truyenfull_style/chapter1.html')
          .readAsStringSync();
      final chapter = HtmlRuleParser.parseChapterPage(chHtml, rule);
      expect(chapter.paragraphs.length, 3);
      expect(chapter.rawText, isNot(contains('Quảng cáo rác')));
      expect(chapter.rawHash.length, 64);
    });

    test('decodes CN GBK/GB2312 multi-page chapter and merges pages cleanly', () {
      const rule = SourceRuleConfig(
        charset: 'auto',
        titleSelector: 'h1',
        authorSelector: '',
        statusSelector: '',
        introSelector: '',
        tocItemSelector: '',
        contentSelector: '#content',
        nextPageSelector: '#next_page',
      );

      final b1 = File('test/fixtures/cn_biquge_gbk_style/chapter1_part1.html')
          .readAsBytesSync();
      final b2 = File('test/fixtures/cn_biquge_gbk_style/chapter1_part2.html')
          .readAsBytesSync();

      final h1 = HtmlRuleParser.decodeHtmlBytes(b1);
      final h2 = HtmlRuleParser.decodeHtmlBytes(b2);

      final p1 = HtmlRuleParser.parseChapterPage(
        h1,
        rule,
        baseUri: Uri.parse('https://cn-fixture.invalid/book/'),
      );
      final p2 = HtmlRuleParser.parseChapterPage(h2, rule);

      expect(p1.nextPageUrl, 'https://cn-fixture.invalid/book/chapter1_part2.html');
      expect(p1.rawText, isNot(contains('飘天文学')));
      expect(p1.paragraphs.first, contains('清风拂过山谷'));
      expect(p2.paragraphs.first, contains('筑基期壁垒'));

      final merged = HtmlRuleParser.mergeChapterPages([p1, p2]);
      expect(merged.paragraphs.length, 4);
      expect(merged.rawHash.length, 64);
    });

    test('parses CN UTF-8 alt DOM fixture and removes ad line', () {
      const rule = SourceRuleConfig(
        charset: 'utf-8',
        titleSelector: 'h1',
        authorSelector: '',
        statusSelector: '',
        introSelector: '',
        tocItemSelector: '',
        contentSelector: '.txtnav',
        removeSelectors: ['h1', 'script', 'style'],
      );

      final html = File('test/fixtures/cn_utf8_alt_style/chapter1.html')
          .readAsStringSync();
      final ch = HtmlRuleParser.parseChapterPage(html, rule);
      expect(ch.paragraphs.length, 2);
      expect(ch.rawText, isNot(contains('请收藏本站')));
    });

    test('Cloudflare detection avoids false positives on HTTP 200', () {
      expect(
        HtmlRuleParser.isCloudflareChallenge(
          statusCode: 200,
          headers: const {'server': 'cloudflare'},
          bodySnippet: '<script src="/cdn-cgi/challenge-platform/scripts/jsd"></script>',
        ),
        isFalse,
      );

      expect(
        HtmlRuleParser.isCloudflareChallenge(
          statusCode: 403,
          headers: const {'cf-mitigated': 'challenge'},
          bodySnippet: '<title>Just a moment...</title>',
        ),
        isTrue,
      );
    });
  });
}
