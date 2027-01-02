import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/source/ai_auto_parser.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';

void main() {
  test('buildOpenAiCaller rejects Android emulator HTTP outside debug', () {
    expect(
      () => AiAutoParser.buildOpenAiCaller(
        baseUrl: 'http://10.0.2.2:11434/v1',
        model: 'sample',
        apiKey: 'custom-secret',
        allowAndroidEmulatorHost: false,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(
      () => AiAutoParser.buildOpenAiCaller(
        baseUrl: 'http://10.0.2.2:11434/v1',
        model: 'sample',
        apiKey: 'custom-secret',
        allowAndroidEmulatorHost: true,
      ),
      returnsNormally,
    );
  });

  for (final type in [
    DioExceptionType.connectionError,
    DioExceptionType.badResponse,
  ]) {
    test('buildOpenAiCaller redacts DioException ${type.name}', () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: type,
                  message: 'Unavailable custom-secret sk-proj-0123456789_example '
                      'AIza0123456789_example x-goog-api-key: header123 '
                      'bEaReR token123',
                ),
              );
            },
          ),
        );
      final caller = AiAutoParser.buildOpenAiCaller(
        baseUrl: 'https://ai.example.invalid/v1',
        model: 'sample',
        apiKey: ' custom-\nsecret ',
        dio: dio,
      );

      await expectLater(
        caller('System', 'User'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'redacted message',
            allOf(
              contains('[REDACTED]'),
              isNot(contains('custom-secret')),
              isNot(contains('sk-proj-0123456789_example')),
              isNot(contains('AIza0123456789_example')),
              isNot(contains('header123')),
              isNot(contains('token123')),
            ),
          ),
        ),
      );
    });
  }

  group('AiAutoParser (SPEC 2.1 / P1-4)', () {
    test('detectSpaOrEmptyShell flags Next.js / empty JS shells early with 0 AI tokens', () async {
      const spaHtml = '''
      <!DOCTYPE html>
      <html>
        <head><title>App</title></head>
        <body>
          <div id="__next"></div>
          <noscript>Please enable JavaScript to view this site.</noscript>
          <script src="/bundle.js"></script>
        </body>
      </html>
      ''';

      var aiCalled = false;
      final res = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://spa-fixture.invalid/book/1'),
        detailHtml: spaHtml,
        aiCaller: (_, __) async {
          aiCalled = true;
          return (content: '{}', tokensIn: 0, tokensOut: 0);
        },
      );

      expect(res.method, AutoParseMethod.spaBlocked);
      expect(res.isSuccess, isFalse);
      expect(aiCalled, isFalse);
      expect(res.message, contains('SPA'));
    });

    test('Readability heuristic parses VN fixture with 0 AI tokens and passes SourceRuleValidator', () async {
      final detailHtml =
          File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
              .readAsStringSync();
      final chapterHtml =
          File('test/fixtures/vn_truyenfull_style/chapter1.html')
              .readAsStringSync();

      var aiCalled = false;
      final res = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://vn-fixture.invalid/truyen-mau/'),
        detailHtml: detailHtml,
        chapterUri: Uri.parse('https://vn-fixture.invalid/truyen-mau/ch-1/'),
        chapterHtml: chapterHtml,
        aiCaller: (_, __) async {
          aiCalled = true;
          return (content: '{}', tokensIn: 0, tokensOut: 0);
        },
      );

      expect(res.method, AutoParseMethod.heuristicZeroToken);
      expect(res.isSuccess, isTrue);
      expect(aiCalled, isFalse);
      expect(res.preview?.bookTitle, 'Hành Trình Luyện Khí Mẫu');
      expect(res.preview?.tocCount, greaterThanOrEqualTo(3));
      expect(res.preview?.chapterSample, isNotEmpty);
      expect(res.ruleJson, isNotNull);
      final validation = SourceRuleValidator.validateJsonString(res.ruleJson!);
      expect(validation.isValid, isTrue, reason: validation.errors.join('; '));
      expect(SourceRule.fromJsonString(res.ruleJson!).schemaVersion, 1);
    });

    test('extractDomSkeleton compacts long repeated HTML lists into lightweight structural skeleton', () {
      final repeatedItems =
          List.generate(40, (i) => '<li><a href="/c/$i">Chương $i: Nội dung dài thử nghiệm</a></li>')
              .join('\n');
      final html = '''
      <html>
        <body>
          <script>var huge = "${'x' * 5000}";</script>
          <div id="custom-wrap" class="book-shell extra-1 extra-2 extra-3">
            <span class="book-head">Tên Truyện Đặc Biệt</span>
            <ul class="odd-toc">$repeatedItems</ul>
          </div>
        </body>
      </html>
      ''';

      final skeleton = AiAutoParser.extractDomSkeleton(html, maxChars: 2000);
      expect(skeleton.length, lessThanOrEqualTo(2050));
      expect(skeleton, isNot(contains('<script')));
      expect(skeleton, contains('id="custom-wrap"'));
      // Cắt danh sách 40 <li> xuống tối đa 3 phần tử mẫu
      expect(RegExp(r'<li').allMatches(skeleton).length, lessThanOrEqualTo(3));
    });

    test('falls back to AI on non-standard DOM and self-repairs failed selector in round 2', () async {
      // Trang cố ý dùng thẻ không chuẩn (span + div lạ) để heuristic không bắt được,
      // nhưng có >300 ký tự văn bản thật (không phải SPA).
      final weirdDetailHtml = '''
      <html><body>
        <div class="x-wrap">
          <span class="x-book-name">Đạo Kiếm Khởi Nguyên</span>
          <span class="x-writer">Tác Giả Lạ</span>
          <div class="x-summary">${'Văn án giới thiệu dài để vượt ngưỡng kiểm tra trang rỗng. ' * 8}</div>
          <div class="x-links">
            <a href="/read/1">Mục 1</a>
            <a href="/read/2">Mục 2</a>
          </div>
        </div>
      </body></html>
      ''';
      final weirdChapterHtml = '''
      <html><body>
        <section class="x-body-text">
          <p>${'Đoạn văn chương mẫu đủ dài để kiểm chứng bộ chạy thử selector tự động. ' * 4}</p>
        </section>
      </body></html>
      ''';

      var callCount = 0;
      String? secondPrompt;
      final res = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://weird-fixture.invalid/book/42'),
        detailHtml: weirdDetailHtml,
        chapterUri: Uri.parse('https://weird-fixture.invalid/read/1'),
        chapterHtml: weirdChapterHtml,
        aiCaller: (_, userPrompt) async {
          callCount++;
          if (callCount == 1) {
            // Vòng 1 cố ý trả selector sai để kiểm tra cơ chế tự chạy thử & tự sửa vòng 2.
            return (
              content: '{"title_selector":".wrong-title","author_selector":".x-writer","intro_selector":".x-summary","toc_item_selector":".x-links a","content_selector":".x-body-text"}',
              tokensIn: 200,
              tokensOut: 50,
            );
          }
          secondPrompt = userPrompt;
          return (
            content: '{"title_selector":".x-book-name","author_selector":".x-writer","intro_selector":".x-summary","toc_item_selector":".x-links a","content_selector":".x-body-text"}',
            tokensIn: 220,
            tokensOut: 55,
          );
        },
      );

      expect(callCount, 2);
      expect(secondPrompt, contains('.wrong-title'));
      expect(res.method, AutoParseMethod.aiAssisted);
      expect(res.isSuccess, isTrue);
      expect(res.aiRoundsUsed, 2);
      expect(res.tokensIn, 420);
      expect(res.tokensOut, 105);
      expect(res.preview?.bookTitle, 'Đạo Kiếm Khởi Nguyên');
      expect(res.preview?.tocCount, 2);
    });

    test('extractFirstChapterUri resolves chapter 1 from detail HTML (1-URL flow)', () {
      final detailHtml =
          File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
              .readAsStringSync();
      final ch1 = AiAutoParser.extractFirstChapterUri(
        detailUri: Uri.parse('https://vn-fixture.invalid/truyen-mau/'),
        detailHtml: detailHtml,
      );
      expect(ch1, isNotNull);
      expect(ch1!.scheme, 'https');
      expect(ch1.host, 'vn-fixture.invalid');
      expect(ch1.path, isNotEmpty);
    });

    test('detectSearchRule & detectChapterNoiseSelectors work with 0 AI and pass validator', () async {
      final detailHtml = '''
      <!DOCTYPE html>
      <html>
        <head><meta charset="gbk"><title>Test</title></head>
        <body>
          <form action="/modules/article/search.php" method="get">
            <input type="hidden" name="type" value="articlename" />
            <input type="search" name="searchkey" placeholder="搜索书名" />
          </form>
          <div class="book-info">
            <h1>沧澜剑尊</h1>
            <a itemprop="author">测试作者</a>
            <div id="intro">${'这是一段足够长的简介内容，用于测试自动解析和搜索表单检测。' * 4}</div>
          </div>
          <div id="list">
            <dd><a href="/book/1/101.html">第一章 启程</a></dd>
            <dd><a href="/book/1/102.html">第二章 突破</a></dd>
          </div>
        </body>
      </html>
      ''';
      final chapterHtml = '''
      <html><body>
        <div id="content">
          <div class="read-notice">Quảng cáo rác cần xóa</div>
          <p>${'林远运转灵力，剑气纵横大殿之中。' * 6}</p>
          <div class="chapter-tips">Theo dõi trang web để đọc nhanh hơn</div>
        </div>
      </body></html>
      ''';

      final res = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://cn-fixture.invalid/book/1/'),
        detailHtml: detailHtml,
        chapterUri: Uri.parse('https://cn-fixture.invalid/book/1/101.html'),
        chapterHtml: chapterHtml,
      );

      expect(res.method, AutoParseMethod.heuristicZeroToken);
      expect(res.isSuccess, isTrue);
      expect(res.draftSelectors, isNotNull);
      expect(
        res.draftSelectors!.searchUrlTemplate,
        'https://cn-fixture.invalid/modules/article/search.php?type=articlename&searchkey={query}',
      );
      expect(res.draftSelectors!.searchQueryEncoding, 'gbk');
      expect(res.draftSelectors!.removeSelectors, contains('.read-notice'));
      expect(res.draftSelectors!.removeSelectors, contains('.chapter-tips'));
      expect(res.preview!.chapterSample, isNot(contains('Quảng cáo rác')));
      expect(res.preview!.chapterSample, isNot(contains('Theo dõi trang web')));

      final rule = SourceRule.fromJsonString(res.ruleJson!);
      expect(rule.search, isNotNull);
      expect(rule.search!.queryEncoding, 'gbk');
      expect(rule.chapter.removeSelectors, contains('.read-notice'));
      expect(SourceRuleValidator.validate(rule).isValid, isTrue);
    });

    test('buildAndPreviewFromSelectors re-tests user-edited selectors live with 0 AI', () {
      const html = '''
      <html><body>
        <span class="custom-name">Truyện Tự Chỉnh</span>
        <span class="custom-author">Tác Giả A</span>
        <div class="custom-toc">
          <a href="/c/1">Chương 1</a>
          <a href="/c/2">Chương 2</a>
        </div>
      </body></html>
      ''';
      final chapHtml = '''
      <html><body>
        <div class="custom-body">
          <span class="junk-banner">Xóa dòng này</span>
          <p>${'Nội dung chương thử nghiệm đủ dài để xác thực bộ lọc rác. ' * 3}</p>
        </div>
      </body></html>
      ''';

      final bad = AiAutoParser.buildAndPreviewFromSelectors(
        detailUri: Uri.parse('https://edit-fixture.invalid/book/9'),
        detailHtml: html,
        chapterUri: Uri.parse('https://edit-fixture.invalid/c/1'),
        chapterHtml: chapHtml,
        selectors: const AutoParseDraftSelectors(
          sourceName: 'Nguồn Chỉnh Tay',
          lang: 'vi',
          titleSelector: '.khong-ton-tai',
          tocSelector: '.custom-toc a',
          contentSelector: '.custom-body',
        ),
      );
      expect(bad.isSuccess, isFalse);

      final good = AiAutoParser.buildAndPreviewFromSelectors(
        detailUri: Uri.parse('https://edit-fixture.invalid/book/9'),
        detailHtml: html,
        chapterUri: Uri.parse('https://edit-fixture.invalid/c/1'),
        chapterHtml: chapHtml,
        selectors: const AutoParseDraftSelectors(
          sourceName: 'Nguồn Chỉnh Tay',
          lang: 'vi',
          titleSelector: '.custom-name',
          authorSelector: '.custom-author',
          tocSelector: '.custom-toc a',
          contentSelector: '.custom-body',
          removeSelectors: ['.junk-banner'],
        ),
      );
      expect(good.isSuccess, isTrue);
      expect(good.preview!.bookTitle, 'Truyện Tự Chỉnh');
      expect(good.preview!.author, 'Tác Giả A');
      expect(good.preview!.chapterSample, isNot(contains('Xóa dòng này')));
      expect(good.detectedSourceId, 'auto_edit_fixture_invalid');
    });

    test('extractSampleChapterUris deduplicates and returns up to 3 unique chapter URLs', () {
      const html = '''
      <html><body>
        <h1>Truyện 3 Chương Mẫu</h1>
        <ul class="list-chapter">
          <li><a href="/book/1/ch-1.html">Chương 1</a></li>
          <li><a href="/book/1/ch-1.html#top">Chương 1 (trùng)</a></li>
          <li><a href="javascript:void(0)">Bỏ qua JS</a></li>
          <li><a href="/book/1/ch-2.html">Chương 2</a></li>
          <li><a href="/book/1/ch-3.html">Chương 3</a></li>
          <li><a href="/book/1/ch-4.html">Chương 4</a></li>
        </ul>
      </body></html>
      ''';

      final uris = AiAutoParser.extractSampleChapterUris(
        detailUri: Uri.parse('https://sample3.invalid/book/1/'),
        detailHtml: html,
        maxCount: 3,
      );
      expect(uris.length, 3);
      expect(uris[0].path, '/book/1/ch-1.html');
      expect(uris[1].path, '/book/1/ch-2.html');
      expect(uris[2].path, '/book/1/ch-3.html');
    });

    test('3-chapter analysis validates selector stability and removes repeated boilerplate across chapters', () async {
      final detailHtml = '''
      <html><body>
        <h1>Kiếm Đạo Độc Tôn Mẫu</h1>
        <a itemprop="author">Tác Giả Ba Chương</a>
        <div id="intro">${'Văn án giới thiệu dài hơn mức tối thiểu để vượt qua kiểm tra SPA. ' * 5}</div>
        <ul class="list-chapter">
          <li><a href="/c/1">Chương 1: Khởi đầu</a></li>
          <li><a href="/c/2">Chương 2: Nhập môn</a></li>
          <li><a href="/c/3">Chương 3: Đột phá</a></li>
        </ul>
      </body></html>
      ''';
      final samples = [
        SampleChapterPage(
          uri: Uri.parse('https://multi.invalid/c/1'),
          title: 'Chương 1: Khởi đầu',
          html: '''
          <html><body>
            <div id="content">
              <div class="site-promo">Đọc bản đầy đủ nhanh nhất tại trang web mẫu này</div>
              <p>${'Nội dung chương một rất dài về hành trình tu luyện ban đầu. ' * 4}</p>
            </div>
          </body></html>
          ''',
        ),
        SampleChapterPage(
          uri: Uri.parse('https://multi.invalid/c/2'),
          title: 'Chương 2: Nhập môn',
          html: '''
          <html><body>
            <div id="content">
              <div class="site-promo">Đọc bản đầy đủ nhanh nhất tại trang web mẫu này</div>
              <p>${'Nội dung chương hai kể về việc bái nhập tông môn cổ xưa. ' * 4}</p>
            </div>
          </body></html>
          ''',
        ),
        SampleChapterPage(
          uri: Uri.parse('https://multi.invalid/c/3'),
          title: 'Chương 3: Đột phá',
          html: '''
          <html><body>
            <div id="content">
              <div class="site-promo">Đọc bản đầy đủ nhanh nhất tại trang web mẫu này</div>
              <p>${'Nội dung chương ba miêu tả quá trình đột phá cảnh giới mới. ' * 4}</p>
            </div>
          </body></html>
          ''',
        ),
      ];

      final res = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://multi.invalid/book/1'),
        detailHtml: detailHtml,
        sampleChapters: samples,
      );

      expect(res.isSuccess, isTrue);
      expect(res.draftSelectors!.removeSelectors, contains('.site-promo'));
      expect(res.preview!.chapterPreviews.length, 3);
      expect(res.preview!.validChapterCount, 3);
      for (final cp in res.preview!.chapterPreviews) {
        expect(cp.isValid, isTrue);
        expect(cp.sampleText, isNot(contains('trang web mẫu này')));
      }

      // Kiểm chứng buildAndPreviewFromSelectors cập nhật lại cả 3 chương mẫu khi chỉnh selector.
      final edited = AiAutoParser.buildAndPreviewFromSelectors(
        detailUri: Uri.parse('https://multi.invalid/book/1'),
        detailHtml: detailHtml,
        sampleChapters: samples,
        selectors: res.draftSelectors!,
      );
      expect(edited.isSuccess, isTrue);
      expect(edited.preview!.chapterPreviews.length, 3);
      expect(edited.preview!.validChapterCount, 3);
    });

    test('auto-detects paginated TOC and chapter next_page_selector without mistaking next-chapter',
        () async {
      final paginatedDetailHtml = '''
      <html><body>
        <div class="book-info">
          <h1>Phân Trang Tiên Lộ</h1>
          <a itemprop="author">Tác Giả Mẫu</a>
          <div id="intro">${'Văn án đủ dài để vượt qua kiểm tra trang rỗng SPA. ' * 6}</div>
        </div>
        <div id="list">
          <dd><a href="/book/9/101.html">第一章 启程</a></dd>
          <dd><a href="/book/9/102.html">第二章 修行</a></dd>
        </div>
        <div class="pagination">
          <a class="prev" href="#">上一页</a>
          <a class="next" href="/book/9/index_2.html">下一页</a>
        </div>
      </body></html>
      ''';

      final subPagedChapterHtml = '''
      <html><body>
        <div id="content">
          <p>${'Nội dung phần một của chương có phân trang con kiểu Biquge rất dài để kiểm chứng. ' * 4}</p>
        </div>
        <div class="bottem">
          <a id="pb_prev" href="/book/9/100.html">上一章</a>
          <a id="pb_next" href="/book/9/101_2.html">下一页</a>
        </div>
      </body></html>
      ''';

      final normalNextChapterHtml = '''
      <html><body>
        <div id="content">
          <p>${'Nội dung chương chỉ có nút sang chương kế tiếp chứ không chia nhiều trang con. ' * 4}</p>
        </div>
        <div class="bottem">
          <a id="pb_next" href="/book/9/102.html">下一章</a>
        </div>
      </body></html>
      ''';

      final paginatedRes = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://paged.invalid/book/9/'),
        detailHtml: paginatedDetailHtml,
        chapterUri: Uri.parse('https://paged.invalid/book/9/101.html'),
        chapterHtml: subPagedChapterHtml,
      );
      expect(paginatedRes.isSuccess, isTrue);
      expect(paginatedRes.draftSelectors!.tocNextPageSelector, '.pagination a.next');
      expect(paginatedRes.draftSelectors!.chapterNextPageSelector, 'a#pb_next');
      final rule = SourceRule.fromJsonString(paginatedRes.ruleJson!);
      expect(rule.toc.nextPageSelector, '.pagination a.next');
      expect(rule.chapter.nextPageSelector, 'a#pb_next');

      // Không được nhận nhầm nút "下一章" (chương kế tiếp) thành chapter.next_page_selector!
      final singlePageRes = await AiAutoParser.analyzePages(
        detailUri: Uri.parse('https://paged.invalid/book/9/'),
        detailHtml: paginatedDetailHtml,
        chapterUri: Uri.parse('https://paged.invalid/book/9/101.html'),
        chapterHtml: normalNextChapterHtml,
      );
      expect(singlePageRes.isSuccess, isTrue);
      expect(singlePageRes.draftSelectors!.chapterNextPageSelector, isEmpty);
      final singleRule = SourceRule.fromJsonString(singlePageRes.ruleJson!);
      expect(singleRule.chapter.nextPageSelector, isEmpty);
    });

    test('detectExploreSectionFromHtml extracts explore/ranking rules with 0 AI (#2)', () {
      const listHtml = '''
      <html><body>
        <div class="list-truyen">
          <div class="row">
            <img data-src="/img/1.jpg" />
            <h3 class="truyen-title"><a href="/book/1/">Phàm Nhân Tu Tiên</a></h3>
            <span class="author">Vong Ngữ</span>
          </div>
          <div class="row">
            <img data-src="/img/2.jpg" />
            <h3 class="truyen-title"><a href="/book/2/">Đấu Phá Thương Khung</a></h3>
            <span class="author">Thiên Tàm Thổ Đậu</span>
          </div>
          <div class="row">
            <img data-src="/img/3.jpg" />
            <h3 class="truyen-title"><a href="/book/3/">Thế Giới Hoàn Mỹ</a></h3>
            <span class="author">Thần Đông</span>
          </div>
        </div>
      </body></html>
      ''';

      final detected = AiAutoParser.detectExploreSectionFromHtml(
        listUri: Uri.parse('https://list-fixture.invalid/danh-sach/truyen-hot/'),
        listHtml: listHtml,
        sourceId: 'src_list',
      );
      expect(detected, isNotNull);
      expect(detected!.rule.itemSelector, '.list-truyen .row');
      expect(detected.rule.titleSelector, 'h3 a');
      expect(detected.rule.authorSelector, '.author');
      expect(detected.rule.coverSelector, isNotEmpty);
      expect(detected.sampleItems.length, 3);
      expect(detected.sampleItems.first.title, 'Phàm Nhân Tu Tiên');
      expect(detected.sampleItems.first.author, 'Vong Ngữ');
      expect(
        detected.sampleItems.first.coverUrl,
        'https://list-fixture.invalid/img/1.jpg',
      );
    });
  });
}
