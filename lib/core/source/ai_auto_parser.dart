import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../ai/secret_redactor.dart';
import '../parser/html_rule_parser.dart';
import '../parser/source_repo_manager.dart';
import 'source_rule.dart';

enum AutoParseMethod {
  heuristicZeroToken,
  aiAssisted,
  spaBlocked,
  failed,
}

class SpaDetectionResult {
  const SpaDetectionResult({
    required this.isSpaOrEmptyShell,
    required this.visibleTextLength,
    this.reason = '',
  });

  final bool isSpaOrEmptyShell;
  final int visibleTextLength;
  final String reason;
}

class SampleChapterPage {
  const SampleChapterPage({
    required this.uri,
    required this.html,
    this.title = '',
  });

  final Uri uri;
  final String html;
  final String title;
}

class SampleChapterPreview {
  const SampleChapterPreview({
    required this.index,
    required this.uri,
    required this.title,
    required this.sampleText,
    required this.charCount,
    required this.isValid,
    this.error,
  });

  final int index;
  final Uri uri;
  final String title;
  final String sampleText;
  final int charCount;
  final bool isValid;
  final String? error;
}

class AutoParsePreview {
  const AutoParsePreview({
    required this.bookTitle,
    required this.author,
    required this.introSnippet,
    required this.tocCount,
    required this.chapterSample,
    this.searchSummary = '',
    this.chapterPreviews = const [],
  });

  final String bookTitle;
  final String author;
  final String introSnippet;
  final int tocCount;
  final String chapterSample;
  final String searchSummary;
  final List<SampleChapterPreview> chapterPreviews;

  int get validChapterCount => chapterPreviews.where((c) => c.isValid).length;
}

/// Tập selector có thể chỉnh sửa trực tiếp trong màn Xem thử / Chỉnh sửa nguồn (0 AI).
class AutoParseDraftSelectors {
  const AutoParseDraftSelectors({
    required this.sourceName,
    required this.lang,
    required this.titleSelector,
    this.authorSelector = '',
    this.introSelector = '',
    this.coverSelector = '',
    required this.tocSelector,
    this.tocNextPageSelector = '',
    required this.contentSelector,
    this.chapterNextPageSelector = '',
    this.removeSelectors = const [],
    this.searchUrlTemplate = '',
    this.searchQueryEncoding = 'utf-8',
    this.searchItemSelector = '',
    this.searchTitleSelector = '',
    this.searchAuthorSelector = '',
  });

  final String sourceName;
  final String lang;
  final String titleSelector;
  final String authorSelector;
  final String introSelector;
  final String coverSelector;
  final String tocSelector;
  final String tocNextPageSelector;
  final String contentSelector;
  final String chapterNextPageSelector;
  final List<String> removeSelectors;
  final String searchUrlTemplate;
  final String searchQueryEncoding;
  final String searchItemSelector;
  final String searchTitleSelector;
  final String searchAuthorSelector;

  AutoParseDraftSelectors copyWith({
    String? sourceName,
    String? lang,
    String? titleSelector,
    String? authorSelector,
    String? introSelector,
    String? coverSelector,
    String? tocSelector,
    String? tocNextPageSelector,
    String? contentSelector,
    String? chapterNextPageSelector,
    List<String>? removeSelectors,
    String? searchUrlTemplate,
    String? searchQueryEncoding,
    String? searchItemSelector,
    String? searchTitleSelector,
    String? searchAuthorSelector,
  }) {
    return AutoParseDraftSelectors(
      sourceName: sourceName ?? this.sourceName,
      lang: lang ?? this.lang,
      titleSelector: titleSelector ?? this.titleSelector,
      authorSelector: authorSelector ?? this.authorSelector,
      introSelector: introSelector ?? this.introSelector,
      coverSelector: coverSelector ?? this.coverSelector,
      tocSelector: tocSelector ?? this.tocSelector,
      tocNextPageSelector: tocNextPageSelector ?? this.tocNextPageSelector,
      contentSelector: contentSelector ?? this.contentSelector,
      chapterNextPageSelector:
          chapterNextPageSelector ?? this.chapterNextPageSelector,
      removeSelectors: removeSelectors ?? this.removeSelectors,
      searchUrlTemplate: searchUrlTemplate ?? this.searchUrlTemplate,
      searchQueryEncoding: searchQueryEncoding ?? this.searchQueryEncoding,
      searchItemSelector: searchItemSelector ?? this.searchItemSelector,
      searchTitleSelector: searchTitleSelector ?? this.searchTitleSelector,
      searchAuthorSelector: searchAuthorSelector ?? this.searchAuthorSelector,
    );
  }
}

class AutoParseResult {
  const AutoParseResult({
    required this.method,
    required this.message,
    this.sourceJson,
    this.ruleJson,
    this.preview,
    this.draftSelectors,
    this.detectedSourceId,
    this.aiRoundsUsed = 0,
    this.tokensIn = 0,
    this.tokensOut = 0,
  });

  final AutoParseMethod method;
  final String message;

  /// Toàn bộ JSON nguồn sẵn sàng nhập vào `SourceRepoManager.importFromJsonString(...)`.
  final String? sourceJson;

  /// Riêng khối `SourceRule v1` đã qua `SourceRuleValidator`.
  final String? ruleJson;
  final AutoParsePreview? preview;
  final AutoParseDraftSelectors? draftSelectors;
  final String? detectedSourceId;
  final int aiRoundsUsed;
  final int tokensIn;
  final int tokensOut;

  bool get isSuccess =>
      (method == AutoParseMethod.heuristicZeroToken ||
          method == AutoParseMethod.aiAssisted) &&
      sourceJson != null;
}

/// Callback gửi khung DOM rút gọn tới AI để sinh CSS selector JSON (tách biệt để dễ unit test).
typedef AutoParserAiCaller = Future<({String content, int tokensIn, int tokensOut})>
    Function(String systemPrompt, String userPrompt);

/// Bộ tự động phân tích & tạo `SourceRule v1` từ HTML trang truyện (ưu tiên 0-API):
/// 1) Tiền kiểm SPA / trang rỗng JS (`#__next`, `#__nuxt`, `#root`, body < 300 ký tự) -> gợi ý WebView.
/// 2) Readability Heuristic (0 token): dò tiêu đề, tác giả, văn án, ảnh bìa, mục lục,
///    tự rút link chương 1, dò nội dung chương, lọc rác (`remove_selectors`) và `<form>` tìm kiếm.
/// 3) Hỗ trợ xem trước & chỉnh sửa selector trực tiếp trên HTML đã tải (0 mạng, 0 AI).
/// 4) Chỉ khi người dùng chủ động bật AI fallback mới gửi DOM rút gọn tối đa 2 vòng tự sửa.
class AiAutoParser {
  static const int maxAiRepairRounds = 2;

  static const List<String> _titleCandidates = [
    'h1.title',
    'h3.title',
    '.book-title h1',
    '.book-info h1',
    '.info h1',
    'h1',
    'h2.title',
    '.title',
  ];

  static const List<String> _authorCandidates = [
    'a[itemprop="author"]',
    '[itemprop="author"]',
    '.author a',
    '.author',
    '.writer a',
    '.writer',
    '.book-author',
  ];

  static const List<String> _introCandidates = [
    '.desc-text',
    '#intro',
    '.intro',
    '.book-intro',
    '.synopsis',
    '.description',
    '[itemprop="description"]',
  ];

  static const List<String> _coverCandidates = [
    '.book img',
    '.books img',
    '#fmimg img',
    '.book-img img',
    '.book-cover img',
    '.cover img',
    '.info img',
    'img[itemprop="image"]',
  ];

  static const List<String> _tocCandidates = [
    'ul.list-chapter li a',
    '#list dd a',
    '.listmain dd a',
    '.chapter-list li a',
    '.chapter-list a',
    '.centent ul li a',
    'ul.toc li a',
    '.catalog li a',
  ];

  static const List<String> _contentCandidates = [
    '#chapter-c',
    '#content',
    '.chapter-c',
    '.chapter-content',
    '.reading-content',
    '.read-content',
    '#chaptercontent',
    'article',
  ];

  static const List<String> _defaultNoiseSelectors = [
    'script',
    'style',
    'ins',
    'iframe',
    '.ads',
    '.advertisement',
  ];

  static const Set<String> _preferredSearchInputNames = {
    'q',
    's',
    'key',
    'keyword',
    'searchkey',
    'search',
    'wd',
    'word',
    'tukhoa',
    'query',
  };

  /// Bước 1: Tiền kiểm SPA / trang rỗng yêu cầu render JS (P1-4).
  static SpaDetectionResult detectSpaOrEmptyShell(String html) {
    final doc = html_parser.parse(html);
    final clone = html_parser.parse(html);
    for (final el in clone.querySelectorAll('script, style, noscript, svg')) {
      el.remove();
    }
    final visibleText =
        (clone.body?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final len = visibleText.length;

    final hasSpaRoot = doc.querySelector('#__next, #__nuxt, #root, #app') != null;
    final noscriptText = doc
        .querySelectorAll('noscript')
        .map((e) => e.text.toLowerCase())
        .join(' ');
    final asksJs = noscriptText.contains('javascript') ||
        noscriptText.contains('enable js');

    if (hasSpaRoot && len < 300) {
      return SpaDetectionResult(
        isSpaOrEmptyShell: true,
        visibleTextLength: len,
        reason:
            'Phát hiện khung SPA (#__next/#__nuxt/#root/#app) nhưng chỉ có $len ký tự văn bản tĩnh (< 300). '
            'Hãy dùng nút "Mở WebView lấy trang" để trang render JS trước khi phân tích.',
      );
    }
    if (asksJs && len < 250) {
      return SpaDetectionResult(
        isSpaOrEmptyShell: true,
        visibleTextLength: len,
        reason:
            'Trang yêu cầu bật JavaScript và nội dung tĩnh quá ngắn ($len ký tự). '
            'Hãy dùng chế độ WebView để lấy HTML sau khi trang tải xong.',
      );
    }
    if (len < 60) {
      return SpaDetectionResult(
        isSpaOrEmptyShell: true,
        visibleTextLength: len,
        reason:
            'HTML tải về hầu như rỗng ($len ký tự) — có thể bị chặn hoặc render động bằng JS.',
      );
    }
    return SpaDetectionResult(
      isSpaOrEmptyShell: false,
      visibleTextLength: len,
    );
  }

  /// Tự rút tối đa [maxCount] liên kết chương đầu tiên (không trùng nhau) từ mục lục (0 API).
  static List<({Uri uri, String title})> extractSampleChapterLinks({
    required Uri detailUri,
    required String detailHtml,
    String? tocSelectorHint,
    int maxCount = 3,
  }) {
    if (maxCount <= 0) return const [];
    final doc = html_parser.parse(detailHtml);
    final selector = (tocSelectorHint != null && tocSelectorHint.trim().isNotEmpty)
        ? tocSelectorHint.trim()
        : _pickTocSelector(doc);
    if (selector.isEmpty) return const [];

    final links = doc.querySelectorAll(selector);
    final seen = <String>{};
    final out = <({Uri uri, String title})>[];
    for (final a in links) {
      final rawHref = a.attributes['href']?.trim() ?? '';
      if (rawHref.isEmpty ||
          rawHref.startsWith('#') ||
          rawHref.toLowerCase().startsWith('javascript:') ||
          rawHref.toLowerCase().startsWith('mailto:')) {
        continue;
      }
      final resolved = detailUri.resolve(rawHref);
      if ((resolved.scheme != 'http' && resolved.scheme != 'https') ||
          resolved.host.isEmpty) {
        continue;
      }
      final key = resolved.removeFragment().toString();
      if (!seen.add(key)) continue;
      out.add((uri: resolved, title: a.text.trim()));
      if (out.length >= maxCount) break;
    }
    return out;
  }

  /// Tự rút tối đa [maxCount] URL chương đầu không trùng nhau từ HTML trang chi tiết (0 API).
  static List<Uri> extractSampleChapterUris({
    required Uri detailUri,
    required String detailHtml,
    String? tocSelectorHint,
    int maxCount = 3,
  }) {
    return extractSampleChapterLinks(
      detailUri: detailUri,
      detailHtml: detailHtml,
      tocSelectorHint: tocSelectorHint,
      maxCount: maxCount,
    ).map((e) => e.uri).toList();
  }

  /// Tự rút URL chương đầu tiên từ HTML trang chi tiết (giữ tương thích ngược).
  static Uri? extractFirstChapterUri({
    required Uri detailUri,
    required String detailHtml,
    String? tocSelectorHint,
  }) {
    final uris = extractSampleChapterUris(
      detailUri: detailUri,
      detailHtml: detailHtml,
      tocSelectorHint: tocSelectorHint,
      maxCount: 1,
    );
    return uris.isEmpty ? null : uris.first;
  }

  static bool _isValidNavHref(String? rawHref) {
    final href = (rawHref ?? '').trim();
    if (href.isEmpty || href == '#') return false;
    final lower = href.toLowerCase();
    return !lower.startsWith('javascript:') && !lower.startsWith('mailto:');
  }

  static String _buildUniqueAnchorSelector(Document doc, Element anchor) {
    final id = (anchor.attributes['id'] ?? '').trim();
    if (id.isNotEmpty && !RegExp(r'\s').hasMatch(id)) {
      final sel = '#$id';
      try {
        if (doc.querySelector(sel) == anchor) return sel;
      } catch (_) {}
    }

    final rel = (anchor.attributes['rel'] ?? '').trim().toLowerCase();
    if (rel == 'next') {
      const sel = 'a[rel="next"]';
      try {
        if (doc.querySelector(sel) == anchor) return sel;
      } catch (_) {}
    }

    final classes = (anchor.attributes['class'] ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((c) => c.isNotEmpty && !RegExp(r'[^a-zA-Z0-9_-]').hasMatch(c))
        .toList();
    for (final cls in classes) {
      final sel = 'a.$cls';
      try {
        if (doc.querySelector(sel) == anchor) return sel;
      } catch (_) {}
    }

    final parent = anchor.parent;
    if (parent != null) {
      final pId = (parent.attributes['id'] ?? '').trim();
      final pClasses = (parent.attributes['class'] ?? '')
          .trim()
          .split(RegExp(r'\s+'))
          .where((c) => c.isNotEmpty && !RegExp(r'[^a-zA-Z0-9_-]').hasMatch(c))
          .toList();
      if (pId.isNotEmpty && !RegExp(r'\s').hasMatch(pId)) {
        for (final cls in classes) {
          final sel = '#$pId a.$cls';
          try {
            if (doc.querySelector(sel) == anchor) return sel;
          } catch (_) {}
        }
        final sel = '#$pId a';
        try {
          if (doc.querySelector(sel) == anchor) return sel;
        } catch (_) {}
      }
      if (pClasses.isNotEmpty) {
        final pCls = pClasses.first;
        for (final cls in classes) {
          final sel = '.$pCls a.$cls';
          try {
            if (doc.querySelector(sel) == anchor) return sel;
          } catch (_) {}
        }
        final sel = '.$pCls a';
        try {
          if (doc.querySelector(sel) == anchor) return sel;
        } catch (_) {}
      }
    }
    return '';
  }

  /// Tự dò nút phân trang mục lục (`toc.next_page_selector`, 0 API).
  static String detectTocNextPageSelector(Document detailDoc) {
    const directCandidates = [
      '.pagination a[rel="next"]',
      'ul.pagination li.active + li a',
      '.pagination a.next',
      '.paging a.next',
      '.page a.next',
      'a.next-page',
      'a.nextpage',
      '#next_page',
      'a[rel="next"]',
    ];
    for (final sel in directCandidates) {
      try {
        final el = detailDoc.querySelector(sel);
        if (el != null && _isValidNavHref(el.attributes['href'])) {
          return sel;
        }
      } catch (_) {}
    }

    const tocNextLabels = [
      '下一页',
      '下一頁',
      '下页',
      'trang sau',
      'trang tiếp',
      'next page',
      'next',
      '»',
    ];
    for (final a in detailDoc.querySelectorAll('a')) {
      if (!_isValidNavHref(a.attributes['href'])) continue;
      final label = a.text.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
      final titleAttr = (a.attributes['title'] ?? '').trim().toLowerCase();
      final combined = '$label $titleAttr';
      if (label.length > 24) continue;
      final matches = tocNextLabels.any(
        (token) => label == token || combined.contains(token),
      );
      if (!matches) continue;
      final built = _buildUniqueAnchorSelector(detailDoc, a);
      if (built.isNotEmpty) return built;
    }
    return '';
  }

  /// Tự dò nút phân trang NỘI BỘ trong cùng 1 chương (`chapter.next_page_selector`, 0 API).
  /// Tránh bắt nhầm nút chuyển sang chương tiếp theo (`下一章`, `Chương sau`, `Next chapter`).
  static String detectChapterNextPageSelector(Document chapterDoc) {
    bool isNextChapterLink(Element a) {
      final label = a.text.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
      final titleAttr = (a.attributes['title'] ?? '').trim().toLowerCase();
      final combined = '$label $titleAttr';
      const chapterTokens = [
        '下一章',
        '下一節',
        '下一节',
        'chương sau',
        'chương tiếp',
        'next chapter',
      ];
      return chapterTokens.any(combined.contains);
    }

    bool looksLikeSubPageLink(Element a) {
      if (isNextChapterLink(a)) return false;
      final label = a.text.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
      final titleAttr = (a.attributes['title'] ?? '').trim().toLowerCase();
      final href = (a.attributes['href'] ?? '').trim().toLowerCase();
      final combined = '$label $titleAttr';
      const pageTokens = [
        '下一页',
        '下一頁',
        '下页',
        'trang sau',
        'trang tiếp',
        'phần tiếp',
        'next page',
      ];
      if (pageTokens.any(combined.contains)) return true;
      // Hỗ trợ trang kiểu Biquge dùng URL phân trang `_2.html` hoặc `page=2`.
      return RegExp(r'(_[2-9]\.html?|[?&]page=[2-9]|/[2-9]\.html?)$')
          .hasMatch(href);
    }

    const directCandidates = [
      'a#next_page',
      'a#pb_next',
      'a.nextpage',
      'a.next-page',
      '.chapter-pager a.next',
      '.page a.next',
      'a[rel="next"]',
    ];
    for (final sel in directCandidates) {
      try {
        final el = chapterDoc.querySelector(sel);
        if (el != null &&
            _isValidNavHref(el.attributes['href']) &&
            looksLikeSubPageLink(el)) {
          return sel;
        }
      } catch (_) {}
    }

    for (final a in chapterDoc.querySelectorAll('a')) {
      if (!_isValidNavHref(a.attributes['href'])) continue;
      final label = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (label.isEmpty || label.length > 24) continue;
      if (!looksLikeSubPageLink(a)) continue;
      final built = _buildUniqueAnchorSelector(chapterDoc, a);
      if (built.isNotEmpty) return built;
    }
    return '';
  }

  static String _detectChapterNextAcrossDocs(List<Document> chapterDocs) {
    for (final doc in chapterDocs) {
      final sel = detectChapterNextPageSelector(doc);
      if (sel.isNotEmpty) return sel;
    }
    return '';
  }

  /// Tự dò cấu trúc danh sách truyện của 1 trang Khám Phá / Xếp Hạng (0 API)
  /// để tạo sẵn mục `explore.<sectionKey>` cho `SourceRule v1`.
  static ({BookListSectionRule rule, List<ExploreBookItem> sampleItems})?
      detectExploreSectionFromHtml({
    required Uri listUri,
    required String listHtml,
    String sourceId = 'preview',
  }) {
    if (detectSpaOrEmptyShell(listHtml).isSpaOrEmptyShell) return null;
    final doc = html_parser.parse(listHtml);

    const itemCandidates = [
      '.list-truyen .row',
      '.book-list li',
      '.novelslist li',
      '.rank-list li',
      '.hot-list li',
      'ul.list li',
      '.grid tr',
      'table.grid tr',
      '.item',
      '.book-item',
      'article',
    ];
    const titleCandidates = [
      'h3 a',
      'h2 a',
      '.truyen-title a',
      '.bookname a',
      '.title a',
      '.s2 a',
      'a[title]',
      'a',
    ];
    const authorCandidates = [
      '.author',
      '.s4',
      '.writer',
      'span.author',
      '[itemprop="author"]',
    ];
    const coverCandidates = [
      'img[data-src]',
      'img[data-original]',
      'img',
    ];

    // Thu thập thêm container lặp >= 3 phần tử có class cụ thể làm fallback.
    final candidateSelectors = <String>[...itemCandidates];
    final seenSel = candidateSelectors.toSet();
    final classCounts = <String, int>{};
    for (final el in doc.querySelectorAll('li, tr, div, article')) {
      final cls = (el.attributes['class'] ?? '')
          .trim()
          .split(RegExp(r'\s+'))
          .where((c) => c.isNotEmpty && !RegExp(r'[^a-zA-Z0-9_-]').hasMatch(c))
          .toList();
      if (cls.isEmpty) continue;
      if (el.querySelector('a[href]') == null) continue;
      final key = '.${cls.first}';
      classCounts[key] = (classCounts[key] ?? 0) + 1;
    }
    for (final entry in classCounts.entries) {
      if (entry.value >= 3 && seenSel.add(entry.key)) {
        candidateSelectors.add(entry.key);
      }
    }

    ({BookListSectionRule rule, List<ExploreBookItem> sampleItems})? best;
    var bestScore = 0;

    for (final itemSel in candidateSelectors) {
      List<Element> items;
      try {
        items = doc.querySelectorAll(itemSel);
      } catch (_) {
        continue;
      }
      if (items.length < 2) continue;

      String pickedTitleSel = '';
      var bestTitleHits = 0;
      for (final tSel in titleCandidates) {
        var hits = 0;
        for (final item in items.take(20)) {
          try {
            final a = item.querySelector(tSel);
            if (a == null) continue;
            final href = a.attributes['href']?.trim() ?? '';
            final text = a.text.trim();
            if (_isValidNavHref(href) && text.length >= 2 && text.length <= 100) {
              hits++;
            }
          } catch (_) {}
        }
        if (hits > bestTitleHits) {
          bestTitleHits = hits;
          pickedTitleSel = tSel;
        }
      }
      if (pickedTitleSel.isEmpty || bestTitleHits < 2) continue;

      String pickedAuthorSel = '';
      for (final aSel in authorCandidates) {
        var hits = 0;
        for (final item in items.take(15)) {
          try {
            final el = item.querySelector(aSel);
            if (el != null && el.text.trim().isNotEmpty) hits++;
          } catch (_) {}
        }
        if (hits >= 2) {
          pickedAuthorSel = aSel;
          break;
        }
      }

      String pickedCoverSel = '';
      for (final cSel in coverCandidates) {
        var hits = 0;
        for (final item in items.take(15)) {
          try {
            final img = item.querySelector(cSel);
            final src = (img?.attributes['data-src'] ??
                    img?.attributes['data-original'] ??
                    img?.attributes['src'] ??
                    '')
                .trim();
            if (src.isNotEmpty) hits++;
          } catch (_) {}
        }
        if (hits >= 2) {
          pickedCoverSel = cSel;
          break;
        }
      }

      final extracted = <ExploreBookItem>[];
      final seenUrls = <String>{};
      for (final item in items) {
        Element? linkEl;
        try {
          linkEl = item.querySelector(pickedTitleSel);
        } catch (_) {}
        if (linkEl == null) continue;
        final href = linkEl.attributes['href']?.trim() ?? '';
        final title = linkEl.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (!_isValidNavHref(href) || title.length < 2 || title.length > 120) {
          continue;
        }
        final resolvedUrl = listUri.resolve(href).toString();
        if (!seenUrls.add(resolvedUrl)) continue;
        final author = pickedAuthorSel.isNotEmpty
            ? (item.querySelector(pickedAuthorSel)?.text.trim() ?? '')
            : '';
        String? coverUrl;
        if (pickedCoverSel.isNotEmpty) {
          final img = item.querySelector(pickedCoverSel);
          final rawSrc = (img?.attributes['data-src'] ??
                  img?.attributes['data-original'] ??
                  img?.attributes['src'] ??
                  '')
              .trim();
          if (rawSrc.isNotEmpty) {
            coverUrl = listUri.resolve(rawSrc).toString();
          }
        }
        extracted.add(
          ExploreBookItem(
            sourceId: sourceId,
            url: resolvedUrl,
            title: title,
            author: author,
            coverUrl: coverUrl,
          ),
        );
      }

      if (extracted.length < 2) continue;
      final score = extracted.length * 4 +
          (pickedAuthorSel.isNotEmpty ? 6 : 0) +
          (pickedCoverSel.isNotEmpty ? 6 : 0);
      if (score > bestScore) {
        bestScore = score;
        best = (
          rule: BookListSectionRule(
            url: listUri.toString(),
            itemSelector: itemSel,
            titleSelector: pickedTitleSel,
            authorSelector: pickedAuthorSel,
            coverSelector: pickedCoverSel,
          ),
          sampleItems: extracted,
        );
      }
    }

    return best;
  }

  /// Tự dò `<form>` tìm kiếm GET trên trang web (0 API) để tạo sẵn khối `search` trong `SourceRule v1`.
  static SearchRule? detectSearchRule(Document doc, Uri pageUri) {
    final forms = doc.querySelectorAll('form');
    if (forms.isEmpty) return null;

    Element? bestForm;
    Element? bestInput;
    var bestScore = -1;

    for (final form in forms) {
      final method = (form.attributes['method'] ?? 'get').trim().toLowerCase();
      if (method.isNotEmpty && method != 'get') continue;

      final action = (form.attributes['action'] ?? '').trim();
      if (action.toLowerCase().startsWith('javascript:')) continue;

      for (final input in form.querySelectorAll('input')) {
        final type = (input.attributes['type'] ?? 'text').trim().toLowerCase();
        if (type != 'text' && type != 'search' && type.isNotEmpty) continue;
        final name = (input.attributes['name'] ?? '').trim();
        if (name.isEmpty) continue;

        var score = 1;
        final lowerName = name.toLowerCase();
        final lowerAction = action.toLowerCase();
        final lowerPlaceholder =
            (input.attributes['placeholder'] ?? '').toLowerCase();
        if (_preferredSearchInputNames.contains(lowerName)) score += 5;
        if (type == 'search') score += 4;
        if (lowerAction.contains('search') ||
            lowerAction.contains('tim-kiem') ||
            lowerAction.contains('so') ||
            lowerAction.contains('find')) {
          score += 4;
        }
        if (lowerPlaceholder.contains('tìm') ||
            lowerPlaceholder.contains('search') ||
            lowerPlaceholder.contains('搜索') ||
            lowerPlaceholder.contains('书名')) {
          score += 2;
        }
        if (score > bestScore) {
          bestScore = score;
          bestForm = form;
          bestInput = input;
        }
      }
    }

    if (bestForm == null || bestInput == null || bestScore < 4) return null;

    final rawAction = (bestForm.attributes['action'] ?? '').trim();
    final targetUri = rawAction.isNotEmpty
        ? pageUri.resolve(rawAction)
        : pageUri.replace(path: '/search', query: '');
    if (targetUri.scheme != 'http' && targetUri.scheme != 'https') {
      return null;
    }

    final queryParam = bestInput.attributes['name']!.trim();
    final queryParts = <String>[];
    for (final hidden in bestForm.querySelectorAll('input[type="hidden"]')) {
      final hName = (hidden.attributes['name'] ?? '').trim();
      final hVal = (hidden.attributes['value'] ?? '').trim();
      if (hName.isNotEmpty && hName != queryParam) {
        queryParts.add(
          '${Uri.encodeQueryComponent(hName)}=${Uri.encodeQueryComponent(hVal)}',
        );
      }
    }
    queryParts.add('${Uri.encodeQueryComponent(queryParam)}={query}');

    final baseWithoutQuery = Uri(
      scheme: targetUri.scheme,
      host: targetUri.host,
      port: targetUri.hasPort ? targetUri.port : null,
      path: targetUri.path,
    ).toString();
    final urlTemplate = '$baseWithoutQuery?${queryParts.join('&')}';

    final charsetHint = doc
        .querySelectorAll('meta[charset], meta[http-equiv]')
        .map((m) =>
            '${m.attributes['charset'] ?? ''} ${m.attributes['content'] ?? ''}')
        .join(' ')
        .toLowerCase();
    final queryEncoding = (charsetHint.contains('gbk') ||
            charsetHint.contains('gb2312') ||
            charsetHint.contains('gb18030'))
        ? 'gbk'
        : 'utf-8';

    return SearchRule(
      urlTemplate: urlTemplate,
      method: 'GET',
      queryEncoding: queryEncoding,
      listRule: const BookListSectionRule(
        itemSelector:
            '.list-truyen .row, .result-item, .search-list li, .grid tr, ul.list li',
        titleSelector: 'h3 a, .truyen-title a, .bookname a, a',
        authorSelector: '.author, .s4',
      ),
    );
  }

  /// Tự dò các node rác / quảng cáo nằm trong vùng nội dung chương (0 API).
  static List<String> detectChapterNoiseSelectors(
    Document chapterDoc,
    String contentSelector,
  ) {
    final result = <String>[..._defaultNoiseSelectors];
    final seen = result.toSet();
    if (contentSelector.trim().isEmpty) return result;

    Element? container;
    try {
      container = chapterDoc.querySelector(contentSelector);
    } catch (_) {
      return result;
    }
    if (container == null) return result;

    const noiseTokens = [
      'ads',
      'advert',
      'banner',
      'tips',
      'notice',
      'chapter-nav',
      'bottem',
      'recommend',
      'report',
      'read-notice',
    ];

    for (final child in container.querySelectorAll('div, p, span, section, a')) {
      final id = (child.attributes['id'] ?? '').trim();
      final classes = (child.attributes['class'] ?? '')
          .trim()
          .split(RegExp(r'\s+'))
          .where((c) => c.isNotEmpty)
          .toList();
      final lowerId = id.toLowerCase();
      if (id.isNotEmpty && noiseTokens.any(lowerId.contains)) {
        final sel = '#$id';
        if (seen.add(sel)) result.add(sel);
      }
      for (final cls in classes) {
        final lowerCls = cls.toLowerCase();
        if (noiseTokens.any(lowerCls.contains)) {
          final sel = '.$cls';
          if (seen.add(sel)) result.add(sel);
        }
      }
    }
    return result;
  }

  static const Set<String> _genericContainerTokens = {
    'content',
    'chapter',
    'chapter-c',
    'chapter-content',
    'text',
    'body',
    'main',
    'article',
    'row',
    'col',
    'container',
    'wrapper',
    'paragraph',
  };

  /// Gộp bộ lọc rác từ nhiều chương mẫu (tối đa 3 chương):
  /// 1) Gộp toàn bộ node rác đặc trưng của từng chương (`detectChapterNoiseSelectors`).
  /// 2) Khi có >= 2 chương: phát hiện thêm khối văn bản lặp lại giống hệt nhau giữa >= 2 chương
  ///    (watermark web, lời nhắc theo dõi, chân trang quảng cáo) nằm trong thẻ có `#id`/`.class`.
  static List<String> detectChapterNoiseSelectorsAcrossChapters(
    List<Document> chapterDocs,
    String contentSelector,
  ) {
    final result = <String>[..._defaultNoiseSelectors];
    final seen = result.toSet();
    if (chapterDocs.isEmpty || contentSelector.trim().isEmpty) {
      return result;
    }

    for (final doc in chapterDocs) {
      for (final sel in detectChapterNoiseSelectors(doc, contentSelector)) {
        if (seen.add(sel)) result.add(sel);
      }
    }

    if (chapterDocs.length >= 2) {
      // Bản đồ `(selector, normalizedText) -> tập chỉ số chương xuất hiện`.
      final textHitsBySelector = <String, Map<String, Set<int>>>{};
      for (var docIdx = 0; docIdx < chapterDocs.length; docIdx++) {
        Element? container;
        try {
          container = chapterDocs[docIdx].querySelector(contentSelector);
        } catch (_) {
          continue;
        }
        if (container == null) continue;

        for (final child in container.querySelectorAll('div, p, span, section, a')) {
          final text = child.text.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (text.length < 8 || text.length > 220) continue;

          final candidates = <String>[];
          final id = (child.attributes['id'] ?? '').trim();
          if (id.isNotEmpty && !_genericContainerTokens.contains(id.toLowerCase())) {
            candidates.add('#$id');
          }
          final classes = (child.attributes['class'] ?? '')
              .trim()
              .split(RegExp(r'\s+'))
              .where((c) =>
                  c.isNotEmpty &&
                  !_genericContainerTokens.contains(c.toLowerCase()))
              .toList();
          for (final cls in classes) {
            candidates.add('.$cls');
          }

          for (final sel in candidates) {
            textHitsBySelector
                .putIfAbsent(sel, () => <String, Set<int>>{})
                .putIfAbsent(text, () => <int>{})
                .add(docIdx);
          }
        }
      }

      for (final entry in textHitsBySelector.entries) {
        final repeatedAcrossChapters =
            entry.value.values.any((chapterSet) => chapterSet.length >= 2);
        if (repeatedAcrossChapters && seen.add(entry.key)) {
          result.add(entry.key);
        }
      }
    }

    return result;
  }

  /// Bước 2: Rút gọn HTML thành khung DOM nhẹ để gửi AI khi heuristic thất bại (tiết kiệm >90% token).
  static String extractDomSkeleton(String html, {int maxChars = 6000}) {
    final doc = html_parser.parse(html);
    final root = doc.body ?? doc.documentElement;
    if (root == null) return '';

    final buf = StringBuffer();
    _writeSkeletonNode(root, buf, depth: 0, maxChars: maxChars);
    return buf.toString().trim();
  }

  static void _writeSkeletonNode(
    Node node,
    StringBuffer buf, {
    required int depth,
    required int maxChars,
  }) {
    if (buf.length >= maxChars) return;
    if (node is Text) {
      final t = node.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isEmpty) return;
      final preview = t.length > 50 ? '${t.substring(0, 50)}…' : t;
      buf.write(preview);
      return;
    }
    if (node is! Element) return;
    final tag = (node.localName ?? '').toLowerCase();
    if (tag.isEmpty ||
        tag == 'script' ||
        tag == 'style' ||
        tag == 'noscript' ||
        tag == 'svg' ||
        tag == 'path' ||
        tag == 'iframe') {
      return;
    }

    final indent = '  ' * depth.clamp(0, 8);
    final attrs = <String>[];
    final id = node.attributes['id']?.trim();
    if (id != null && id.isNotEmpty) attrs.add('id="$id"');
    final cls = node.attributes['class']?.trim();
    if (cls != null && cls.isNotEmpty) {
      final shortCls = cls.split(RegExp(r'\s+')).take(3).join(' ');
      attrs.add('class="$shortCls"');
    }
    final itemProp = node.attributes['itemprop']?.trim();
    if (itemProp != null && itemProp.isNotEmpty) {
      attrs.add('itemprop="$itemProp"');
    }
    if (tag == 'a') {
      final href = node.attributes['href']?.trim();
      if (href != null && href.isNotEmpty) {
        final shortHref = href.length > 48 ? '${href.substring(0, 48)}…' : href;
        attrs.add('href="$shortHref"');
      }
    }

    final attrStr = attrs.isEmpty ? '' : ' ${attrs.join(' ')}';
    buf.writeln('$indent<$tag$attrStr>');

    // Giới hạn tối đa 3 phần tử lặp liên tiếp cùng thẻ (li, dd, tr, p) để giữ gọn khung DOM.
    var prevTag = '';
    var sameTagRun = 0;
    for (final child in node.nodes) {
      if (buf.length >= maxChars) break;
      if (child is Element) {
        final cTag = (child.localName ?? '').toLowerCase();
        if (cTag == prevTag &&
            (cTag == 'li' || cTag == 'dd' || cTag == 'tr' || cTag == 'p' || cTag == 'option')) {
          sameTagRun++;
          if (sameTagRun > 3) continue;
        } else {
          prevTag = cTag;
          sameTagRun = 1;
        }
      }
      _writeSkeletonNode(child, buf, depth: depth + 1, maxChars: maxChars);
    }

    if (buf.length < maxChars) {
      buf.writeln('$indent</$tag>');
    }
  }

  /// Bước 3: Tự động nhận diện ngôn ngữ chính (`zh`, `ko`, `vi`, `en`) dựa trên phân bố ký tự.
  static String detectLanguage(String text) {
    var cjk = 0;
    var hangul = 0;
    var vnDiacritic = 0;
    const vnSet =
        'àáảãạăằắẳẵặâầấẩẫậđèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵ';
    final sample = text.length > 2000 ? text.substring(0, 2000) : text;
    for (final unit in sample.runes) {
      if (unit >= 0x4E00 && unit <= 0x9FFF) {
        cjk++;
      } else if (unit >= 0xAC00 && unit <= 0xD7AF) {
        hangul++;
      } else if (vnSet.contains(String.fromCharCode(unit).toLowerCase())) {
        vnDiacritic++;
      }
    }
    if (hangul >= 15 && hangul >= cjk) return 'ko';
    if (cjk >= 15) return 'zh';
    if (vnDiacritic >= 10) return 'vi';
    return 'en';
  }

  static List<SampleChapterPage> _normalizeSampleChapters({
    required Uri detailUri,
    Uri? chapterUri,
    String? chapterHtml,
    List<SampleChapterPage> sampleChapters = const [],
  }) {
    if (sampleChapters.isNotEmpty) {
      return sampleChapters
          .where((c) => c.html.trim().isNotEmpty)
          .take(3)
          .toList();
    }
    if (chapterHtml != null && chapterHtml.trim().isNotEmpty) {
      return [
        SampleChapterPage(
          uri: chapterUri ?? detailUri,
          html: chapterHtml,
          title: 'Chương 1',
        ),
      ];
    }
    return const [];
  }

  /// Chạy thử & tạo lại `SourceRule v1` trực tiếp từ bộ selector người dùng chỉnh trên UI (0 mạng, 0 AI).
  static AutoParseResult buildAndPreviewFromSelectors({
    required Uri detailUri,
    required String detailHtml,
    Uri? chapterUri,
    String? chapterHtml,
    List<SampleChapterPage> sampleChapters = const [],
    required AutoParseDraftSelectors selectors,
  }) {
    final detailDoc = html_parser.parse(detailHtml);
    final chapters = _normalizeSampleChapters(
      detailUri: detailUri,
      chapterUri: chapterUri,
      chapterHtml: chapterHtml,
      sampleChapters: sampleChapters,
    );

    final check = _verifySelectors(
      detailDoc: detailDoc,
      detailUri: detailUri,
      sampleChapters: chapters,
      titleSelector: selectors.titleSelector.trim(),
      authorSelector: selectors.authorSelector.trim(),
      introSelector: selectors.introSelector.trim(),
      tocSelector: selectors.tocSelector.trim(),
      contentSelector: selectors.contentSelector.trim(),
      removeSelectors: selectors.removeSelectors,
      searchUrlTemplate: selectors.searchUrlTemplate.trim(),
    );

    if (!check.isValid) {
      return AutoParseResult(
        method: AutoParseMethod.failed,
        message: 'Selector chưa hợp lệ: ${check.errors.join('; ')}',
        preview: check.preview,
        draftSelectors: selectors,
      );
    }

    try {
      final built = _buildSourceAndRuleJson(
        detailUri: detailUri,
        selectors: selectors,
      );
      final stabilityNote = chapters.isNotEmpty
          ? ' • ${check.preview!.validChapterCount}/${chapters.length} chương mẫu ổn định'
          : '';
      return AutoParseResult(
        method: AutoParseMethod.heuristicZeroToken,
        message:
            'Kiểm thử selector thành công (0 AI): "${check.preview!.bookTitle}" '
            '(${check.preview!.tocCount} chương$stabilityNote).',
        sourceJson: built.sourceJson,
        ruleJson: built.ruleJson,
        preview: check.preview,
        draftSelectors: selectors,
        detectedSourceId: built.sourceId,
      );
    } on FormatException catch (e) {
      return AutoParseResult(
        method: AutoParseMethod.failed,
        message: e.message,
        preview: check.preview,
        draftSelectors: selectors,
      );
    }
  }

  /// Phân tích hoàn chỉnh: SPA pre-check -> Heuristic 0 token trên tối đa 3 chương mẫu -> AI tối đa 2 vòng (nếu bật).
  static Future<AutoParseResult> analyzePages({
    required Uri detailUri,
    required String detailHtml,
    Uri? chapterUri,
    String? chapterHtml,
    List<SampleChapterPage> sampleChapters = const [],
    String? sourceNameOverride,
    AutoParserAiCaller? aiCaller,
  }) async {
    final spaDetail = detectSpaOrEmptyShell(detailHtml);
    if (spaDetail.isSpaOrEmptyShell) {
      return AutoParseResult(
        method: AutoParseMethod.spaBlocked,
        message: spaDetail.reason,
      );
    }

    final rawChapters = _normalizeSampleChapters(
      detailUri: detailUri,
      chapterUri: chapterUri,
      chapterHtml: chapterHtml,
      sampleChapters: sampleChapters,
    );
    final validRawChapters = <SampleChapterPage>[];
    SpaDetectionResult? firstChapSpa;
    for (final ch in rawChapters) {
      final spaChap = detectSpaOrEmptyShell(ch.html);
      if (spaChap.isSpaOrEmptyShell) {
        firstChapSpa ??= spaChap;
      } else {
        validRawChapters.add(ch);
      }
    }
    if (rawChapters.isNotEmpty && validRawChapters.isEmpty && firstChapSpa != null) {
      return AutoParseResult(
        method: AutoParseMethod.spaBlocked,
        message: 'Trang chương bị chặn hoặc là SPA JS: ${firstChapSpa.reason}',
      );
    }

    // 1) Thử Readability Heuristic trước (0 token AI) trên tất cả chương mẫu tải được.
    final detailDoc = html_parser.parse(detailHtml);
    final chapterDocs =
        validRawChapters.map((c) => html_parser.parse(c.html)).toList();

    final hTitle = _pickFirstMatchingSelector(detailDoc, _titleCandidates);
    final hAuthor = _pickFirstMatchingSelector(detailDoc, _authorCandidates);
    final hIntro = _pickFirstMatchingSelector(detailDoc, _introCandidates);
    final hCover = _pickCoverSelector(detailDoc);
    final hToc = _pickTocSelector(detailDoc);
    final hTocNext = detectTocNextPageSelector(detailDoc);
    final hContent = chapterDocs.isNotEmpty
        ? _pickStableChapterContentSelector(chapterDocs)
        : '#content';
    final hChapterNext = _detectChapterNextAcrossDocs(chapterDocs);
    final hRemove = chapterDocs.isNotEmpty
        ? detectChapterNoiseSelectorsAcrossChapters(chapterDocs, hContent)
        : _defaultNoiseSelectors;
    final detectedSearch = detectSearchRule(detailDoc, detailUri);
    final resolvedName =
        (sourceNameOverride != null && sourceNameOverride.trim().isNotEmpty)
            ? sourceNameOverride.trim()
            : detailUri.host;

    final heuristicValidation = _verifySelectors(
      detailDoc: detailDoc,
      detailUri: detailUri,
      sampleChapters: validRawChapters,
      titleSelector: hTitle,
      authorSelector: hAuthor,
      introSelector: hIntro,
      tocSelector: hToc,
      contentSelector: hContent,
      removeSelectors: hRemove,
      searchUrlTemplate: detectedSearch?.urlTemplate ?? '',
    );

    if (heuristicValidation.isValid) {
      final lang = detectLanguage(
        '${heuristicValidation.preview!.bookTitle} ${heuristicValidation.preview!.introSnippet} ${heuristicValidation.preview!.chapterSample}',
      );
      final draft = AutoParseDraftSelectors(
        sourceName: resolvedName,
        lang: lang,
        titleSelector: hTitle,
        authorSelector: hAuthor,
        introSelector: hIntro,
        coverSelector: hCover,
        tocSelector: hToc,
        tocNextPageSelector: hTocNext,
        contentSelector: hContent,
        chapterNextPageSelector: hChapterNext,
        removeSelectors: hRemove,
        searchUrlTemplate: detectedSearch?.urlTemplate ?? '',
        searchQueryEncoding: detectedSearch?.queryEncoding ?? 'utf-8',
        searchItemSelector: detectedSearch?.listRule.itemSelector ?? '',
        searchTitleSelector: detectedSearch?.listRule.titleSelector ?? '',
        searchAuthorSelector: detectedSearch?.listRule.authorSelector ?? '',
      );
      final built = _buildSourceAndRuleJson(
        detailUri: detailUri,
        selectors: draft,
      );
      final stabilityNote = validRawChapters.isNotEmpty
          ? ', ${heuristicValidation.preview!.validChapterCount}/${validRawChapters.length} chương mẫu ổn định'
          : '';
      return AutoParseResult(
        method: AutoParseMethod.heuristicZeroToken,
        message:
            'Phân tích thành công bằng Readability Heuristic (0 token AI): '
            '"${heuristicValidation.preview!.bookTitle}" (${heuristicValidation.preview!.tocCount} chương$stabilityNote).',
        sourceJson: built.sourceJson,
        ruleJson: built.ruleJson,
        preview: heuristicValidation.preview,
        draftSelectors: draft,
        detectedSourceId: built.sourceId,
      );
    }

    // 2) Nếu heuristic chưa đủ điều kiện và không có AI caller -> trả bản nháp để chỉnh tay trực quan.
    final fallbackDraft = AutoParseDraftSelectors(
      sourceName: resolvedName,
      lang: detectLanguage(detailDoc.body?.text ?? ''),
      titleSelector: hTitle,
      authorSelector: hAuthor,
      introSelector: hIntro,
      coverSelector: hCover,
      tocSelector: hToc,
      contentSelector: hContent,
      removeSelectors: hRemove,
      searchUrlTemplate: detectedSearch?.urlTemplate ?? '',
      searchQueryEncoding: detectedSearch?.queryEncoding ?? 'utf-8',
      searchItemSelector: detectedSearch?.listRule.itemSelector ?? '',
      searchTitleSelector: detectedSearch?.listRule.titleSelector ?? '',
      searchAuthorSelector: detectedSearch?.listRule.authorSelector ?? '',
    );

    if (aiCaller == null) {
      return AutoParseResult(
        method: AutoParseMethod.failed,
        message:
            'Heuristic (0 token) chưa tách đủ selector (${heuristicValidation.errors.join('; ')}). '
            'Bạn có thể chỉnh trực tiếp CSS selector trong trình xem thử hoặc dùng WebView.',
        preview: heuristicValidation.preview,
        draftSelectors: fallbackDraft,
      );
    }

    // 3) Gửi DOM skeleton rút gọn cho AI tối đa 2 vòng tự sửa + tự chạy thử selector trên HTML thật.
    final detailSkeleton = extractDomSkeleton(detailHtml, maxChars: 4200);
    final chapterSkeleton = validRawChapters.isNotEmpty
        ? extractDomSkeleton(validRawChapters.first.html, maxChars: 2400)
        : '';

    const systemPrompt =
        'Bạn là chuyên gia phân tích HTML CSS Selector cho trình đọc tiểu thuyết OpenNovelAI.\n'
        'CHỈ trả về một JSON hợp lệ duy nhất (không markdown, không lời giải thích) với đúng 5 khóa:\n'
        '{"title_selector":"...","author_selector":"...","intro_selector":"...","toc_item_selector":"...","content_selector":"..."}\n'
        'Quy tắc:\n'
        '- Dùng CSS selector chuẩn tương thích Dart html package (không dùng :contains hay XPath).\n'
        '- toc_item_selector phải trỏ trực tiếp tới thẻ <a> danh sách chương.\n'
        '- Nếu không thấy tác giả/giới thiệu thì để chuỗi rỗng "".';

    var feedback = '';
    var totalIn = 0;
    var totalOut = 0;
    var lastErrors = heuristicValidation.errors;

    for (var round = 1; round <= maxAiRepairRounds; round++) {
      final userPromptBuf = StringBuffer()
        ..writeln('URL trang chi tiết: $detailUri')
        ..writeln('=== KHUNG DOM TRANG CHI TIẾT (RÚT GỌN) ===')
        ..writeln(detailSkeleton);
      if (chapterSkeleton.isNotEmpty) {
        userPromptBuf
          ..writeln()
          ..writeln('=== KHUNG DOM TRANG CHƯƠNG MẪU (RÚT GỌN) ===')
          ..writeln(chapterSkeleton);
      }
      if (feedback.isNotEmpty) {
        userPromptBuf
          ..writeln()
          ..writeln('=== LỖI CHẠY THỬ Ở VÒNG TRƯỚC (HÃY SỬA LẠI SELECTOR) ===')
          ..writeln(feedback);
      }

      final aiResp = await aiCaller(systemPrompt, userPromptBuf.toString());
      totalIn += aiResp.tokensIn;
      totalOut += aiResp.tokensOut;

      final parsedMap = _tryParseAiSelectorJson(aiResp.content);
      if (parsedMap == null) {
        feedback = 'Phản hồi vòng $round không phải JSON hợp lệ.';
        lastErrors = [feedback];
        continue;
      }

      final titleSel = (parsedMap['title_selector'] ?? '').toString().trim();
      final authorSel = (parsedMap['author_selector'] ?? '').toString().trim();
      final introSel = (parsedMap['intro_selector'] ?? '').toString().trim();
      final tocSel = (parsedMap['toc_item_selector'] ?? '').toString().trim();
      final contentSel = (parsedMap['content_selector'] ?? '').toString().trim();
      final effectiveContentSel = contentSel.isNotEmpty ? contentSel : '#content';
      final removeSel = chapterDocs.isNotEmpty
          ? detectChapterNoiseSelectorsAcrossChapters(
              chapterDocs,
              effectiveContentSel,
            )
          : _defaultNoiseSelectors;

      final check = _verifySelectors(
        detailDoc: detailDoc,
        detailUri: detailUri,
        sampleChapters: validRawChapters,
        titleSelector: titleSel,
        authorSelector: authorSel,
        introSelector: introSel,
        tocSelector: tocSel,
        contentSelector: effectiveContentSel,
        removeSelectors: removeSel,
        searchUrlTemplate: detectedSearch?.urlTemplate ?? '',
      );

      if (check.isValid) {
        final draft = fallbackDraft.copyWith(
          lang: detectLanguage(
            '${check.preview!.bookTitle} ${check.preview!.introSnippet} ${check.preview!.chapterSample}',
          ),
          titleSelector: titleSel,
          authorSelector: authorSel,
          introSelector: introSel,
          tocSelector: tocSel,
          contentSelector: effectiveContentSel,
          removeSelectors: removeSel,
        );
        final built = _buildSourceAndRuleJson(
          detailUri: detailUri,
          selectors: draft,
        );
        return AutoParseResult(
          method: AutoParseMethod.aiAssisted,
          message:
              'AI Auto-Parser tạo & kiểm chứng thành công ở vòng $round/$maxAiRepairRounds: '
              '"${check.preview!.bookTitle}" (${check.preview!.tocCount} chương).',
          sourceJson: built.sourceJson,
          ruleJson: built.ruleJson,
          preview: check.preview,
          draftSelectors: draft,
          detectedSourceId: built.sourceId,
          aiRoundsUsed: round,
          tokensIn: totalIn,
          tokensOut: totalOut,
        );
      }

      lastErrors = check.errors;
      feedback = check.errors.join('\n');
    }

    return AutoParseResult(
      method: AutoParseMethod.failed,
      message:
          'Không tạo được selector hợp lệ sau $maxAiRepairRounds vòng AI tự sửa: ${lastErrors.join('; ')}',
      preview: heuristicValidation.preview,
      draftSelectors: fallbackDraft,
      aiRoundsUsed: maxAiRepairRounds,
      tokensIn: totalIn,
      tokensOut: totalOut,
    );
  }

  /// Tạo [AutoParserAiCaller] nối trực tiếp tới OpenAI-compatible `/chat/completions`
  /// (kiểm tra HTTPS/loopback và không bao giờ ghi log API Key).
  static AutoParserAiCaller buildOpenAiCaller({
    required String baseUrl,
    required String model,
    required String apiKey,
    Dio? dio,
    bool allowAndroidEmulatorHost = kDebugMode,
  }) {
    final normalized = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final endpoint = '$normalized/chat/completions';
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme.toLowerCase() != 'https' &&
            !(uri.scheme.toLowerCase() == 'http' &&
                SecretRedactor.isAllowedLoopbackHost(
                  uri.host,
                  allowAndroidEmulatorHost: allowAndroidEmulatorHost,
                )))) {
      throw const FormatException(
        'Auto-Parser AI chỉ chấp nhận Base URL HTTPS (hoặc HTTP loopback).',
      );
    }
    final client = dio ?? Dio();
    final cleanKey = apiKey.replaceAll(RegExp(r'\s+'), '');

    return (String systemPrompt, String userPrompt) async {
      final headers = <String, String>{'Content-Type': 'application/json'};
      if (cleanKey.isNotEmpty) {
        headers['Authorization'] = 'Bearer $cleanKey';
      }
      final Response<dynamic> resp;
      try {
        resp = await client.post<dynamic>(
          endpoint,
          options: Options(
            headers: headers,
            sendTimeout: const Duration(seconds: 30),
            receiveTimeout: const Duration(seconds: 60),
          ),
          data: {
            'model': model,
            'temperature': 0.1,
            'messages': [
              {'role': 'system', 'content': systemPrompt},
              {'role': 'user', 'content': userPrompt},
            ],
          },
        );
      } on DioException catch (e) {
        throw FormatException(
          SecretRedactor.redact(
            'Lỗi mạng AI Auto-Parser (${e.type.name}): ${e.message ?? ''}',
            activeKey: cleanKey,
          ),
        );
      }
      final data = resp.data;
      if (data is! Map<String, dynamic>) {
        throw const FormatException('Phản hồi AI Auto-Parser không hợp lệ.');
      }
      final choices = data['choices'] as List<dynamic>?;
      final content = (choices != null && choices.isNotEmpty)
          ? (((choices.first as Map<String, dynamic>)['message']
                  as Map<String, dynamic>?)?['content'] as String?) ??
              ''
          : '';
      final usage = data['usage'] as Map<String, dynamic>?;
      return (
        content: content,
        tokensIn: (usage?['prompt_tokens'] as num?)?.toInt() ?? 0,
        tokensOut: (usage?['completion_tokens'] as num?)?.toInt() ?? 0,
      );
    };
  }

  static String _pickFirstMatchingSelector(
    Document doc,
    List<String> candidates,
  ) {
    for (final sel in candidates) {
      try {
        final el = doc.querySelector(sel);
        if (el != null && el.text.trim().isNotEmpty) {
          return sel;
        }
      } catch (_) {}
    }
    return '';
  }

  static String _pickCoverSelector(Document doc) {
    for (final sel in _coverCandidates) {
      try {
        final el = doc.querySelector(sel);
        if (el != null) {
          final src = (el.attributes['data-src'] ??
                  el.attributes['data-original'] ??
                  el.attributes['src'] ??
                  '')
              .trim();
          if (src.isNotEmpty) return sel;
        }
      } catch (_) {}
    }
    return '';
  }

  static String _pickTocSelector(Document doc) {
    for (final sel in _tocCandidates) {
      try {
        final matches = doc
            .querySelectorAll(sel)
            .where((a) =>
                (a.attributes['href']?.trim().isNotEmpty ?? false) &&
                a.text.trim().isNotEmpty)
            .toList();
        if (matches.length >= 2) return sel;
      } catch (_) {}
    }

    // Fallback: tìm container ul/ol/dl/div có >= 3 liên kết chứa số chương hoặc cùng mẫu URL.
    String bestSel = '';
    var bestScore = 0;
    for (final container in doc.querySelectorAll('ul, ol, dl, div')) {
      final id = container.attributes['id']?.trim() ?? '';
      final cls = (container.attributes['class']?.trim() ?? '')
          .split(RegExp(r'\s+'))
          .where((c) => c.isNotEmpty)
          .toList();
      if (id.isEmpty && cls.isEmpty) continue;
      final links = container
          .querySelectorAll('a')
          .where((a) =>
              (a.attributes['href']?.trim().isNotEmpty ?? false) &&
              a.text.trim().isNotEmpty)
          .toList();
      if (links.length < 3) continue;
      final chapterLike = links.where((a) {
        final t = a.text.trim().toLowerCase();
        return t.contains('chương') ||
            t.contains('第') ||
            t.contains('chapter') ||
            t.contains('화');
      }).length;
      final score = chapterLike * 3 + links.length;
      if (score > bestScore && chapterLike >= 2) {
        bestScore = score;
        bestSel = id.isNotEmpty ? '#$id a' : '.${cls.first} a';
      }
    }
    return bestSel;
  }

  /// Chọn selector nội dung ổn định nhất trên nhiều chương mẫu (ưu tiên khớp nhiều chương nhất).
  static String _pickStableChapterContentSelector(List<Document> chapterDocs) {
    if (chapterDocs.isEmpty) return '';
    if (chapterDocs.length == 1) {
      return _pickChapterContentSelector(chapterDocs.first);
    }

    final candidatePool = <String>{..._contentCandidates};
    for (final doc in chapterDocs) {
      final picked = _pickChapterContentSelector(doc);
      if (picked.isNotEmpty) candidatePool.add(picked);
    }

    var bestSel = '';
    var bestMatchCount = 0;
    var bestAvgScore = -1.0;

    for (final sel in candidatePool) {
      var matchCount = 0;
      var totalScore = 0.0;
      for (final doc in chapterDocs) {
        try {
          final el = doc.querySelector(sel);
          if (el == null) continue;
          final textLen = el.text.trim().length;
          if (textLen < 80) continue;
          final linkTextLen = el
              .querySelectorAll('a')
              .fold<int>(0, (sum, a) => sum + a.text.trim().length);
          final linkRatio = linkTextLen / textLen;
          if (linkRatio > 0.35) continue;
          matchCount++;
          totalScore += textLen * (1.0 - linkRatio);
        } catch (_) {}
      }
      if (matchCount == 0) continue;
      final avgScore = totalScore / matchCount;
      if (matchCount > bestMatchCount ||
          (matchCount == bestMatchCount && avgScore > bestAvgScore)) {
        bestMatchCount = matchCount;
        bestAvgScore = avgScore;
        bestSel = sel;
      }
    }

    return bestSel.isNotEmpty
        ? bestSel
        : _pickChapterContentSelector(chapterDocs.first);
  }

  static String _pickChapterContentSelector(Document doc) {
    for (final sel in _contentCandidates) {
      try {
        final el = doc.querySelector(sel);
        if (el != null && el.text.trim().length >= 80) {
          return sel;
        }
      } catch (_) {}
    }

    // Fallback Readability: chọn div/section có mật độ chữ cao nhất và ít thẻ <a>.
    String bestSel = '';
    var bestScore = 0.0;
    for (final el in doc.querySelectorAll('div, section, main')) {
      final id = el.attributes['id']?.trim() ?? '';
      final cls = (el.attributes['class']?.trim() ?? '')
          .split(RegExp(r'\s+'))
          .where((c) => c.isNotEmpty)
          .toList();
      if (id.isEmpty && cls.isEmpty) continue;
      final textLen = el.text.trim().length;
      if (textLen < 120) continue;
      final linkTextLen = el
          .querySelectorAll('a')
          .fold<int>(0, (sum, a) => sum + a.text.trim().length);
      final linkRatio = linkTextLen / textLen;
      if (linkRatio > 0.35) continue;
      final score = textLen * (1.0 - linkRatio);
      if (score > bestScore) {
        bestScore = score;
        bestSel = id.isNotEmpty ? '#$id' : '.${cls.first}';
      }
    }
    return bestSel;
  }

  static ({bool isValid, AutoParsePreview? preview, List<String> errors})
      _verifySelectors({
    required Document detailDoc,
    required Uri detailUri,
    required List<SampleChapterPage> sampleChapters,
    required String titleSelector,
    required String authorSelector,
    required String introSelector,
    required String tocSelector,
    required String contentSelector,
    List<String> removeSelectors = const [],
    String searchUrlTemplate = '',
  }) {
    final errors = <String>[];
    String title = '';
    if (titleSelector.isEmpty) {
      errors.add('Thiếu title_selector');
    } else {
      try {
        title = detailDoc.querySelector(titleSelector)?.text.trim() ?? '';
      } catch (_) {
        errors.add('title_selector "$titleSelector" sai cú pháp CSS');
      }
      if (title.isEmpty) {
        errors.add('title_selector "$titleSelector" khớp 0 phần tử');
      }
    }

    var tocCount = 0;
    if (tocSelector.isEmpty) {
      errors.add('Thiếu toc_item_selector');
    } else {
      try {
        tocCount = detailDoc
            .querySelectorAll(tocSelector)
            .where((a) =>
                (a.attributes['href']?.trim().isNotEmpty ?? false) &&
                a.text.trim().isNotEmpty)
            .length;
      } catch (_) {
        errors.add('toc_item_selector "$tocSelector" sai cú pháp CSS');
      }
      if (tocCount == 0) {
        errors.add('toc_item_selector "$tocSelector" khớp 0 chương');
      }
    }

    var firstValidSample = '';
    final chapterPreviews = <SampleChapterPreview>[];
    if (sampleChapters.isNotEmpty) {
      if (contentSelector.isEmpty) {
        errors.add('Thiếu content_selector cho trang chương');
      } else {
        for (var i = 0; i < sampleChapters.length; i++) {
          final chap = sampleChapters[i];
          final label = chap.title.trim().isNotEmpty
              ? chap.title.trim()
              : 'Chương mẫu ${i + 1}';
          try {
            final parsed = HtmlRuleParser.parseChapterPage(
              chap.html,
              SourceRuleConfig(
                charset: 'auto',
                titleSelector: titleSelector.isNotEmpty ? titleSelector : 'h1',
                authorSelector: authorSelector,
                statusSelector: '',
                introSelector: introSelector,
                tocItemSelector: tocSelector.isNotEmpty ? tocSelector : 'a',
                contentSelector: contentSelector,
                removeSelectors: removeSelectors,
              ),
              baseUri: chap.uri,
            );
            final raw = parsed.rawText.trim();
            final ok = raw.length >= 30;
            if (ok && firstValidSample.isEmpty) {
              firstValidSample = raw;
            }
            final snippet = raw.length > 500 ? '${raw.substring(0, 500)}…' : raw;
            chapterPreviews.add(
              SampleChapterPreview(
                index: i + 1,
                uri: chap.uri,
                title: label,
                sampleText: snippet,
                charCount: raw.length,
                isValid: ok,
                error: ok
                    ? null
                    : 'Chỉ tách được ${raw.length} ký tự (< 30)',
              ),
            );
          } catch (e) {
            chapterPreviews.add(
              SampleChapterPreview(
                index: i + 1,
                uri: chap.uri,
                title: label,
                sampleText: '',
                charCount: 0,
                isValid: false,
                error: 'Lỗi parse: $e',
              ),
            );
          }
        }

        final validCount = chapterPreviews.where((c) => c.isValid).length;
        final requiredStable = sampleChapters.length >= 2 ? 2 : 1;
        if (validCount < requiredStable) {
          errors.add(
            'content_selector "$contentSelector" chưa ổn định ($validCount/${sampleChapters.length} chương mẫu đạt >= 30 ký tự)',
          );
        }
      }
    }

    final author = authorSelector.isNotEmpty
        ? (detailDoc.querySelector(authorSelector)?.text.trim() ?? '')
        : '';
    var intro = '';
    if (introSelector.isNotEmpty) {
      try {
        final introEl = detailDoc.querySelector(introSelector);
        if (introEl != null) {
          final normalizedHtml = introEl.innerHtml
              .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
              .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n');
          intro = (html_parser.parseFragment(normalizedHtml).text ?? '')
              .replaceAll('\u00A0', ' ')
              .replaceAll(RegExp(r'[ \t]+'), ' ')
              .trim();
        }
      } catch (_) {}
    }
    final shortIntro = intro.length > 140 ? '${intro.substring(0, 140)}…' : intro;
    final shortChap = firstValidSample.length > 160
        ? '${firstValidSample.substring(0, 160)}…'
        : firstValidSample;

    final preview = AutoParsePreview(
      bookTitle: title,
      author: author,
      introSnippet: shortIntro,
      tocCount: tocCount,
      chapterSample: shortChap,
      searchSummary: searchUrlTemplate,
      chapterPreviews: chapterPreviews,
    );

    if (errors.isNotEmpty) {
      return (isValid: false, preview: preview, errors: errors);
    }

    return (
      isValid: true,
      preview: preview,
      errors: const [],
    );
  }

  static Map<String, dynamic>? _tryParseAiSelectorJson(String raw) {
    var cleaned = raw.trim();
    cleaned = cleaned
        .replaceAll(RegExp(r'^```[a-zA-Z]*\r?\n'), '')
        .replaceAll(RegExp(r'\r?\n```$'), '')
        .trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(cleaned.substring(start, end + 1));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static ({String sourceId, String sourceJson, String ruleJson})
      _buildSourceAndRuleJson({
    required Uri detailUri,
    required AutoParseDraftSelectors selectors,
  }) {
    final defaultPort = detailUri.scheme.toLowerCase() == 'https' ? 443 : 80;
    final portSuffix =
        (detailUri.hasPort && detailUri.port != defaultPort)
            ? ':${detailUri.port}'
            : '';
    final baseUrl = '${detailUri.scheme}://${detailUri.host}$portSuffix';
    final safeId =
        'auto_${detailUri.host.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_').toLowerCase()}';
    final name = selectors.sourceName.trim().isNotEmpty
        ? selectors.sourceName.trim()
        : detailUri.host;

    final detailMap = <String, Object?>{
      'title_selector': selectors.titleSelector.trim(),
      'author_selector': selectors.authorSelector.trim(),
      'intro_selector': selectors.introSelector.trim(),
      if (selectors.coverSelector.trim().isNotEmpty)
        'cover_selector': selectors.coverSelector.trim(),
    };

    final chapterMap = <String, Object?>{
      'content_selector': selectors.contentSelector.trim(),
      'max_pages': 3,
      if (selectors.chapterNextPageSelector.trim().isNotEmpty)
        'next_page_selector': selectors.chapterNextPageSelector.trim(),
      if (selectors.removeSelectors.isNotEmpty)
        'remove_selectors': selectors.removeSelectors,
    };

    final ruleMap = <String, Object?>{
      'schema_version': 1,
      'detail': detailMap,
      'toc': {
        'item_selector': selectors.tocSelector.trim(),
        'max_pages': 5,
        if (selectors.tocNextPageSelector.trim().isNotEmpty)
          'next_page_selector': selectors.tocNextPageSelector.trim(),
      },
      'chapter': chapterMap,
    };

    final searchUrl = selectors.searchUrlTemplate.trim();
    final searchItem = selectors.searchItemSelector.trim();
    final searchTitle = selectors.searchTitleSelector.trim();
    if (searchUrl.contains('{query}') &&
        searchItem.isNotEmpty &&
        searchTitle.isNotEmpty) {
      ruleMap['search'] = {
        'url_template': searchUrl,
        'method': 'GET',
        'query_encoding': selectors.searchQueryEncoding.trim().isNotEmpty
            ? selectors.searchQueryEncoding.trim()
            : 'utf-8',
        'item_selector': searchItem,
        'title_selector': searchTitle,
        if (selectors.searchAuthorSelector.trim().isNotEmpty)
          'author_selector': selectors.searchAuthorSelector.trim(),
      };
    }

    final ruleJsonStr = const JsonEncoder.withIndent('  ').convert(ruleMap);
    // Đảm bảo đầu ra luôn qua SourceRuleValidator chuẩn của app.
    final validation = SourceRuleValidator.validateJsonString(ruleJsonStr);
    if (!validation.isValid) {
      throw FormatException(
        'Auto-Parser sinh rule chưa hợp lệ: ${validation.errors.join('; ')}',
      );
    }

    final sourceObj = <String, Object?>{
      'id': safeId,
      'name': name,
      'base_url': baseUrl,
      'lang': selectors.lang.trim().isNotEmpty ? selectors.lang.trim() : 'zh',
      'charset': 'auto',
      'rule': ruleMap,
    };
    return (
      sourceId: safeId,
      sourceJson: const JsonEncoder.withIndent('  ').convert(sourceObj),
      ruleJson: ruleJsonStr,
    );
  }
}
