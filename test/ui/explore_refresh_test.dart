import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';

class _ExploreHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final html = options.uri.path.contains('latest')
        ? '''
          <html><body>
            <div class="list">
              <div class="item">
                <a href="/book/new-1">Truyện Mới Cập Nhật</a>
                <span class="author">Tác Giả Mới</span>
              </div>
            </div>
          </body></html>
        '''
        : '''
          <html><body>
            <div class="list">
              <div class="item">
                <a href="/book/hot-1">Truyện Đề Cử Hot</a>
                <span class="author">Tác Giả Hot</span>
              </div>
            </div>
          </body></html>
        ''';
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
  testWidgets('Explore auto-loads empty metadata into explore_cache and renders 3-column grid',
      (tester) async {
    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
      final manager = SourceRepoManager(db: appDb.db);
      await manager.importFromJsonString('''
      {
        "repo_name": "Live Explore Fixture",
        "sources": [
          {
            "id": "src_live_exp",
            "name": "Nguồn Live",
            "base_url": "https://explore-fixture.invalid",
            "lang": "vi",
            "charset": "utf-8",
            "rule": {
              "schema_version": 1,
              "explore": {
                "featured": {
                  "url": "/hot",
                  "item_selector": ".list .item",
                  "title_selector": "a",
                  "author_selector": ".author"
                },
                "latest": {
                  "url": "/latest",
                  "item_selector": ".list .item",
                  "title_selector": "a",
                  "author_selector": ".author"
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
    });
    addTearDown(() async => tester.runAsync(() => appDb.close()));

    final dio = Dio()..httpClientAdapter = _ExploreHttpAdapter();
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
          sourceServiceProvider.overrideWithValue(sourceService),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    // Chặng B3 / PERF-04: Tự động tải metadata khi cache rỗng (0 token AI) và hiển thị dạng SliverGrid.
    await _waitFor(tester, find.text('Truyện Đề Cử Hot'));
    expect(find.text('Truyện Đề Cử Hot'), findsOneWidget);
    expect(find.byType(SliverGrid), findsWidgets);
    expect(find.byType(GridView), findsNothing);
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -350));
    await tester.pumpAndSettle();
    await _waitFor(tester, find.text('Truyện Mới Cập Nhật'));
    expect(find.text('Truyện Mới Cập Nhật'), findsOneWidget);

    // Xác minh đã ghi vào explore_cache
    final cached = await tester.runAsync(
      () => SourceRepoManager(db: appDb.db).getExploreSection(
        sourceId: 'src_live_exp',
        section: 'featured',
      ),
    );
    expect(cached?.items.length, 1);
  });
}
