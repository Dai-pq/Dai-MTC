import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:crypto/crypto.dart';
import 'package:html/parser.dart' as html_parser;

class SourceRuleConfig {
  const SourceRuleConfig({
    required this.charset,
    required this.titleSelector,
    required this.authorSelector,
    required this.statusSelector,
    required this.introSelector,
    required this.tocItemSelector,
    required this.contentSelector,
    this.removeSelectors = const ['script', 'style', '.ads-responsive'],
    this.nextPageSelector,
    this.adLinePatterns = const [
      '请收藏本站',
      '飘天文学',
      'Quảng cáo rác',
    ],
  });

  final String charset; // 'auto' | 'utf-8' | 'gb18030' | 'gbk'
  final String titleSelector;
  final String authorSelector;
  final String statusSelector;
  final String introSelector;
  final String tocItemSelector;
  final String contentSelector;
  final List<String> removeSelectors;
  final String? nextPageSelector;
  final List<String> adLinePatterns;
}

class ParsedBookDetail {
  const ParsedBookDetail({
    required this.title,
    required this.author,
    required this.status,
    required this.intro,
    required this.chapters,
  });

  final String title;
  final String author;
  final String status;
  final String intro;
  final List<ParsedTocItem> chapters;
}

class ParsedTocItem {
  const ParsedTocItem({required this.idx, required this.title, required this.url});

  final int idx;
  final String title;
  final String url;
}

class ParsedChapterContent {
  const ParsedChapterContent({
    required this.paragraphs,
    required this.rawText,
    required this.rawHash,
    this.nextPageUrl,
  });

  final List<String> paragraphs;
  final String rawText;
  final String rawHash;
  final String? nextPageUrl;
}

class HtmlRuleParser {
  /// Nhận diện Cloudflare chuẩn (P0-2): chỉ kích hoạt khi HTTP 403/503, tránh dương tính giả trên HTTP 200.
  static bool isCloudflareChallenge({
    required int statusCode,
    required Map<String, String> headers,
    required String bodySnippet,
  }) {
    if (statusCode != 403 && statusCode != 503) return false;
    final lowerHeaders = {
      for (final e in headers.entries) e.key.toLowerCase(): e.value.toLowerCase(),
    };
    if (lowerHeaders['cf-mitigated']?.contains('challenge') == true) {
      return true;
    }
    return RegExp(
      r'Just a moment\.\.\.|cf-browser-verification|challenges\.cloudflare\.com/turnstile',
      caseSensitive: false,
    ).hasMatch(bodySnippet);
  }

  /// Giải mã bytes HTML: tự động nhận diện GBK/GB2312/GB18030 và UTF-8.
  static String decodeHtmlBytes(
    Uint8List bytes, {
    String configuredCharset = 'auto',
    String? contentTypeHeader,
    String? sourceLang,
  }) {
    final target = _resolveCharset(bytes, configuredCharset, contentTypeHeader);
    if (target == 'gbk' || target == 'gb2312' || target == 'gb18030') {
      return gbk.decode(bytes);
    }
    final decoded = utf8.decode(bytes, allowMalformed: true);
    // null nghĩa là không có charset cấu hình/header/meta rõ ràng.
    if (configuredCharset.toLowerCase().trim() != 'auto' || target != null) {
      return decoded;
    }
    final replacementCount = '\uFFFD'.allMatches(decoded).length;
    if (replacementCount == 0) return decoded;
    final replacementRatio = replacementCount / decoded.length;
    final shouldTryGbk = sourceLang?.toLowerCase().trim() == 'zh'
        ? replacementCount >= 3 || replacementRatio > 0.05
        : replacementCount >= 6 && replacementRatio > 0.10;
    if (shouldTryGbk) {
      try {
        final gbkDecoded = gbk.decode(bytes);
        final gbkReplacements = '\uFFFD'.allMatches(gbkDecoded).length;
        if (gbkReplacements < replacementCount / 2 &&
            RegExp(r'[\u4E00-\u9FFF]').hasMatch(gbkDecoded)) {
          return gbkDecoded;
        }
      } catch (_) {
        // Bytes không hợp lệ với GBK: giữ kết quả UTF-8 ban đầu.
      }
    }
    return decoded;
  }

  static String? _resolveCharset(
    Uint8List bytes,
    String configuredCharset,
    String? contentTypeHeader,
  ) {
    final cfg = configuredCharset.toLowerCase().trim();
    if (cfg != 'auto' && cfg.isNotEmpty) return cfg;

    if (contentTypeHeader != null) {
      final m = RegExp(r'charset=([^\s;"\x27]+)', caseSensitive: false)
          .firstMatch(contentTypeHeader);
      if (m != null) return m.group(1)!.toLowerCase();
    }

    final headLen = bytes.length < 2048 ? bytes.length : 2048;
    final head = latin1.decode(bytes.sublist(0, headLen));
    final m2 = RegExp(r'charset=["\x27]?([a-zA-Z0-9_-]+)', caseSensitive: false)
        .firstMatch(head);
    if (m2 != null) return m2.group(1)!.toLowerCase();
    return null;
  }

  static ParsedBookDetail parseDetailAndToc(
    String html,
    SourceRuleConfig rule, {
    required Uri baseUri,
  }) {
    final doc = html_parser.parse(html);
    final title = doc.querySelector(rule.titleSelector)?.text.trim() ?? '';
    final author = doc.querySelector(rule.authorSelector)?.text.trim() ?? '';
    final status = doc.querySelector(rule.statusSelector)?.text.trim() ?? '';
    final intro = doc.querySelector(rule.introSelector)?.text.trim() ?? '';

    final seenUrls = <String>{};
    final chapters = <ParsedTocItem>[];
    var idx = 1;
    for (final el in doc.querySelectorAll(rule.tocItemSelector)) {
      final href = el.attributes['href']?.trim();
      final chTitle = el.text.trim();
      if (href == null || href.isEmpty || chTitle.isEmpty) continue;
      final resolved = baseUri.resolve(href).toString();
      if (seenUrls.add(resolved)) {
        chapters.add(ParsedTocItem(idx: idx++, title: chTitle, url: resolved));
      }
    }

    return ParsedBookDetail(
      title: title,
      author: author,
      status: status,
      intro: intro,
      chapters: chapters,
    );
  }

  static ParsedChapterContent parseChapterPage(
    String html,
    SourceRuleConfig rule, {
    Uri? baseUri,
  }) {
    final doc = html_parser.parse(html);
    final container = doc.querySelector(rule.contentSelector);
    if (container == null) {
      return const ParsedChapterContent(
        paragraphs: [],
        rawText: '',
        rawHash: '',
      );
    }

    for (final sel in rule.removeSelectors) {
      for (final node in container.querySelectorAll(sel)) {
        node.remove();
      }
    }

    // Chuyển <br> thành xuống dòng trước khi bóc text
    final rawHtml = container.innerHtml
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n');
    final stripped = html_parser.parseFragment(rawHtml).text ?? '';

    final paragraphs = <String>[];
    for (final line in stripped.split(RegExp(r'\r?\n'))) {
      final cleaned = line.replaceAll('\u00A0', ' ').trim();
      if (cleaned.isEmpty) continue;
      final isAd = rule.adLinePatterns.any((p) => cleaned.contains(p));
      if (isAd) continue;
      paragraphs.add(cleaned);
    }

    String? nextPageUrl;
    if (rule.nextPageSelector != null) {
      final nextEl = doc.querySelector(rule.nextPageSelector!);
      final href = nextEl?.attributes['href']?.trim();
      if (href != null && href.isNotEmpty) {
        nextPageUrl = baseUri != null ? baseUri.resolve(href).toString() : href;
      }
    }

    final rawText = paragraphs.join('\n');
    final rawHash = sha256.convert(utf8.encode(rawText)).toString();
    return ParsedChapterContent(
      paragraphs: paragraphs,
      rawText: rawText,
      rawHash: rawHash,
      nextPageUrl: nextPageUrl,
    );
  }

  /// Gộp nội dung nhiều trang con thuộc cùng 1 chương.
  static ParsedChapterContent mergeChapterPages(List<ParsedChapterContent> pages) {
    final merged = <String>[];
    for (final p in pages) {
      merged.addAll(p.paragraphs);
    }
    final rawText = merged.join('\n');
    final rawHash = sha256.convert(utf8.encode(rawText)).toString();
    return ParsedChapterContent(
      paragraphs: merged,
      rawText: rawText,
      rawHash: rawHash,
    );
  }
}
