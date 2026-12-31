import 'dart:convert';

import '../storage/stable_id.dart';
import 'source_rule.dart';

class LegadoConversionOutcome {
  const LegadoConversionOutcome({
    required this.sources,
    required this.skippedCount,
    required this.skippedReasons,
  });

  /// Danh sách bản ghi nguồn đã chuẩn hóa sang định dạng OpenNovelAI (`SourceRepoManager`).
  final List<Map<String, dynamic>> sources;
  final int skippedCount;
  final List<String> skippedReasons;
}

/// Bộ chuyển đổi tập con Legado 3.0 Book Source JSON (HTML/CSS tĩnh) sang `SourceRule v1` (GĐ 14.2).
/// Tuyệt đối KHÔNG thực thi mã JavaScript (`@js:`, `<js>`, `java.`) để giữ an toàn & ổn định.
class LegadoSourceImporter {
  static bool isLegadoEntry(Object? entry) {
    return entry is Map<String, dynamic> &&
        entry.containsKey('bookSourceUrl') &&
        entry.containsKey('bookSourceName');
  }

  static bool isLegadoPayload(Object? decoded) {
    if (isLegadoEntry(decoded)) return true;
    if (decoded is List && decoded.isNotEmpty) {
      return decoded.any(isLegadoEntry);
    }
    return false;
  }

  static bool _containsUnsupportedScript(String? expr) {
    if (expr == null || expr.trim().isEmpty) return false;
    final lower = expr.toLowerCase();
    return lower.contains('@js:') ||
        lower.contains('<js>') ||
        lower.contains('java.') ||
        lower.startsWith(r'$.') ||
        lower.startsWith('//') ||
        lower.startsWith('@xpath:');
  }

  /// Chuyển một biểu thức selector đơn giản của Legado (Jsoup/CSS shorthand)
  /// sang CSS selector tương thích `package:html` + hậu tố `@index`.
  static String? convertSelector(String? raw) {
    if (raw == null) return null;
    var expr = raw.trim();
    if (expr.isEmpty) return null;
    if (_containsUnsupportedScript(expr)) return null;

    // Bỏ tiền tố @css:
    if (expr.toLowerCase().startsWith('@css:')) {
      expr = expr.substring(5).trim();
    }

    // Bỏ phần hậu xử lý regex `##pattern##replacement` (được tách riêng sang ad_line_patterns nếu cần).
    final regexSep = expr.indexOf('##');
    if (regexSep >= 0) {
      expr = expr.substring(0, regexSep).trim();
    }
    if (expr.isEmpty) return null;

    // Hỗ trợ fallback `||` bằng danh sách CSS phân tách bởi dấu phẩy.
    final orBranches = expr
        .split('||')
        .map((b) => _convertSingleChain(b.trim()))
        .where((b) => b != null && b.isNotEmpty)
        .cast<String>()
        .toList();
    if (orBranches.isEmpty) return null;
    return orBranches.join(', ');
  }

  static String? _convertSingleChain(String chain) {
    if (chain.isEmpty) return null;
    // Bỏ phép ghép `&&` nâng cao bằng cách lấy nhánh đầu tiên an toàn.
    final cleanChain = chain.split('&&').first.trim();
    final parts = cleanChain
        .split('@')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;

    final cssParts = <String>[];
    for (final part in parts) {
      final lower = part.toLowerCase();
      // Bỏ các toán tử trích thuộc tính/văn bản ở cuối chuỗi Legado.
      if (lower == 'text' ||
          lower == 'textnodes' ||
          lower == 'owntext' ||
          lower == 'html' ||
          lower == 'all' ||
          lower == 'href' ||
          lower == 'src' ||
          lower == 'data-src' ||
          lower == 'data-original') {
        continue;
      }
      final converted = _convertSegment(part);
      if (converted == null) return null;
      cssParts.add(converted);
    }
    if (cssParts.isEmpty) return null;
    return cssParts.join(' ');
  }

  static String? _convertSegment(String segment) {
    var seg = segment.trim();
    if (seg.isEmpty) return null;
    if (seg.startsWith(':')) return null;

    // Dạng `class.foo.0`, `id.bar`, `tag.a.1`
    final shorthand = RegExp(
      r'^(class|id|tag)\.([^.\[\s!]+)(?:\.(-?\d+))?$',
      caseSensitive: false,
    ).firstMatch(seg);
    if (shorthand != null) {
      final kind = shorthand.group(1)!.toLowerCase();
      final name = shorthand.group(2)!.trim();
      final idxRaw = shorthand.group(3);
      final idx = idxRaw != null ? int.tryParse(idxRaw) : null;
      if (idx != null && idx < 0) return null; // Chưa hỗ trợ index âm kiểu Legado
      final prefix = kind == 'class'
          ? '.$name'
          : (kind == 'id' ? '#$name' : name);
      return idx != null ? '$prefix@$idx' : prefix;
    }

    // Dạng `div.item.0` -> `div.item@0`
    final indexed = RegExp(r'^(.+?)\.(\d+)$').firstMatch(seg);
    if (indexed != null) {
      seg = '${indexed.group(1)}@${indexed.group(2)}';
    }
    return seg;
  }

  static String? _extractCoverAttr(String? rawCoverRule) {
    if (rawCoverRule == null) return null;
    final lower = rawCoverRule.toLowerCase();
    if (lower.contains('@data-original')) return 'data-original';
    if (lower.contains('@data-src')) return 'data-src';
    if (lower.contains('@src')) return 'src';
    return null;
  }

  static List<String> _extractAdPatterns(String? rawContentRule, String? replaceRegex) {
    final patterns = <String>[];
    for (final src in [rawContentRule, replaceRegex]) {
      if (src == null || !src.contains('##')) continue;
      final parts = src.split('##');
      if (parts.length >= 2) {
        final pat = parts[1].trim();
        if (pat.isNotEmpty && pat.length <= 80 && !pat.contains('(')) {
          patterns.add(pat);
        }
      }
    }
    return patterns;
  }

  static Map<String, dynamic> _parseSearchUrlMeta(String? rawSearchUrl) {
    if (rawSearchUrl == null || rawSearchUrl.trim().isEmpty) {
      return const {};
    }
    var urlPart = rawSearchUrl.trim();
    var charset = 'utf-8';
    var method = 'GET';

    final commaBrace = urlPart.indexOf(',{');
    if (commaBrace > 0) {
      final metaJson = urlPart.substring(commaBrace + 1).trim();
      urlPart = urlPart.substring(0, commaBrace).trim();
      try {
        final decoded = jsonDecode(metaJson);
        if (decoded is Map<String, dynamic>) {
          final cs = (decoded['charset'] as String?)?.trim().toLowerCase();
          if (cs != null && cs.isNotEmpty) charset = cs;
          final m = (decoded['method'] as String?)?.trim().toUpperCase();
          if (m != null && m.isNotEmpty) method = m;
        }
      } catch (_) {}
    }

    urlPart = urlPart
        .replaceAll('{{key}}', '{query}')
        .replaceAll('{{page}}', '1');
    return {
      'url_template': urlPart,
      'method': method,
      'query_encoding': charset.contains('gb') ? 'gbk' : 'utf-8',
    };
  }

  static Map<String, String> _parseHeaders(Object? rawHeader) {
    if (rawHeader is Map<String, dynamic>) {
      return rawHeader.map((k, v) => MapEntry(k, v.toString()));
    }
    if (rawHeader is String && rawHeader.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(rawHeader);
        if (decoded is Map<String, dynamic>) {
          return decoded.map((k, v) => MapEntry(k, v.toString()));
        }
      } catch (_) {}
    }
    return const {};
  }

  /// Chuyển đổi 1 hoặc nhiều bản ghi Legado JSON sang danh sách nguồn OpenNovelAI hợp lệ.
  static LegadoConversionOutcome convert(Object? decoded) {
    final rawList = decoded is List ? decoded : [decoded];
    final converted = <Map<String, dynamic>>[];
    var skipped = 0;
    final reasons = <String>[];

    for (final item in rawList) {
      if (!isLegadoEntry(item)) continue;
      final map = item as Map<String, dynamic>;
      final name = (map['bookSourceName'] as String?)?.trim() ?? 'Legado Source';
      final baseUrl = (map['bookSourceUrl'] as String?)?.trim() ?? '';
      final sourceType = (map['bookSourceType'] as num?)?.toInt() ?? 0;

      if (sourceType != 0) {
        skipped++;
        reasons.add('$name: chỉ hỗ trợ nguồn truyện chữ (bookSourceType = 0)');
        continue;
      }
      if (!baseUrl.startsWith('http://') && !baseUrl.startsWith('https://')) {
        skipped++;
        reasons.add('$name: bookSourceUrl không hợp lệ');
        continue;
      }

      final ruleBookInfo = map['ruleBookInfo'] is Map<String, dynamic>
          ? map['ruleBookInfo'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final ruleToc = map['ruleToc'] is Map<String, dynamic>
          ? map['ruleToc'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final ruleContent = map['ruleContent'] is Map<String, dynamic>
          ? map['ruleContent'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final ruleSearch = map['ruleSearch'] is Map<String, dynamic>
          ? map['ruleSearch'] as Map<String, dynamic>
          : const <String, dynamic>{};

      final rawTocList = ruleToc['chapterList'] as String?;
      final rawContent = ruleContent['content'] as String?;
      if (_containsUnsupportedScript(rawTocList) ||
          _containsUnsupportedScript(rawContent) ||
          _containsUnsupportedScript(map['searchUrl'] as String?)) {
        skipped++;
        reasons.add('$name: nguồn sử dụng JS/XPath động chưa hỗ trợ');
        continue;
      }

      final tocSelector = convertSelector(rawTocList);
      final contentSelector = convertSelector(rawContent);
      if (tocSelector == null || contentSelector == null) {
        skipped++;
        reasons.add('$name: thiếu hoặc không chuyển được selector mục lục/nội dung');
        continue;
      }

      final detailTitle = convertSelector(ruleBookInfo['name'] as String?) ?? 'h1';
      final detailAuthor = convertSelector(ruleBookInfo['author'] as String?);
      final detailIntro = convertSelector(ruleBookInfo['intro'] as String?);
      final detailCover = convertSelector(ruleBookInfo['coverUrl'] as String?);
      final detailTocUrl = convertSelector(ruleBookInfo['tocUrl'] as String?);
      final detailGenre = convertSelector(ruleBookInfo['kind'] as String?);

      final tocNext = convertSelector(ruleToc['nextTocUrl'] as String?);
      final contentNext = convertSelector(ruleContent['nextContentUrl'] as String?);
      final adPatterns = _extractAdPatterns(
        rawContent,
        ruleContent['replaceRegex'] as String?,
      );

      final searchMeta = _parseSearchUrlMeta(map['searchUrl'] as String?);
      Map<String, dynamic>? searchRule;
      final searchItemSel = convertSelector(ruleSearch['bookList'] as String?);
      final searchTitleSel = convertSelector(ruleSearch['name'] as String?);
      if (searchMeta.isNotEmpty &&
          searchMeta['method'] == 'GET' &&
          searchItemSel != null &&
          searchTitleSel != null) {
        searchRule = {
          'url_template': searchMeta['url_template'],
          'method': 'GET',
          'query_encoding': searchMeta['query_encoding'],
          'item_selector': searchItemSel,
          'title_selector': searchTitleSel,
          if (convertSelector(ruleSearch['bookUrl'] as String?) != null)
            'url_selector': convertSelector(ruleSearch['bookUrl'] as String?),
          if (convertSelector(ruleSearch['author'] as String?) != null)
            'author_selector': convertSelector(ruleSearch['author'] as String?),
          if (convertSelector(ruleSearch['coverUrl'] as String?) != null)
            'cover_selector': convertSelector(ruleSearch['coverUrl'] as String?),
          if (_extractCoverAttr(ruleSearch['coverUrl'] as String?) != null)
            'cover_attr': _extractCoverAttr(ruleSearch['coverUrl'] as String?),
          if (convertSelector(ruleSearch['lastChapter'] as String?) != null)
            'latest_chapter_selector':
                convertSelector(ruleSearch['lastChapter'] as String?),
        };
      }

      final ruleMap = <String, dynamic>{
        'schema_version': SourceRule.currentSchemaVersion,
        if (searchRule != null) 'search': searchRule,
        'detail': {
          'title_selector': detailTitle,
          if (detailAuthor != null) 'author_selector': detailAuthor,
          if (detailIntro != null) 'intro_selector': detailIntro,
          if (detailCover != null) 'cover_selector': detailCover,
          if (_extractCoverAttr(ruleBookInfo['coverUrl'] as String?) != null)
            'cover_attr': _extractCoverAttr(ruleBookInfo['coverUrl'] as String?),
          if (detailGenre != null) 'genre_selector': detailGenre,
          if (detailTocUrl != null) 'toc_url_selector': detailTocUrl,
          'completed_keywords': const ['已完成', '完结', '全本', 'full', 'hoàn thành'],
        },
        'toc': {
          'item_selector': tocSelector,
          if (tocNext != null) 'next_page_selector': tocNext,
          'max_pages': 50,
          'reverse': false,
        },
        'chapter': {
          'content_selector': contentSelector,
          'remove_selectors': const ['script', 'style'],
          if (contentNext != null) 'next_page_selector': contentNext,
          'max_pages': 10,
          if (adPatterns.isNotEmpty) 'ad_line_patterns': adPatterns,
        },
      };

      final validated = SourceRuleValidator.validate(SourceRule.fromJson(ruleMap));
      if (!validated.isValid) {
        skipped++;
        reasons.add('$name: ${validated.errors.join("; ")}');
        continue;
      }

      final uri = Uri.tryParse(baseUrl);
      final hostSlug = (uri?.host ?? name)
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      final isGbk = searchMeta['query_encoding'] == 'gbk';
      final isVi = RegExp(r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]', caseSensitive: false)
          .hasMatch(name);

      converted.add({
        'id': stableLegadoSourceId(hostSlug, baseUrl),
        'name': '$name (Legado)',
        'base_url': baseUrl,
        'mirror_urls': const <String>[],
        'lang': isVi ? 'vi' : 'zh',
        'type': 'rule',
        'charset': isGbk ? 'gb18030' : 'auto',
        'headers': _parseHeaders(map['header']),
        'requires_webview_cookie': false,
        'timeout_ms': 15000,
        'version': 1,
        'rule': ruleMap,
      });
    }

    return LegadoConversionOutcome(
      sources: converted,
      skippedCount: skipped,
      skippedReasons: reasons,
    );
  }
}
