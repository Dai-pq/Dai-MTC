import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/html_rule_parser.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/book_detail/book_detail_screen.dart';
import 'package:open_novel_ai/ui/search/search_screen.dart';

const _endpoint = SourceEndpointConfig(
  baseUrl: 'https://primary.example.invalid',
  mirrorUrls: ['https://mirror.example.invalid'],
);

const _ruleJson = '''
{
  "schema_version": 1,
  "search": {
    "url_template": "/search?q={query}",
    "item_selector": ".book",
    "title_selector": "a"
  },
  "detail": {"title_selector": "h1", "toc_url_selector": "a.toc"},
  "toc": {
    "item_selector": ".chapters a",
    "next_page_selector": "a.next",
    "max_pages": 3
  },
  "chapter": {"content_selector": "#content"}
}
''';

const _source = SourcePluginRecord(
  id: 'cancel_source',
  name: 'Nguồn mẫu',
  baseUrl: 'https://primary.example.invalid',
  mirrorUrls: ['https://mirror.example.invalid'],
  charset: 'utf-8',
  healthStatus: 'ok',
  ruleJson: _ruleJson,
);

const _book = BookRecord(
  id: 'cancel_book',
  bookIdentityKey: 'cancel_book',
  title: 'Truyện mẫu đã lưu',
  sourceId: 'cancel_source',
  url: 'https://primary.example.invalid/book',
);

typedef _Handler = Future<ResponseBody> Function(RequestOptions options);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final _Handler handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _RecordingClient extends SourceHttpClient {
  _RecordingClient(Dio dio)
      : super(dio: dio, minIntervalPerDomain: Duration.zero);

  final tokens = <CancelToken?>[];
  int settledRequests = 0;

  @override
  Future<SourceFetchResult> fetch(
    SourceEndpointConfig config,
    String pathOrUrl, {
    CancelToken? cancelToken,
  }) async {
    tokens.add(cancelToken);
    try {
      return await super.fetch(config, pathOrUrl, cancelToken: cancelToken);
    } finally {
      settledRequests++;
    }
  }
}

// Simulate cancellation after fetching, before the final snapshot is saved.
class _CancelBeforeSnapshotService extends SourceService {
  CancelToken? receivedToken;

  @override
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
    receivedToken = cancelToken;
    cancelToken?.cancel('Cancelled before saving');
    return const FetchedBookDetail(
      title: 'Metadata chưa được lưu',
      author: '',
      status: 'ongoing',
      intro: '',
      chapters: [
        ParsedTocItem(
          idx: 1,
          title: 'Chương mẫu',
          url: 'https://primary.example.invalid/chapter/1',
        ),
      ],
    );
  }
}

ResponseBody _html(String html) => ResponseBody.fromString(
      html,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );

String _tocPage(int page) => '''
<h1>Truyện mẫu</h1>
<div class="chapters"><a href="/chapter/$page">Chương mẫu $page</a></div>
${page < 3 ? '<a class="next" href="/toc/${page + 1}">Tiếp</a>' : ''}
''';

Dio _dioFor(_Adapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return dio;
}

SourceHttpClient _clientFor(_Adapter adapter) => SourceHttpClient(
      dio: _dioFor(adapter),
      minIntervalPerDomain: Duration.zero,
    );

Future<AppDatabase> _seedDatabase() async {
  final appDb = await AppDatabase.openInMemory();
  await appDb.db.insert('sources', {
    'id': _source.id,
    'name': _source.name,
    'base_url': _source.baseUrl,
    'mirror_urls_json': jsonEncode(_source.mirrorUrls),
    'charset': _source.charset,
    'rule_json': _ruleJson,
    'health_status': 'ok',
  });
  await BookRepository(appDb.db).upsertBook(_book);
  return appDb;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition,
) async {
  for (var i = 0; i < 80 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue, reason: 'The pending operation did not advance');
}

Widget _screenHost({
  required AppDatabase appDb,
  required SourceHttpClient client,
  required ValueNotifier<bool> visible,
  required Widget screen,
}) {
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(appDb),
      sourceHttpClientProvider.overrideWithValue(client),
      secretStoreProvider.overrideWithValue(InMemorySecretStore()),
    ],
    child: MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (context, showScreen, _) => showScreen
            ? screen
            : const Scaffold(body: Text('Đã rời màn hình')),
      ),
    ),
  );
}

void main() {
  group('PERF-10 SourceHttpClient cancellation', () {
    test('in-flight cancellation throws immediately without trying a mirror',
        () async {
      final started = Completer<void>();
      final pending = Completer<ResponseBody>();
      final adapter = _Adapter((_) {
        started.complete();
        return pending.future;
      });
      final client = _clientFor(adapter);
      final token = CancelToken();
      final result = expectLater(
        client.fetch(_endpoint, '/book', cancelToken: token),
        throwsA(isA<SourceFetchCancelledException>()),
      );

      await started.future;
      expect(adapter.requests.single.cancelToken, isNot(same(token)));
      token.cancel('Left screen');
      await result;

      final requestedHosts = adapter.requests.map((r) => r.uri.host).toList();
      expect(requestedHosts.length, 1);
      expect(requestedHosts.single, 'primary.example.invalid');
      expect(adapter.requests.single.cancelToken!.isCancelled, isTrue);
      pending.complete(_html('<p>Late response</p>'));
    });

    test('an already cancelled token sends zero HTTP requests', () async {
      final adapter = _Adapter((_) async => _html('<p>Unused</p>'));
      final token = CancelToken()..cancel('Already cancelled');

      await expectLater(
        _clientFor(adapter).fetch(_endpoint, '/book', cancelToken: token),
        throwsA(isA<SourceFetchCancelledException>()),
      );

      expect(adapter.requests, isEmpty);
    });

    test('cancellation during the rate-limit wait sends no queued request',
        () async {
      final waiting = Completer<void>();
      final delay = Completer<void>();
      final adapter = _Adapter((_) async => _html('<p>Sample</p>'));
      final client = SourceHttpClient(
        dio: _dioFor(adapter),
        elapsedProvider: () => Duration.zero,
        delayFn: (_) {
          waiting.complete();
          return delay.future;
        },
      );
      await client.fetch(_endpoint, '/first');
      final token = CancelToken();
      final result = expectLater(
        client.fetch(_endpoint, '/queued', cancelToken: token),
        throwsA(isA<SourceFetchCancelledException>()),
      );
      await waiting.future;
      token.cancel('Cancelled while waiting');
      delay.complete();
      await result;

      expect(adapter.requests, hasLength(1));
    });

    test('cancellation while streaming does not try the mirror', () async {
      final listening = Completer<void>();
      final body = StreamController<Uint8List>(
        onListen: () => listening.complete(),
      );
      final adapter = _Adapter((_) async => ResponseBody(body.stream, 200));
      final token = CancelToken();
      final result = expectLater(
        _clientFor(adapter).fetch(_endpoint, '/stream', cancelToken: token),
        throwsA(isA<SourceFetchCancelledException>()),
      );
      await listening.future;
      token.cancel('Stopped reading');
      await result;
      await body.close();

      expect(adapter.requests, hasLength(1));
    });

    for (final declaredLength in [true, false]) {
      test('10 MB limit keeps the caller token usable (header: $declaredLength)',
          () async {
        final adapter = _Adapter((options) async {
          if (options.uri.path == '/small') return _html('<p>Sample</p>');
          if (declaredLength) {
            return ResponseBody.fromString('', 200, headers: {
              Headers.contentLengthHeader: [
                '${SourceHttpClient.maxResponseBytes + 1}',
              ],
            });
          }
          return ResponseBody(
            Stream<Uint8List>.value(
              Uint8List(SourceHttpClient.maxResponseBytes + 1),
            ),
            200,
          );
        });
        final client = _clientFor(adapter);
        final token = CancelToken();

        await expectLater(
          client.fetch(_endpoint, '/large', cancelToken: token),
          throwsA(isA<SourceFetchException>()),
        );

        expect(token.isCancelled, isFalse);
        expect(adapter.requests, hasLength(1));
        expect(adapter.requests.single.cancelToken!.isCancelled, isTrue);
        final response = await client.fetch(
          _endpoint,
          '/small',
          cancelToken: token,
        );
        expect(response.isOk, isTrue);
        expect(token.isCancelled, isFalse);
      });
    }
  });

  group('PERF-10 SourceService cancellation', () {
    test('multi-source cancellation produces no errors or health downgrade',
        () async {
      final appDb = await _seedDatabase();
      addTearDown(appDb.close);
      final allStarted = Completer<void>();
      final pending = Completer<ResponseBody>();
      var startedCount = 0;
      final adapter = _Adapter((_) {
        if (++startedCount == 2) allStarted.complete();
        return pending.future;
      });
      final service = SourceService(httpClient: _clientFor(adapter));
      final token = CancelToken();
      final search = service.searchAcrossSources(
        const [
          _source,
          SourcePluginRecord(
            id: 'second_source',
            name: 'Nguồn mẫu thứ hai',
            baseUrl: 'https://second.example.invalid',
            ruleJson: _ruleJson,
          ),
        ],
        'Truyện mẫu',
        cancelToken: token,
      );
      await allStarted.future;
      token.cancel('Search disposed');
      final result = await search;

      expect(result.items, isEmpty);
      expect(result.errorsBySourceId, isEmpty);
      expect(result.cloudflareSourceIds, isEmpty);
      expect(adapter.requests, hasLength(2));
      final savedSource = await SourceRepoManager(db: appDb.db)
          .getSourceById(_source.id);
      expect(savedSource!.healthStatus, 'ok');
      pending.complete(_html('<p>Late response</p>'));
    });

    test('cancelling after TOC page 1 prevents loading pages 2 and 3', () async {
      final adapter = _Adapter((_) async => _html(_tocPage(1)));
      final service = SourceService(httpClient: _clientFor(adapter));
      final token = CancelToken();
      final loadedPages = <int>[];

      await expectLater(
        service.fetchBookDetailAndToc(
          _source,
          '/book',
          cancelToken: token,
          onTocPageLoaded: (_, chapters, page) async {
            expect(chapters, hasLength(1));
            loadedPages.add(page);
            token.cancel('Stopped after page 1');
          },
        ),
        throwsA(isA<SourceFetchCancelledException>()),
      );

      expect(loadedPages, [0]);
      expect(adapter.requests.map((r) => r.uri.path), ['/book']);
    });

    test('a separate TOC request receives the caller cancellation token',
        () async {
      final tocStarted = Completer<void>();
      final pending = Completer<ResponseBody>();
      final adapter = _Adapter((options) async {
        if (options.uri.path == '/book') {
          return _html('<h1>Truyện mẫu</h1><a class="toc" href="/toc">TOC</a>');
        }
        tocStarted.complete();
        return pending.future;
      });
      final service = SourceService(httpClient: _clientFor(adapter));
      final token = CancelToken();
      final result = expectLater(
        service.fetchBookDetailAndToc(_source, '/book', cancelToken: token),
        throwsA(isA<SourceFetchCancelledException>()),
      );
      await tocStarted.future;
      token.cancel('TOC disposed');
      await result;

      expect(adapter.requests.map((r) => r.uri.path), ['/book', '/toc']);
      pending.complete(_html(_tocPage(1)));
    });

    test('cancelled sync does not save its final metadata or chapters', () async {
      final appDb = await _seedDatabase();
      addTearDown(appDb.close);
      final repo = BookRepository(appDb.db);
      final service = _CancelBeforeSnapshotService();
      final token = CancelToken();
      final progress = <int>[];

      await expectLater(
        service.syncBookDetailAndToc(
          bookRepo: repo,
          source: _source,
          book: _book,
          cancelToken: token,
          onProgress: progress.add,
        ),
        throwsA(isA<SourceFetchCancelledException>()),
      );

      expect(service.receivedToken, same(token));
      expect((await repo.getBook(_book.id))!.toMap(), _book.toMap());
      expect(await repo.listChapters(_book.id), isEmpty);
      expect(progress, isEmpty);
    });

    test('cancelled incremental sync keeps page 1 and skips all later pages',
        () async {
      final appDb = await _seedDatabase();
      addTearDown(appDb.close);
      final repo = BookRepository(appDb.db);
      final adapter = _Adapter((_) async => _html(_tocPage(1)));
      final service = SourceService(httpClient: _clientFor(adapter));
      final token = CancelToken();
      final progress = <int>[];

      await expectLater(
        service.syncBookDetailAndToc(
          bookRepo: repo,
          source: _source,
          book: _book,
          cancelToken: token,
          onProgress: (count) {
            progress.add(count);
            token.cancel('Stopped after saving page 1');
          },
        ),
        throwsA(isA<SourceFetchCancelledException>()),
      );

      expect(progress, [1]);
      expect(await repo.listChapters(_book.id), hasLength(1));
      expect(adapter.requests, hasLength(1));
    });
  });

  for (final isSearch in [true, false]) {
    final screenName = isSearch ? 'SearchScreen' : 'BookDetailScreen';
    testWidgets('$screenName disposal cancels a pending request without errors',
        (tester) async {
      late AppDatabase appDb;
      await tester.runAsync(() async {
        appDb = await _seedDatabase();
      });
      addTearDown(() async => tester.runAsync(appDb.close));
      final pending = Completer<ResponseBody>();
      final adapter = _Adapter((_) => pending.future);
      final client = _RecordingClient(_dioFor(adapter));
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);

      await tester.pumpWidget(_screenHost(
        appDb: appDb,
        client: client,
        visible: visible,
        screen: isSearch
            ? const SearchScreen(initialQuery: 'Truyện mẫu')
            : const BookDetailScreen(bookId: 'cancel_book'),
      ));
      await _pumpUntil(tester, () => adapter.requests.isNotEmpty);
      expect(client.tokens, hasLength(1));
      final token = client.tokens.single;
      expect(token, isNotNull);
      expect(token!.isCancelled, isFalse);

      visible.value = false;
      await tester.pump();

      expect(token.isCancelled, isTrue);
      expect(token.cancelError!.error, '$screenName disposed');
      await _pumpUntil(tester, () => client.settledRequests == 1);
      pending.complete(_html(_tocPage(1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(adapter.requests, hasLength(1));
      expect(find.text('Đã rời màn hình'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final repo = BookRepository(appDb.db);
        expect((await repo.getBook(_book.id))!.toMap(), _book.toMap());
        expect(await repo.listChapters(_book.id), isEmpty);
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a new search cancels the previous one and keeps only new results',
      (tester) async {
    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await _seedDatabase();
    });
    addTearDown(() async => tester.runAsync(appDb.close));
    final first = Completer<ResponseBody>();
    final second = Completer<ResponseBody>();
    final adapter = _Adapter((options) {
      return options.uri.queryParameters['q'] == 'Truyện mẫu'
          ? first.future
          : second.future;
    });
    final client = _RecordingClient(_dioFor(adapter));
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(_screenHost(
      appDb: appDb,
      client: client,
      visible: visible,
      screen: const SearchScreen(initialQuery: 'Truyện mẫu'),
    ));
    await _pumpUntil(tester, () => adapter.requests.length == 1);
    final firstToken = client.tokens.single!;

    await tester.enterText(find.byType(TextField), 'Truyện mới');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => adapter.requests.length == 2);
    expect(firstToken.isCancelled, isTrue);
    expect(client.tokens.last!.isCancelled, isFalse);
    first.complete(_html('<div class="book"><a href="/old">Kết quả cũ</a></div>'));
    await tester.pump();
    final searchButton = find.widgetWithText(FilledButton, 'Tìm');
    expect(tester.widget<FilledButton>(searchButton).onPressed, isNull);

    second.complete(_html('<div class="book"><a href="/new">Kết quả mới</a></div>'));
    await _pumpUntil(tester, () => find.text('Kết quả mới').evaluate().isNotEmpty);
    expect(find.text('Kết quả cũ'), findsNothing);
    expect(tester.widget<FilledButton>(searchButton).onPressed, isNotNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('BookDetailScreen cancellation while mounted stays silent',
      (tester) async {
    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await _seedDatabase();
    });
    addTearDown(() async => tester.runAsync(appDb.close));
    final pending = Completer<ResponseBody>();
    final adapter = _Adapter((_) => pending.future);
    final client = _RecordingClient(_dioFor(adapter));
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(_screenHost(
      appDb: appDb,
      client: client,
      visible: visible,
      screen: const BookDetailScreen(bookId: 'cancel_book'),
    ));
    await _pumpUntil(tester, () => adapter.requests.isNotEmpty);

    client.tokens.single!.cancel('Caller cancelled');
    await _pumpUntil(tester, () => client.settledRequests == 1);
    pending.complete(_html(_tocPage(1)));
    await tester.pump();
    await tester.tap(find.text('D.S Chương'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _pumpUntil(
      tester,
      () => find.text('Chưa có mục lục chương.').evaluate().isNotEmpty,
    );

    expect(find.text('Chưa có mục lục chương.'), findsOneWidget);
    expect(find.textContaining('SourceFetchCancelledException'), findsNothing);
    expect(find.textContaining('Yêu cầu tải đã bị hủy'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('shared CancelToken detaches sub-tokens after each request without accumulating (#5)',
      () async {
    final adapter = _Adapter((_) async => _html('<html><body>ok</body></html>'));
    final dio = Dio()..httpClientAdapter = adapter;
    final client = SourceHttpClient(
      dio: dio,
      minIntervalPerDomain: Duration.zero,
    );
    final sharedToken = CancelToken();

    for (var i = 0; i < 15; i++) {
      final res = await client.fetch(
        _endpoint,
        '/page/$i',
        cancelToken: sharedToken,
      );
      expect(res.isOk, isTrue);
      expect(SourceHttpClient.debugActiveSubTokenCount(sharedToken), 0);
    }
    expect(adapter.requests.length, 15);
  });
}
