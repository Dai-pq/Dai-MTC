import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/ai/translation_engine_factory.dart';
import '../../core/exporter/epub_exporter.dart';
import '../../core/parser/source_http_client.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/translation_pipeline.dart';
import '../../core/translator/vietphrase_engine.dart';
import '../settings/cloudflare_verify_screen.dart';
import '../widgets/book_cover_image.dart';

class BookDetailScreen extends ConsumerStatefulWidget {
  const BookDetailScreen({required this.bookId, super.key});

  final String bookId;

  @override
  ConsumerState<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends ConsumerState<BookDetailScreen> {
  /// Cache RAM giới hạn LRU (100 mục, PERF-06) cho bản dịch văn án (0 đổi DB, 0 đốt token khi mở lại).
  static const int _maxIntroCacheEntries = 100;
  static final Map<String, String> _introTranslationCache = {};

  static void _putIntroCache(String key, String value) {
    _introTranslationCache.remove(key);
    _introTranslationCache[key] = value;
    while (_introTranslationCache.length > _maxIntroCacheEntries) {
      _introTranslationCache.remove(_introTranslationCache.keys.first);
    }
  }

  BookRecord? _book;
  List<ChapterRecord> _chapters = const [];
  Map<String, String> _translatedTitles = const {};
  String _sourceLang = 'vi';
  bool _loading = true;
  bool _syncingToc = false;
  CancelToken? _tocSyncCancelToken;
  bool _translatingIntro = false;
  bool _exportingEpub = false;
  bool _showTranslatedIntro = true;
  String? _syncError;
  bool _reverseToc = false;
  bool _autoSyncedOnce = false;
  bool _reloadInFlight = false;
  bool _reloadQueued = false;

  @override
  void initState() {
    super.initState();
    unawaited(_scheduleReload());
  }

  @override
  void dispose() {
    _tocSyncCancelToken?.cancel('BookDetailScreen disposed');
    _tocSyncCancelToken = null;
    super.dispose();
  }

  Future<void> _scheduleReload() async {
    if (!mounted) return;
    if (_reloadInFlight) {
      _reloadQueued = true;
      return;
    }
    _reloadInFlight = true;
    try {
      do {
        _reloadQueued = false;
        await _load();
      } while (mounted && _reloadQueued);
    } finally {
      _reloadInFlight = false;
      _reloadQueued = false;
    }
  }

  Future<void> _load() async {
    final repo = ref.read(bookRepositoryProvider);
    final book = await repo.getBook(widget.bookId);
    final chapters = book != null
        ? await repo.listChapters(widget.bookId)
        : const <ChapterRecord>[];
    final translatedTitles = book != null
        ? await repo.listTranslatedTitlesByBookId(widget.bookId)
        : const <String, String>{};
    var sourceLang = 'vi';
    if (book?.sourceId != null) {
      final src = await ref
          .read(sourceRepoManagerProvider)
          .getSourceById(book!.sourceId!);
      if (src != null) sourceLang = src.lang.toLowerCase();
    }
    if (!mounted) return;
    setState(() {
      _book = book;
      _chapters = chapters;
      _translatedTitles = translatedTitles;
      _sourceLang = sourceLang;
      _loading = false;
    });

    if (!_autoSyncedOnce &&
        book != null &&
        chapters.isEmpty &&
        !book.isPendingMatch &&
        book.sourceId != null &&
        book.url != null &&
        book.url!.isNotEmpty) {
      _autoSyncedOnce = true;
      final source = await ref
          .read(sourceRepoManagerProvider)
          .getSourceById(book.sourceId!);
      if (source != null && mounted) {
        await _syncTocFromSource(showFeedback: false);
      }
    }
  }

  String _introCacheKey(BookRecord book) =>
      '${book.id}_${book.intro.trim().hashCode}';

  Future<void> _translateIntroOnDemand() async {
    final book = _book;
    if (book == null || book.intro.trim().isEmpty || _translatingIntro) return;
    final cacheKey = _introCacheKey(book);
    if (_introTranslationCache.containsKey(cacheKey)) {
      setState(() => _showTranslatedIntro = true);
      return;
    }

    try {
      setState(() => _translatingIntro = true);
      final aiConfig =
          await ref.read(secureAiKeyStoreProvider).loadEffectiveConfig();
      if (!mounted) return;
      if (!aiConfig.hasApiKey &&
          TranslationEngineFactory.requiresApiKeyFor(aiConfig.providerKind)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Chưa thiết lập API Key AI để dịch giới thiệu.'),
            action: SnackBarAction(
              label: 'Thiết lập AI',
              onPressed: () => context.push('/settings/ai-setup'),
            ),
          ),
        );
        return;
      }

      final repo = ref.read(bookRepositoryProvider);
      final styleLevel = await repo.getTranslationStyleLevel();
      final engine = await TranslationEngineFactory.create(
        aiConfig,
        dio: ref.read(aiDioProvider),
      );
      final pipeline = TranslationPipeline(engine: engine);
      final introParas = book.intro
          .split(RegExp(r'\r?\n+'))
          .where((p) => p.trim().isNotEmpty)
          .toList();
      final res = await pipeline.translateChapter(
        TranslationRequest(
          rawTitle: book.title,
          paragraphs: introParas,
          sourceLang: _sourceLang,
          genreHint: book.genre.trim().isNotEmpty ? book.genre.trim() : null,
          styleLevel: styleLevel,
        ),
      );
      final translated = res.paragraphs.join('\n\n').trim();
      if (translated.isNotEmpty && mounted) {
        setState(() {
          _putIntroCache(cacheKey, translated);
          _showTranslatedIntro = true;
        });
      }
    } catch (e) {
      if (mounted) {
        final formatted = AiErrorFormatter.formatAiError(e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(formatted.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _translatingIntro = false);
    }
  }

  Future<void> _syncTocFromSource({bool showFeedback = true}) async {
    final book = _book;
    if (book == null || !mounted) return;
    if (book.isPendingMatch ||
        book.sourceId == null ||
        book.url == null ||
        book.url!.isEmpty) {
      if (showFeedback && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Truyện chưa gắn nguồn. Hãy bấm "Tìm nguồn" trước.'),
          ),
        );
      }
      return;
    }

    _tocSyncCancelToken?.cancel('TOC sync replaced');
    final token = CancelToken();
    _tocSyncCancelToken = token;

    try {
      setState(() {
        _syncingToc = true;
        _syncError = null;
      });
      final source = await ref
          .read(sourceRepoManagerProvider)
          .getSourceById(book.sourceId!);
      if (token.isCancelled || !mounted) return;
      if (source == null) {
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Không tìm thấy cấu hình nguồn "${book.sourceId}".'),
            ),
          );
        }
        return;
      }

      final repo = ref.read(bookRepositoryProvider);
      final service = ref.read(sourceServiceProvider);
      final fetched = await service.syncBookDetailAndToc(
        bookRepo: repo,
        source: source,
        book: book,
        cancelToken: token,
        onProgress: (_) {
          if (!token.isCancelled && mounted) unawaited(_scheduleReload());
        },
      );
      if (token.isCancelled || !mounted) return;
      ref.read(bookTocVersionProvider(book.id).notifier).state++;
      ref.invalidate(historyBooksProvider);
      ref.invalidate(bookmarkedBooksProvider);
      await _scheduleReload();
      if (showFeedback && !token.isCancelled && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã cập nhật ${fetched.chapters.length} chương.'),
          ),
        );
      }
    } on SourceFetchCancelledException {
      // Hủy đồng bộ không phải lỗi nguồn và không hiển thị SnackBar.
    } on CloudflareBlockedException catch (e) {
      if (!token.isCancelled && mounted) {
        setState(() => _syncError = e.message);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            action: SnackBarAction(
              label: 'Xác minh',
              onPressed: () async {
                final ok = await CloudflareVerifyScreen.open(
                  context,
                  sourceId: e.sourceId,
                  url: e.url.toString(),
                );
                if (ok && mounted) {
                  await _syncTocFromSource(showFeedback: showFeedback);
                }
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (!token.isCancelled && mounted) {
        final friendly = AiErrorFormatter.formatSourceError(e);
        setState(() => _syncError = friendly);
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(friendly)),
          );
        }
      }
    } finally {
      if (mounted && identical(_tocSyncCancelToken, token)) {
        setState(() => _syncingToc = false);
      }
    }
  }

  Future<void> _reloadBookOnly() async {
    final updated =
        await ref.read(bookRepositoryProvider).getBook(widget.bookId);
    if (!mounted) return;
    setState(() => _book = updated);
  }

  Future<void> _toggleBookmark() async {
    final book = _book;
    if (book == null) return;
    await ref
        .read(bookRepositoryProvider)
        .toggleBookmark(book.id, !book.inBookmark);
    ref.invalidate(bookmarkedBooksProvider);
    await _reloadBookOnly();
  }

  Future<void> _toggleNotify() async {
    final book = _book;
    if (book == null) return;
    final next = !book.notifyEnabled;
    await ref.read(bookRepositoryProvider).toggleNotify(book.id, next);
    await _reloadBookOnly();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            next
                ? 'Đã bật thông báo khi có chương mới.'
                : 'Đã tắt thông báo chương mới cho truyện này.',
          ),
        ),
      );
    }
  }

  Future<void> _openPrimaryChapter() async {
    if (_chapters.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chưa có danh sách chương để đọc.')),
      );
      return;
    }
    final lastIdx = _book?.lastReadChapterIdx ?? 0;
    ChapterRecord? exact;
    for (final c in _chapters) {
      if (c.idx == lastIdx) {
        exact = c;
        break;
      }
    }
    final ChapterRecord target;
    if (exact != null) {
      target = exact;
    } else if (lastIdx > 0) {
      target =
          lastIdx > _chapters.last.idx ? _chapters.last : _chapters.first;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            content: Text(
              'Chương $lastIdx chưa có trong ${_chapters.length} chương đã tải. '
              'Đang mở chương gần nhất (${target.title}); hãy cập nhật thêm mục lục nếu cần.',
            ),
          ),
        );
    } else {
      target = _chapters.first;
    }
    await context.push('/reader/${widget.bookId}/${target.id}');
    if (mounted) await _scheduleReload();
  }

  Future<void> _promptAndEnqueueTranslate() async {
    final book = _book;
    if (book == null) return;
    if (book.isPendingMatch || book.sourceId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hãy ghép nguồn truyện trước khi dịch.')),
      );
      return;
    }

    final aiCfg = ref.read(savedAiConfigProvider).valueOrNull;
    final isOfflineFilter = aiCfg == null ||
        aiCfg.providerKind == AiProviderKind.vietphraseOffline;
    var selectedLimit = 20;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          const avgInPerCh = 3000;
          const avgOutPerCh = 4700;
          final estIn = selectedLimit * avgInPerCh;
          final estOut = selectedLimit * avgOutPerCh;
          final estTotal = estIn + estOut;
          return AlertDialog(
            title: Text(
              isOfflineFilter
                  ? 'Xác nhận tải & lọc Offline'
                  : 'Xác nhận tải & dịch AI',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Chọn số chương cho phiên hàng đợi:'),
                const SizedBox(height: 10),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 5, label: Text('5 chương')),
                    ButtonSegment(value: 20, label: Text('20 chương')),
                    ButtonSegment(value: 50, label: Text('50 chương')),
                  ],
                  selected: {selectedLimit},
                  onSelectionChanged: (s) =>
                      setDialogState(() => selectedLimit = s.first),
                ),
                const SizedBox(height: 14),
                if (isOfflineFilter)
                  const Text(
                    'Chế độ Bộ lọc dịch Offline (VietPhrase / Luật Nhân):\n'
                    '• Chi phí API: 0 đồng (0 token)\n'
                    '• Không giới hạn tốc độ RPM hay lỗi HTTP 429 từ AI.',
                    style: TextStyle(fontSize: 13, height: 1.45),
                  )
                else ...[
                  Text(
                    'Ước tính (~3.000 chữ Hán/chương):\n'
                    '• Input: ~${(estIn / 1000).round()}k token\n'
                    '• Output: ~${(estOut / 1000).round()}k token\n'
                    '• Tổng: ~${(estTotal / 1000).round()}k token',
                    style: const TextStyle(fontSize: 13, height: 1.45),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Lưu ý: Gói miễn phí Gemini có giới hạn lượt/phút (có thể gặp HTTP 429 khi dịch nhiều chương liên tục).',
                    style: TextStyle(fontSize: 12, color: Colors.amber.shade300),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text('Tạo hàng đợi ($selectedLimit ch.)'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed == true && mounted) {
      await _enqueueBatch('translate', limit: selectedLimit);
    }
  }

  Future<void> _exportBookEpub() async {
    final book = _book;
    if (book == null || _exportingEpub) return;
    setState(() => _exportingEpub = true);
    try {
      final res = await EpubExporter.exportBookToFile(
        repo: ref.read(bookRepositoryProvider),
        bookId: book.id,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(
            'Đã xuất EPUB (${res.chapterCount} chương): ${res.savedFilePath ?? res.suggestedFileName}',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AiErrorFormatter.formatActionError(
                e,
                fallbackPrefix: 'Không xuất được EPUB',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingEpub = false);
    }
  }

  Future<void> _enqueueBatch(String action, {int limit = 20}) async {
    final book = _book;
    if (book == null) return;
    if (book.isPendingMatch || book.sourceId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Hãy ghép nguồn truyện trước khi tải.')),
      );
      return;
    }
    try {
      final coordinator = ref.read(queueCoordinatorProvider);
      final sessionId = await coordinator.enqueueBookChapters(
        bookId: book.id,
        action: action,
        limit: limit,
      );
      if (!mounted) return;
      final router = GoRouter.of(context);
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Đã tạo phiên hàng đợi $sessionId.'),
          action: SnackBarAction(
            label: 'Mở hàng đợi',
            onPressed: () => router.push('/queue'),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AiErrorFormatter.formatActionError(
                e,
                fallbackPrefix: 'Không tạo được hàng đợi',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final book = _book;
    if (book == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chi Tiết Truyện')),
        body: const Center(child: Text('Không tìm thấy truyện.')),
      );
    }

    final autoConvert = ref.watch(autoConvertMetadataProvider);
    final offlineDict = autoConvert
        ? ref.watch(vietPhraseDictionaryProvider).valueOrNull
        : null;
    final displayBookTitle =
        offlineDict != null ? offlineDict.translateMetadata(book.title) : book.title;
    final displayAuthor = offlineDict != null && book.author.isNotEmpty
        ? offlineDict.translateMetadata(book.author)
        : book.author;
    final hasCjkIntro =
        book.intro.trim().isNotEmpty && VietPhraseDictionary.containsCjk(book.intro);
    final offlineConvertedIntro = (offlineDict != null && hasCjkIntro)
        ? book.intro
            .split(RegExp(r'\r?\n+'))
            .where((p) => p.trim().isNotEmpty)
            .map((p) => offlineDict.translateMetadata(p))
            .join('\n\n')
        : null;
    final cachedIntro = _introTranslationCache[_introCacheKey(book)];
    final effectiveTranslatedIntro = cachedIntro ?? offlineConvertedIntro;
    final aiCfg = ref.watch(savedAiConfigProvider).valueOrNull;
    final canRunAiIntro = aiCfg != null &&
        aiCfg.providerKind != AiProviderKind.vietphraseOffline &&
        (aiCfg.hasApiKey ||
            !TranslationEngineFactory.requiresApiKeyFor(aiCfg.providerKind));

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverAppBar(
              expandedHeight: 228,
              pinned: true,
              title: Text(
                displayBookTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                IconButton(
                  tooltip: 'Tìm trong truyện',
                  icon: const Icon(Icons.search),
                  onPressed: () => context.push('/book/${book.id}/search'),
                ),
                IconButton(
                  tooltip: book.notifyEnabled
                      ? 'Tắt thông báo chương mới'
                      : 'Bật thông báo chương mới',
                  icon: Icon(
                    book.notifyEnabled
                        ? Icons.notifications_active
                        : Icons.notifications_none,
                  ),
                  onPressed: _toggleNotify,
                ),
                IconButton(
                  tooltip: 'Glossary của truyện',
                  icon: const Icon(Icons.book_outlined),
                  onPressed: () => context.push('/glossary/${book.id}'),
                ),
                IconButton(
                  tooltip: 'Thay thế chữ lỗi',
                  icon: const Icon(Icons.find_replace),
                  onPressed: () => context.push('/replace-rules/${book.id}'),
                ),
              ],
              flexibleSpace: FlexibleSpaceBar(
                background: Container(
                  padding: const EdgeInsets.fromLTRB(16, 72, 16, 54),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Theme.of(context).colorScheme.surface,
                        Theme.of(context).scaffoldBackgroundColor,
                      ],
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      BookCoverImage(
                        coverUrl: book.coverUrl,
                        sourceId: book.sourceId,
                        width: 64,
                        height: 84,
                        borderRadius: 8,
                        iconSize: 30,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayBookTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              displayAuthor.isNotEmpty
                                  ? 'Tác giả: $displayAuthor'
                                  : 'Tác giả: Chưa rõ',
                              style: TextStyle(
                                color: Colors.grey.shade400,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${book.totalChapters} chương • ${book.status == 'completed' ? 'Hoàn thành' : 'Đang ra'}',
                              style: TextStyle(
                                color: Colors.grey.shade400,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              bottom: const TabBar(
                isScrollable: true,
                tabs: [
                  Tab(text: 'Giới Thiệu'),
                  Tab(text: 'D.S Chương'),
                  Tab(text: 'Cấu hình Dịch'),
                ],
              ),
            ),
          ],
          body: TabBarView(
            children: [
              // 1. Giới Thiệu
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (book.isPendingMatch)
                    Card(
                      color: Colors.amber.withValues(alpha: 0.14),
                      child: ListTile(
                        leading: const Icon(Icons.link_off, color: Colors.amber),
                        title: const Text('Truyện nhập từ Novel Fever chưa ghép nguồn'),
                        subtitle: const Text(
                          'Tìm trên nguồn đã cài để ghép tự động và giữ nguyên chương đang đọc.',
                        ),
                        trailing: FilledButton.tonal(
                          onPressed: () {
                            final q = Uri.encodeQueryComponent(book.title);
                            context.push('/search?q=$q&bindBookId=${book.id}');
                          },
                          child: const Text('Tìm nguồn'),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  if ((_sourceLang != 'vi' || hasCjkIntro) &&
                      book.intro.trim().isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (effectiveTranslatedIntro != null)
                            SegmentedButton<bool>(
                              segments: [
                                ButtonSegment(
                                  value: true,
                                  label: Text(
                                    cachedIntro != null ? 'Bản dịch' : 'Đã lọc (0đ)',
                                  ),
                                ),
                                const ButtonSegment(
                                  value: false,
                                  label: Text('Bản gốc'),
                                ),
                              ],
                              selected: {_showTranslatedIntro},
                              onSelectionChanged: (s) => setState(
                                () => _showTranslatedIntro = s.first,
                              ),
                            ),
                          if (cachedIntro == null &&
                              (effectiveTranslatedIntro == null || canRunAiIntro))
                            FilledButton.tonalIcon(
                              onPressed: _translatingIntro
                                  ? null
                                  : _translateIntroOnDemand,
                              icon: _translatingIntro
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.translate, size: 16),
                              label: Text(
                                _translatingIntro
                                    ? 'Đang dịch giới thiệu...'
                                    : (effectiveTranslatedIntro != null
                                        ? 'Dịch lại bằng AI'
                                        : 'Dịch giới thiệu'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  Text(
                    book.intro.isNotEmpty
                        ? ((_showTranslatedIntro &&
                                effectiveTranslatedIntro != null)
                            ? effectiveTranslatedIntro
                            : book.intro)
                        : 'Chưa có mô tả cho truyện này.',
                    style: const TextStyle(height: 1.6),
                  ),
                ],
              ),
              // 2. D.S Chương
              Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Tổng ${_chapters.length} chương'),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_syncingToc)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            else
                              IconButton(
                                tooltip: 'Cập nhật mục lục',
                                icon: const Icon(Icons.refresh, size: 20),
                                onPressed: () => _syncTocFromSource(),
                              ),
                            TextButton.icon(
                              onPressed: () =>
                                  setState(() => _reverseToc = !_reverseToc),
                              icon: const Icon(Icons.swap_vert, size: 18),
                              label: Text(_reverseToc ? 'Mới nhất' : 'Cũ nhất'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_syncError != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        _syncError!,
                        style: const TextStyle(color: Colors.amber, fontSize: 12),
                      ),
                    ),
                  const Divider(height: 1),
                  Expanded(
                    child: _chapters.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _syncingToc
                                      ? 'Đang tải mục lục từ nguồn...'
                                      : 'Chưa có mục lục chương.',
                                ),
                                if (!_syncingToc && !book.isPendingMatch) ...[
                                  const SizedBox(height: 10),
                                  OutlinedButton.icon(
                                    onPressed: () => _syncTocFromSource(),
                                    icon: const Icon(Icons.cloud_download_outlined),
                                    label: const Text('Tải mục lục từ nguồn'),
                                  ),
                                ],
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: _chapters.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (context, i) {
                              final ch = _chapters[
                                  _reverseToc ? _chapters.length - 1 - i : i];
                              final isCurrent =
                                  ch.idx == book.lastReadChapterIdx;
                              final displayTitle = _translatedTitles[ch.id] ??
                                  (offlineDict != null
                                      ? offlineDict.translateMetadata(ch.title)
                                      : ch.title);
                              return ListTile(
                                dense: true,
                                title: Text(
                                  displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isCurrent
                                        ? Theme.of(context).colorScheme.primary
                                        : null,
                                    fontWeight: isCurrent
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                  ),
                                ),
                                trailing: Icon(
                                  ch.contentStatus == 'empty'
                                      ? Icons.cloud_download_outlined
                                      : Icons.check_circle_outline,
                                  size: 16,
                                  color: Colors.grey,
                                ),
                                onTap: () async {
                                  await context
                                      .push('/reader/${book.id}/${ch.id}');
                                  if (mounted) await _scheduleReload();
                                },
                              );
                            },
                          ),
                  ),
                ],
              ),
              // 3. Cấu hình Dịch
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ListTile(
                    leading: const Icon(Icons.cloud_download_outlined),
                    title: const Text('Tải sẵn 20 chương tiếp theo'),
                    subtitle: const Text(
                      'Thêm vào hàng đợi lưu cục bộ (0 token AI)',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _enqueueBatch('fetch'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.translate),
                    title: const Text('Tải & Dịch AI hàng loạt'),
                    subtitle: const Text(
                      'Chọn 5 / 20 / 50 chương kèm ước tính token trước khi chạy',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _promptAndEnqueueTranslate,
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.find_replace),
                    title: const Text('Quy tắc thay thế chữ lỗi'),
                    subtitle: const Text(
                      'Sửa lỗi tên riêng / xưng hô không phá hủy bản gốc (Non-destructive)',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/replace-rules/${book.id}'),
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.swap_horiz),
                    title: const Text('Đổi nguồn truyện (giữ nguyên tiến độ)'),
                    subtitle: const Text(
                      'Chuyển sang nguồn khác khi nguồn cũ chết/chậm mà vẫn giữ chương đang đọc & Glossary',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      final q = Uri.encodeQueryComponent(book.title);
                      context.push('/search?q=$q&bindBookId=${book.id}');
                    },
                  ),
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.menu_book_outlined),
                    title: const Text('Xuất tệp EPUB 3.0 offline'),
                    subtitle: const Text(
                      'Đóng gói các chương đã tải/dịch (có áp quy tắc thay chữ, không sửa bản gốc)',
                    ),
                    trailing: _exportingEpub
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined),
                    onTap: _exportingEpub ? null : _exportBookEpub,
                  ),
                ],
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _toggleBookmark,
                  icon: Icon(
                    book.inBookmark ? Icons.bookmark : Icons.bookmark_border,
                  ),
                  label: Text(book.inBookmark ? 'Đã đánh dấu' : 'Đánh dấu'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openPrimaryChapter,
                    icon: const Icon(Icons.menu_book),
                    label: Text(
                      book.lastReadChapterIdx > 0
                          ? 'Đọc tiếp (Ch. ${book.lastReadChapterIdx})'
                          : 'Đọc ngay',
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
}
