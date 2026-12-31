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
import 'package:open_novel_ai/ui/book_detail/book_detail_screen.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/search/search_screen.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

class _SearchAndDetailAdapter implements HttpClientAdapter {
  _SearchAndDetailAdapter(this.detailHtml);

  final String detailHtml;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.contains('tim-kiem')) {
      return ResponseBody.fromBytes(
        utf8.encode('''
          <html><body>
            <div class="list-truyen">
              <div class="row">
                <h3 class="truyen-title">
                  <a href="/truyen-mau/">Hành Trình Luyện Khí Mẫu</a>
                </h3>
                <span class="author">Tác Giả Mẫu</span>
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
    return ResponseBody.fromBytes(
      utf8.encode(detailHtml),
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
  for (final scenario in ['new target', 'existing target', 'database error']) {
    testWidgets(
        'Library Tìm nguồn binds safely and preserves progress: $scenario',
        (tester) async {
      final hasConflict = scenario == 'existing target';
      final failBinding = scenario == 'database error';
      final detailHtml = File('test/fixtures/vn_truyenfull_style/detail_and_toc.html')
          .readAsStringSync();

      late AppDatabase appDb;
      late BookRepository repo;
      await tester.runAsync(() async {
        appDb = await AppDatabase.openInMemory();
        repo = BookRepository(appDb.db);
        final repoManager = SourceRepoManager(db: appDb.db);
        await repoManager.importFromJsonString('''
        {
          "repo_name": "Fixture Search Repo",
          "sources": [
            {
              "id": "src_vn_search",
              "name": "VN Search Fixture",
              "base_url": "https://vn-fixture.invalid",
              "lang": "vi",
              "charset": "utf-8",
              "rule": {
                "schema_version": 1,
                "search": {
                  "url_template": "/tim-kiem/?tukhoa={query}",
                  "item_selector": ".list-truyen .row",
                  "title_selector": "h3.truyen-title a",
                  "author_selector": ".author"
                },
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

        await repo.upsertBook(
          const BookRecord(
            id: 'bk_pending_nf',
            bookIdentityKey: 'hành trình luyện khí mẫu',
            matchStatus: 'pending_match',
            title: 'Hành Trình Luyện Khí Mẫu',
            inHistory: true,
            lastReadChapterIdx: 120,
          ),
        );
        if (hasConflict) {
          await repo.upsertBook(
            const BookRecord(
              id: 'bk_existing',
              sourceId: 'src_vn_search',
              url: 'https://vn-fixture.invalid/truyen-mau/',
              bookIdentityKey: 'target',
              title: 'Hành Trình Luyện Khí Mẫu',
            ),
          );
        }
        if (failBinding) {
          await appDb.db.execute('''
            CREATE TRIGGER reject_binding BEFORE UPDATE ON books
            BEGIN
              SELECT RAISE(ABORT, 'Simulated database failure');
            END;
          ''');
        }
      });
      addTearDown(() async => tester.runAsync(() => appDb.close()));

      final dio = Dio()..httpClientAdapter = _SearchAndDetailAdapter(detailHtml);
      final sourceService = SourceService(
        httpClient: SourceHttpClient(
          dio: dio,
          minIntervalPerDomain: Duration.zero,
        ),
      );

      final router = createAppRouter(initialLocation: '/library');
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

      await _waitFor(tester, find.text('Tìm nguồn'));
      await tester.tap(find.text('Tìm nguồn'));

      // SearchScreen mở ở chế độ ghép nguồn và tự tìm kiếm ra kết quả
      await _waitFor(tester, find.text('Ghép'));
      expect(find.text('Ghép / Đổi nguồn truyện'), findsOneWidget);
      expect(find.text('VN Search Fixture • Tác Giả Mẫu • Đang ra'), findsOneWidget);

      // Chạm vào kết quả để ghép nguồn
      await tester.tap(find.text('Ghép'));
      if (failBinding) {
        final errorBanner = find.descendant(
          of: find.byType(SearchScreen),
          matching: find.text('Không thể lưu truyện. Vui lòng thử lại.'),
        );
        await _waitFor(tester, errorBanner);
        expect(errorBanner, findsOneWidget);
        expect(find.text('Ghép / Đổi nguồn truyện'), findsOneWidget);
        expect(find.byType(BookDetailScreen), findsNothing);
        final pending = await tester.runAsync(() => repo.getBook('bk_pending_nf'));
        expect(pending?.isPendingMatch, isTrue);
        expect(pending?.lastReadChapterIdx, 120);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        router.dispose();
        return;
      }
      await _waitFor(tester, find.text('Đọc tiếp (Ch. 120)'));
      expect(find.text('Đọc tiếp (Ch. 120)'), findsOneWidget);
      // Wait for BookDetailScreen's auto-TOC sync transaction to commit before
      // entering tester.runAsync for SQLite verification.
      await _waitFor(tester, find.text('3 chương • Đang ra'));
      expect(find.text('3 chương • Đang ra'), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }

      final resolvedBookId = hasConflict ? 'bk_existing' : 'bk_pending_nf';
      expect(
        tester.widget<BookDetailScreen>(find.byType(BookDetailScreen)).bookId,
        resolvedBookId,
      );
      final updated = await tester.runAsync(() => repo.getBook(resolvedBookId));
      expect(updated?.matchStatus, 'matched');
      expect(updated?.sourceId, 'src_vn_search');
      expect(updated?.url, 'https://vn-fixture.invalid/truyen-mau/');
      expect(updated?.lastReadChapterIdx, 120);
      if (hasConflict) {
        expect(
          await tester.runAsync(() => repo.getBook('bk_pending_nf')),
          isNull,
        );
      }
      expect(tester.takeException(), isNull);

      // Xóa widget tree & cho hết timer SnackBar để không còn pending timer.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      router.dispose();
    });
  }
}
