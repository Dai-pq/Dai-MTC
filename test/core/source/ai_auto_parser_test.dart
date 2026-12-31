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
  });
}
