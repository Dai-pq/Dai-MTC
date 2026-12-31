import 'dart:async';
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
import 'package:open_novel_ai/core/translator/chapter_translation_coordinator.dart';
import 'package:open_novel_ai/core/translator/translation_pipeline.dart';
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
  _FakeEngine({this.started, this.release});

  final Completer<void>? started;
  final Completer<void>? release;
  final List<TranslationRequest> requests = [];

  @override
  String get engineId => 'mock-ai';

  @override
  bool get requiresApiKey => true;

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    requests.add(request);
    started?.complete();
    if (release != null) await release!.future;
    return TranslationResult(
      translatedTitle: 'Chương đã dịch',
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

class _ObservedTranslationCoordinator extends ChapterTranslationCoordinator {
  final joined = Completer<void>();

  @override
  Future<({TranslationResult result, bool joinedExisting})> runExclusiveTracked(
    String chapterId,
    Future<TranslationResult> Function() task,
  ) {
    final wasInFlight = isInFlight(chapterId);
    final future = super.runExclusiveTracked(chapterId, task);
    if (wasInFlight && !joined.isCompleted) joined.complete();
    return future;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  for (final readerStarts in [true, false]) {
    test('shares translation when ${readerStarts ? 'Reader' : 'queue'} starts',
        () async {
      final database = await AppDatabase.openInMemory();
      addTearDown(database.close);
      final repo = BookRepository(database.db);
      final sourceManager = SourceRepoManager(db: database.db);
      await sourceManager.importFromJsonString('''
      {
        "id": "shared-source",
        "name": "Shared Fixture",
        "base_url": "https://shared-fixture.invalid",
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
      await repo.upsertBook(
        const BookRecord(
          id: 'shared-book',
          bookIdentityKey: 'shared-book',
          sourceId: 'shared-source',
          title: 'Sách mẫu',
        ),
      );
      await repo.upsertChapters('shared-book', const [
        ChapterRecord(
          id: 'shared-chapter',
          bookId: 'shared-book',
          idx: 1,
          title: '第一章',
          url: 'https://shared-fixture.invalid/chapter/1',
        ),
      ]);
      const rawText = '第一段原文内容。\n第二段原文内容。';
      await repo.saveChapterRaw(
        chapterId: 'shared-chapter',
        rawText: rawText,
        rawHash: 'fixture-hash',
      );
      final keyStore = SecureAiKeyStore(InMemorySecretStore());
      await keyStore.saveConfig(
        providerKind: AiProviderKind.gemini,
        apiKey: 'fake-key',
        model: 'fake-model',
        baseUrl: 'https://ai-fixture.invalid/v1',
      );
      final coordinator = _ObservedTranslationCoordinator();
      final started = Completer<void>();
      final release = Completer<void>();
      final engine = _FakeEngine(started: started, release: release);
      final executor = RealQueueExecutor(
        bookRepo: repo,
        sourceRepoManager: sourceManager,
        sourceService: SourceService(
          httpClient: SourceHttpClient(
            dio: Dio()..httpClientAdapter = _QueueHttpAdapter(),
            minIntervalPerDomain: Duration.zero,
          ),
        ),
        aiKeyStore: keyStore,
        engineFactory: (_) => engine,
        translationCoordinator: coordinator,
      );
      const item = QueueItem(
        id: 'shared-item',
        sessionId: null,
        chapterId: 'shared-chapter',
        action: 'translate',
        status: 'running',
        attempts: 0,
      );
      Future<TranslationResult> readerTask() async {
        final result = await TranslationPipeline(engine: engine).translateChapter(
          const TranslationRequest(
            rawTitle: '第一章',
            paragraphs: ['第一段原文内容。', '第二段原文内容。'],
            sourceLang: 'zh',
          ),
        );
        await repo.saveTranslation(
          bookId: 'shared-book',
          chapterId: 'shared-chapter',
          result: result,
        );
        return result;
      }

      final Future<TranslationResult> reader;
      final Future<QueueStepResult> queue;
      if (readerStarts) {
        reader = coordinator.runExclusive('shared-chapter', readerTask);
        await started.future;
        queue = executor.execute(item);
        await coordinator.joined.future;
      } else {
        queue = executor.execute(item);
        await started.future;
        reader = coordinator.runExclusive('shared-chapter', readerTask);
      }
      expect(engine.requests, hasLength(1));
      expect(coordinator.isInFlight('shared-chapter'), isTrue);
      release.complete();
      final queueResult = await queue;
      final readerResult = await reader;
      expect(queueResult.tokensUsed, readerStarts ? 0 : 200);
      expect(engine.requests, hasLength(1));
      final saved = await repo.getChapterContent('shared-chapter');
      expect(saved?.rawText, rawText);
      expect(saved?.hasTranslation, isTrue);
      expect(saved?.translatedParagraphs, readerResult.paragraphs);
      expect(await database.db.query('translations'), hasLength(1));
      expect(coordinator.isInFlight('shared-chapter'), isFalse);
      expect((await executor.execute(item)).tokensUsed, 0);
      expect(engine.requests, hasLength(1));
    });
  }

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
