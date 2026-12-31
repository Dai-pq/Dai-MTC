import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/workers/download_queue_worker.dart';
import 'package:open_novel_ai/workers/queue_executor.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _QueueHttpAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    const html = '''
      <html><body>
        <div id="content">
          <p>第一段原文内容。</p>
          <p>第二段原文内容。</p>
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

class _FakeEngine implements TranslationEngine {
  final List<TranslationRequest> requests = [];

  @override
  String get engineId => 'mock-ai';

  @override
  bool get requiresApiKey => true;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    requests.add(request);
    return TranslationResult(
      translatedTitle: 'Dịch: ${request.rawTitle}',
      paragraphs: const ['Đoạn 1 đã dịch.', 'Đoạn 2 đã dịch.'],
      summary: 'Tóm tắt cho ${request.rawTitle}',
      newTerms: const [TranslationTerm(src: '原文', vi: 'Nguyên văn', type: 'term')],
      tokensIn: 120,
      tokensOut: 80,
      model: 'mock-model',
    );
  }

  @override
  Stream<String> translateStream(TranslationRequest request) =>
      const Stream.empty();
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('RealQueueExecutor fetches raw chapter, translates via mock engine, and records token budget', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    final bookRepo = BookRepository(db.db);
    final sourceManager = SourceRepoManager(db: db.db);
    await sourceManager.importFromJsonString('''
    {
      "id": "src_cn_q",
      "name": "CN Queue Source",
      "base_url": "https://cn-q.invalid",
      "lang": "zh",
      "charset": "utf-8",
      "rule": {
        "schema_version": 1,
        "detail": { "title_selector": "h1" },
        "toc": { "item_selector": "a" },
        "chapter": { "content_selector": "#content" }
      }
    }
    ''');

    await bookRepo.upsertBook(
      const BookRecord(
        id: 'bk_q',
        sourceId: 'src_cn_q',
        url: 'https://cn-q.invalid/book/1',
        bookIdentityKey: 'bk_q',
        title: 'Truyện Hàng Đợi',
      ),
    );
    await bookRepo.upsertChapters('bk_q', const [
      ChapterRecord(
        id: 'ch_q_1',
        bookId: 'bk_q',
        idx: 1,
        title: '第一章',
        url: 'https://cn-q.invalid/book/1/ch1.html',
      ),
    ]);

    final keyStore = SecureAiKeyStore(InMemorySecretStore());
    await keyStore.saveConfig(
      providerKind: AiProviderKind.gemini,
      apiKey: 'mock-key-never-logged',
      model: 'gemini-2.5-flash',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    );

    final dio = Dio()..httpClientAdapter = _QueueHttpAdapter();
    final sourceService = SourceService(
      httpClient: SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      ),
    );

    final executor = RealQueueExecutor(
      bookRepo: bookRepo,
      sourceRepoManager: sourceManager,
      sourceService: sourceService,
      aiKeyStore: keyStore,
      engineFactory: (_) => _FakeEngine(),
    );
    final coordinator = QueueSessionCoordinator(
      bookRepo: bookRepo,
      executor: executor,
    );

    final sessionId = await coordinator.enqueueBookChapters(
      bookId: 'bk_q',
      action: 'translate',
      limit: 5,
    );
    final summary = await coordinator.runSession(sessionId);

    expect(summary.stopReason, QueueStopReason.completed);
    expect(summary.completedInRun, 1);
    expect(summary.totalUsedTokens, 200);

    final content = await bookRepo.getChapterContent('ch_q_1');
    expect(content?.rawText, contains('第一段原文内容'));
    expect(content?.hasTranslation, isTrue);
    expect(content?.translatedParagraphs?.first, 'Đoạn 1 đã dịch.');
  });

  test('RealQueueExecutor passes previousSummary and genreHint across consecutive chapters', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    final bookRepo = BookRepository(db.db);
    final sourceManager = SourceRepoManager(db: db.db);
    await sourceManager.importFromJsonString('''
    {
      "id": "src_cn_ctx",
      "name": "CN Context Source",
      "base_url": "https://cn-ctx.invalid",
      "lang": "zh",
      "charset": "utf-8",
      "rule": {
        "schema_version": 1,
        "detail": { "title_selector": "h1" },
        "toc": { "item_selector": "a" },
        "chapter": { "content_selector": "#content" }
      }
    }
    ''');

    await bookRepo.upsertBook(
      const BookRecord(
        id: 'bk_ctx',
        sourceId: 'src_cn_ctx',
        url: 'https://cn-ctx.invalid/book/1',
        bookIdentityKey: 'bk_ctx',
        title: 'Truyện Tiên Hiệp',
        genre: 'Tiên Hiệp',
      ),
    );
    await bookRepo.upsertChapters('bk_ctx', const [
      ChapterRecord(
        id: 'ch_ctx_1',
        bookId: 'bk_ctx',
        idx: 1,
        title: '第一章',
        url: 'https://cn-ctx.invalid/book/1/1.html',
      ),
      ChapterRecord(
        id: 'ch_ctx_2',
        bookId: 'bk_ctx',
        idx: 2,
        title: '第二章',
        url: 'https://cn-ctx.invalid/book/1/2.html',
      ),
    ]);

    final keyStore = SecureAiKeyStore(InMemorySecretStore());
    await keyStore.saveConfig(
      providerKind: AiProviderKind.gemini,
      apiKey: 'mock-key',
      model: 'gemini-2.5-flash',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    );

    final dio = Dio()..httpClientAdapter = _QueueHttpAdapter();
    final sourceService = SourceService(
      httpClient: SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      ),
    );
    final engine = _FakeEngine();
    final executor = RealQueueExecutor(
      bookRepo: bookRepo,
      sourceRepoManager: sourceManager,
      sourceService: sourceService,
      aiKeyStore: keyStore,
      engineFactory: (_) => engine,
    );
    final coordinator = QueueSessionCoordinator(
      bookRepo: bookRepo,
      executor: executor,
    );

    final sessionId = await coordinator.enqueueBookChapters(
      bookId: 'bk_ctx',
      action: 'translate',
      limit: 2,
    );
    final summary = await coordinator.runSession(sessionId);

    expect(summary.completedInRun, 2);
    expect(engine.requests.length, 2);
    expect(engine.requests[0].genreHint, 'Tiên Hiệp');
    expect(engine.requests[0].previousSummary, isNull);
    expect(engine.requests[1].genreHint, 'Tiên Hiệp');
    expect(engine.requests[1].previousSummary, 'Tóm tắt cho 第一章');
  });
}
