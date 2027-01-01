import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/diagnostics/app_error_buffer.dart';
import 'package:open_novel_ai/core/parser/html_rule_parser.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';
import 'package:open_novel_ai/core/source/source_service.dart';

const _baseUrl = 'https://perf-fixture.invalid';
const _listRule = BookListSectionRule(
  url: '/explore',
  itemSelector: '.book',
  titleSelector: 'a.title',
  authorSelector: '.author',
  coverSelector: 'img',
  genreSelector: '.genre',
  statusSelector: '.status',
  ratingSelector: '.rating',
  introSelector: '.intro',
);
const _rule = SourceRule(
  search: SearchRule(urlTemplate: '/search?q={query}', listRule: _listRule),
  explore: {'new': _listRule},
  detail: DetailRule(
    titleSelector: 'h1',
    authorSelector: '.author',
    statusSelector: '.status',
    introSelector: '.intro',
    genreSelector: '.genre',
    coverSelector: 'img',
    tocUrlSelector: '.toc-link',
  ),
  toc: TocRule(itemSelector: '.toc a', nextPageSelector: '.toc-next'),
  chapter: ChapterRule(
    contentSelector: '#content',
    removeSelectors: ['script', 'style', '.ad'],
    adLinePatterns: ['Quảng cáo rác'],
    nextPageSelector: '.chapter-next',
    nextPageTextContains: 'Tiếp trang',
  ),
);

const _detailHtml = '''
<h1>Truyện mẫu</h1><span class="author">Tác giả mẫu</span>
<span class="status">Hoàn thành</span><span class="genre">Kỳ ảo</span>
<div class="intro">Dòng một.<br>Dòng hai.</div>
<img src="data:image/gif;base64,AAAA" data-src="/cover.jpg">
<a class="toc-link" href="/toc/1">Mục lục</a>
''';
const _toc1Html = '''
<div class="toc">
  <a href="/chapter/1">Chương 1</a><a href="/chapter/2">Chương 2</a>
  <a href="/chapter/1">Bản trùng</a><a href="">Bỏ qua</a>
  <a href="/empty"> </a>
</div><a class="toc-next" href="/toc/2">Trang 2</a>
''';
const _toc2Html = '''
<div class="toc">
  <a href="/chapter/2">Bản trùng</a><a href="/chapter/3">Chương 3</a>
</div><a class="toc-next" href="/toc/1">Vòng lặp</a>
''';
const _chapter1Html = '''
<div id="content"><p>Đoạn một.</p><p>Đoạn&nbsp;hai.</p>
<div class="ad">Nội dung quảng cáo bị xóa</div><script>ignored()</script>
<style>.ignored { color: red; }</style>Quảng cáo rác<br>Đoạn ba.</div>
<a class="chapter-next" href="/chapter/1-2">Tiếp trang 2</a>
''';
const _chapter2Html = '''
<div id="content">Đoạn bốn.<br>Đoạn năm.</div>
<a class="chapter-next" href="/chapter/2">Chương tiếp theo</a>
''';
const _listHtml = '''
<div class="book">
  <a class="title" href="/book">Truyện mẫu</a>
  <span class="author">Tác giả mẫu</span><span class="genre">Kỳ ảo</span>
  <span class="status">Full</span><span class="rating">Điểm 8.5/10</span>
  <div class="intro">Giới thiệu mẫu.</div>
  <img src="data:image/gif;base64,AAAA" data-original="/cover.jpg">
</div>
<div class="book"><a class="title" href="/book">Bản trùng</a></div>
<div class="book"><a class="title" href="/empty"> </a></div>
''';

String _pad(String html) => '$html<!--${'x' * (160 * 1024)}-->';

SourcePluginRecord _source([SourceRule rule = _rule]) => SourcePluginRecord(
      id: 'perf',
      name: 'PERF fixture',
      baseUrl: _baseUrl,
      charset: 'utf-8',
      ruleJson: jsonEncode(rule.toJson()),
    );

class _FixtureHttpClient extends SourceHttpClient {
  _FixtureHttpClient(this.pages);

  final Map<String, String> pages;
  final List<String> requestedPaths = [];
  // Any accidental capture of SourceService/the client must fail at runtime.
  final ReceivePort unsendablePort = ReceivePort();

  @override
  Future<SourceFetchResult> fetch(
    SourceEndpointConfig config,
    String pathOrUrl, {
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(config.baseUrl).resolve(pathOrUrl);
    requestedPaths.add(uri.path);
    final html = pages[uri.path];
    if (html == null) throw StateError('Unexpected fixture request: $uri');
    return SourceFetchResult(
      url: uri,
      statusCode: 200,
      bytes: Uint8List.fromList(utf8.encode(html)),
      html: html,
      headers: const {},
      isCloudflareBlocked: false,
      usedMirrorIndex: 0,
    );
  }
}

({SourceService service, _FixtureHttpClient client}) _fixture(
  Map<String, String> pages, {
  int threshold = SourceService.kLargeHtmlIsolateThreshold,
  void Function()? onIsolate,
}) {
  final client = _FixtureHttpClient(pages);
  addTearDown(client.unsendablePort.close);
  return (
    service: SourceService(
      httpClient: client,
      largeHtmlIsolateThreshold: threshold,
      onIsolateParseRun: onIsolate,
    ),
    client: client,
  );
}

Map<String, Object?> _detailJson(FetchedBookDetail detail) => {
      'title': detail.title,
      'author': detail.author,
      'status': detail.status,
      'intro': detail.intro,
      'genre': detail.genre,
      'coverUrl': detail.coverUrl,
      'chapters': [
        for (final chapter in detail.chapters)
          {'idx': chapter.idx, 'title': chapter.title, 'url': chapter.url},
      ],
    };

Map<String, Object?> _chapterJson(ParsedChapterContent chapter) => {
      'paragraphs': chapter.paragraphs,
      'rawText': chapter.rawText,
      'rawHash': chapter.rawHash,
      'nextPageUrl': chapter.nextPageUrl,
    };

class _ThrowingError {
  @override
  String toString() => throw StateError('Broken error text');
}

class _ThrowingStackTrace implements StackTrace {
  @override
  String toString() => throw StateError('Broken stack text');
}

class _ReentrantError {
  _ReentrantError(this.buffer);
  final AppErrorBuffer buffer;

  @override
  String toString() {
    buffer.record(source: 'recursive', error: this);
    return 'outer';
  }
}

void main() {
  group('AppErrorBuffer', () {
    test('keeps exactly the newest 50 entries after 75 errors', () {
      final buffer = AppErrorBuffer();
      final before = DateTime.now();
      for (var i = 1; i <= 75; i++) {
        expect(() => buffer.record(source: 'test', error: '#$i'), returnsNormally);
      }
      expect(AppErrorBuffer.defaultMaxEntries, 50);
      expect(buffer.length, 50);
      expect(buffer.entries.map((entry) => entry.message),
          [for (var i = 26; i <= 75; i++) '#$i']);
      expect(buffer.entries.first.source, 'test');
      expect(buffer.entries.first.timestamp.isBefore(before), isFalse);
      expect(buffer.entries.first.stackTrace, isNull);
    });

    test('redacts all secret formats in both message and stack', () {
      final buffer = AppErrorBuffer();
      const secrets = [
        'sk-or-v1-0123456789abcdefgh',
        'AIzaSy0123456789abcdefgh',
        'header-secret-value',
        'custom-active-key',
      ];
      final text = 'Bearer ${secrets[0]}\n${secrets[1]}\n'
          'x-goog-api-key: ${secrets[2]}\nactive=${secrets[3]}';
      buffer.record(
        source: 'test',
        error: text,
        stackTrace: StackTrace.fromString(text),
        activeKey: secrets[3],
      );
      final entry = buffer.entries.single;
      for (final secret in secrets) {
        expect(entry.message, isNot(contains(secret)));
        expect(entry.stackTrace, isNot(contains(secret)));
      }
      expect(entry.message, contains('[REDACTED]'));
      expect(entry.stackTrace, entry.message);
    });

    test('redacts before truncating message and stack', () {
      final buffer = AppErrorBuffer();
      const activeKey = 'custom-secret-crossing-the-truncation-boundary';
      buffer.record(
        source: 'test',
        error: '${'m' * 995}$activeKey${'x' * 100}',
        stackTrace: StackTrace.fromString('${'s' * 1995}$activeKey'),
        activeKey: activeKey,
      );
      expect(buffer.entries.single.message, '${'m' * 995}[REDA');
      expect(buffer.entries.single.message.length, 1000);
      expect(buffer.entries.single.stackTrace, '${'s' * 1995}[REDA');
      expect(buffer.entries.single.stackTrace!.length, 2000);
    });

    test('supports custom capacity, immutable snapshots, and clear', () {
      final buffer = AppErrorBuffer(maxEntries: 1);
      buffer.record(source: 'test', error: 'first');
      final snapshot = buffer.entries;
      expect(() => snapshot.clear(), throwsUnsupportedError);
      buffer.record(source: 'test', error: 'second');
      expect(buffer.entries.single.message, 'second');
      expect(snapshot.single.message, 'first');
      buffer.clear();
      expect(buffer.length, 0);
      expect(buffer.entries, isEmpty);
      expect(() => AppErrorBuffer(maxEntries: 0), throwsArgumentError);
      expect(() => AppErrorBuffer(maxEntries: -1), throwsArgumentError);
    });

    test('guards recursion and recovers when string conversion throws', () {
      final buffer = AppErrorBuffer();
      expect(() => buffer.record(source: 'test', error: _ThrowingError()),
          returnsNormally);
      expect(
        () => buffer.record(
          source: 'test',
          error: 'stack failure',
          stackTrace: _ThrowingStackTrace(),
        ),
        returnsNormally,
      );
      expect(buffer.length, 0);
      buffer.record(source: 'test', error: _ReentrantError(buffer));
      expect(buffer.entries.single.message, 'outer');
      buffer.record(source: 'test', error: 'recovered');
      expect(buffer.length, 2);
    });
  });

  group('global error handlers', () {
    test('records, forwards original arguments/results, and restores handlers', () {
      final originalFlutter = FlutterError.onError;
      final originalPlatform = PlatformDispatcher.instance.onError;
      addTearDown(() {
        FlutterError.onError = originalFlutter;
        PlatformDispatcher.instance.onError = originalPlatform;
      });
      final buffer = AppErrorBuffer();
      FlutterErrorDetails? forwardedDetails;
      Object? forwardedError;
      StackTrace? forwardedStack;
      FlutterError.onError = (details) => forwardedDetails = details;
      PlatformDispatcher.instance.onError = (error, stack) {
        forwardedError = error;
        forwardedStack = stack;
        return false;
      };
      final previousFlutter = FlutterError.onError;
      final previousPlatform = PlatformDispatcher.instance.onError;
      final restore = installGlobalErrorHandlers(buffer: buffer);
      final error = StateError('fixture failure');
      final stack = StackTrace.fromString('fixture stack');
      final details = FlutterErrorDetails(exception: error, stack: stack);
      FlutterError.onError!(details);
      expect(forwardedDetails, same(details));
      expect(buffer.entries.single.source, 'FlutterError');
      expect(buffer.entries.single.message, error.toString());
      expect(buffer.entries.single.stackTrace, 'fixture stack');
      expect(PlatformDispatcher.instance.onError!(error, stack), isFalse);
      expect(forwardedError, same(error));
      expect(forwardedStack, same(stack));
      expect(buffer.entries.last.source, 'PlatformDispatcher');
      expect(buffer.entries.last.message, error.toString());
      expect(buffer.entries.last.stackTrace, 'fixture stack');
      expect(buffer.length, 2);
      restore();
      expect(FlutterError.onError, same(previousFlutter));
      expect(PlatformDispatcher.instance.onError, same(previousPlatform));
    });

    test('preserves exceptions thrown by the prior Flutter handler', () {
      final original = FlutterError.onError;
      addTearDown(() => FlutterError.onError = original);
      final forwardedFailure = StateError('previous handler failure');
      FlutterError.onError = (_) => throw forwardedFailure;
      final buffer = AppErrorBuffer();
      final restore = installGlobalErrorHandlers(buffer: buffer);
      addTearDown(restore);
      expect(
        () => FlutterError.onError!(FlutterErrorDetails(exception: 'failure')),
        throwsA(same(forwardedFailure)),
      );
      expect(buffer.entries.single.message, 'failure');
    });

    test('uses presentError and handles platform errors when handlers are null', () {
      final originalFlutter = FlutterError.onError;
      final originalPresent = FlutterError.presentError;
      final originalPlatform = PlatformDispatcher.instance.onError;
      addTearDown(() {
        FlutterError.onError = originalFlutter;
        FlutterError.presentError = originalPresent;
        PlatformDispatcher.instance.onError = originalPlatform;
      });
      FlutterError.onError = null;
      PlatformDispatcher.instance.onError = null;
      FlutterErrorDetails? presented;
      FlutterError.presentError = (details) => presented = details;
      final buffer = AppErrorBuffer();
      final restore = installGlobalErrorHandlers(buffer: buffer);
      addTearDown(restore);
      final details = FlutterErrorDetails(exception: 'fallback failure');
      FlutterError.onError!(details);
      expect(presented, same(details));
      expect(
        PlatformDispatcher.instance.onError!(
          'platform failure',
          StackTrace.fromString('stack'),
        ),
        isTrue,
      );
      expect(buffer.length, 2);
      restore();
      expect(FlutterError.onError, isNull);
      expect(PlatformDispatcher.instance.onError, isNull);
    });
  });

  group('SourceService isolate parsing', () {
    for (final large in [false, true]) {
      final sizeLabel = large ? 'large HTML' : 'small HTML';
      String page(String html) => large ? _pad(html) : html;

      test('detail, separate TOC, pagination and incremental callbacks: $sizeLabel',
          () async {
        final pages = {
          '/book': page(_detailHtml),
          '/toc/1': page(_toc1Html),
          '/toc/2': page(_toc2Html),
        };
        var isolateRuns = 0;
        final fixture = _fixture(pages, onIsolate: () => isolateRuns++);
        final snapshots = <Map<String, Object?>>[];
        final loadedPages = <List<int>>[];
        final result = await fixture.service.fetchBookDetailAndToc(
          _source(),
          '/book',
          onTocPageLoaded: (partial, chapters, pageIndex) async {
            snapshots.add(_detailJson(partial));
            loadedPages.add([pageIndex, ...chapters.map((ch) => ch.idx)]);
          },
        );
        expect(fixture.client.requestedPaths, ['/book', '/toc/1', '/toc/2']);
        expect(isolateRuns, large ? 3 : 0);
        expect(loadedPages, [
          [0, 1, 2],
          [1, 3],
        ]);
        expect((snapshots.first['chapters'] as List).length, 2);
        expect(snapshots.last, _detailJson(result));
        expect(_detailJson(result), {
          'title': 'Truyện mẫu',
          'author': 'Tác giả mẫu',
          'status': 'completed',
          'intro': 'Dòng một.\nDòng hai.',
          'genre': 'Kỳ ảo',
          'coverUrl': '$_baseUrl/cover.jpg',
          'chapters': [
            for (var i = 1; i <= 3; i++)
              {'idx': i, 'title': 'Chương $i', 'url': '$_baseUrl/chapter/$i'},
          ],
        });
        var syncIsolateRuns = 0;
        final sync = _fixture(
          pages,
          threshold: 1 << 30,
          onIsolate: () => syncIsolateRuns++,
        );
        final syncResult = await sync.service.fetchBookDetailAndToc(
          _source(),
          '/book',
        );
        expect(_detailJson(result), _detailJson(syncResult));
        expect(syncIsolateRuns, 0);
      });

      test('inline detail TOC and reverse ordering: $sizeLabel', () async {
        final inlineRule = SourceRule(
          detail: const DetailRule(titleSelector: 'h1'),
          toc: const TocRule(itemSelector: '.toc a', reverse: true),
          chapter: _rule.chapter,
        );
        var isolateRuns = 0;
        final fixture = _fixture(
          {'/book': page('<h1>Mẫu</h1>$_toc1Html')},
          onIsolate: () => isolateRuns++,
        );
        var callbacks = 0;
        final result = await fixture.service.fetchBookDetailAndToc(
          _source(inlineRule),
          '/book',
          onTocPageLoaded: (_, __, ___) async {
            callbacks++;
          },
        );
        expect(isolateRuns, large ? 1 : 0);
        expect(callbacks, 0);
        expect(result.chapters.map((ch) => ch.idx), [1, 2]);
        expect(result.chapters.map((ch) => ch.url),
            ['$_baseUrl/chapter/2', '$_baseUrl/chapter/1']);
      });

      test('chapter paragraphs, ad filtering and next-page text: $sizeLabel',
          () async {
        final pages = {
          '/chapter/1': page(_chapter1Html),
          '/chapter/1-2': page(_chapter2Html),
        };
        var isolateRuns = 0;
        final fixture = _fixture(pages, onIsolate: () => isolateRuns++);
        final result = await fixture.service.fetchChapterContent(
          _source(),
          '/chapter/1',
        );
        const paragraphs = [
          'Đoạn một.',
          'Đoạn hai.',
          'Đoạn ba.',
          'Đoạn bốn.',
          'Đoạn năm.',
        ];
        final rawText = paragraphs.join('\n');
        expect(result.paragraphs, paragraphs);
        expect(result.rawText, rawText);
        expect(result.rawHash, sha256.convert(utf8.encode(rawText)).toString());
        expect(result.nextPageUrl, isNull);
        expect(fixture.client.requestedPaths, ['/chapter/1', '/chapter/1-2']);
        expect(isolateRuns, large ? 2 : 0);
        final sync = _fixture(pages, threshold: 1 << 30);
        final syncResult = await sync.service.fetchChapterContent(
          _source(),
          '/chapter/1',
        );
        expect(_chapterJson(result), _chapterJson(syncResult));

        // The first-page link is retained when a caller limits pagination.
        final first = await fixture.service.fetchChapterContent(
          _source(),
          '/chapter/1',
          maxPages: 1,
        );
        expect(first.nextPageUrl, '$_baseUrl/chapter/1-2');
        expect(isolateRuns, large ? 3 : 0);
        final legacy = HtmlRuleParser.parseChapterPage(
          pages['/chapter/1']!,
          _rule.toHtmlRuleConfig(charset: 'utf-8'),
          baseUri: Uri.parse('$_baseUrl/chapter/1'),
        );
        expect(_chapterJson(first), _chapterJson(legacy));

        final last = await fixture.service.fetchChapterContent(
          _source(),
          '/chapter/1-2',
        );
        expect(last.nextPageUrl, isNull);
        expect(isolateRuns, large ? 4 : 0);
      });

      test('search and explore match synchronous list parsing: $sizeLabel',
          () async {
        final html = page(_listHtml);
        var isolateRuns = 0;
        final fixture = _fixture(
          {'/search': html, '/explore': html},
          onIsolate: () => isolateRuns++,
        );
        final searched = await fixture.service.search(_source(), 'truyện mẫu');
        final explored = await fixture.service.fetchExploreSection(
          _source(),
          'new',
        );
        expect(isolateRuns, large ? 2 : 0);
        expect(fixture.client.requestedPaths, ['/search', '/explore']);
        const expectedItem = ExploreBookItem(
          sourceId: 'perf',
          url: '$_baseUrl/book',
          title: 'Truyện mẫu',
          author: 'Tác giả mẫu',
          coverUrl: '$_baseUrl/cover.jpg',
          genre: 'Kỳ ảo',
          status: 'completed',
          rating: 8.5,
          intro: 'Giới thiệu mẫu.',
        );
        final expected = [expectedItem.toJson()];
        expect(searched.map((item) => item.toJson()), expected);
        expect(explored.map((item) => item.toJson()), expected);
        final sync = SourceService.parseBookList(
          html,
          _listRule,
          sourceId: 'perf',
          baseUri: Uri.parse(_baseUrl),
        );
        expect(
          searched.map((item) => item.toJson()),
          sync.map((item) => item.toJson()),
        );
      });
    }

    test('uses strict > threshold at 128 KB, and honors a custom threshold',
        () async {
      expect(SourceService.kLargeHtmlIsolateThreshold, 128 * 1024);
      final paddingLength =
          SourceService.kLargeHtmlIsolateThreshold - _listHtml.length - 7;
      final atThreshold = '$_listHtml<!--${'x' * paddingLength}-->';
      expect(atThreshold.length, SourceService.kLargeHtmlIsolateThreshold);
      expect(_pad(_listHtml).length, greaterThan(150 * 1024));
      var isolateRuns = 0;
      final fixture = _fixture({}, onIsolate: () => isolateRuns++);
      final expected = SourceService.parseBookList(
        _listHtml,
        _listRule,
        sourceId: 'perf',
        baseUri: Uri.parse(_baseUrl),
      );
      for (final html in [atThreshold, '$atThreshold ']) {
        final result = await fixture.service.parseBookListAsync(
          html,
          _listRule,
          sourceId: 'perf',
          baseUri: Uri.parse(_baseUrl),
        );
        expect(
          result.map((item) => item.toJson()),
          expected.map((item) => item.toJson()),
        );
        expect(isolateRuns, html.length > atThreshold.length ? 1 : 0);
      }
      var customRuns = 0;
      final custom = _fixture({}, threshold: 1, onIsolate: () => customRuns++);
      final result = await custom.service.parseBookListAsync(
        _listHtml,
        _listRule,
        sourceId: 'perf',
        baseUri: Uri.parse(_baseUrl),
      );
      expect(customRuns, 1);
      expect(
        result.map((item) => item.toJson()),
        expected.map((item) => item.toJson()),
      );
    });
  });
}
