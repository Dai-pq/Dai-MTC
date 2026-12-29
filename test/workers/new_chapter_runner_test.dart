import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/workers/new_chapter_checker.dart';
import 'package:open_novel_ai/workers/notification_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

class _FakeNotificationDriver implements AppNotificationDriver {
  bool initialized = false;
  final List<NewChapterUpdate> sent = [];

  @override
  Future<void> initialize() async {
    initialized = true;
  }

  @override
  Future<void> showNewChapterNotification(NewChapterUpdate update) async {
    sent.add(update);
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('NewChapterCheckRunner (GĐ 10.3)', () {
    test('notifies only genuine updates on notify_enabled books and filters author notices', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);

      const ruleJson = '''
      {
        "schema_version": 1,
        "detail": { "title_selector": "h1" },
        "toc": { "item_selector": "#list a" },
        "chapter": { "content_selector": "#content" }
      }
      ''';

      await db.db.insert('sources', {
        'id': 'src_check',
        'name': 'Mock Check Source',
        'base_url': 'https://mock-check.invalid',
        'lang': 'vi',
        'charset': 'utf-8',
        'rule_json': ruleJson,
      });

      final repo = BookRepository(db.db);
      // Book 1: notify enabled, has genuine new chapter
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_notify_ok',
          sourceId: 'src_check',
          url: 'https://mock-check.invalid/book/1',
          bookIdentityKey: 'b1|a1',
          title: 'Kiếm Đạo Độc Tôn',
          totalChapters: 2,
          latestChapterTitle: 'Chương 2: Khởi đầu',
          notifyEnabled: true,
        ),
      );
      // Book 2: notify enabled, latest is author notice (must NOT notify)
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_notice',
          sourceId: 'src_check',
          url: 'https://mock-check.invalid/book/2',
          bookIdentityKey: 'b2|a2',
          title: 'Truyện Xin Nghỉ',
          totalChapters: 2,
          latestChapterTitle: 'Chương 2: Chiến đấu',
          notifyEnabled: true,
        ),
      );
      // Book 3: notify disabled (must NOT even be checked)
      await repo.upsertBook(
        const BookRecord(
          id: 'bk_muted',
          sourceId: 'src_check',
          url: 'https://mock-check.invalid/book/3',
          bookIdentityKey: 'b3|a3',
          title: 'Truyện Tắt Chuông',
          totalChapters: 1,
          latestChapterTitle: 'Chương 1',
          notifyEnabled: false,
        ),
      );

      final dio = Dio();
      dio.httpClientAdapter = _MockAdapter((options) async {
        final path = options.uri.path;
        if (path == '/book/1') {
          const html = '''
          <html><body><h1>Kiếm Đạo Độc Tôn</h1>
          <div id="list">
            <a href="/c1">Chương 1</a>
            <a href="/c2">Chương 2: Khởi đầu</a>
            <a href="/c3">Chương 3: Đột phá</a>
          </div></body></html>
          ''';
          return ResponseBody.fromBytes(
            utf8.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        if (path == '/book/2') {
          const html = '''
          <html><body><h1>Truyện Xin Nghỉ</h1>
          <div id="list">
            <a href="/c1">Chương 1</a>
            <a href="/c2">Thông báo tác giả xin nghỉ hôm nay</a>
          </div></body></html>
          ''';
          return ResponseBody.fromBytes(
            utf8.encode(html),
            200,
            headers: {
              Headers.contentTypeHeader: ['text/html; charset=utf-8'],
            },
          );
        }
        return ResponseBody.fromBytes(const [], 404);
      });

      final driver = _FakeNotificationDriver();
      final runner = NewChapterCheckRunner(
        bookRepo: repo,
        sourceRepoManager: SourceRepoManager(db: db.db),
        sourceService: SourceService(
          httpClient: SourceHttpClient(
            dio: dio,
            minIntervalPerDomain: Duration.zero,
          ),
        ),
        notificationDriver: driver,
      );

      final report = await runner.runOnce();
      expect(report.checkedCount, 2); // bk_muted skipped
      expect(report.errorsByBookId, isEmpty);
      expect(report.updates.length, 1);
      expect(report.updates.first.bookId, 'bk_notify_ok');
      expect(report.updates.first.newLatestTitle, 'Chương 3: Đột phá');

      expect(driver.initialized, isTrue);
      expect(driver.sent.length, 1);
      expect(driver.sent.first.bookTitle, 'Kiếm Đạo Độc Tôn');
    });
  });
}
