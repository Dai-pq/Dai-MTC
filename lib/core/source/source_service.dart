import 'dart:async';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../parser/html_rule_parser.dart';
import '../parser/source_http_client.dart';
import '../parser/source_repo_manager.dart';
import '../storage/book_repository.dart';
import '../storage/secure_source_cookie_store.dart';
import 'source_rule.dart';

class SourceServiceException implements Exception {
  const SourceServiceException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'SourceServiceException: $message';
}

class CloudflareBlockedException extends SourceServiceException {
  const CloudflareBlockedException({
    required this.sourceId,
    required this.url,
    required int statusCode,
  }) : super(
          'Nguồn "$sourceId" đang yêu cầu xác minh Cloudflare (HTTP $statusCode). '
          'Vui lòng mở trang xác minh thủ công.',
          statusCode: statusCode,
        );

  final String sourceId;
  final Uri url;
}

class FetchedBookDetail {
  const FetchedBookDetail({
    required this.title,
    required this.author,
    required this.status,
    required this.intro,
    required this.chapters,
    this.coverUrl,
    this.genre = '',
  });

  final String title;
  final String author;
  final String status; // 'ongoing' | 'completed'
  final String intro;
  final String? coverUrl;
  final String genre;
  final List<ParsedTocItem> chapters;
}

class MultiSourceSearchResult {
  const MultiSourceSearchResult({
    required this.items,
    this.errorsBySourceId = const {},
    this.cloudflareSourceIds = const [],
  });

  final List<ExploreBookItem> items;
  final Map<String, String> errorsBySourceId;
  final List<String> cloudflareSourceIds;
}

/// Dịch vụ nối `SourceHttpClient` + `SourceRule` + `HtmlRuleParser` thành luồng end-to-end:
/// Search, Explore/Ranking, BookDetail + TOC pagination, Chapter multi-page fetching.
/// Không hardcode tên miền nguồn; tôn trọng rate-limit và không tự vượt Cloudflare.
class SourceService {
  SourceService({
    SourceHttpClient? httpClient,
    SecureSourceCookieStore? cookieStore,
  })  : _httpClient = httpClient ?? SourceHttpClient(),
        _cookieStore = cookieStore;

  final SourceHttpClient _httpClient;
  final SecureSourceCookieStore? _cookieStore;

  Future<SourceEndpointConfig> _endpointOf(SourcePluginRecord source) async {
    final mergedHeaders = <String, String>{...source.headers};
    final store = _cookieStore;
    if (store != null) {
      try {
        final secureHeaders = await store.loadSessionHeaders(source.id);
        mergedHeaders.addAll(secureHeaders);
      } catch (_) {
        // Không làm gãy yêu cầu tải nếu secure storage không khả dụng trong test.
      }
    }
    return SourceEndpointConfig(
      baseUrl: source.baseUrl,
      mirrorUrls: source.mirrorUrls,
      headers: mergedHeaders,
      charset: source.charset,
      sourceLang: source.lang,
      timeoutMs: source.timeoutMs,
    );
  }

  SourceRule _parseAndValidateRule(SourcePluginRecord source) {
    final SourceRule rule;
    try {
      rule = SourceRule.fromJsonString(source.ruleJson);
    } on FormatException catch (e) {
      throw SourceServiceException(
        'Rule JSON của nguồn "${source.name}" không hợp lệ: ${e.message}',
      );
    }
    final check = SourceRuleValidator.validate(rule);
    if (!check.isValid) {
      throw SourceServiceException(
        'Rule của nguồn "${source.name}" thiếu trường bắt buộc: '
        '${check.errors.join('; ')}',
      );
    }
    return rule;
  }

  Future<SourceFetchResult> _fetchOrThrow(
    SourcePluginRecord source,
    String pathOrUrl, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const SourceFetchCancelledException();
    }
    final endpoint = await _endpointOf(source);
    final res = await _httpClient.fetch(
      endpoint,
      pathOrUrl,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled == true) {
      throw const SourceFetchCancelledException();
    }
    if (res.isCloudflareBlocked) {
      throw CloudflareBlockedException(
        sourceId: source.id,
        url: res.url,
        statusCode: res.statusCode,
      );
    }
    if (res.isRateLimited) {
      throw SourceServiceException(
        'Nguồn "${source.name}" giới hạn tần suất (HTTP 429). Vui lòng thử lại sau.',
        statusCode: 429,
      );
    }
    if (!res.isOk) {
      throw SourceServiceException(
        'Không thể tải từ "${source.name}" (HTTP ${res.statusCode}).',
        statusCode: res.statusCode,
      );
    }
    return res;
  }

  /// Tìm kiếm truyện trên 1 nguồn.
  Future<List<ExploreBookItem>> search(
    SourcePluginRecord source,
    String query, {
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final rule = _parseAndValidateRule(source);
    final searchRule = rule.search;
    if (searchRule == null) return const [];

    final encodedQuery = _encodeQuery(trimmed, searchRule.queryEncoding);
    final targetPath = searchRule.urlTemplate.replaceAll('{query}', encodedQuery);

    final res = await _fetchOrThrow(source, targetPath, cancelToken: cancelToken);
    return parseBookList(
      res.html,
      searchRule.listRule,
      sourceId: source.id,
      baseUri: res.url,
    );
  }

  /// Tìm kiếm song song trên nhiều nguồn, cô lập lỗi và timeout cho từng nguồn.
  Future<MultiSourceSearchResult> searchAcrossSources(
    List<SourcePluginRecord> sources,
    String query, {
    Duration perSourceTimeout = const Duration(seconds: 15),
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || sources.isEmpty) {
      return const MultiSourceSearchResult(items: []);
    }

    final items = <ExploreBookItem>[];
    final errors = <String, String>{};
    final cfIds = <String>[];

    await Future.wait(
      sources.map((src) async {
        try {
          final found = await search(src, trimmed, cancelToken: cancelToken)
              .timeout(perSourceTimeout);
          if (cancelToken?.isCancelled == true) return;
          items.addAll(found);
        } on SourceFetchCancelledException {
          // Hủy từ caller không phải lỗi nguồn.
        } on CloudflareBlockedException catch (e) {
          cfIds.add(src.id);
          errors[src.id] = e.message;
        } on TimeoutException {
          if (cancelToken?.isCancelled == true) return;
          errors[src.id] = 'Hết thời gian chờ nguồn "${src.name}".';
        } catch (e) {
          errors[src.id] = e.toString();
        }
      }),
    );

    return MultiSourceSearchResult(
      items: items,
      errorsBySourceId: errors,
      cloudflareSourceIds: cfIds,
    );
  }

  /// Tải danh sách metadata cho một mục Khám Phá / Xếp Hạng (0 token AI).
  Future<List<ExploreBookItem>> fetchExploreSection(
    SourcePluginRecord source,
    String section,
  ) async {
    final rule = _parseAndValidateRule(source);
    final sectionRule = rule.explore[section];
    if (sectionRule == null) return const [];

    final res = await _fetchOrThrow(source, sectionRule.url);
    return parseBookList(
      res.html,
      sectionRule,
      sourceId: source.id,
      baseUri: res.url,
    );
  }

  /// Tải và lưu cache Khám Phá / Xếp Hạng (TTL 6–24h).
  Future<List<ExploreBookItem>> refreshExploreSection({
    required SourceRepoManager repoManager,
    required SourcePluginRecord source,
    required String section,
    Duration ttl = const Duration(hours: 12),
  }) async {
    final items = await fetchExploreSection(source, section);
    await repoManager.saveExploreSection(
      sourceId: source.id,
      section: section,
      items: items,
      ttl: ttl,
    );
    await repoManager.updateSourceHealth(source.id, 'ok');
    return items;
  }

  /// Tải chi tiết truyện + mục lục (hỗ trợ `toc_url_selector` và phân trang TOC).
  /// Khi truyền [onTocPageLoaded] (và TOC không đảo ngược), callback được gọi ngay
  /// sau mỗi trang mục lục để lưu dần vào SQLite giúp người dùng đọc ngay chương 1.
  Future<FetchedBookDetail> fetchBookDetailAndToc(
    SourcePluginRecord source,
    String bookUrl, {
    int? maxTocPages,
    Future<void> Function(
      FetchedBookDetail partial,
      List<ParsedTocItem> pageChapters,
      int pageIndex,
    )? onTocPageLoaded,
    CancelToken? cancelToken,
  }) async {
    final rule = _parseAndValidateRule(source);
    final detailRes = await _fetchOrThrow(
      source,
      bookUrl,
      cancelToken: cancelToken,
    );
    final detailDoc = html_parser.parse(detailRes.html);

    final title = _queryText(detailDoc, rule.detail.titleSelector);
    final author = _queryText(detailDoc, rule.detail.authorSelector);
    final rawStatus = _queryText(detailDoc, rule.detail.statusSelector);
    final intro = extractIntroFromDocument(detailDoc, rule.detail.introSelector);
    final genre = _queryText(detailDoc, rule.detail.genreSelector);
    final coverUrl = _extractCoverUrl(
      rule.detail.coverSelector.isNotEmpty
          ? detailDoc.querySelector(rule.detail.coverSelector)
          : null,
      rule.detail.coverAttr,
      detailRes.url,
    );
    final normalizedStatus = _normalizeStatus(
      rawStatus,
      rule.detail.completedKeywords,
    );

    // Nếu trang chi tiết có đường dẫn sang trang mục lục riêng.
    var currentDoc = detailDoc;
    var currentUri = detailRes.url;
    if (rule.detail.tocUrlSelector.isNotEmpty) {
      final tocLinkEl = detailDoc.querySelector(rule.detail.tocUrlSelector);
      final tocHref = tocLinkEl?.attributes['href']?.trim();
      if (tocHref != null && tocHref.isNotEmpty) {
        final tocUri = detailRes.url.resolve(tocHref);
        if (tocUri.toString() != detailRes.url.toString()) {
          final tocRes = await _fetchOrThrow(
            source,
            tocUri.toString(),
            cancelToken: cancelToken,
          );
          currentDoc = html_parser.parse(tocRes.html);
          currentUri = tocRes.url;
        }
      }
    }

    final maxPages = maxTocPages ?? rule.toc.maxPages;
    final visitedPages = <String>{currentUri.toString()};
    final seenChapterUrls = <String>{};
    final chapters = <ParsedTocItem>[];

    for (var page = 0; page < maxPages; page++) {
      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }
      final pageChapters = <ParsedTocItem>[];
      for (final el in currentDoc.querySelectorAll(rule.toc.itemSelector)) {
        final href = el.attributes['href']?.trim();
        final chTitle = el.text.trim();
        if (href == null || href.isEmpty || chTitle.isEmpty) continue;
        final resolved = currentUri.resolve(href).toString();
        if (seenChapterUrls.add(resolved)) {
          final item = ParsedTocItem(
            idx: chapters.length + 1,
            title: chTitle,
            url: resolved,
          );
          chapters.add(item);
          pageChapters.add(item);
        }
      }

      if (onTocPageLoaded != null &&
          !rule.toc.reverse &&
          pageChapters.isNotEmpty) {
        await onTocPageLoaded(
          FetchedBookDetail(
            title: title,
            author: author,
            status: normalizedStatus,
            intro: intro,
            coverUrl: coverUrl,
            genre: genre,
            chapters: List<ParsedTocItem>.unmodifiable(chapters),
          ),
          pageChapters,
          page,
        );
      }

      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }
      if (rule.toc.nextPageSelector.isEmpty) break;
      final nextEl = currentDoc.querySelector(rule.toc.nextPageSelector);
      final nextHref = nextEl?.attributes['href']?.trim();
      if (nextHref == null || nextHref.isEmpty || nextHref.startsWith('#') ||
          nextHref.toLowerCase().startsWith('javascript:')) {
        break;
      }
      final nextUri = currentUri.resolve(nextHref);
      if (!visitedPages.add(nextUri.toString())) break;

      final nextRes = await _fetchOrThrow(
        source,
        nextUri.toString(),
        cancelToken: cancelToken,
      );
      currentDoc = html_parser.parse(nextRes.html);
      currentUri = nextRes.url;
    }

    final orderedChapters = rule.toc.reverse
        ? [
            for (var i = 0; i < chapters.length; i++)
              ParsedTocItem(
                idx: i + 1,
                title: chapters[chapters.length - 1 - i].title,
                url: chapters[chapters.length - 1 - i].url,
              ),
          ]
        : chapters;

    return FetchedBookDetail(
      title: title,
      author: author,
      status: normalizedStatus,
      intro: intro,
      coverUrl: coverUrl,
      genre: genre,
      chapters: orderedChapters,
    );
  }

  /// Tải chi tiết + TOC từ nguồn và đồng bộ dần từng trang vào `books` + `chapters`.
  Future<FetchedBookDetail> syncBookDetailAndToc({
    required BookRepository bookRepo,
    required SourcePluginRecord source,
    required BookRecord book,
    int? maxTocPages,
    void Function(int totalSyncedChapters)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final url = book.url;
    if (url == null || url.trim().isEmpty) {
      throw const SourceServiceException('Truyện chưa có URL nguồn để tải mục lục.');
    }

    var bookWasPersisted = await bookRepo.getBook(book.id) != null;
    Future<void> persistSnapshot(
      FetchedBookDetail detail,
      List<ParsedTocItem> chaptersToUpsert,
    ) async {
      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }
      final saved = await bookRepo.db.transaction<bool>((txn) async {
        final rows = await txn.query(
          'books',
          where: 'id = ?',
          whereArgs: [book.id],
          limit: 1,
        );
        if (cancelToken?.isCancelled == true) {
          throw const SourceFetchCancelledException();
        }
        // Keep legacy callers that pass a new book, but never restore a deleted one.
        if (rows.isEmpty && bookWasPersisted) return false;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (rows.isEmpty) {
          await txn.insert(
            'books',
            BookRecord(
              id: book.id,
              sourceId: book.sourceId ?? source.id,
              url: url,
              bookIdentityKey: book.bookIdentityKey,
              matchStatus: 'matched',
              title: detail.title.isNotEmpty ? detail.title : book.title,
              author: detail.author.isNotEmpty ? detail.author : book.author,
              coverUrl: detail.coverUrl ?? book.coverUrl,
              intro: detail.intro.isNotEmpty ? detail.intro : book.intro,
              genre: detail.genre.isNotEmpty ? detail.genre : book.genre,
              status: detail.status,
              rating: book.rating,
              totalChapters: book.totalChapters > detail.chapters.length
                  ? book.totalChapters
                  : detail.chapters.length,
              latestChapterTitle: detail.chapters.isNotEmpty
                  ? detail.chapters.last.title
                  : book.latestChapterTitle,
              inHistory: book.inHistory,
              inBookmark: book.inBookmark,
              notifyEnabled: book.notifyEnabled,
              lastReadChapterIdx: book.lastReadChapterIdx,
              lastReadAt: book.lastReadAt,
              bookmarkedAt: book.bookmarkedAt,
              lastCheckAt: now,
            ).toMap(),
          );
          if (cancelToken?.isCancelled == true) {
            throw const SourceFetchCancelledException();
          }
          return true;
        }
        final latestBook = BookRecord.fromMap(rows.first);
        // Chỉ cập nhật cột metadata trong cùng transaction để không bao giờ ghi đè trạng thái người dùng.
        await txn.update(
          'books',
          {
            'source_id': latestBook.sourceId ?? source.id,
            'url': url,
            'match_status': 'matched',
            'title': detail.title.isNotEmpty ? detail.title : latestBook.title,
            'author':
                detail.author.isNotEmpty ? detail.author : latestBook.author,
            'cover_url': detail.coverUrl ?? latestBook.coverUrl,
            'intro': detail.intro.isNotEmpty ? detail.intro : latestBook.intro,
            'genre': detail.genre.isNotEmpty ? detail.genre : latestBook.genre,
            'status': detail.status,
            'total_chapters': latestBook.totalChapters > detail.chapters.length
                ? latestBook.totalChapters
                : detail.chapters.length,
            'latest_chapter_title': detail.chapters.isNotEmpty
                ? detail.chapters.last.title
                : latestBook.latestChapterTitle,
            'last_check_at': now,
          },
          where: 'id = ?',
          whereArgs: [book.id],
        );
        if (cancelToken?.isCancelled == true) {
          throw const SourceFetchCancelledException();
        }
        return true;
      });
      if (!saved) return;
      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }
      bookWasPersisted = true;

      if (chaptersToUpsert.isNotEmpty) {
        final chapterRecords = chaptersToUpsert
            .map(
              (ch) => ChapterRecord(
                id: _buildChapterId(book.id, ch.url),
                bookId: book.id,
                idx: ch.idx,
                title: ch.title,
                url: ch.url,
              ),
            )
            .toList();
        await bookRepo.upsertChapters(book.id, chapterRecords);
      }
      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }
    }

    var savedIncrementally = false;
    final fetched = await fetchBookDetailAndToc(
      source,
      url,
      maxTocPages: maxTocPages,
      cancelToken: cancelToken,
      onTocPageLoaded: (partial, pageChapters, _) async {
        savedIncrementally = true;
        await persistSnapshot(partial, pageChapters);
        if (cancelToken?.isCancelled == true) {
          throw const SourceFetchCancelledException();
        }
        onProgress?.call(partial.chapters.length);
      },
    );

    if (cancelToken?.isCancelled == true) {
      throw const SourceFetchCancelledException();
    }
    if (!savedIncrementally) {
      await persistSnapshot(fetched, fetched.chapters);
      onProgress?.call(fetched.chapters.length);
    }
    return fetched;
  }

  /// Tải nội dung 1 chương (hỗ trợ chương chia nhiều trang con và lọc `next_page_text_contains`).
  Future<ParsedChapterContent> fetchChapterContent(
    SourcePluginRecord source,
    String chapterUrl, {
    int? maxPages,
  }) async {
    final rule = _parseAndValidateRule(source);
    final htmlRule = rule.toHtmlRuleConfig(charset: source.charset);
    final limit = maxPages ?? rule.chapter.maxPages;

    final visited = <String>{};
    final pages = <ParsedChapterContent>[];
    String? nextUrl = chapterUrl;

    for (var i = 0; i < limit && nextUrl != null; i++) {
      final res = await _fetchOrThrow(source, nextUrl);
      visited.add(res.url.toString());

      final parsed = HtmlRuleParser.parseChapterPage(
        res.html,
        htmlRule,
        baseUri: res.url,
      );
      pages.add(parsed);

      String? candidateNext = parsed.nextPageUrl;
      if (candidateNext != null &&
          rule.chapter.nextPageSelector.isNotEmpty &&
          rule.chapter.nextPageTextContains.isNotEmpty) {
        final doc = html_parser.parse(res.html);
        final nextEl = doc.querySelector(rule.chapter.nextPageSelector);
        final nextText = nextEl?.text.trim() ?? '';
        if (!nextText.contains(rule.chapter.nextPageTextContains)) {
          candidateNext = null;
        }
      }

      if (candidateNext == null ||
          candidateNext.isEmpty ||
          visited.contains(candidateNext)) {
        break;
      }
      nextUrl = candidateNext;
    }

    if (pages.length == 1) return pages.first;
    return HtmlRuleParser.mergeChapterPages(pages);
  }

  /// Tải nội dung chương từ nguồn và lưu vào `chapter_raw` (không ghi đè bản dịch).
  Future<ParsedChapterContent> fetchAndSaveChapter({
    required BookRepository bookRepo,
    required SourcePluginRecord source,
    required ChapterRecord chapter,
  }) async {
    final content = await fetchChapterContent(source, chapter.url);
    if (content.rawText.trim().isEmpty) {
      throw const SourceServiceException(
        'Không tách được nội dung chương (selector không khớp hoặc trang rỗng).',
      );
    }
    await bookRepo.saveChapterRaw(
      chapterId: chapter.id,
      rawText: content.rawText,
      rawHash: content.rawHash,
    );
    return content;
  }

  /// Phân tích HTML thành danh sách [ExploreBookItem] theo [BookListSectionRule].
  static List<ExploreBookItem> parseBookList(
    String html,
    BookListSectionRule listRule, {
    required String sourceId,
    required Uri baseUri,
  }) {
    final doc = html_parser.parse(html);
    final seenUrls = <String>{};
    final items = <ExploreBookItem>[];

    for (final itemEl in doc.querySelectorAll(listRule.itemSelector)) {
      final titleEl = _selectWithin(itemEl, listRule.titleSelector);
      final title = titleEl?.text.trim() ?? '';
      if (title.isEmpty) continue;

      final urlEl = _selectWithin(itemEl, listRule.effectiveUrlSelector);
      final href = urlEl?.attributes['href']?.trim() ??
          itemEl.attributes['href']?.trim();
      if (href == null || href.isEmpty) continue;
      final resolvedUrl = baseUri.resolve(href).toString();
      if (!seenUrls.add(resolvedUrl)) continue;

      final author = listRule.authorSelector.isNotEmpty
          ? (_selectWithin(itemEl, listRule.authorSelector)?.text.trim() ?? '')
          : '';
      final genre = listRule.genreSelector.isNotEmpty
          ? (_selectWithin(itemEl, listRule.genreSelector)?.text.trim() ?? '')
          : '';
      final statusRaw = listRule.statusSelector.isNotEmpty
          ? (_selectWithin(itemEl, listRule.statusSelector)?.text.trim() ?? '')
          : '';
      final ratingText = listRule.ratingSelector.isNotEmpty
          ? (_selectWithin(itemEl, listRule.ratingSelector)?.text.trim() ?? '')
          : '';
      final intro = listRule.introSelector.isNotEmpty
          ? (_selectWithin(itemEl, listRule.introSelector)?.text.trim() ?? '')
          : '';
      final coverEl = listRule.coverSelector.isNotEmpty
          ? _selectWithin(itemEl, listRule.coverSelector)
          : null;
      final coverUrl = _extractCoverUrl(coverEl, listRule.coverAttr, baseUri);

      final ratingMatch = RegExp(r'\d+(?:\.\d+)?').firstMatch(ratingText);
      final rating = ratingMatch != null
          ? (double.tryParse(ratingMatch.group(0)!) ?? 0.0)
          : 0.0;

      final status = _normalizeStatus(statusRaw, const [
        'full',
        'hoàn thành',
        'đã hoàn thành',
        '完结',
        '全本',
      ]);

      items.add(
        ExploreBookItem(
          sourceId: sourceId,
          url: resolvedUrl,
          title: title,
          author: author,
          coverUrl: coverUrl,
          genre: genre,
          status: status,
          rating: rating,
          intro: intro,
        ),
      );
    }
    return items;
  }

  static Element? _selectWithin(Element root, String selector) {
    if (selector.isEmpty || selector == ':scope' || selector == 'self') {
      return root;
    }
    final atMatch = RegExp(r'^(.+)@(\d+)$').firstMatch(selector);
    if (atMatch != null) {
      final baseSel = atMatch.group(1)!.trim();
      final idx = int.parse(atMatch.group(2)!);
      final list = root.querySelectorAll(baseSel);
      if (idx >= 0 && idx < list.length) return list[idx];
      return null;
    }
    return root.querySelector(selector) ??
        (root.localName == selector ? root : null);
  }

  static final RegExp _introLabelRegex = RegExp(
    r'^(?:内容简介|作品简介|书籍简介|内容介绍|小说简介|giới thiệu(?:\s+truyện)?|tóm tắt|synopsis|description)\s*[:：]?$',
    caseSensitive: false,
  );

  static final RegExp _seoBoilerplateRegex = RegExp(
    r'(?:提供.{0,40}最新章节|无弹窗|全文免费阅读|在线阅读.{0,20}最新章节)',
    caseSensitive: false,
  );

  static const Set<String> _blockBreakTags = {
    'p',
    'div',
    'li',
    'tr',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
  };

  /// Trích xuất văn án (synopsis) chịu lỗi cho trang chi tiết truyện (Chặng B1):
  /// 1) Ưu tiên selector cấu hình (hỗ trợ `@index`, nhiều selector ngăn cách dấu phẩy, giữ xuống dòng `<br>`).
  /// 2) Nếu selector khớp phần tử rỗng (vd `<div id="content"> </div>`), tự dò nhãn tiêu chuẩn
  ///    (`内容简介：`, `Giới thiệu:`, ...) trong DOM và lấy phần nội dung ngay sau nhãn đó.
  /// 3) Cuối cùng thử thẻ meta (`og:novel:description`, `og:description`, `description`) có lọc SEO rác.
  static String extractIntroFromDocument(Document doc, String selector) {
    final direct = _queryText(doc, selector, preserveLineBreaks: true);
    if (direct.isNotEmpty) return direct;

    // Bước 2: Dò nhãn văn án chuẩn trong DOM (không hardcode tên miền).
    for (final labelEl
        in doc.querySelectorAll('span, b, strong, dt, h2, h3, label, p')) {
      final labelText =
          labelEl.text.replaceAll('\u00A0', ' ').trim();
      if (!_introLabelRegex.hasMatch(labelText)) continue;

      final parent = labelEl.parent;
      if (parent != null) {
        final siblings = parent.nodes;
        final labelIndex = siblings.indexOf(labelEl);
        if (labelIndex >= 0) {
          final buf = StringBuffer();
          for (var i = labelIndex + 1; i < siblings.length; i++) {
            final node = siblings[i];
            if (node is Element &&
                (node.localName == 'table' || node.localName == 'script' || node.localName == 'style')) {
              break;
            }
            _appendNodeText(node, buf, preserveLineBreaks: true);
          }
          final extracted = _normalizePreservedText(buf.toString())
              .replaceFirst(RegExp(r'^[:：\s]+'), '')
              .trim();
          if (extracted.length >= 10) return extracted;
        }
      }

      final nextEl = labelEl.nextElementSibling;
      if (nextEl != null) {
        final nextText = _extractElementText(nextEl, preserveLineBreaks: true);
        if (nextText.length >= 10) return nextText;
      }
    }

    // Bước 3: Fallback sang meta description (ưu tiên og:novel:description, lọc SEO rác).
    for (final metaSelector in const [
      'meta[property="og:novel:description"]',
      'meta[property="og:description"]',
      'meta[name="description"]',
    ]) {
      final content = doc
              .querySelector(metaSelector)
              ?.attributes['content']
              ?.replaceAll('\u00A0', ' ')
              .trim() ??
          '';
      if (content.length >= 15 && !_seoBoilerplateRegex.hasMatch(content)) {
        return content;
      }
    }

    return '';
  }

  static String _queryText(
    Document doc,
    String selector, {
    bool preserveLineBreaks = false,
  }) {
    if (selector.trim().isEmpty) return '';
    final candidates = selector
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);

    for (final candidate in candidates) {
      final atMatch = RegExp(r'^(.+)@(\d+)$').firstMatch(candidate);
      if (atMatch != null) {
        final baseSel = atMatch.group(1)!.trim();
        final idx = int.parse(atMatch.group(2)!);
        final list = doc.querySelectorAll(baseSel);
        if (idx >= 0 && idx < list.length) {
          final text = _extractElementText(
            list[idx],
            preserveLineBreaks: preserveLineBreaks,
          );
          if (text.isNotEmpty) return text;
        }
        continue;
      }

      for (final el in doc.querySelectorAll(candidate)) {
        final text = _extractElementText(
          el,
          preserveLineBreaks: preserveLineBreaks,
        );
        if (text.isNotEmpty) return text;
      }
    }
    return '';
  }

  static String _extractElementText(
    Element el, {
    bool preserveLineBreaks = false,
  }) {
    if (!preserveLineBreaks) {
      return el.text.replaceAll('\u00A0', ' ').trim();
    }
    final buf = StringBuffer();
    for (final node in el.nodes) {
      _appendNodeText(node, buf, preserveLineBreaks: true);
    }
    return _normalizePreservedText(buf.toString());
  }

  static void _appendNodeText(
    Node node,
    StringBuffer buf, {
    required bool preserveLineBreaks,
  }) {
    if (node is Text) {
      final cleaned = node.text
          .replaceAll('\u00A0', ' ')
          .replaceAll(RegExp(r'[\r\n]+'), ' ');
      buf.write(cleaned);
      return;
    }
    if (node is! Element) return;
    final tag = node.localName?.toLowerCase() ?? '';
    if (tag == 'script' || tag == 'style' || tag == 'noscript') return;
    if (tag == 'br') {
      buf.write('\n');
      return;
    }
    final isBlock = _blockBreakTags.contains(tag);
    if (isBlock && buf.isNotEmpty) buf.write('\n');
    for (final child in node.nodes) {
      _appendNodeText(child, buf, preserveLineBreaks: preserveLineBreaks);
    }
    if (isBlock) buf.write('\n');
  }

  static String _normalizePreservedText(String raw) {
    final lines = raw
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim())
        .toList();
    final compact = <String>[];
    var emptyRun = 0;
    for (final line in lines) {
      if (line.isEmpty) {
        if (compact.isNotEmpty && emptyRun == 0) {
          compact.add('');
          emptyRun = 1;
        }
      } else {
        compact.add(line);
        emptyRun = 0;
      }
    }
    while (compact.isNotEmpty && compact.last.isEmpty) {
      compact.removeLast();
    }
    return compact.join('\n').trim();
  }

  static String? _extractCoverUrl(
    Element? el,
    String preferredAttr,
    Uri baseUri,
  ) {
    if (el == null) return null;
    final candidates = <String>[
      if (preferredAttr.isNotEmpty) preferredAttr,
      'data-src',
      'data-original',
      'data-image',
      'src',
    ];
    for (final attr in candidates) {
      final raw = el.attributes[attr]?.trim();
      if (raw != null && raw.isNotEmpty && !raw.startsWith('data:')) {
        return baseUri.resolve(raw).toString();
      }
    }
    return null;
  }

  static String _normalizeStatus(String raw, List<String> completedKeywords) {
    final lower = raw.toLowerCase();
    for (final kw in completedKeywords) {
      if (kw.isNotEmpty && lower.contains(kw.toLowerCase())) {
        return 'completed';
      }
    }
    return 'ongoing';
  }

  static String _encodeQuery(String query, String encoding) {
    if (encoding == 'gbk' || encoding == 'gb18030') {
      final bytes = gbk.encode(query);
      final buf = StringBuffer();
      for (final b in bytes) {
        if ((b >= 0x30 && b <= 0x39) ||
            (b >= 0x41 && b <= 0x5A) ||
            (b >= 0x61 && b <= 0x7A) ||
            b == 0x2D ||
            b == 0x5F ||
            b == 0x2E) {
          buf.writeCharCode(b);
        } else {
          buf.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
        }
      }
      return buf.toString();
    }
    return Uri.encodeQueryComponent(query);
  }

  static String _buildChapterId(String bookId, String chapterUrl) {
    var hash = 0x811c9dc5;
    for (final unit in chapterUrl.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return 'ch_${bookId}_${hash.toRadixString(16)}';
  }
}
