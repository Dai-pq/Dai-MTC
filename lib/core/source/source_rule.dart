import 'dart:convert';

import '../parser/html_rule_parser.dart';

/// Rule cho một danh sách truyện (dùng cho `explore`, `ranking` hoặc `search`).
class BookListSectionRule {
  const BookListSectionRule({
    this.url = '',
    required this.itemSelector,
    required this.titleSelector,
    this.urlSelector = '',
    this.authorSelector = '',
    this.coverSelector = '',
    this.coverAttr = '',
    this.genreSelector = '',
    this.statusSelector = '',
    this.ratingSelector = '',
    this.latestChapterSelector = '',
    this.introSelector = '',
  });

  final String url;
  final String itemSelector;
  final String titleSelector;
  final String urlSelector;
  final String authorSelector;
  final String coverSelector;
  final String coverAttr;
  final String genreSelector;
  final String statusSelector;
  final String ratingSelector;
  final String latestChapterSelector;
  final String introSelector;

  String get effectiveUrlSelector =>
      urlSelector.isNotEmpty ? urlSelector : titleSelector;

  factory BookListSectionRule.fromJson(Map<String, dynamic> json) {
    return BookListSectionRule(
      url: _str(json['url']),
      itemSelector: _str(json['item_selector']),
      titleSelector: _str(json['title_selector']),
      urlSelector: _str(json['url_selector']),
      authorSelector: _str(json['author_selector']),
      coverSelector: _str(json['cover_selector']),
      coverAttr: _str(json['cover_attr']),
      genreSelector: _str(json['genre_selector']),
      statusSelector: _str(json['status_selector']),
      ratingSelector: _str(json['rating_selector']),
      latestChapterSelector: _str(json['latest_chapter_selector']),
      introSelector: _str(json['intro_selector']),
    );
  }

  Map<String, Object?> toJson() => {
        'url': url,
        'item_selector': itemSelector,
        'title_selector': titleSelector,
        if (urlSelector.isNotEmpty) 'url_selector': urlSelector,
        if (authorSelector.isNotEmpty) 'author_selector': authorSelector,
        if (coverSelector.isNotEmpty) 'cover_selector': coverSelector,
        if (coverAttr.isNotEmpty) 'cover_attr': coverAttr,
        if (genreSelector.isNotEmpty) 'genre_selector': genreSelector,
        if (statusSelector.isNotEmpty) 'status_selector': statusSelector,
        if (ratingSelector.isNotEmpty) 'rating_selector': ratingSelector,
        if (latestChapterSelector.isNotEmpty)
          'latest_chapter_selector': latestChapterSelector,
        if (introSelector.isNotEmpty) 'intro_selector': introSelector,
      };
}

class SearchRule {
  const SearchRule({
    required this.urlTemplate,
    this.method = 'GET',
    this.queryEncoding = 'utf-8',
    required this.listRule,
  });

  final String urlTemplate;
  final String method; // 'GET'
  final String queryEncoding; // 'utf-8' | 'gbk'
  final BookListSectionRule listRule;

  factory SearchRule.fromJson(Map<String, dynamic> json) {
    return SearchRule(
      urlTemplate: _str(json['url_template']),
      method: _str(json['method'], fallback: 'GET').toUpperCase(),
      queryEncoding:
          _str(json['query_encoding'], fallback: 'utf-8').toLowerCase(),
      listRule: BookListSectionRule.fromJson(json),
    );
  }

  Map<String, Object?> toJson() => {
        'url_template': urlTemplate,
        'method': method,
        'query_encoding': queryEncoding,
        ...listRule.toJson(),
      };
}

class DetailRule {
  const DetailRule({
    required this.titleSelector,
    this.authorSelector = '',
    this.statusSelector = '',
    this.introSelector = '',
    this.coverSelector = '',
    this.coverAttr = '',
    this.genreSelector = '',
    this.tocUrlSelector = '',
    this.completedKeywords = const [
      'full',
      'hoàn thành',
      'đã hoàn thành',
      '完结',
      '全本',
      '已完成',
    ],
  });

  final String titleSelector;
  final String authorSelector;
  final String statusSelector;
  final String introSelector;
  final String coverSelector;
  final String coverAttr;
  final String genreSelector;
  final String tocUrlSelector;
  final List<String> completedKeywords;

  factory DetailRule.fromJson(Map<String, dynamic> json) {
    final kw = _strList(json['completed_keywords']);
    return DetailRule(
      titleSelector: _str(json['title_selector']),
      authorSelector: _str(json['author_selector']),
      statusSelector: _str(json['status_selector']),
      introSelector: _str(json['intro_selector']),
      coverSelector: _str(json['cover_selector']),
      coverAttr: _str(json['cover_attr']),
      genreSelector: _str(json['genre_selector']),
      tocUrlSelector: _str(json['toc_url_selector']),
      completedKeywords: kw.isNotEmpty
          ? kw
          : const [
              'full',
              'hoàn thành',
              'đã hoàn thành',
              '完结',
              '全本',
              '已完成',
            ],
    );
  }

  Map<String, Object?> toJson() => {
        'title_selector': titleSelector,
        'author_selector': authorSelector,
        'status_selector': statusSelector,
        'intro_selector': introSelector,
        if (coverSelector.isNotEmpty) 'cover_selector': coverSelector,
        if (coverAttr.isNotEmpty) 'cover_attr': coverAttr,
        if (genreSelector.isNotEmpty) 'genre_selector': genreSelector,
        if (tocUrlSelector.isNotEmpty) 'toc_url_selector': tocUrlSelector,
        'completed_keywords': completedKeywords,
      };
}

class TocRule {
  const TocRule({
    required this.itemSelector,
    this.nextPageSelector = '',
    this.maxPages = 50,
    this.reverse = false,
  });

  final String itemSelector;
  final String nextPageSelector;
  final int maxPages;
  final bool reverse;

  factory TocRule.fromJson(Map<String, dynamic> json) {
    return TocRule(
      itemSelector: _str(json['item_selector']),
      nextPageSelector: _str(json['next_page_selector']),
      maxPages: (json['max_pages'] as num?)?.toInt() ?? 50,
      reverse: json['reverse'] == true,
    );
  }

  Map<String, Object?> toJson() => {
        'item_selector': itemSelector,
        if (nextPageSelector.isNotEmpty) 'next_page_selector': nextPageSelector,
        'max_pages': maxPages,
        'reverse': reverse,
      };
}

class ChapterRule {
  const ChapterRule({
    required this.contentSelector,
    this.removeSelectors = const ['script', 'style', '.ads-responsive'],
    this.nextPageSelector = '',
    this.nextPageTextContains = '',
    this.maxPages = 10,
    this.adLinePatterns = const [
      '请收藏本站',
      '飘天文学',
      'Quảng cáo rác',
    ],
  });

  final String contentSelector;
  final List<String> removeSelectors;
  final String nextPageSelector;
  final String nextPageTextContains;
  final int maxPages;
  final List<String> adLinePatterns;

  factory ChapterRule.fromJson(Map<String, dynamic> json) {
    final rem = _strList(json['remove_selectors']);
    final ads = _strList(json['ad_line_patterns']);
    return ChapterRule(
      contentSelector: _str(json['content_selector']),
      removeSelectors:
          rem.isNotEmpty ? rem : const ['script', 'style', '.ads-responsive'],
      nextPageSelector: _str(json['next_page_selector']),
      nextPageTextContains: _str(json['next_page_text_contains']),
      maxPages: (json['max_pages'] as num?)?.toInt() ?? 10,
      adLinePatterns: ads.isNotEmpty
          ? ads
          : const ['请收藏本站', '飘天文学', 'Quảng cáo rác'],
    );
  }

  Map<String, Object?> toJson() => {
        'content_selector': contentSelector,
        'remove_selectors': removeSelectors,
        if (nextPageSelector.isNotEmpty) 'next_page_selector': nextPageSelector,
        if (nextPageTextContains.isNotEmpty)
          'next_page_text_contains': nextPageTextContains,
        'max_pages': maxPages,
        'ad_line_patterns': adLinePatterns,
      };
}

/// Rule Schema v1 đầy đủ cho 1 nguồn truyện.
class SourceRule {
  const SourceRule({
    this.schemaVersion = 1,
    this.search,
    this.explore = const {},
    required this.detail,
    required this.toc,
    required this.chapter,
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final SearchRule? search;
  final Map<String, BookListSectionRule> explore;
  final DetailRule detail;
  final TocRule toc;
  final ChapterRule chapter;

  /// Chuyển đổi sang [SourceRuleConfig] để dùng với [HtmlRuleParser].
  SourceRuleConfig toHtmlRuleConfig({String charset = 'auto'}) {
    return SourceRuleConfig(
      charset: charset,
      titleSelector: detail.titleSelector,
      authorSelector: detail.authorSelector,
      statusSelector: detail.statusSelector,
      introSelector: detail.introSelector,
      tocItemSelector: toc.itemSelector,
      contentSelector: chapter.contentSelector,
      removeSelectors: chapter.removeSelectors,
      nextPageSelector:
          chapter.nextPageSelector.isNotEmpty ? chapter.nextPageSelector : null,
      adLinePatterns: chapter.adLinePatterns,
    );
  }

  factory SourceRule.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('rule_json phải là một JSON Object.');
    }
    return SourceRule.fromJson(decoded);
  }

  factory SourceRule.fromJson(Map<String, dynamic> json) {
    final schemaVersion = (json['schema_version'] as num?)?.toInt() ?? 1;

    SearchRule? search;
    if (json['search'] is Map<String, dynamic>) {
      search = SearchRule.fromJson(json['search'] as Map<String, dynamic>);
    }

    final explore = <String, BookListSectionRule>{};
    if (json['explore'] is Map<String, dynamic>) {
      final rawExplore = json['explore'] as Map<String, dynamic>;
      for (final entry in rawExplore.entries) {
        if (entry.value is Map<String, dynamic>) {
          explore[entry.key] = BookListSectionRule.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
    }

    final detailMap = json['detail'] is Map<String, dynamic>
        ? json['detail'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final tocMap = json['toc'] is Map<String, dynamic>
        ? json['toc'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final chapterMap = json['chapter'] is Map<String, dynamic>
        ? json['chapter'] as Map<String, dynamic>
        : const <String, dynamic>{};

    return SourceRule(
      schemaVersion: schemaVersion,
      search: search,
      explore: explore,
      detail: DetailRule.fromJson(detailMap),
      toc: TocRule.fromJson(tocMap),
      chapter: ChapterRule.fromJson(chapterMap),
    );
  }

  Map<String, Object?> toJson() => {
        'schema_version': schemaVersion,
        if (search != null) 'search': search!.toJson(),
        if (explore.isNotEmpty)
          'explore': explore.map((k, v) => MapEntry(k, v.toJson())),
        'detail': detail.toJson(),
        'toc': toc.toJson(),
        'chapter': chapter.toJson(),
      };
}

class SourceRuleValidationResult {
  const SourceRuleValidationResult({
    this.errors = const [],
    this.warnings = const [],
  });

  final List<String> errors;
  final List<String> warnings;

  bool get isValid => errors.isEmpty;
}

class SourceRuleValidator {
  static const supportedQueryEncodings = {'utf-8', 'gbk', 'gb18030'};

  static SourceRuleValidationResult validate(SourceRule rule) {
    final errors = <String>[];
    final warnings = <String>[];

    if (rule.schemaVersion != SourceRule.currentSchemaVersion) {
      errors.add(
        'schema_version=${rule.schemaVersion} không được hỗ trợ '
        '(chỉ hỗ trợ phiên bản ${SourceRule.currentSchemaVersion}).',
      );
    }

    if (rule.detail.titleSelector.isEmpty) {
      errors.add('detail.title_selector là bắt buộc.');
    }
    if (rule.toc.itemSelector.isEmpty) {
      errors.add('toc.item_selector là bắt buộc.');
    }
    if (rule.toc.maxPages < 1 || rule.toc.maxPages > 200) {
      errors.add('toc.max_pages phải nằm trong khoảng 1..200.');
    }
    if (rule.chapter.contentSelector.isEmpty) {
      errors.add('chapter.content_selector là bắt buộc.');
    }
    if (rule.chapter.maxPages < 1 || rule.chapter.maxPages > 30) {
      errors.add('chapter.max_pages phải nằm trong khoảng 1..30.');
    }

    final search = rule.search;
    if (search == null) {
      warnings.add('Thiếu khối search — nguồn sẽ không xuất hiện khi tìm kiếm.');
    } else {
      if (search.urlTemplate.isEmpty || !search.urlTemplate.contains('{query}')) {
        errors.add('search.url_template phải chứa placeholder {query}.');
      }
      if (search.method != 'GET') {
        errors.add('search.method hiện chỉ hỗ trợ GET.');
      }
      if (!supportedQueryEncodings.contains(search.queryEncoding)) {
        errors.add(
          'search.query_encoding="${search.queryEncoding}" không hợp lệ.',
        );
      }
      if (search.listRule.itemSelector.isEmpty) {
        errors.add('search.item_selector là bắt buộc.');
      }
      if (search.listRule.titleSelector.isEmpty) {
        errors.add('search.title_selector là bắt buộc.');
      }
    }

    if (rule.explore.isEmpty) {
      warnings.add('Thiếu khối explore — Khám Phá/Xếp Hạng không đồng bộ được.');
    } else {
      for (final entry in rule.explore.entries) {
        final sec = entry.value;
        if (sec.url.isEmpty) {
          errors.add('explore.${entry.key}.url là bắt buộc.');
        }
        if (sec.itemSelector.isEmpty) {
          errors.add('explore.${entry.key}.item_selector là bắt buộc.');
        }
        if (sec.titleSelector.isEmpty) {
          errors.add('explore.${entry.key}.title_selector là bắt buộc.');
        }
      }
    }

    return SourceRuleValidationResult(errors: errors, warnings: warnings);
  }

  static SourceRuleValidationResult validateJsonString(String rawJson) {
    try {
      final rule = SourceRule.fromJsonString(rawJson);
      return validate(rule);
    } on FormatException catch (e) {
      return SourceRuleValidationResult(errors: ['JSON không hợp lệ: ${e.message}']);
    } catch (e) {
      return SourceRuleValidationResult(errors: ['Lỗi đọc rule JSON: $e']);
    }
  }
}

String _str(Object? value, {String fallback = ''}) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }
  return fallback;
}

List<String> _strList(Object? value) {
  if (value is! List) return const [];
  return value
      .map((e) => e.toString().trim())
      .where((e) => e.isNotEmpty)
      .toList();
}
