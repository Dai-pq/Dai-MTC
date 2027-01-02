import 'dart:async';

import 'package:dio/dio.dart';

import '../core/ai/openai_compatible_engine.dart';
import '../core/ai/secret_redactor.dart';
import '../core/ai/translation_engine.dart';
import '../core/ai/translation_engine_factory.dart';
import '../core/parser/source_http_client.dart';
import '../core/parser/source_repo_manager.dart';
import '../core/source/source_service.dart';
import '../core/storage/book_repository.dart';
import '../core/storage/secure_ai_key_store.dart';
import '../core/translator/chapter_translation_coordinator.dart';
import '../core/translator/translation_pipeline.dart';
import 'download_queue_worker.dart';
import 'platform_wakelock_guard.dart';

typedef QueueEngineFactory = TranslationEngine Function(SavedAiConfig config);

/// Executor thật cho [DownloadQueueWorker]:
/// - Tải nội dung chương từ [SourceService] nếu chưa có `chapter_raw`.
/// - Nếu `action == 'translate'` và nguồn không phải tiếng Việt, dịch bằng [TranslationPipeline]
///   và lưu kết quả + `glossary_terms` (không làm hỏng `chapter_raw`).
/// - Map HTTP 429 → [QueueRateLimitException] và lỗi mạng → [QueueTransientException].
/// - Dừng phiên qua [QueueFatalException] khi API Key hoặc model không hợp lệ.
class RealQueueExecutor {
  RealQueueExecutor({
    required this.bookRepo,
    required this.sourceRepoManager,
    required this.sourceService,
    required this.aiKeyStore,
    Dio? aiDio,
    QueueEngineFactory? engineFactory,
    ChapterTranslationCoordinator? translationCoordinator,
  })  : _aiDio = aiDio,
        _engineFactory = engineFactory,
        translationCoordinator =
            translationCoordinator ?? ChapterTranslationCoordinator();

  final BookRepository bookRepo;
  final SourceRepoManager sourceRepoManager;
  final SourceService sourceService;
  final SecureAiKeyStore aiKeyStore;
  final Dio? _aiDio;
  final QueueEngineFactory? _engineFactory;
  final ChapterTranslationCoordinator translationCoordinator;

  Future<QueueStepResult> execute(QueueItem item) async {
    var content = await bookRepo.getChapterContent(item.chapterId);
    if (content == null) {
      throw StateError('Không tìm thấy chương ${item.chapterId}.');
    }

    final book = await bookRepo.getBook(content.chapter.bookId);
    if (book == null || book.sourceId == null) {
      throw StateError('Truyện chưa gắn nguồn để tải chương.');
    }

    final source = await sourceRepoManager.getSourceById(book.sourceId!);
    if (source == null) {
      throw StateError('Không tìm thấy cấu hình nguồn ${book.sourceId}.');
    }

    // 1. Tải raw text nếu chưa có.
    if (content.rawText.trim().isEmpty) {
      try {
        await sourceService.fetchAndSaveChapter(
          bookRepo: bookRepo,
          source: source,
          chapter: content.chapter,
        );
        content = await bookRepo.getChapterContent(item.chapterId);
      } on SourceServiceException catch (e) {
        if (e.statusCode == 429) {
          throw QueueRateLimitException(e.message);
        }
        if (e.statusCode != null && e.statusCode! >= 500) {
          throw QueueTransientException(e.message);
        }
        rethrow;
      } on SourceFetchException catch (e) {
        throw QueueTransientException(e.message);
      }
    }

    if (item.action != 'translate' || source.lang.toLowerCase() == 'vi') {
      return const QueueStepResult(tokensUsed: 0);
    }

    if (content == null || content.rawText.trim().isEmpty) {
      throw StateError('Nội dung chương rỗng, không thể dịch.');
    }

    // Nếu đã dịch rồi thì bỏ qua để không tốn token lặp.
    if (content.hasTranslation) {
      return const QueueStepResult(tokensUsed: 0);
    }

    // 2. Dịch AI / VietPhrase offline bằng TranslationPipeline 3 tầng.
    final chapterId = content.chapter.id;
    String? activeApiKey;
    final ({TranslationResult result, bool joinedExisting}) outcome;
    try {
      outcome = await translationCoordinator.runExclusiveTracked(
        chapterId,
        () async {
          final latest = await bookRepo.getChapterContent(chapterId);
          if (latest == null) {
            throw StateError('Không tìm thấy chương $chapterId.');
          }
          if (latest.hasTranslation) {
            return TranslationResult(
              translatedTitle: latest.displayTitle,
              paragraphs: latest.translatedParagraphs!,
              newTerms: const [],
              summary: '',
              model: 'cached',
              tokensIn: 0,
              tokensOut: 0,
            );
          }

          final aiConfig = await aiKeyStore.loadEffectiveConfig();
          activeApiKey = aiConfig.apiKey;
          if (!aiConfig.hasApiKey &&
              TranslationEngineFactory.requiresApiKeyFor(
                aiConfig.providerKind,
              )) {
            throw const QueueFatalException(
              'Chưa thiết lập API Key AI để dịch nền.',
            );
          }

          final glossary = await bookRepo.listGlossaryTerms(book.id);
          final styleLevel = await bookRepo.getTranslationStyleLevel();
          final previousSummary = await bookRepo.getPreviousChapterSummary(
            book.id,
            latest.chapter.idx,
          );
          final engine = _engineFactory != null
              ? _engineFactory(aiConfig)
              : await TranslationEngineFactory.create(aiConfig, dio: _aiDio);
          final pipeline = TranslationPipeline(engine: engine);
          final paragraphs = latest.rawText
              .split(RegExp(r'\r?\n+'))
              .where((p) => p.trim().isNotEmpty)
              .toList();

          final result = await pipeline.translateChapter(
            TranslationRequest(
              rawTitle: latest.chapter.title,
              paragraphs: paragraphs,
              sourceLang: source.lang.toLowerCase(),
              genreHint:
                  book.genre.trim().isNotEmpty ? book.genre.trim() : null,
              previousSummary: previousSummary,
              glossary: glossary,
              styleLevel: styleLevel,
            ),
          );

          await bookRepo.saveTranslation(
            bookId: book.id,
            chapterId: chapterId,
            result: result,
          );
          return result;
        },
      );
    } on PartialTranslationException catch (pe) {
      final cause = pe.cause;
      if (cause is AiEngineException) {
        final mapped = _classifyAiError(
          cause,
          activeApiKey: activeApiKey,
          partialTokensUsed: pe.totalTokens,
        );
        if (mapped != null) throw mapped;
      } else if (cause is TimeoutException) {
        throw QueueTransientException(
          SecretRedactor.redact(cause.toString(), activeKey: activeApiKey),
          partialTokensUsed: pe.totalTokens,
        );
      }
      rethrow;
    } on AiEngineException catch (e) {
      final mapped = _classifyAiError(e, activeApiKey: activeApiKey);
      if (mapped != null) throw mapped;
      throw AiEngineException(
        SecretRedactor.redact(e.message, activeKey: activeApiKey),
        statusCode: e.statusCode,
      );
    }

    return QueueStepResult(
      tokensUsed: outcome.joinedExisting
          ? 0
          : outcome.result.tokensIn + outcome.result.tokensOut,
    );
  }

  Exception? _classifyAiError(
    AiEngineException error, {
    String? activeApiKey,
    int partialTokensUsed = 0,
  }) {
    final safeMsg = SecretRedactor.redact(
      error.message,
      activeKey: activeApiKey,
    );
    final code = error.statusCode;
    // Ưu tiên mã HTTP tường minh trước khi xét từ khóa trong thông báo lỗi.
    if (code == 401 || code == 403 || code == 404) {
      return QueueFatalException(
        safeMsg,
        statusCode: code,
        partialTokensUsed: partialTokensUsed,
      );
    }
    if (code == 429) {
      return QueueRateLimitException(
        safeMsg,
        partialTokensUsed: partialTokensUsed,
      );
    }
    if (code == 408 || (code != null && code >= 500)) {
      return QueueTransientException(
        safeMsg,
        partialTokensUsed: partialTokensUsed,
      );
    }
    if (code == null) {
      final lower = safeMsg.toLowerCase();
      if (lower.contains('invalid api key') || lower.contains('thiếu api key')) {
        return QueueFatalException(
          safeMsg,
          partialTokensUsed: partialTokensUsed,
        );
      }
      if (lower.contains('rate limit') ||
          lower.contains('quota') ||
          lower.contains('resource_exhausted')) {
        return QueueRateLimitException(
          safeMsg,
          partialTokensUsed: partialTokensUsed,
        );
      }
      if (lower.contains('timeout') ||
          lower.contains('connection') ||
          lower.contains('socketexception')) {
        return QueueTransientException(
          safeMsg,
          partialTokensUsed: partialTokensUsed,
        );
      }
    }
    return null;
  }
}

/// Tạo phiên tải/dịch hàng loạt cho một bộ truyện và chạy qua [DownloadQueueWorker].
class QueueSessionCoordinator {
  QueueSessionCoordinator({
    required this.bookRepo,
    required this.executor,
    this.wakelock = const NoopWakelockGuard(),
  });

  final BookRepository bookRepo;
  final RealQueueExecutor executor;
  final WakelockGuard wakelock;

  DownloadQueueWorker? _activeWorker;
  String? _activeSessionId;

  String? get activeSessionId => _activeSessionId;
  bool get isRunning => _activeWorker != null;

  /// Enqueue tối đa [limit] chương chưa tải/dịch của [bookId] vào một session mới.
  Future<String> enqueueBookChapters({
    required String bookId,
    required String action, // 'fetch' | 'translate'
    int limit = 20,
    int maxTokens = 500000,
    bool wifiOnly = true,
    bool chargingOnly = false,
  }) async {
    final chapters = await bookRepo.listChapters(bookId);
    final targets = chapters
        .where((c) => action == 'translate'
            ? c.contentStatus != 'translated'
            : c.contentStatus == 'empty')
        .take(limit)
        .map((c) => c.id)
        .toList();
    if (targets.isEmpty) {
      throw StateError('Tất cả chương của truyện đã ở trạng thái hoàn tất.');
    }

    final worker = DownloadQueueWorker(
      db: bookRepo.db,
      executor: executor.execute,
      wakelock: wakelock,
    );
    final sessionId = 'sess_${DateTime.now().millisecondsSinceEpoch}';
    await worker.createSession(
      id: sessionId,
      maxChapters: limit,
      maxTokens: maxTokens,
      wifiOnly: wifiOnly,
      chargingOnly: chargingOnly,
    );
    await worker.enqueueChapters(
      sessionId: sessionId,
      chapterIds: targets,
      action: action,
    );
    return sessionId;
  }

  /// Chạy một phiên hàng đợi (trả về [QueueRunSummary] khi xong hoặc dừng).
  Future<QueueRunSummary> runSession(
    String sessionId, {
    void Function(QueueRunProgress progress)? onProgress,
  }) async {
    if (_activeWorker != null) {
      throw StateError('Đang có một phiên hàng đợi khác hoạt động.');
    }
    final worker = DownloadQueueWorker(
      db: bookRepo.db,
      executor: executor.execute,
      wakelock: wakelock,
    );
    _activeWorker = worker;
    _activeSessionId = sessionId;
    final platformGuard =
        wakelock is PlatformWakelockGuard ? wakelock as PlatformWakelockGuard : null;
    platformGuard?.setOnSystemTimeout(onSystemTimeout);
    try {
      return await worker.runSession(
        sessionId,
        onProgress: (progress) {
          platformGuard?.updateProgress(progress);
          onProgress?.call(progress);
        },
      );
    } finally {
      platformGuard?.setOnSystemTimeout(null);
      _activeWorker = null;
      _activeSessionId = null;
    }
  }

  void requestPause() {
    _activeWorker?.requestPause();
  }

  /// Hook dừng an toàn khi Android 15 gọi `Service.onTimeout`.
  void onSystemTimeout() {
    _activeWorker?.onSystemTimeout();
  }
}
