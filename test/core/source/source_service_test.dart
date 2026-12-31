import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

typedef _MockHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final _MockHandler handler;
  final List<Uri> requestedUris = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUris.add(options.uri);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

SourceService _buildService(_MockHandler handler, [List<Uri>? log]) {
  final adapter = _FakeAdapter((opts) {
    log?.add(opts.uri);
    return handler(opts);
  });
  final dio = Dio()..httpClientAdapter = adapter;
  return SourceService(
    httpClient: SourceHttpClient(
      dio: dio,
      minIntervalPerDomain: Duration.zero,
    ),
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('SourceService end-to-end', () {
    test('searches UTF-8 and GBK sources and isolates per-source failures', () async {
      final requested = <Uri>[];
      final service = _buildService((options) async {
        if (options.uri.host == 'vn-fixture.invalid') {
          return ResponseBody.fromBytes(
            utf8.encode('''
              <html><body>
                <div class="list-truyen">
                  <div class="row">
                    <img data-src="/covers/1.jpg" />
                    <h3 class="truyen-title"><a href="/truyen/1/">Luyện Khí Mẫu</a></h3>
                    <span class="author">Tác Giả A</span>
                    <span class="status">Full</span>
                  </div>
                </div>
              </body></html>
            '''),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        if (options.uri.host == 'cf-fixture.invalid') {
          return ResponseBody.fromBytes(
            utf8.encode('<title>Just a moment...</title>'),
            403,
            headers: {
              'cf-mitigated': ['challenge'],
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(utf8.encode('<html></html>'), 200);
      }, requested);

      const vnRule = '''
      {
        "schema_version": 1,
        "search": {
          "url_template": "/tim-kiem/?tukhoa={query}",
          "item_selector": ".list-truyen .row",
          "title_selector": "h3.truyen-title a",
          "author_selector": ".author",
          "cover_selector": "img",
          "status_selector": ".status"
        },
        "detail": { "title_selector": "h3.title" },
        "toc": { "item_selector": "ul.list-chapter li a" },
        "chapter": { "content_selector": "#chapter-c" }
      }
      ''';

      const vnSource = SourcePluginRecord(
        id: 'src_vn',
        name: 'VN Fixture',
        baseUrl: 'https://vn-fixture.invalid',
        lang: 'vi',
        charset: 'utf-8',
        ruleJson: vnRule,
      );
      const cfSource = SourcePluginRecord(
        id: 'src_cf',
        name: 'CF Fixture',
        baseUrl: 'https://cf-fixture.invalid',
        lang: 'zh',
        charset: 'gb18030',
        ruleJson: '''
        {
          "schema_version": 1,
          "search": {
            "url_template": "/search?q={query}",
            "query_encoding": "gbk",
            "item_selector": ".item",
            "title_selector": "a"
          },
          "detail": { "title_selector": "h1" },
          "toc": { "item_selector": "#list dd a" },
          "chapter": { "content_selector": "#content" }
        }
        ''',
      );

      final result = await service.searchAcrossSources(
        const [vnSource, cfSource],
        '修仙',
      );

      expect(result.items.length, 1);
      expect(result.items.first.title, 'Luyện Khí Mẫu');
      expect(result.items.first.url, 'https://vn-fixture.invalid/truyen/1/');
      expect(result.items.first.coverUrl, 'https://vn-fixture.invalid/covers/1.jpg');
      expect(result.items.first.status, 'completed');
      expect(result.cloudflareSourceIds, ['src_cf']);
      expect(result.errorsBySourceId.containsKey('src_cf'), isTrue);
      // Kiểm tra GBK percent-encoding (%D0%DE%CF%C9 cho "修仙")
      expect(
        requested.any((u) => u.host == 'cf-fixture.invalid' && u.toString().contains('%D0%DE%CF%C9')),
        isTrue,
      );
    });

    test('fetches paginated TOC, deduplicates URLs, and syncs to SQLite', () async {
      final detailPage1 = File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
          .readAsStringSync()
          .replaceFirst(
            '</ul>',
            '</ul><ul class="pagination"><li class="active"><a>1</a></li><li><a href="/book/page-2">2</a></li></ul>',
          );
      const detailPage2 = '''
      <html><body>
        <ul class="list-chapter">
          <li><a href="/hanh-trinh/chuong-2/">Chương 2: Trùng lặp</a></li>
          <li><a href="/hanh-trinh/chuong-3/">Chương 3: Đột phá</a></li>
        </ul>
      </body></html>
      ''';

      final service = _buildService((options) async {
        if (options.uri.path.endsWith('page-2')) {
          return ResponseBody.fromBytes(
            utf8.encode(detailPage2),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(
          utf8.encode(detailPage1),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

      const source = SourcePluginRecord(
        id: 'src_vn',
        name: 'VN Fixture',
        baseUrl: 'https://vn-fixture.invalid',
        lang: 'vi',
        charset: 'utf-8',
        ruleJson: '''
        {
          "schema_version": 1,
          "detail": {
            "title_selector": "h3.title",
            "author_selector": "a[itemprop=\\"author\\"]",
            "status_selector": ".info span.text-primary",
            "intro_selector": ".desc-text"
          },
          "toc": {
            "item_selector": "ul.list-chapter li a",
            "next_page_selector": "ul.pagination li.active + li a",
            "max_pages": 5
          },
          "chapter": { "content_selector": "#chapter-c" }
        }
        ''',
      );

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      await db.db.insert('sources', {
        'id': source.id,
        'name': source.name,
        'base_url': source.baseUrl,
        'lang': source.lang,
        'charset': source.charset,
        'rule_json': source.ruleJson,
      });
      final repo = BookRepository(db.db);

      const seedBook = BookRecord(
        id: 'bk_vn_1',
        sourceId: 'src_vn',
        url: 'https://vn-fixture.invalid/truyen-mau/',
        bookIdentityKey: 'hành trình luyện khí mẫu|tác giả mẫu',
        title: 'Hành Trình Luyện Khí Mẫu',
      );
      await repo.upsertBook(seedBook);

      final progressSnapshots = <int>[];
      final fetched = await service.syncBookDetailAndToc(
        bookRepo: repo,
        source: source,
        book: seedBook,
        onProgress: progressSnapshots.add,
      );

      expect(fetched.title, 'Hành Trình Luyện Khí Mẫu');
      expect(progressSnapshots, [3, 4]);
      expect(fetched.chapters.length, 4); // 3 trang 1 + 1 mới trang 2 (lọc trùng chương 2)
      expect(fetched.chapters.last.title, 'Chương 3: Đột phá');

      final storedChapters = await repo.listChapters('bk_vn_1');
      expect(storedChapters.length, 4);
      final storedBook = await repo.getBook('bk_vn_1');
      expect(storedBook?.totalChapters, 4);
      expect(storedBook?.author, 'Tác Giả Mẫu');
    });

    for (final mode in ['existing', 'new', 'deleted']) {
      test('TOC sync preserves concurrent user state ($mode book)', () async {
        final database = await AppDatabase.openInMemory();
        addTearDown(database.close);
        final repo = BookRepository(database.db);
        const source = SourcePluginRecord(
          id: 'state-source',
          name: 'State Fixture',
          baseUrl: 'https://state-fixture.invalid',
          lang: 'vi',
          charset: 'utf-8',
          ruleJson: '''
          {
            "schema_version": 1,
            "detail": { "title_selector": "h1" },
            "toc": {
              "item_selector": ".toc a",
              "next_page_selector": ".next",
              "max_pages": 2
            },
            "chapter": { "content_selector": "#content" }
          }
          ''',
        );
        await database.db.insert('sources', {
          'id': source.id,
          'name': source.name,
          'base_url': source.baseUrl,
          'lang': source.lang,
          'charset': source.charset,
          'rule_json': source.ruleJson,
        });
        const book = BookRecord(
          id: 'state-book',
          sourceId: 'state-source',
          url: 'https://state-fixture.invalid/page1',
          bookIdentityKey: 'state-fixture-book',
          title: 'Sách mẫu ban đầu',
        );
        if (mode != 'new') await repo.upsertBook(book);

        Future<void>? userChanges;
        BookRecord? changedBook;
        final progress = <int>[];
        final service = _buildService((options) async {
          final secondPage = options.uri.path == '/page2';
          // onProgress is synchronous; wait here to finish the user's DB writes
          // before the second network response can trigger another snapshot.
          if (secondPage) await userChanges;
          final html = secondPage
              ? '''
                <div class="toc">
                  <a href="/chapter3">Chương 3 mẫu</a>
                </div>
                '''
              : '''
                <h1>Sách mẫu cập nhật</h1>
                <div class="toc">
                  <a href="/chapter1">Chương 1 mẫu</a>
                  <a href="/chapter2">Chương 2 mẫu</a>
                </div>
                <a class="next" href="/page2">Trang sau</a>
                ''';
          return ResponseBody.fromBytes(
            utf8.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        });
        Future<void> updateUserState() async {
          if (mode == 'deleted') {
            await database.db.delete(
              'books',
              where: 'id = ?',
              whereArgs: [book.id],
            );
            return;
          }
          final chapters = await repo.listChapters(book.id);
          expect(chapters, hasLength(2));
          await repo.toggleBookmark(book.id, true);
          await repo.toggleNotify(book.id, true);
          await repo.saveReadingProgress(
            bookId: book.id,
            chapterId: chapters[1].id,
            chapterIdx: 2,
            scrollPercent: 0.5,
          );
          changedBook = await repo.getBook(book.id);
        }

        await service.syncBookDetailAndToc(
          bookRepo: repo,
          source: source,
          book: book,
          onProgress: (count) {
            progress.add(count);
            if (progress.length == 1) userChanges = updateUserState();
          },
        );
        await userChanges;

        final storedBook = await repo.getBook(book.id);
        final chapters = await repo.listChapters(book.id);
        expect(progress, [2, 3]);
        if (mode == 'deleted') {
          expect(storedBook, isNull);
          expect(chapters, isEmpty);
        } else {
          expect(storedBook?.title, 'Sách mẫu cập nhật');
          expect(storedBook?.inBookmark, isTrue);
          expect(storedBook?.notifyEnabled, isTrue);
          expect(storedBook?.inHistory, isTrue);
          expect(storedBook?.lastReadChapterIdx, 2);
          expect(storedBook?.bookmarkedAt, changedBook?.bookmarkedAt);
          expect(storedBook?.lastReadAt, changedBook?.lastReadAt);
          expect(changedBook?.bookmarkedAt, isNotNull);
          expect(changedBook?.lastReadAt, isNotNull);
          expect(storedBook?.totalChapters, 3);
          expect(chapters.map((chapter) => chapter.idx), [1, 2, 3]);
          final readingProgress = await repo.getReadingProgress(book.id);
          expect(readingProgress?.chapterId, chapters[1].id);
          expect(readingProgress?.scrollPercent, 0.5);
        }
      });
    }

    test('fetches multi-page GBK chapter from fixtures and respects next_page_text_contains', () async {
      final part1Bytes = File('test/fixtures/cn_biquge_gbk_style/chapter1_part1.html')
          .readAsBytesSync();
      final part2Bytes = File('test/fixtures/cn_biquge_gbk_style/chapter1_part2.html')
          .readAsBytesSync();

      final service = _buildService((options) async {
        if (options.uri.path.endsWith('chapter1_part2.html')) {
          return ResponseBody.fromBytes(
            part2Bytes,
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=gbk'],
            },
          );
        }
        return ResponseBody.fromBytes(
          part1Bytes,
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=gbk'],
          },
        );
      });

      const source = SourcePluginRecord(
        id: 'src_cn',
        name: 'CN GBK Fixture',
        baseUrl: 'https://cn-fixture.invalid',
        lang: 'zh',
        charset: 'auto',
        ruleJson: '''
        {
          "schema_version": 1,
          "detail": { "title_selector": "h1" },
          "toc": { "item_selector": "#list dd a" },
          "chapter": {
            "content_selector": "#content",
            "next_page_selector": "#next_page",
            "next_page_text_contains": "下一页",
            "max_pages": 5
          }
        }
        ''',
      );

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      await db.db.insert('sources', {
        'id': source.id,
        'name': source.name,
        'base_url': source.baseUrl,
        'lang': source.lang,
        'charset': source.charset,
        'rule_json': source.ruleJson,
      });
      final repo = BookRepository(db.db);
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_cn',
          sourceId: 'src_cn',
          url: 'https://cn-fixture.invalid/book/1/',
          bookIdentityKey: 'cn|1',
          title: 'CN Book',
        ),
      );
      await repo.upsertChapters('bk_cn', const [
        ChapterRecord(
          id: 'ch_cn_1',
          bookId: 'bk_cn',
          idx: 1,
          title: '第一章',
          url: 'https://cn-fixture.invalid/book/chapter1_part1.html',
        ),
      ]);

      final chapter = (await repo.listChapters('bk_cn')).first;
      final saved = await service.fetchAndSaveChapter(
        bookRepo: repo,
        source: source,
        chapter: chapter,
      );

      expect(saved.paragraphs.length, 4);
      expect(saved.rawText, contains('清风拂过山谷'));
      expect(saved.rawText, contains('筑基期壁垒'));
      expect(saved.rawText, isNot(contains('飘天文学')));

      final content = await repo.getChapterContent('ch_cn_1');
      expect(content?.chapter.contentStatus, 'raw');
      expect(content?.rawText, saved.rawText);
    });

    test('refreshes explore section into explore_cache with 0 AI tokens', () async {
      final service = _buildService((options) async {
        return ResponseBody.fromBytes(
          utf8.encode('''
            <html><body>
              <div class="hot-list">
                <div class="item">
                  <a href="/truyen/a">Truyện Hot A</a>
                  <span class="author">Tác Giả X</span>
                  <span class="score">9.4</span>
                </div>
              </div>
            </body></html>
          '''),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);
      final repoManager = SourceRepoManager(db: db.db);
      await repoManager.importFromJsonString('''
      {
        "repo_name": "Fixture Repo",
        "sources": [
          {
            "id": "src_explore",
            "name": "Explore Fixture",
            "base_url": "https://explore.invalid",
            "lang": "vi",
            "charset": "utf-8",
            "rule": {
              "schema_version": 1,
              "explore": {
                "featured": {
                  "url": "/hot",
                  "item_selector": ".hot-list .item",
                  "title_selector": "a",
                  "author_selector": ".author",
                  "rating_selector": ".score"
                }
              },
              "detail": { "title_selector": "h1" },
              "toc": { "item_selector": "ul li a" },
              "chapter": { "content_selector": "#content" }
            }
          }
        ]
      }
      ''');

      final source = (await repoManager.getSourceById('src_explore'))!;
      final items = await service.refreshExploreSection(
        repoManager: repoManager,
        source: source,
        section: 'featured',
      );

      expect(items.length, 1);
      expect(items.first.title, 'Truyện Hot A');
      expect(items.first.rating, closeTo(9.4, 0.01));

      final cached = await repoManager.getExploreSection(
        sourceId: 'src_explore',
        section: 'featured',
      );
      expect(cached?.items.length, 1);
      expect((await repoManager.getSourceById('src_explore'))?.healthStatus, 'ok');
    });

    test('B1: extracts synopsis when intro_selector hits empty div, rejects SEO meta, and preserves <br>', () async {
      final cnDetailHtml = File(
        'test/fixtures/cn_biquge_gbk_style/detail_empty_content_div.html',
      ).readAsStringSync();
      const tocHtml = '''
      <html><body>
        <div class="centent"><ul><li><a href="1.html">第一章 初入宗门</a></li></ul></div>
      </body></html>
      ''';

      final service = _buildService((options) async {
        if (options.uri.path.endsWith('index.html')) {
          return ResponseBody.fromBytes(
            utf8.encode(tocHtml),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(
          utf8.encode(cnDetailHtml),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

      const source = SourcePluginRecord(
        id: 'src_cn_empty_div',
        name: 'CN Empty Div Fixture',
        baseUrl: 'https://cn-fixture.invalid',
        lang: 'zh',
        charset: 'utf-8',
        ruleJson: '''
        {
          "schema_version": 1,
          "detail": {
            "title_selector": "h1",
            "author_selector": "table.info td@0",
            "intro_selector": "#content",
            "toc_url_selector": "a[href\$='index.html']"
          },
          "toc": { "item_selector": ".centent ul li a" },
          "chapter": { "content_selector": "#content" }
        }
        ''',
      );

      final fetched = await service.fetchBookDetailAndToc(
        source,
        'https://cn-fixture.invalid/bookinfo/1.html',
      );

      expect(fetched.title, '青锋问道');
      expect(fetched.author, '作者：沈墨渊');
      // Không bị rỗng dù #content trống, không dính SEO boilerplate trong meta description,
      // và giữ nguyên ngắt đoạn giữa 2 đoạn <br /><br />.
      expect(fetched.intro, contains('少年陆清羽偶得一柄古剑残片'));
      expect(fetched.intro, contains('问道长生！'));
      expect(fetched.intro, contains('\n\n'));
      expect(fetched.intro, isNot(contains('无弹窗')));
      expect(fetched.intro, isNot(contains('内容简介')));
    });

    test('B1: preserves <br> paragraph breaks on VN detail_and_toc and falls back to og:novel:description', () async {
      final service = _buildService((options) async {
        if (options.uri.path.contains('meta-only')) {
          return ResponseBody.fromBytes(
            utf8.encode('''
              <html>
                <head>
                  <meta property="og:novel:description" content="Thiếu niên rời núi tầm đạo, mở ra hành trình tu luyện đầy kỳ ngộ." />
                </head>
                <body>
                  <h1>Truyện Meta</h1>
                  <ul class="list-chapter"><li><a href="/c1">Chương 1</a></li></ul>
                </body>
              </html>
            '''),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(
          utf8.encode('''
            <html><body>
              <h3 class="title">Truyện Có Br</h3>
              <div class="desc-text">Đoạn giới thiệu thứ nhất.<br><br>Đoạn giới thiệu thứ hai.</div>
              <ul class="list-chapter"><li><a href="/c1">Chương 1</a></li></ul>
            </body></html>
          '''),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

      const source = SourcePluginRecord(
        id: 'src_vn_intro',
        name: 'VN Intro Fixture',
        baseUrl: 'https://vn-fixture.invalid',
        lang: 'vi',
        charset: 'utf-8',
        ruleJson: '''
        {
          "schema_version": 1,
          "detail": {
            "title_selector": "h3.title, h1",
            "intro_selector": ".desc-text"
          },
          "toc": { "item_selector": "ul.list-chapter li a" },
          "chapter": { "content_selector": "#chapter-c" }
        }
        ''',
      );

      final withBr = await service.fetchBookDetailAndToc(
        source,
        'https://vn-fixture.invalid/br-book',
      );
      expect(
        withBr.intro,
        'Đoạn giới thiệu thứ nhất.\n\nĐoạn giới thiệu thứ hai.',
      );

      final metaOnly = await service.fetchBookDetailAndToc(
        source,
        'https://vn-fixture.invalid/meta-only',
      );
      expect(
        metaOnly.intro,
        'Thiếu niên rời núi tầm đạo, mở ra hành trình tu luyện đầy kỳ ngộ.',
      );
    });
  });
}
