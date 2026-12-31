import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../ai/secret_redactor.dart';
import '../parser/html_rule_parser.dart';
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

class AutoParsePreview {
  const AutoParsePreview({
    required this.bookTitle,
    required this.author,
    required this.introSnippet,
    required this.tocCount,
    required this.chapterSample,
  });

  final String bookTitle;
  final String author;
  final String introSnippet;
  final int tocCount;
  final String chapterSample;
}

class AutoParseResult {
  const AutoParseResult({
    required this.method,
    required this.message,
    this.sourceJson,
    this.ruleJson,
    this.preview,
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

/// Bộ tự động phân tích & tạo `SourceRule v1` từ HTML trang truyện (SPEC.md 2.1 / P1-4):
/// 1) Tiền kiểm SPA / trang rỗng JS (`#__next`, `#__nuxt`, `#root`, body < 300 ký tự) -> dừng sớm (0 token).
/// 2) Readability Heuristic (0 token): dò selector tiêu đề, tác giả, văn án, mục lục & nội dung chương.
/// 3) Chỉ khi Heuristic thất bại mới rút gọn DOM (`extractDomSkeleton`) và gọi AI tối đa 2 vòng tự sửa,
///    luôn tự chạy thử selector trên HTML thật trước khi chấp nhận.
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
            'Trang này cần render JavaScript bằng WebView nên không thể cào HTML tĩnh.',
      );
    }
    if (asksJs && len < 250) {
      return SpaDetectionResult(
        isSpaOrEmptyShell: true,
        visibleTextLength: len,
        reason:
            'Trang yêu cầu bật JavaScript và nội dung tĩnh quá ngắn ($len ký tự).',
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

  /// Phân tích hoàn chỉnh: SPA pre-check -> Heuristic 0 token -> AI tối đa 2 vòng tự sửa.
  static Future<AutoParseResult> analyzePages({
    required Uri detailUri,
    required String detailHtml,
    Uri? chapterUri,
    String? chapterHtml,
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
    if (chapterHtml != null && chapterHtml.trim().isNotEmpty) {
      final spaChap = detectSpaOrEmptyShell(chapterHtml);
      if (spaChap.isSpaOrEmptyShell) {
        return AutoParseResult(
          method: AutoParseMethod.spaBlocked,
          message: 'Trang chương bị chặn hoặc là SPA JS: ${spaChap.reason}',
        );
      }
    }

    // 1) Thử Readability Heuristic trước (0 token AI).
    final detailDoc = html_parser.parse(detailHtml);
    final chapterDoc =
        (chapterHtml != null && chapterHtml.trim().isNotEmpty)
            ? html_parser.parse(chapterHtml)
            : null;

    final hTitle = _pickFirstMatchingSelector(detailDoc, _titleCandidates);
    final hAuthor = _pickFirstMatchingSelector(detailDoc, _authorCandidates);
    final hIntro = _pickFirstMatchingSelector(detailDoc, _introCandidates);
    final hToc = _pickTocSelector(detailDoc);
    final hContent = chapterDoc != null
        ? _pickChapterContentSelector(chapterDoc)
        : '#content';

    final heuristicValidation = _verifySelectors(
      detailDoc: detailDoc,
      detailUri: detailUri,
      chapterDoc: chapterDoc,
      chapterHtml: chapterHtml,
      chapterUri: chapterUri,
      titleSelector: hTitle,
      authorSelector: hAuthor,
      introSelector: hIntro,
      tocSelector: hToc,
      contentSelector: hContent,
    );

    if (heuristicValidation.isValid) {
      final built = _buildSourceAndRuleJson(
        detailUri: detailUri,
        sourceNameOverride: sourceNameOverride,
        lang: detectLanguage(
          '${heuristicValidation.preview!.bookTitle} ${heuristicValidation.preview!.introSnippet} ${heuristicValidation.preview!.chapterSample}',
        ),
        titleSelector: hTitle,
        authorSelector: hAuthor,
        introSelector: hIntro,
        tocSelector: hToc,
        contentSelector: hContent,
      );
      return AutoParseResult(
        method: AutoParseMethod.heuristicZeroToken,
        message:
            'Phân tích thành công bằng Readability Heuristic (0 token AI): '
            '"${heuristicValidation.preview!.bookTitle}" (${heuristicValidation.preview!.tocCount} chương).',
        sourceJson: built.sourceJson,
        ruleJson: built.ruleJson,
        preview: heuristicValidation.preview,
      );
    }

    // 2) Nếu heuristic chưa đủ điều kiện và không có AI caller -> trả lý do rõ ràng.
    if (aiCaller == null) {
      return AutoParseResult(
        method: AutoParseMethod.failed,
        message:
            'Heuristic (0 token) chưa tách đủ selector (${heuristicValidation.errors.join('; ')}). '
            'Hãy bật hỗ trợ AI (cần API Key) hoặc nhập SourceRule JSON thủ công.',
      );
    }

    // 3) Gửi DOM skeleton rút gọn cho AI tối đa 2 vòng tự sửa + tự chạy thử selector trên HTML thật.
    final detailSkeleton = extractDomSkeleton(detailHtml, maxChars: 4200);
    final chapterSkeleton = chapterHtml != null
        ? extractDomSkeleton(chapterHtml, maxChars: 2400)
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

      final check = _verifySelectors(
        detailDoc: detailDoc,
        detailUri: detailUri,
        chapterDoc: chapterDoc,
        chapterHtml: chapterHtml,
        chapterUri: chapterUri,
        titleSelector: titleSel,
        authorSelector: authorSel,
        introSelector: introSel,
        tocSelector: tocSel,
        contentSelector: contentSel.isNotEmpty ? contentSel : '#content',
      );

      if (check.isValid) {
        final built = _buildSourceAndRuleJson(
          detailUri: detailUri,
          sourceNameOverride: sourceNameOverride,
          lang: detectLanguage(
            '${check.preview!.bookTitle} ${check.preview!.introSnippet} ${check.preview!.chapterSample}',
          ),
          titleSelector: titleSel,
          authorSelector: authorSel,
          introSelector: introSel,
          tocSelector: tocSel,
          contentSelector: contentSel.isNotEmpty ? contentSel : '#content',
        );
        return AutoParseResult(
          method: AutoParseMethod.aiAssisted,
          message:
              'AI Auto-Parser tạo & kiểm chứng thành công ở vòng $round/$maxAiRepairRounds: '
              '"${check.preview!.bookTitle}" (${check.preview!.tocCount} chương).',
          sourceJson: built.sourceJson,
          ruleJson: built.ruleJson,
          preview: check.preview,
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
    required Document? chapterDoc,
    required String? chapterHtml,
    required Uri? chapterUri,
    required String titleSelector,
    required String authorSelector,
    required String introSelector,
    required String tocSelector,
    required String contentSelector,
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

    var chapterSample = '';
    if (chapterDoc != null && chapterHtml != null) {
      if (contentSelector.isEmpty) {
        errors.add('Thiếu content_selector cho trang chương');
      } else {
        try {
          final parsed = HtmlRuleParser.parseChapterPage(
            chapterHtml,
            SourceRuleConfig(
              charset: 'auto',
              titleSelector: titleSelector.isNotEmpty ? titleSelector : 'h1',
              authorSelector: authorSelector,
              statusSelector: '',
              introSelector: introSelector,
              tocItemSelector: tocSelector.isNotEmpty ? tocSelector : 'a',
              contentSelector: contentSelector,
            ),
            baseUri: chapterUri ?? detailUri,
          );
          chapterSample = parsed.rawText.trim();
          if (chapterSample.length < 30) {
            errors.add(
              'content_selector "$contentSelector" chỉ tách được ${chapterSample.length} ký tự (< 30)',
            );
          }
        } catch (e) {
          errors.add('content_selector "$contentSelector" lỗi khi chạy thử: $e');
        }
      }
    }

    if (errors.isNotEmpty) {
      return (isValid: false, preview: null, errors: errors);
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
    final shortChap = chapterSample.length > 160
        ? '${chapterSample.substring(0, 160)}…'
        : chapterSample;

    return (
      isValid: true,
      preview: AutoParsePreview(
        bookTitle: title,
        author: author,
        introSnippet: shortIntro,
        tocCount: tocCount,
        chapterSample: shortChap,
      ),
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

  static ({String sourceJson, String ruleJson}) _buildSourceAndRuleJson({
    required Uri detailUri,
    required String? sourceNameOverride,
    required String lang,
    required String titleSelector,
    required String authorSelector,
    required String introSelector,
    required String tocSelector,
    required String contentSelector,
  }) {
    final defaultPort = detailUri.scheme.toLowerCase() == 'https' ? 443 : 80;
    final portSuffix =
        (detailUri.hasPort && detailUri.port != defaultPort)
            ? ':${detailUri.port}'
            : '';
    final baseUrl = '${detailUri.scheme}://${detailUri.host}$portSuffix';
    final safeId =
        'auto_${detailUri.host.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_').toLowerCase()}';
    final name = (sourceNameOverride != null && sourceNameOverride.trim().isNotEmpty)
        ? sourceNameOverride.trim()
        : detailUri.host;

    final ruleMap = <String, Object?>{
      'schema_version': 1,
      'detail': {
        'title_selector': titleSelector,
        'author_selector': authorSelector,
        'intro_selector': introSelector,
      },
      'toc': {
        'item_selector': tocSelector,
        'max_pages': 5,
      },
      'chapter': {
        'content_selector': contentSelector,
        'max_pages': 3,
      },
    };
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
      'lang': lang,
      'charset': 'auto',
      'rule': ruleMap,
    };
    return (
      sourceJson: const JsonEncoder.withIndent('  ').convert(sourceObj),
      ruleJson: ruleJsonStr,
    );
  }
}
