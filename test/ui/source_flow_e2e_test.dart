import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

class _FixtureHttpAdapter implements HttpClientAdapter {
  _FixtureHttpAdapter(this.detailHtml, this.chapterHtml);

  final String detailHtml;
  final String chapterHtml;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final html = options.uri.path.contains('chuong-') ? chapterHtml : detailHtml;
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

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  testWidgets(
      'BookDetail auto-fetches TOC and Reader auto-fetches chapter content from source',
      (tester) async {
    final detailHtml = File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
        .readAsStringSync();
    final chapterHtml = File('test/fixtures/vn_truyenfull_style/chapter1.html')
        .readAsStringSync();

    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
      final repoManager = SourceRepoManager(db: appDb.db);
      await repoManager.importFromJsonString('''
      {
        "repo_name": "Fixture Repo",
        "sources": [
          {
            "id": "src_vn_fixture",
            "name": "VN Fixture",
            "base_url": "https://vn-fixture.invalid",
            "lang": "vi",
            "charset": "utf-8",
            "rule": {
              "schema_version": 1,
              "detail": {
                "title_selector": "h3.title",
                "author_selector": "a[itemprop=\\"author\\"]",
                "status_selector": ".info span.text-primary",
                "intro_selector": ".desc-text"
              },
              "toc": { "item_selector": "ul.list-chapter li a" },
              "chapter": { "content_selector": "#chapter-c" }
            }
          }
        ]
      }
      ''');

      final repo = BookRepository(appDb.db);
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_live_1',
          sourceId: 'src_vn_fixture',
          url: 'https://vn-fixture.invalid/truyen-mau/',
          bookIdentityKey: 'hành trình luyện khí mẫu|tác giả mẫu',
          title: 'Hành Trình Luyện Khí Mẫu',
        ),
      );
    });
    addTearDown(() async => tester.runAsync(() => appDb.close()));

    final dio = Dio()
      ..httpClientAdapter = _FixtureHttpAdapter(detailHtml, chapterHtml);
    final sourceService = SourceService(
      httpClient: SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      ),
    );

    final router = createAppRouter(initialLocation: '/book/bk_live_1');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          sourceServiceProvider.overrideWithValue(sourceService),
        ],
        child: MaterialApp.router(
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );

    // BookDetail tự tải 3 chương từ fixture
    await _waitFor(tester, find.text('3 chương • Đang ra'));
    expect(find.text('3 chương • Đang ra'), findsOneWidget);

    // Bấm Đọc ngay → Reader tự tải chapter1.html và lưu chapter_raw
    await tester.tap(find.text('Đọc ngay'));
    await _waitFor(tester, find.textContaining('Gió đêm thổi nhẹ'));
    expect(find.textContaining('Gió đêm thổi nhẹ'), findsOneWidget);
    expect(find.textContaining('Quảng cáo rác'), findsNothing);
    // Nguồn tiếng Việt → ẩn nút Dịch AI
    expect(find.byTooltip('Dịch AI chương này'), findsNothing);
  });
}
