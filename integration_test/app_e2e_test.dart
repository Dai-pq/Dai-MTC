import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

const _kE2eSourceJson = '''
{
  "repo_name": "E2E RFC Example",
  "sources": [
    {
      "id": "src_e2e_vn",
      "name": "Example VN E2E",
      "base_url": "https://vn-e2e.invalid",
      "lang": "vi",
      "charset": "utf-8",
      "rule": {
        "schema_version": 1,
        "explore": {
          "featured": {
            "url": "/hot/",
            "item_selector": ".item",
            "title_selector": "a.title",
            "url_selector": "a.title",
            "author_selector": ".author"
          },
          "latest": {
            "url": "/latest/",
            "item_selector": ".item",
            "title_selector": "a.title",
            "url_selector": "a.title",
            "author_selector": ".author"
          }
        },
        "detail": {
          "title_selector": "h1.title",
          "author_selector": ".author",
          "intro_selector": ".intro"
        },
        "toc": {
          "item_selector": "ul.toc li a"
        },
        "chapter": {
          "content_selector": "#content"
        }
      }
    }
  ]
}
''';

const _kExploreHtml = '''
<html><body>
  <div class="item">
    <a class="title" href="/book/1">Hành Trình E2E Mẫu</a>
    <span class="author">Tác Giả E2E</span>
  </div>
</body></html>
''';

const _kDetailHtml = '''
<html><body>
  <h1 class="title">Hành Trình E2E Mẫu</h1>
  <div class="author">Tác Giả E2E</div>
  <div class="intro">Mô tả ngắn phục vụ kiểm thử tự động E2E.</div>
  <ul class="toc">
    <li><a href="/book/1/ch-1">Chương 1: Khởi hành</a></li>
    <li><a href="/book/1/ch-2">Chương 2: Luyện khí</a></li>
  </ul>
</body></html>
''';

const _kChapterHtml = '''
<html><body>
  <div id="content">
    <p>Gió sớm thổi qua sân đá, câu chuyện kiểm thử bắt đầu.</p>
    <p>Đoạn văn thứ hai kiểm chứng hiển thị sạch trên trình đọc.</p>
  </div>
</body></html>
''';

class _E2eHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    final html = path.contains('/ch-')
        ? _kChapterHtml
        : (path.contains('/book/') ? _kDetailHtml : _kExploreHtml);
    return ResponseBody.fromBytes(
      utf8.encode(html),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'E2E: Explore sync -> Detail TOC -> Reader Ch.1 -> back keeps Ch.1 -> reopen from Explore preserves state',
      (tester) async {
    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);

    final manager = SourceRepoManager(db: appDb.db);
    await manager.importFromJsonString(_kE2eSourceJson);

    final dio = Dio()..httpClientAdapter = _E2eHttpAdapter();
    final sourceService = SourceService(
      httpClient: SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      ),
    );

    final router = createAppRouter(initialLocation: '/explore');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          sourceServiceProvider.overrideWithValue(sourceService),
        ],
        child: MaterialApp.router(
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );

    // 1. Khám Phá tự động tải metadata khi cache rỗng (0 token AI, Chặng B3)
    await _pumpUntilFound(tester, find.text('Hành Trình E2E Mẫu'));
    if (find.text('Hành Trình E2E Mẫu').evaluate().isEmpty &&
        find.text('Đồng bộ ngay').evaluate().isNotEmpty) {
      await tester.tap(find.text('Đồng bộ ngay'));
      await _pumpUntilFound(tester, find.text('Hành Trình E2E Mẫu'));
    }

    // 2. Mở Chi tiết truyện -> tự tải 2 chương
    await tester.tap(find.text('Hành Trình E2E Mẫu').first);
    await _pumpUntilFound(tester, find.text('2 chương • Đang ra'));
    expect(find.text('Ghi Chú'), findsNothing);

    // 3. Mở Chương 1 trong Trình Đọc
    await tester.tap(find.text('Đọc ngay'));
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.textContaining('Gió sớm thổi qua sân đá'));
    expect(find.textContaining('Gió sớm thổi qua sân đá'), findsOneWidget);

    // 4. Quay về Chi tiết truyện -> nút đổi thành Đọc tiếp (Ch. 1) (BUG-FT-7)
    await tester.tap(find.byIcon(Icons.arrow_back).last);
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.text('Đọc tiếp (Ch. 1)'));
    expect(find.text('Đọc tiếp (Ch. 1)'), findsOneWidget);

    // 5. Quay về Khám Phá rồi mở lại đúng truyện đó -> KHÔNG bị reset tiến độ/tổng chương (BUG-FT-8)
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.text('Hành Trình E2E Mẫu'));
    await tester.tap(find.text('Hành Trình E2E Mẫu').first);
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.text('Đọc tiếp (Ch. 1)'));
    expect(find.text('Đọc tiếp (Ch. 1)'), findsOneWidget);
    expect(find.text('2 chương • Đang ra'), findsOneWidget);
  });
}
