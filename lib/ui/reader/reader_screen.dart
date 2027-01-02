import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/ai/translation_engine_factory.dart';
import '../../core/replacer/text_replacer.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/chapter_translation_coordinator.dart';
import '../../core/translator/translation_pipeline.dart';
import '../../core/translator/translation_prompt_codec.dart';
import '../../core/translator/vietphrase_dictionary_store.dart';
import '../settings/cloudflare_verify_screen.dart';
import '../theme/app_theme.dart';
import 'reader_paginator.dart';

/// Màn hình Trình Đọc (MVP-1 / GĐ 2):
/// - Hỗ trợ `Cuộn dọc` và `Lật trang`.
/// - Áp dụng `TextReplacer` non-destructive khi hiển thị (không sửa `chapter_raw`).
/// - Tap vùng đọc để mở Bottom Sheet 2 tab (`Thông tin` / `Cài đặt`) với 8 màu nền & 7 font mở SIL OFL 1.1.
class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    required this.bookId,
    required this.chapterId,
    super.key,
  });

  final String bookId;
  final String chapterId;

  /// Tính vị trí cuộn dọc cần khôi phục: ưu tiên `scrollOffset` khi khớp gần với
  /// `scrollPercent * maxScrollExtent`, ngược lại (ví dụ chuyển từ chế độ Lật trang
  /// vốn lưu chỉ số trang vào `scroll_offset`, hoặc sau khi xoay màn hình / đổi cỡ cửa sổ)
  /// thì khôi phục theo `scrollPercent * maxScrollExtent`.
  static double resolveScrollRestoreTarget({
    required double scrollOffset,
    required double scrollPercent,
    required double maxScrollExtent,
  }) {
    if (maxScrollExtent <= 0) return 0.0;
    final clampedPercent = scrollPercent.clamp(0.0, 1.0);
    final percentTarget =
        (clampedPercent * maxScrollExtent).clamp(0.0, maxScrollExtent);
    if (scrollOffset <= 0) return percentTarget;
    final clampedOffset = scrollOffset.clamp(0.0, maxScrollExtent);
    if (clampedPercent <= 0) return clampedOffset;
    final relativeGap = (clampedOffset - percentTarget).abs() / maxScrollExtent;
    if (relativeGap > 0.05) return percentTarget;
    return clampedOffset;
  }

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

/// Bộ giới hạn tần suất cập nhật xem trước SSE (mặc định 90 ms) giúp giảm rebuild UI
/// khi nhận hàng trăm token/chương (PERF-02).
class StreamPreviewThrottler {
  StreamPreviewThrottler({
    required this.onEmit,
    this.interval = const Duration(milliseconds: 90),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final void Function(String value) onEmit;
  final Duration interval;
  final DateTime Function() _clock;

  Timer? _timer;
  String? _pending;
  DateTime _lastEmitAt = DateTime.fromMillisecondsSinceEpoch(0);

  void push(String value) {
    final now = _clock();
    final elapsed = now.difference(_lastEmitAt);
    if (elapsed >= interval && _timer == null) {
      _lastEmitAt = now;
      _pending = null;
      onEmit(value);
      return;
    }
    _pending = value;
    final delay = elapsed >= interval ? Duration.zero : interval - elapsed;
    _timer ??= Timer(delay, () {
      _timer = null;
      final latest = _pending;
      _pending = null;
      if (latest != null) {
        _lastEmitAt = _clock();
        onEmit(latest);
      }
    });
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
    _lastEmitAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with SingleTickerProviderStateMixin {
  late final ReaderSettingsNotifier _readerSettingsNotifier;
  final _scrollController = ScrollController();
  PageController? _pageController;
  List<ReaderPageSlice> _cachedPages = const [];
  String _cachedPageKey = '';
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);
  late String _activeChapterId;
  int _loadGeneration = 0;
  String? _translatingChapterId;
  List<ChapterRecord> _chapters = const [];
  String? _cachedChaptersBookId;
  String? _cachedChaptersSourceId;
  String? _cachedChaptersBookUrl;
  int? _cachedChaptersTotalCount;
  int? _cachedChaptersTocVersion;
  ChapterContentRecord? _content;
  BookRepository? _repo;
  String _renderedText = '';
  List<String> _renderedTranslatedParagraphs = const [];
  final ValueNotifier<String?> _streamingPreviewNotifier =
      ValueNotifier<String?>(null);
  late final StreamPreviewThrottler _streamThrottler = StreamPreviewThrottler(
    onEmit: (liveText) {
      if (mounted) _streamingPreviewNotifier.value = liveText;
    },
  );
  String? _translationStatusText;
  List<String> _translationWarnings = const [];
  String _sourceLang = 'zh';
  String? _fetchError;
  bool _showOriginal = false;
  bool _bilingualMode = false;
  bool _loading = true;
  bool _translating = false;
  bool _autoScrolling = false;
  double _autoScrollSpeed = 1.0;
  Ticker? _autoScrollTicker;
  Duration _lastAutoScrollElapsed = Duration.zero;
  final ValueNotifier<double> _progressNotifier = ValueNotifier<double>(0.0);
  DateTime _lastProgressSavedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool? _lastIsPagedMode;
  Size? _lastScrollViewportSize;

  double get _progress => _progressNotifier.value;
  int get _currentPageIndex => _currentPageNotifier.value;

  bool get _translatingActiveChapter =>
      _translating && _translatingChapterId == _activeChapterId;

  @override
  void initState() {
    super.initState();
    _readerSettingsNotifier = ref.read(readerSettingsProvider.notifier);
    _activeChapterId = widget.chapterId;
    _scrollController.addListener(_onScroll);
    unawaited(_loadChapter(_activeChapterId));
  }

  @override
  void dispose() {
    _readerSettingsNotifier.flushPendingPersistence();
    _stopAutoScroll(updateState: false);
    _autoScrollTicker?.dispose();
    _autoScrollTicker = null;
    _streamThrottler.dispose();
    _persistCurrentScroll(force: true, markInHistory: false);
    _scrollController.dispose();
    _pageController?.dispose();
    _progressNotifier.dispose();
    _currentPageNotifier.dispose();
    _streamingPreviewNotifier.dispose();
    super.dispose();
  }

  void _scheduleStreamPreview(String liveText) {
    _streamThrottler.push(liveText);
  }

  void _clearStreamPreview() {
    _streamThrottler.reset();
    _streamingPreviewNotifier.value = null;
  }

  void _startAutoScroll() {
    _autoScrollTicker ??= createTicker(_onAutoScrollTick);
    _lastAutoScrollElapsed = Duration.zero;
    if (!_autoScrollTicker!.isActive) {
      _autoScrollTicker!.start();
    }
    setState(() => _autoScrolling = true);
  }

  void _onAutoScrollTick(Duration elapsed) {
    if (!mounted || !_scrollController.hasClients) {
      _stopAutoScroll();
      return;
    }
    if (_lastAutoScrollElapsed == Duration.zero) {
      _lastAutoScrollElapsed = elapsed;
      return;
    }
    final rawDt =
        (elapsed - _lastAutoScrollElapsed).inMicroseconds / 1000000.0;
    _lastAutoScrollElapsed = elapsed;
    if (rawDt <= 0) return;
    // Giới hạn dt <= 0.1s để không nhảy cóc nếu app vừa quay lại từ nền (PERF-02 VSync).
    final dt = rawDt.clamp(0.0, 0.1);
    final pos = _scrollController.position;
    final next = pos.pixels + (35.0 * _autoScrollSpeed * dt);
    if (next >= pos.maxScrollExtent) {
      _scrollController.jumpTo(pos.maxScrollExtent);
      _stopAutoScroll();
    } else {
      _scrollController.jumpTo(next);
    }
  }

  void _stopAutoScroll({bool updateState = true}) {
    _autoScrollTicker?.stop();
    _lastAutoScrollElapsed = Duration.zero;
    if (updateState && mounted && _autoScrolling) {
      setState(() => _autoScrolling = false);
    } else {
      _autoScrolling = false;
    }
  }

  void _onScroll() {
    if (_loading || !_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return;
    final pct = (_scrollController.offset / max).clamp(0.0, 1.0);
    if ((pct - _progressNotifier.value).abs() >= 0.02) {
      _progressNotifier.value = pct;
      _persistCurrentScroll();
    }
  }

  void _persistCurrentScroll({bool force = false, bool markInHistory = true}) {
    final content = _content;
    final repo = _repo;
    if (_loading ||
        content == null ||
        content.chapter.id != _activeChapterId ||
        repo == null ||
        !_scrollController.hasClients) {
      return;
    }
    final now = DateTime.now();
    if (!force && now.difference(_lastProgressSavedAt).inSeconds < 2) return;
    _lastProgressSavedAt = now;
    final offset = _scrollController.offset;
    final max = _scrollController.position.maxScrollExtent;
    final pct = max > 0 ? (offset / max).clamp(0.0, 1.0) : 0.0;
    unawaited(
      repo
          .saveReadingProgress(
            bookId: widget.bookId,
            markInHistory: markInHistory,
            chapterId: content.chapter.id,
            chapterIdx: content.chapter.idx,
            scrollPercent: pct,
            scrollOffset: offset,
          )
          .catchError((_) {}),
    );
  }

  Future<void> _cycleDisplayMode() async {
    final content = _content;
    if (content == null || !content.hasTranslation) return;
    // Chu kỳ 3 chế độ: Dịch -> Song ngữ (Gốc/Dịch từng đoạn) -> Gốc -> Dịch.
    final bool nextShowOriginal;
    final bool nextBilingual;
    if (!_showOriginal && !_bilingualMode) {
      nextShowOriginal = false;
      nextBilingual = true;
    } else if (_bilingualMode) {
      nextShowOriginal = true;
      nextBilingual = false;
    } else {
      nextShowOriginal = false;
      nextBilingual = false;
    }

    final sourceText =
        nextShowOriginal ? content.rawText : content.displayText;
    final repo = ref.read(bookRepositoryProvider);
    _repo = repo;
    var renderedParas = const <String>[];
    final String rendered;
    if (nextShowOriginal) {
      rendered = sourceText;
    } else if (content.hasTranslation && content.translatedParagraphs != null) {
      renderedParas = await repo.getRenderedTranslatedParagraphs(
        paragraphs: content.translatedParagraphs!,
        bookId: widget.bookId,
        chapterId: content.chapter.id,
      );
      rendered = renderedParas.where((p) => p.trim().isNotEmpty).join('\n\n');
    } else {
      rendered = await repo.getRenderedChapterText(
        chapterId: content.chapter.id,
        sourceText: sourceText,
        bookId: widget.bookId,
      );
    }
    if (!mounted) return;
    setState(() {
      _showOriginal = nextShowOriginal;
      _bilingualMode = nextBilingual;
      _renderedText = rendered;
      _renderedTranslatedParagraphs = renderedParas;
    });
  }

  String _formatPagedText() {
    if (!_bilingualMode || _showOriginal || _content?.hasTranslation != true) {
      return _renderedText;
    }
    final viParas = _renderedTranslatedParagraphs.isNotEmpty
        ? _renderedTranslatedParagraphs
        : _renderedText
            .split('\n\n')
            .where((p) => p.trim().isNotEmpty)
            .toList();
    final rawParas = (_content?.rawText ?? '')
        .split(RegExp(r'\r?\n+'))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    final buf = StringBuffer();
    var wroteAny = false;
    for (var i = 0; i < viParas.length; i++) {
      if (viParas[i].trim().isEmpty) continue;
      if (wroteAny) buf.write('\n\n');
      wroteAny = true;
      buf.write(viParas[i]);
      if (i < rawParas.length) {
        buf.write('\n(${rawParas[i]})');
      }
    }
    return buf.toString();
  }

  Future<void> _loadChapter(
    String chapterId, {
    bool forceFetch = false,
  }) async {
    final gen = ++_loadGeneration;
    final chapterChanged = _activeChapterId != chapterId;
    _activeChapterId = chapterId;
    if (!mounted || gen != _loadGeneration) return;
    if (chapterChanged) {
      _clearStreamPreview();
    }
    setState(() {
      _loading = true;
      _fetchError = null;
      if (chapterChanged) {
        _translationWarnings = const [];
        _translationStatusText = null;
      }
    });
    final repo = ref.read(bookRepositoryProvider);
    _repo = repo;
    final book = await repo.getBook(widget.bookId);
    if (!mounted || gen != _loadGeneration) return;
    final tocVersion = ref.read(bookTocVersionProvider(widget.bookId));
    final needsReloadChapters = forceFetch ||
        _chapters.isEmpty ||
        _cachedChaptersBookId != widget.bookId ||
        _cachedChaptersTocVersion != tocVersion ||
        _cachedChaptersSourceId != book?.sourceId ||
        _cachedChaptersBookUrl != book?.url ||
        _cachedChaptersTotalCount != book?.totalChapters ||
        !_chapters.any((c) => c.id == chapterId);
    final chapters = needsReloadChapters
        ? await repo.listChapters(widget.bookId)
        : _chapters;
    if (!mounted || gen != _loadGeneration) return;
    var content = await repo.getChapterContent(chapterId);
    if (!mounted || gen != _loadGeneration) return;

    var sourceLang = _sourceLang;
    String? fetchError;
    if (book?.sourceId != null) {
      final source = await ref
          .read(sourceRepoManagerProvider)
          .getSourceById(book!.sourceId!);
      if (!mounted || gen != _loadGeneration) return;
      if (source != null) {
        sourceLang = source.lang.toLowerCase();
        if (content != null &&
            (forceFetch || content.rawText.trim().isEmpty) &&
            content.chapter.url.isNotEmpty) {
          try {
            await ref.read(sourceServiceProvider).fetchAndSaveChapter(
                  bookRepo: repo,
                  source: source,
                  chapter: content.chapter,
                );
            if (!mounted || gen != _loadGeneration) return;
            content = await repo.getChapterContent(chapterId);
            if (!mounted || gen != _loadGeneration) return;
          } on CloudflareBlockedException catch (e) {
            if (!mounted || gen != _loadGeneration) return;
            fetchError = e.message;
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(e.message),
                  action: SnackBarAction(
                    label: 'Xác minh',
                    onPressed: () async {
                      if (!mounted || gen != _loadGeneration) return;
                      final ok = await CloudflareVerifyScreen.open(
                        context,
                        sourceId: e.sourceId,
                        url: e.url.toString(),
                      );
                      if (!mounted || gen != _loadGeneration) return;
                      if (ok) {
                        await _loadChapter(chapterId, forceFetch: true);
                        if (!mounted || gen != _loadGeneration) return;
                      }
                    },
                  ),
                ),
              );
            }
          } catch (e) {
            if (!mounted || gen != _loadGeneration) return;
            fetchError = AiErrorFormatter.formatSourceError(e);
          }
        }
      }
    }

    final savedProgress = await repo.getReadingProgress(widget.bookId);
    if (!mounted || gen != _loadGeneration) return;
    final restoreOffset =
        (savedProgress != null && savedProgress.chapterId == chapterId)
            ? savedProgress.scrollOffset
            : 0.0;
    final restorePercent =
        (savedProgress != null && savedProgress.chapterId == chapterId)
            ? savedProgress.scrollPercent.clamp(0.0, 1.0)
            : 0.0;

    var rendered = '';
    var renderedParas = const <String>[];
    if (content != null) {
      final baseText =
          (_showOriginal && content.hasTranslation)
              ? content.rawText
              : content.displayText;
      if (_showOriginal && content.hasTranslation) {
        rendered = baseText;
      } else if (content.hasTranslation &&
          content.translatedParagraphs != null) {
        renderedParas = await repo.getRenderedTranslatedParagraphs(
          paragraphs: content.translatedParagraphs!,
          bookId: widget.bookId,
          chapterId: content.chapter.id,
        );
        rendered = renderedParas.where((p) => p.trim().isNotEmpty).join('\n\n');
      } else {
        rendered = await repo.getRenderedChapterText(
          chapterId: content.chapter.id,
          sourceText: baseText,
          bookId: widget.bookId,
        );
      }
      if (!mounted || gen != _loadGeneration) return;
      await repo.saveReadingProgress(
        bookId: widget.bookId,
        chapterId: content.chapter.id,
        chapterIdx: content.chapter.idx,
        scrollPercent:
            savedProgress?.chapterId == chapterId ? savedProgress!.scrollPercent : 0.0,
        scrollOffset: restoreOffset,
      );
      if (!mounted || gen != _loadGeneration) return;
      ref.invalidate(historyBooksProvider);
    }

    if (!mounted || gen != _loadGeneration) return;
    _progressNotifier.value =
        savedProgress?.chapterId == chapterId ? savedProgress!.scrollPercent : 0.0;
    _cachedChaptersBookId = widget.bookId;
    _cachedChaptersSourceId = book?.sourceId;
    _cachedChaptersBookUrl = book?.url;
    _cachedChaptersTotalCount = book?.totalChapters;
    _cachedChaptersTocVersion = tocVersion;
    setState(() {
      _chapters = chapters;
      _content = content;
      _renderedText = rendered;
      _renderedTranslatedParagraphs = renderedParas;
      _sourceLang = sourceLang;
      _fetchError = fetchError;
      _loading = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _loadGeneration) return;
      if (!_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      final target = ReaderScreen.resolveScrollRestoreTarget(
        scrollOffset: restoreOffset,
        scrollPercent: restorePercent,
        maxScrollExtent: max,
      );
      _scrollController.jumpTo(target);
    });
  }

  int get _currentIndex =>
      _chapters.indexWhere((c) => c.id == _activeChapterId);

  Future<void> _translateCurrentChapter() async {
    final content = _content;
    if (_loading ||
        content == null ||
        content.chapter.id != _activeChapterId ||
        content.rawText.trim().isEmpty ||
        _translating) {
      return;
    }
    final targetChapterId = content.chapter.id;
    final sourceLang = _sourceLang;

    try {
      setState(() {
        _translating = true;
        _translatingChapterId = targetChapterId;
      });
      final repo = ref.read(bookRepositoryProvider);
      final coordinator = ref.read(chapterTranslationCoordinatorProvider);
      final runningInQueue = !coordinator.isInFlight(content.chapter.id) &&
          await isChapterRunningInQueue(repo.db, content.chapter.id);
      if (coordinator.isInFlight(content.chapter.id)) {
        try {
          // No await between checking and joining: the fallback cannot run.
          await coordinator.runExclusive(
            content.chapter.id,
            () => throw StateError('Không còn bản dịch đang chạy để chờ.'),
          );
          if (mounted && _activeChapterId == targetChapterId) {
            await _loadChapter(targetChapterId);
          }
        } catch (e) {
          if (mounted && _activeChapterId == targetChapterId) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(AiErrorFormatter.formatAiError(e).message)),
            );
          }
        }
        return;
      }
      if (runningInQueue) {
        if (!mounted || _activeChapterId != targetChapterId) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Chương này đang được hàng đợi nền dịch. Vui lòng đợi hoàn tất.',
            ),
          ),
        );
        return;
      }

      if (!mounted) return;
      final aiConfig =
          await ref.read(secureAiKeyStoreProvider).loadEffectiveConfig();
      if (!mounted) return;
      if (!aiConfig.hasApiKey &&
          TranslationEngineFactory.requiresApiKeyFor(aiConfig.providerKind)) {
        if (_activeChapterId != targetChapterId) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Chưa thiết lập API Key AI để dịch chương.'),
            action: SnackBarAction(
              label: 'Thiết lập AI',
              onPressed: () => context.push('/settings/ai-setup'),
            ),
          ),
        );
        return;
      }

      if (_activeChapterId == targetChapterId) {
        _streamThrottler.reset();
        _streamingPreviewNotifier.value = '';
        setState(() {
          _translationStatusText = null;
          _translationWarnings = const [];
          _showOriginal = false;
          _bilingualMode = false;
        });
      }
      _repo = repo;
      final result = await coordinator.runExclusive(
        content.chapter.id,
        () async {
          // The queue may have finished while the Reader loaded its AI config.
          // Keep explicit retranslation available for an already translated view.
          if (!content.hasTranslation) {
            final latest = await repo.getChapterContent(content.chapter.id);
            if (latest != null && latest.hasTranslation) {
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
          }
          final book = await repo.getBook(widget.bookId);
          final glossary = await repo.listGlossaryTerms(widget.bookId);
          final styleLevel = await repo.getTranslationStyleLevel();
          final previousSummary = await repo.getPreviousChapterSummary(
            widget.bookId,
            content.chapter.idx,
          );
          final engine = await TranslationEngineFactory.create(
            aiConfig,
            dio: ref.read(aiDioProvider),
          );
          final pipeline = TranslationPipeline(engine: engine);
          final paragraphs = content.rawText
              .split(RegExp(r'\r?\n+'))
              .where((p) => p.trim().isNotEmpty)
              .toList();

          final result = await pipeline.translateChapter(
            TranslationRequest(
              rawTitle: content.chapter.title,
              paragraphs: paragraphs,
              sourceLang: sourceLang,
              genreHint: (book != null && book.genre.trim().isNotEmpty)
                  ? book.genre.trim()
                  : null,
              previousSummary: previousSummary,
              glossary: glossary,
              styleLevel: styleLevel,
            ),
            onStreamPreview: (liveText) {
              if (mounted && _activeChapterId == targetChapterId) {
                _scheduleStreamPreview(liveText);
              }
            },
            onStatusUpdate: (status) {
              if (mounted && _activeChapterId == targetChapterId) {
                setState(() => _translationStatusText = status);
              }
            },
          );

          await repo.saveTranslation(
            bookId: widget.bookId,
            chapterId: targetChapterId,
            result: result,
          );
          return result;
        },
      );
      if (mounted && _activeChapterId == targetChapterId) {
        _clearStreamPreview();
        setState(() {
          _translationStatusText = null;
          _translationWarnings = result.warnings;
        });
        await _loadChapter(targetChapterId);
      }
    } catch (e) {
      if (mounted && _activeChapterId == targetChapterId) {
        _clearStreamPreview();
        setState(() {
          _translationStatusText = null;
        });
        final formatted = AiErrorFormatter.formatAiError(e);
        final router = GoRouter.of(context);
        final messenger = ScaffoldMessenger.of(context);
        messenger.clearSnackBars();
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 7),
            content: Text(formatted.message),
            action: formatted.action == UserErrorAction.editAiKey
                ? SnackBarAction(
                    label: 'Sửa API Key',
                    onPressed: () => router.push('/settings/ai-setup'),
                  )
                : (formatted.action == UserErrorAction.retry
                    ? SnackBarAction(
                        label: 'Thử lại',
                        onPressed: _translateCurrentChapter,
                      )
                    : null),
          ),
        );
      }
    } finally {
      if (mounted) {
        _clearStreamPreview();
        setState(() {
          _translating = false;
          _translatingChapterId = null;
          _translationStatusText = null;
        });
      } else {
        _streamThrottler.dispose();
        _translating = false;
        _translatingChapterId = null;
      }
    }
  }

  void _goRelativeChapter(int delta) {
    final idx = _currentIndex;
    if (idx < 0) return;
    final next = idx + delta;
    if (next >= 0 && next < _chapters.length) {
      unawaited(_loadChapter(_chapters[next].id));
    }
  }

  void _persistPageProgress(int pageIndex, int totalPages) {
    final content = _content;
    final repo = _repo;
    if (_loading ||
        content == null ||
        content.chapter.id != _activeChapterId ||
        repo == null) {
      return;
    }
    final pct = totalPages <= 1
        ? 1.0
        : (pageIndex / (totalPages - 1)).clamp(0.0, 1.0);
    _currentPageNotifier.value = pageIndex;
    _progressNotifier.value = pct;
    unawaited(
      repo
          .saveReadingProgress(
            bookId: widget.bookId,
            chapterId: content.chapter.id,
            chapterIdx: content.chapter.idx,
            scrollPercent: pct,
            scrollOffset: pageIndex.toDouble(),
          )
          .catchError((_) {}),
    );
  }

  void _stepPageOrScroll(int delta) {
    final settings = ref.read(readerSettingsProvider);
    if (settings.isPagedMode && !_translatingActiveChapter) {
      final ctrl = _pageController;
      if (ctrl == null || !ctrl.hasClients) return;
      final next = _currentPageIndex + delta;
      if (next >= 0 && next < _cachedPages.length) {
        unawaited(
          ctrl.animateToPage(
            next,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
          ),
        );
      } else if (delta > 0) {
        _goRelativeChapter(1);
      } else if (delta < 0) {
        _goRelativeChapter(-1);
      }
      return;
    }
    if (_scrollController.hasClients) {
      final viewport = _scrollController.position.viewportDimension;
      final target = (_scrollController.offset + delta * viewport * 0.85)
          .clamp(0.0, _scrollController.position.maxScrollExtent);
      unawaited(
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  void _openOverlaySheet({int initialTab = 0}) {
    _stopAutoScroll();
    final canRetranslatePara = !_translating &&
        _content?.hasTranslation == true &&
        (_content?.translatedParagraphs?.isNotEmpty ?? false);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetCtx) => _ReaderOverlaySheet(
          initialTab: initialTab,
          chapterTitle: _content?.displayTitle ?? '',
          canPrev: _currentIndex > 0,
          canNext: _currentIndex >= 0 && _currentIndex < _chapters.length - 1,
          canRetranslateParagraph: canRetranslatePara,
          autoScrolling: _autoScrolling,
          autoScrollSpeed: _autoScrollSpeed,
          onToggleAutoScroll: () {
            Navigator.pop(sheetCtx);
            if (_autoScrolling) {
              _stopAutoScroll();
            } else {
              _startAutoScroll();
            }
          },
          onChangeAutoScrollSpeed: (speed) {
            setState(() => _autoScrollSpeed = speed);
          },
          onPrev: () {
            Navigator.pop(sheetCtx);
            _goRelativeChapter(-1);
          },
          onNext: () {
            Navigator.pop(sheetCtx);
            _goRelativeChapter(1);
          },
          onPickParagraphToRetranslate: () {
            Navigator.pop(sheetCtx);
            _openParagraphPickerSheet();
          },
          onQuickAddReplaceRule: () {
            Navigator.pop(sheetCtx);
            _showQuickAddReplaceRuleDialog();
          },
          onQuickAddGlossary: () {
            Navigator.pop(sheetCtx);
            _showQuickAddGlossaryDialog();
          },
        ),
      ).whenComplete(() {
        if (mounted) {
          ref.read(readerSettingsProvider.notifier).flushPendingPersistence();
        }
      }),
    );
  }

  Future<void> _showQuickAddReplaceRuleDialog() async {
    final result = await showDialog<
        ({String pattern, String replacement, bool wholeWord})>(
      context: context,
      builder: (_) => const _QuickAddReplaceRuleDialog(),
    );
    if (result == null || !mounted) return;
    final pattern = result.pattern.trim();
    if (pattern.isEmpty) return;

    final repo = ref.read(bookRepositoryProvider);
    await repo.upsertReplaceRule(ReplaceRule(
      id: 'rr_q_${DateTime.now().microsecondsSinceEpoch}',
      scope: 'book',
      bookId: widget.bookId,
      pattern: pattern,
      replacement: result.replacement,
      wholeWord: result.wholeWord,
      priority: 10,
    ));
    await _loadChapter(_activeChapterId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã thêm quy tắc "$pattern" → "${result.replacement}" (không sửa bản gốc).',
          ),
        ),
      );
    }
  }

  Future<void> _showQuickAddGlossaryDialog() async {
    final result = await showDialog<
        ({String src, String vi, String type, bool saveToOfflineDict})>(
      context: context,
      builder: (_) => const _QuickAddGlossaryDialog(),
    );
    if (result == null || !mounted) return;
    final src = result.src.trim();
    final vi = result.vi.trim();
    if (src.isEmpty || vi.isEmpty) return;

    await ref.read(bookRepositoryProvider).upsertGlossaryTermRecord(
          GlossaryTermRecord(
            id: 'gl_q_${widget.bookId}_${DateTime.now().microsecondsSinceEpoch}',
            bookId: widget.bookId,
            src: src,
            vi: vi,
            type: result.type,
            locked: true,
          ),
        );

    var offlineDictNote = '';
    if (result.saveToOfflineDict) {
      final targetLayer = const {'char_m', 'char_f', 'char_n', 'org'}
              .contains(result.type)
          ? VietPhraseLayer.names
          : VietPhraseLayer.vietPhrase;
      try {
        await TranslationEngineFactory.sharedVietPhraseStore.upsertSingleEntry(
          targetLayer,
          src,
          vi,
        );
        ref.invalidate(vietPhraseDictionaryProvider);
        offlineDictNote = ' + đã lưu vào ${targetLayer.fileName}';
      } catch (_) {}
    }

    // Nếu đang ở chế độ Bộ lọc Offline (0 đồng API) -> dịch lại chương ngay lập tức để thấy kết quả.
    final cfg =
        await ref.read(secureAiKeyStoreProvider).loadEffectiveConfig();
    if (mounted &&
        cfg.providerKind == AiProviderKind.vietphraseOffline &&
        (_content?.rawText.trim().isNotEmpty ?? false)) {
      await _translateCurrentChapter();
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã khóa "$src" → "$vi" (${TranslationPromptCodec.genderDisplayLabel(result.type)})$offlineDictNote.',
          ),
        ),
      );
    }
  }

  Future<void> _openParagraphPickerSheet() async {
    final paras = _content?.translatedParagraphs;
    if (paras == null || paras.isEmpty) return;
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.65,
          child: Column(
            children: [
              const ListTile(
                title: Text(
                  'Chọn đoạn cần dịch lại',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'Gửi đúng 1 đoạn kèm ±1 đoạn lân cận làm ngữ cảnh (hoặc nhấn giữ trực tiếp vào đoạn khi đang đọc).',
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  itemCount: paras.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, idx) => ListTile(
                    dense: true,
                    leading: Text('[${idx + 1}]'),
                    title: Text(
                      paras[idx],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.of(ctx).pop(idx),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      await _promptAndRetranslateParagraph(picked);
    }
  }

  Future<void> _promptAndRetranslateParagraph(int paragraphIndex) async {
    final content = _content;
    final translatedParas = content?.translatedParagraphs;
    if (_loading ||
        content == null ||
        content.chapter.id != _activeChapterId ||
        translatedParas == null ||
        paragraphIndex < 0 ||
        paragraphIndex >= translatedParas.length ||
        _translating) {
      return;
    }
    final targetChapterId = content.chapter.id;
    final sourceLang = _sourceLang;

    final rawParas = content.rawText
        .split(RegExp(r'\r?\n+'))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    final rawParagraph = paragraphIndex < rawParas.length
        ? rawParas[paragraphIndex]
        : translatedParas[paragraphIndex];
    final currentVi = translatedParas[paragraphIndex];
    final userNote = await showDialog<String>(
      context: context,
      builder: (_) => _RetranslateParagraphDialog(
        paragraphNumber: paragraphIndex + 1,
        currentVi: currentVi,
        rawParagraph: paragraphIndex < rawParas.length ? rawParagraph : null,
      ),
    );
    if (userNote == null) return;
    if (_translating || !mounted || _activeChapterId != targetChapterId) return;
    if (ref.read(chapterTranslationCoordinatorProvider).isInFlight(targetChapterId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Chương này đang được dịch toàn bộ. Vui lòng đợi hoàn tất rồi dịch lại đoạn.',
          ),
        ),
      );
      return;
    }

    try {
      setState(() {
        _translating = true;
        _translatingChapterId = targetChapterId;
        _translationStatusText = 'Đang dịch lại đoạn [${paragraphIndex + 1}]...';
      });
      final aiConfig =
          await ref.read(secureAiKeyStoreProvider).loadEffectiveConfig();
      if (!mounted) return;
      if (!aiConfig.hasApiKey &&
          TranslationEngineFactory.requiresApiKeyFor(aiConfig.providerKind)) {
        if (_activeChapterId != targetChapterId) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Chưa thiết lập API Key AI để dịch lại đoạn.'),
            action: SnackBarAction(
              label: 'Thiết lập AI',
              onPressed: () => context.push('/settings/ai-setup'),
            ),
          ),
        );
        return;
      }

      final repo = ref.read(bookRepositoryProvider);
      final book = await repo.getBook(widget.bookId);
      final glossary = await repo.listGlossaryTerms(widget.bookId);
      final styleLevel = await repo.getTranslationStyleLevel();
      final engine = await TranslationEngineFactory.create(
        aiConfig,
        dio: ref.read(aiDioProvider),
      );
      final pipeline = TranslationPipeline(engine: engine);
      final res = await pipeline.retranslateSingleParagraph(
        rawTitle: content.chapter.title,
        rawParagraph: rawParagraph,
        sourceLang: sourceLang,
        genreHint:
            (book != null && book.genre.trim().isNotEmpty) ? book.genre.trim() : null,
        styleLevel: styleLevel,
        glossary: glossary,
        prevTranslatedParagraph:
            paragraphIndex > 0 ? translatedParas[paragraphIndex - 1] : null,
        nextTranslatedParagraph: paragraphIndex + 1 < translatedParas.length
            ? translatedParas[paragraphIndex + 1]
            : null,
        userNote: userNote.trim().isEmpty ? null : userNote.trim(),
      );
      if (res.paragraphs.isNotEmpty && res.paragraphs.first.trim().isNotEmpty) {
        await repo.updateTranslatedParagraph(
          chapterId: targetChapterId,
          paragraphIndex: paragraphIndex,
          newParagraphText: res.paragraphs.first.trim(),
          extraTokensIn: res.tokensIn,
          extraTokensOut: res.tokensOut,
        );
        if (mounted && _activeChapterId == targetChapterId) {
          setState(() => _translationWarnings = res.warnings);
          await _loadChapter(targetChapterId);
          if (mounted && _activeChapterId == targetChapterId) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Đã cập nhật đoạn [${paragraphIndex + 1}].'),
              ),
            );
          }
        }
      }
    } catch (e) {
      if (mounted && _activeChapterId == targetChapterId) {
        final formatted = AiErrorFormatter.formatAiError(e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(formatted.message)),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _translating = false;
          _translatingChapterId = null;
          _translationStatusText = null;
        });
      } else {
        _translating = false;
        _translatingChapterId = null;
      }
    }
  }

  Future<void> _refreshCachedChapters() async {
    final repo = ref.read(bookRepositoryProvider);
    final book = await repo.getBook(widget.bookId);
    final chapters = await repo.listChapters(widget.bookId);
    if (!mounted) return;
    _cachedChaptersBookId = widget.bookId;
    _cachedChaptersSourceId = book?.sourceId;
    _cachedChaptersBookUrl = book?.url;
    _cachedChaptersTotalCount = book?.totalChapters;
    _cachedChaptersTocVersion = ref.read(bookTocVersionProvider(widget.bookId));
    setState(() => _chapters = chapters);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(bookTocVersionProvider(widget.bookId), (prev, next) {
      if (prev != null && prev != next && mounted) {
        unawaited(_refreshCachedChapters());
      }
    });
    final settings = ref.watch(readerSettingsProvider);
    final theme = settings.colorTheme;
    final title = _content?.displayTitle ?? 'Đang tải...';
    final isPaged = settings.isPagedMode && !_translatingActiveChapter;
    final viewportSize = MediaQuery.sizeOf(context);
    if (!_loading) {
      final switchedToScroll = _lastIsPagedMode == true && !isPaged;
      final resizedInScroll = !isPaged &&
          _lastScrollViewportSize != null &&
          _lastScrollViewportSize != viewportSize;
      if ((switchedToScroll || resizedInScroll) && _progress > 0) {
        final targetPercent = _progress.clamp(0.0, 1.0);
        final gen = _loadGeneration;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || gen != _loadGeneration) return;
          if (!_scrollController.hasClients) return;
          final max = _scrollController.position.maxScrollExtent;
          if (max <= 0) return;
          _scrollController.jumpTo((targetPercent * max).clamp(0.0, max));
        });
      }
      _lastIsPagedMode = isPaged;
      _lastScrollViewportSize = viewportSize;
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _stepPageOrScroll(1),
        const SingleActivator(LogicalKeyboardKey.space): () =>
            _stepPageOrScroll(1),
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            _stepPageOrScroll(1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _stepPageOrScroll(-1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () =>
            _stepPageOrScroll(-1),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: theme.background,
          body: SafeArea(
            child: Column(
          children: [
            // Header tối giản giống Novel Fever (< Tên chương ... % ⚙)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.arrow_back, color: theme.muted, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: theme.muted, fontSize: 13),
                    ),
                  ),
                  ValueListenableBuilder<double>(
                    valueListenable: _progressNotifier,
                    builder: (context, progress, _) => Text(
                      '${(progress * 100).round()}%',
                      style: TextStyle(color: theme.muted, fontSize: 12),
                    ),
                  ),
                  if (_content?.hasTranslation == true)
                    TextButton(
                      onPressed: _cycleDisplayMode,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(44, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      child: Text(
                        _showOriginal
                            ? 'Gốc'
                            : (_bilingualMode ? 'Song ngữ' : 'Dịch'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (_translatingActiveChapter)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else if (_sourceLang != 'vi')
                    IconButton(
                      tooltip: 'Dịch AI chương này',
                      icon: Icon(Icons.translate, color: theme.muted, size: 20),
                      onPressed: _translateCurrentChapter,
                    ),
                  IconButton(
                    tooltip: 'Cài đặt trình đọc',
                    icon: Icon(Icons.settings, color: theme.muted, size: 20),
                    onPressed: () => _openOverlaySheet(initialTab: 1),
                  ),
                ],
              ),
            ),
            if (_translatingActiveChapter) ...[
              const LinearProgressIndicator(minHeight: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome, size: 14, color: theme.muted),
                    const SizedBox(width: 6),
                    ValueListenableBuilder<String?>(
                      valueListenable: _streamingPreviewNotifier,
                      builder: (context, preview, _) => Text(
                        _translationStatusText ??
                            ((preview?.isNotEmpty == true)
                                ? 'Đang nhận bản dịch trực tiếp (SSE)...'
                                : 'Đang gửi chương tới AI dịch...'),
                        style: TextStyle(color: theme.muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (!_translatingActiveChapter && _translationWarnings.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.amber.shade700.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: Colors.amber.shade800,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _translationWarnings.join('\n'),
                        style: TextStyle(
                          color: theme.foreground,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                      icon: Icon(Icons.close, size: 16, color: theme.muted),
                      onPressed: () => setState(() => _translationWarnings = const []),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : (settings.isPagedMode && !_translatingActiveChapter)
                      ? _buildPagedBody(settings, theme, title)
                      : GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () => _openOverlaySheet(initialTab: 0),
                          child: _buildScrollBody(settings, theme, title),
                        ),
            ),
            if (_autoScrolling)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton.tonalIcon(
                  onPressed: _stopAutoScroll,
                  icon: const Icon(Icons.pause_circle_outline, size: 18),
                  label: Text(
                    'Đang tự động cuộn (${_autoScrollSpeed.toStringAsFixed(1)}x) • Dừng',
                  ),
                ),
              ),
          ],
        ),
      ),
        ),
      ),
    );
  }

  Widget _buildPagedBody(
    ReaderSettings settings,
    ReaderColorTheme theme,
    String title,
  ) {
    final gen = _loadGeneration;
    final pagedBody = _formatPagedText();
    final textToShow = pagedBody.isNotEmpty
        ? pagedBody
        : (_fetchError ?? '(Chương chưa tải nội dung)');

    return LayoutBuilder(
      builder: (context, constraints) {
        const horizontalPad = 20.0;
        const topPad = 8.0;
        const bottomFooterHeight = 36.0;
        final textScaler = MediaQuery.textScalerOf(context);
        final contentWidth = (constraints.maxWidth - horizontalPad * 2)
            .clamp(120.0, double.infinity);
        final contentHeight =
            (constraints.maxHeight - topPad - bottomFooterHeight - 12.0)
                .clamp(120.0, double.infinity);

        final titleStyle = TextStyle(
          color: theme.foreground,
          fontSize: settings.fontSize + 4,
          fontWeight: FontWeight.bold,
          fontFamily: settings.fontFamily,
        );
        final bodyStyle = TextStyle(
          color: theme.foreground,
          fontSize: settings.fontSize,
          height: settings.lineHeight,
          fontFamily: settings.fontFamily,
        );

        final layoutKey =
            '$_activeChapterId|${textToShow.hashCode}|${settings.fontSize}|'
            '${settings.lineHeight}|${settings.fontFamily}|'
            '${textScaler.scale(16).round()}|'
            '${contentWidth.round()}x${contentHeight.round()}';

        if (layoutKey != _cachedPageKey) {
          _cachedPageKey = layoutKey;
          _cachedPages = ReaderPaginator.paginate(
            title: title,
            bodyText: textToShow,
            titleStyle: titleStyle,
            bodyStyle: bodyStyle,
            maxWidth: contentWidth,
            maxHeight: contentHeight,
            textScaler: textScaler,
          );
          final targetPage = _cachedPages.length <= 1
              ? 0
              : (_progress * (_cachedPages.length - 1))
                  .round()
                  .clamp(0, _cachedPages.length - 1);
          _currentPageNotifier.value = targetPage;
          final oldController = _pageController;
          _pageController = PageController(initialPage: targetPage);
          if (oldController != null) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => oldController.dispose(),
            );
          }
        }

        final pages = _cachedPages;
        final controller = _pageController ??= PageController();

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final dx = details.localPosition.dx;
            final w = constraints.maxWidth;
            if (dx < w * 0.30) {
              _stepPageOrScroll(-1);
            } else if (dx > w * 0.70) {
              _stepPageOrScroll(1);
            } else {
              _openOverlaySheet(initialTab: 0);
            }
          },
          child: Column(
            children: [
              Expanded(
                child: PageView.builder(
                  key: ValueKey(layoutKey),
                  controller: controller,
                  itemCount: pages.length,
                  onPageChanged: (index) {
                    if (!mounted || gen != _loadGeneration) return;
                    _persistPageProgress(index, pages.length);
                  },
                  itemBuilder: (context, index) {
                    final slice = pages[index];
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(
                        horizontalPad,
                        topPad,
                        horizontalPad,
                        4,
                      ),
                      child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (slice.isFirstPage) ...[
                              Text(slice.title, style: titleStyle),
                              const SizedBox(height: 16),
                            ],
                            Text(slice.body, style: bodyStyle),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              SizedBox(
                height: bottomFooterHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Chạm trái/phải hoặc ←/→ để lật trang',
                        style: TextStyle(color: theme.muted, fontSize: 11),
                      ),
                      ValueListenableBuilder<int>(
                        valueListenable: _currentPageNotifier,
                        builder: (context, pageIdx, _) => Text(
                          'Trang ${(pageIdx + 1).clamp(1, pages.length)} / ${pages.length}',
                          style: TextStyle(color: theme.muted, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildScrollBody(
    ReaderSettings settings,
    ReaderColorTheme theme,
    String title,
  ) {
    final textStyle = TextStyle(
      color: theme.foreground,
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      fontFamily: settings.fontFamily,
    );
    final rawStyle = TextStyle(
      color: theme.muted,
      fontSize: (settings.fontSize - 2).clamp(11.0, 28.0),
      height: settings.lineHeight * 0.92,
      fontFamily: settings.fontFamily,
    );

    final isTranslatedView = !_translatingActiveChapter &&
        !_showOriginal &&
        _content?.hasTranslation == true &&
        _renderedText.isNotEmpty;

    final List<({int originalIndex, String text})> translatedItems;
    final List<String> bilingualRawParas;
    final List<String> plainParas;
    if (isTranslatedView) {
      final paras = _renderedTranslatedParagraphs.isNotEmpty
          ? _renderedTranslatedParagraphs
          : _renderedText
              .split('\n\n')
              .where((p) => p.trim().isNotEmpty)
              .toList();
      translatedItems = [
        for (var i = 0; i < paras.length; i++)
          if (paras[i].trim().isNotEmpty) (originalIndex: i, text: paras[i]),
      ];
      bilingualRawParas = _bilingualMode
          ? (_content?.rawText ?? '')
              .split(RegExp(r'\r?\n+'))
              .where((p) => p.trim().isNotEmpty)
              .toList()
          : const <String>[];
      plainParas = const <String>[];
    } else if (!_translatingActiveChapter && _renderedText.isNotEmpty) {
      translatedItems = const [];
      bilingualRawParas = const <String>[];
      plainParas = _renderedText
          .split(RegExp(r'\r?\n+'))
          .where((p) => p.trim().isNotEmpty)
          .toList();
    } else {
      translatedItems = const [];
      bilingualRawParas = const <String>[];
      plainParas = const <String>[];
    }

    // PERF-02 (#6): Ảo hóa cuộn dọc bằng CustomScrollView + SliverList.builder
    // để chương dài >10.000 chữ hoặc chế độ Song ngữ chỉ dựng các đoạn quanh viewport.
    return SelectionArea(
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
            sliver: SliverToBoxAdapter(
              child: Text(
                title,
                style: TextStyle(
                  color: theme.foreground,
                  fontSize: settings.fontSize + 4,
                  fontWeight: FontWeight.bold,
                  fontFamily: settings.fontFamily,
                ),
              ),
            ),
          ),
          if (_translatingActiveChapter)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: ValueListenableBuilder<String?>(
                  valueListenable: _streamingPreviewNotifier,
                  builder: (context, preview, _) => Text(
                    (preview?.isNotEmpty == true)
                        ? preview!
                        : (_renderedText.isNotEmpty
                            ? _renderedText
                            : (_fetchError ?? '(Chương chưa tải nội dung)')),
                    style: textStyle,
                  ),
                ),
              ),
            )
          else if (isTranslatedView)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList.builder(
                itemCount: translatedItems.length,
                itemBuilder: (context, idx) {
                  final item = translatedItems[idx];
                  final origIdx = item.originalIndex;
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onLongPress: () => _promptAndRetranslateParagraph(origIdx),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.text, style: textStyle),
                          if (_bilingualMode &&
                              origIdx < bilingualRawParas.length) ...[
                            const SizedBox(height: 4),
                            Text(bilingualRawParas[origIdx], style: rawStyle),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            )
          else if (plainParas.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList.builder(
                itemCount: plainParas.length,
                itemBuilder: (context, idx) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(plainParas[idx], style: textStyle),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverToBoxAdapter(
                child: Text(
                  _fetchError ?? '(Chương chưa tải nội dung)',
                  style: textStyle,
                ),
              ),
            ),
          if (_fetchError != null || _renderedText.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: () =>
                        _loadChapter(_activeChapterId, forceFetch: true),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Thử tải lại chương'),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 32, 20, 48),
            sliver: SliverToBoxAdapter(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  OutlinedButton(
                    onPressed:
                        _currentIndex > 0 ? () => _goRelativeChapter(-1) : null,
                    child: const Text('Chương trước'),
                  ),
                  OutlinedButton(
                    onPressed: (_currentIndex >= 0 &&
                            _currentIndex < _chapters.length - 1)
                        ? () => _goRelativeChapter(1)
                        : null,
                    child: const Text('Chương sau'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReaderOverlaySheet extends ConsumerWidget {
  const _ReaderOverlaySheet({
    required this.initialTab,
    required this.chapterTitle,
    required this.canPrev,
    required this.canNext,
    required this.canRetranslateParagraph,
    required this.autoScrolling,
    required this.autoScrollSpeed,
    required this.onToggleAutoScroll,
    required this.onChangeAutoScrollSpeed,
    required this.onPrev,
    required this.onNext,
    required this.onPickParagraphToRetranslate,
    required this.onQuickAddReplaceRule,
    required this.onQuickAddGlossary,
  });

  final int initialTab;
  final String chapterTitle;
  final bool canPrev;
  final bool canNext;
  final bool canRetranslateParagraph;
  final bool autoScrolling;
  final double autoScrollSpeed;
  final VoidCallback onToggleAutoScroll;
  final ValueChanged<double> onChangeAutoScrollSpeed;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onPickParagraphToRetranslate;
  final VoidCallback onQuickAddReplaceRule;
  final VoidCallback onQuickAddGlossary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(readerSettingsProvider);
    final notifier = ref.read(readerSettingsProvider.notifier);

    return DefaultTabController(
      length: 2,
      initialIndex: initialTab,
      child: SafeArea(
        child: SizedBox(
          height: 440,
          child: Column(
            children: [
              const TabBar(
                tabs: [
                  Tab(text: 'Thông tin'),
                  Tab(text: 'Cài đặt'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    // Tab 1: Thông tin, Điều hướng, Tự động cuộn & Công cụ sửa nhanh
                    ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                          Text(
                            chapterTitle,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 20),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: canPrev ? onPrev : null,
                                  icon: const Icon(Icons.chevron_left),
                                  label: const Text('Chương trước'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: canNext ? onNext : null,
                                  icon: const Icon(Icons.chevron_right),
                                  label: const Text('Chương sau'),
                                ),
                              ),
                            ],
                          ),
                          if (!settings.isPagedMode) ...[
                            const SizedBox(height: 12),
                            () {
                              var speed = autoScrollSpeed;
                              return StatefulBuilder(
                                builder: (ctx, setSpeedState) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: onToggleAutoScroll,
                                        icon: Icon(
                                          autoScrolling
                                              ? Icons.pause
                                              : Icons.play_arrow,
                                          size: 18,
                                        ),
                                        label: Text(
                                          autoScrolling
                                              ? 'Dừng tự động cuộn'
                                              : 'Tự động cuộn (${speed.toStringAsFixed(1)}x)',
                                        ),
                                      ),
                                      Row(
                                        children: [
                                          const Text(
                                            'Tốc độ',
                                            style: TextStyle(fontSize: 12),
                                          ),
                                          Expanded(
                                            child: Slider(
                                              min: 0.5,
                                              max: 2.5,
                                              divisions: 8,
                                              value: speed.clamp(0.5, 2.5),
                                              label:
                                                  '${speed.toStringAsFixed(1)}x',
                                              onChanged: (v) {
                                                setSpeedState(() => speed = v);
                                                onChangeAutoScrollSpeed(v);
                                              },
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  );
                                },
                              );
                            }(),
                          ],
                          if (canRetranslateParagraph) ...[
                            const SizedBox(height: 14),
                            OutlinedButton.icon(
                              onPressed: onPickParagraphToRetranslate,
                              icon: const Icon(Icons.auto_fix_high, size: 18),
                              label: const Text('Dịch lại 1 đoạn lỗi (C3)'),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Mẹo: ở chế độ Cuộn dọc, bạn cũng có thể nhấn giữ trực tiếp vào đoạn cần sửa.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey.shade400,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: onQuickAddReplaceRule,
                                  icon: const Icon(Icons.find_replace, size: 16),
                                  label: const Text('Thay chữ nhanh'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: onQuickAddGlossary,
                                  icon: const Icon(Icons.book_outlined, size: 16),
                                  label: const Text('Khóa Glossary'),
                                ),
                              ),
                            ],
                          ),
                        ],
                    ),
                    // Tab 2: Cài đặt (Cuộn dọc/Lật trang TextPainter, Cỡ chữ, Giãn dòng, 8 màu nền, 3 font SIL OFL 1.1).
                    ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Kiểu đọc'),
                            SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(value: false, label: Text('Cuộn dọc')),
                                ButtonSegment(value: true, label: Text('Lật trang')),
                              ],
                              selected: {settings.isPagedMode},
                              onSelectionChanged: (s) =>
                                  notifier.setPagedMode(s.first),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Text('Cỡ chữ'),
                            Expanded(
                              child: Slider(
                                min: 12,
                                max: 32,
                                divisions: 20,
                                value: settings.fontSize,
                                label: settings.fontSize.round().toString(),
                                onChanged: (v) =>
                                    notifier.setFontSize(v, persist: false),
                                onChangeEnd: (v) =>
                                    notifier.setFontSize(v, persist: true),
                              ),
                            ),
                            Text('${settings.fontSize.round()}'),
                          ],
                        ),
                        Row(
                          children: [
                            const Text('Giãn dòng'),
                            Expanded(
                              child: Slider(
                                min: 1.2,
                                max: 2.2,
                                divisions: 10,
                                value: settings.lineHeight.clamp(1.2, 2.2),
                                label: settings.lineHeight.toStringAsFixed(1),
                                onChanged: (v) =>
                                    notifier.setLineHeight(v, persist: false),
                                onChangeEnd: (v) =>
                                    notifier.setLineHeight(v, persist: true),
                              ),
                            ),
                            Text(settings.lineHeight.toStringAsFixed(1)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text('Màu nền (8 bảng màu)'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            for (final preset in ReaderColorTheme.presets)
                              GestureDetector(
                                onTap: () => notifier.setColorTheme(preset.id),
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: preset.background,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: settings.colorThemeId == preset.id
                                          ? Theme.of(context).colorScheme.primary
                                          : Colors.grey,
                                      width: settings.colorThemeId == preset.id
                                          ? 3
                                          : 1,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text('Phông chữ (SIL OFL 1.1)'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final font in ReaderFonts.openVietnameseFonts)
                              ChoiceChip(
                                label: Text(font),
                                selected: settings.fontFamily == font,
                                onSelected: (_) => notifier.setFontFamily(font),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAddReplaceRuleDialog extends StatefulWidget {
  const _QuickAddReplaceRuleDialog();

  @override
  State<_QuickAddReplaceRuleDialog> createState() =>
      _QuickAddReplaceRuleDialogState();
}

class _QuickAddReplaceRuleDialogState
    extends State<_QuickAddReplaceRuleDialog> {
  final _patternCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  var _wholeWord = true;

  @override
  void dispose() {
    _patternCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Thay chữ toàn truyện (nhanh)'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _patternCtrl,
            decoration: const InputDecoration(
              labelText: 'Cụm từ lỗi cần thay',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _replaceCtrl,
            decoration: const InputDecoration(
              labelText: 'Thay bằng',
              border: OutlineInputBorder(),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Khớp nguyên từ tiếng Việt'),
            value: _wholeWord,
            onChanged: (v) => setState(() => _wholeWord = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            pattern: _patternCtrl.text,
            replacement: _replaceCtrl.text,
            wholeWord: _wholeWord,
          )),
          child: const Text('Áp dụng ngay'),
        ),
      ],
    );
  }
}

class _QuickAddGlossaryDialog extends StatefulWidget {
  const _QuickAddGlossaryDialog();

  @override
  State<_QuickAddGlossaryDialog> createState() =>
      _QuickAddGlossaryDialogState();
}

class _QuickAddGlossaryDialogState extends State<_QuickAddGlossaryDialog> {
  final _srcCtrl = TextEditingController();
  final _viCtrl = TextEditingController();
  var _selectedType = 'char_m';
  var _saveToOfflineDict = true;

  @override
  void dispose() {
    _srcCtrl.dispose();
    _viCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Khóa Glossary / Từ điển Offline nhanh'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _srcCtrl,
              decoration: const InputDecoration(
                labelText: 'Tên / Từ gốc (Hán/Hàn)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _viCtrl,
              decoration: const InputDecoration(
                labelText: 'Tên tiếng Việt cố định',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: _selectedType,
              decoration: const InputDecoration(
                labelText: 'Phân loại & Đại từ',
                border: OutlineInputBorder(),
              ),
              items: const [
                'char_m',
                'char_f',
                'char_n',
                'skill',
                'org',
                'realm',
                'term',
              ]
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(TranslationPromptCodec.genderDisplayLabel(t)),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedType = v);
              },
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Lưu thêm vào Từ điển Offline toàn cục',
                style: TextStyle(fontSize: 13),
              ),
              subtitle: const Text(
                'Tự ghi vào Names.txt / VietPhrase.txt để áp dụng cho mọi truyện (0 đồng API)',
                style: TextStyle(fontSize: 11.5),
              ),
              value: _saveToOfflineDict,
              onChanged: (v) => setState(() => _saveToOfflineDict = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            src: _srcCtrl.text,
            vi: _viCtrl.text,
            type: _selectedType,
            saveToOfflineDict: _saveToOfflineDict,
          )),
          child: const Text('Khóa lại'),
        ),
      ],
    );
  }
}

class _RetranslateParagraphDialog extends StatefulWidget {
  const _RetranslateParagraphDialog({
    required this.paragraphNumber,
    required this.currentVi,
    required this.rawParagraph,
  });

  final int paragraphNumber;
  final String currentVi;
  final String? rawParagraph;

  @override
  State<_RetranslateParagraphDialog> createState() =>
      _RetranslateParagraphDialogState();
}

class _RetranslateParagraphDialogState
    extends State<_RetranslateParagraphDialog> {
  final _noteCtrl = TextEditingController();

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Dịch lại đoạn [${widget.paragraphNumber}]'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Bản dịch hiện tại:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(widget.currentVi, style: const TextStyle(fontSize: 13)),
            if (widget.rawParagraph != null) ...[
              const SizedBox(height: 10),
              const Text(
                'Đoạn gốc:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                widget.rawParagraph!,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                labelText: 'Ghi chú sửa cho AI (tùy chọn)',
                hintText: 'Vd: Nhân vật A là nam, dùng "hắn"; dịch mượt hơn',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(_noteCtrl.text),
          icon: const Icon(Icons.auto_fix_high, size: 16),
          label: const Text('Dịch lại đoạn này'),
        ),
      ],
    );
  }
}
