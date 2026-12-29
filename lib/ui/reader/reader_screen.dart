import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/openai_compatible_engine.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/translation_pipeline.dart';
import '../theme/app_theme.dart';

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

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  final _scrollController = ScrollController();
  late String _activeChapterId;
  List<ChapterRecord> _chapters = const [];
  ChapterContentRecord? _content;
  String _renderedText = '';
  String _sourceLang = 'zh';
  String? _fetchError;
  bool _loading = true;
  bool _translating = false;
  double _progress = 0.0;

  @override
  void initState() {
    super.initState();
    _activeChapterId = widget.chapterId;
    _scrollController.addListener(_onScroll);
    _loadChapter(_activeChapterId);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return;
    final pct = (_scrollController.offset / max).clamp(0.0, 1.0);
    if ((pct - _progress).abs() >= 0.02) {
      setState(() => _progress = pct);
    }
  }

  Future<void> _loadChapter(
    String chapterId, {
    bool forceFetch = false,
  }) async {
    setState(() {
      _loading = true;
      _fetchError = null;
    });
    final repo = ref.read(bookRepositoryProvider);
    final chapters = await repo.listChapters(widget.bookId);
    final book = await repo.getBook(widget.bookId);
    var content = await repo.getChapterContent(chapterId);

    var sourceLang = _sourceLang;
    String? fetchError;
    if (book?.sourceId != null) {
      final source = await ref
          .read(sourceRepoManagerProvider)
          .getSourceById(book!.sourceId!);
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
            content = await repo.getChapterContent(chapterId);
          } on CloudflareBlockedException catch (e) {
            fetchError = e.message;
          } catch (e) {
            fetchError = 'Không thể tải nội dung chương: $e';
          }
        }
      }
    }

    var rendered = '';
    if (content != null) {
      rendered = await repo.getRenderedChapterText(
        chapterId: content.chapter.id,
        sourceText: content.displayText,
        bookId: widget.bookId,
      );
      await repo.saveReadingProgress(
        bookId: widget.bookId,
        chapterId: content.chapter.id,
        chapterIdx: content.chapter.idx,
        scrollPercent: 0.0,
      );
      ref.invalidate(historyBooksProvider);
    }

    if (!mounted) return;
    setState(() {
      _activeChapterId = chapterId;
      _chapters = chapters;
      _content = content;
      _renderedText = rendered;
      _sourceLang = sourceLang;
      _fetchError = fetchError;
      _progress = 0.0;
      _loading = false;
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  int get _currentIndex =>
      _chapters.indexWhere((c) => c.id == _activeChapterId);

  Future<void> _translateCurrentChapter() async {
    final content = _content;
    if (content == null || content.rawText.trim().isEmpty || _translating) {
      return;
    }

    final aiConfig = await ref.read(secureAiKeyStoreProvider).loadActiveConfig();
    if (!aiConfig.hasApiKey && aiConfig.providerKind != AiProviderKind.ollama) {
      if (!mounted) return;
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

    setState(() => _translating = true);
    try {
      final repo = ref.read(bookRepositoryProvider);
      final glossary = await repo.listGlossaryTerms(widget.bookId);
      final preset = AiProviderPreset.onboardingPresets.firstWhere(
        (p) => p.kind == aiConfig.providerKind,
        orElse: () => AiProviderPreset.onboardingPresets.first,
      );
      final engine = OpenAiCompatibleEngine(
        preset: preset,
        apiKey: aiConfig.apiKey,
        baseUrlOverride: aiConfig.baseUrl,
        modelOverride: aiConfig.model,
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
          sourceLang: _sourceLang,
          glossary: glossary,
        ),
      );

      await repo.saveTranslation(
        bookId: widget.bookId,
        chapterId: content.chapter.id,
        result: result,
      );
      await _loadChapter(content.chapter.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Dịch AI thất bại: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _translating = false);
      }
    }
  }

  void _goRelativeChapter(int delta) {
    final idx = _currentIndex;
    if (idx < 0) return;
    final next = idx + delta;
    if (next >= 0 && next < _chapters.length) {
      _loadChapter(_chapters[next].id);
    }
  }

  List<String> _paginateText(String text, {int charsPerPage = 900}) {
    if (text.trim().isEmpty) return const ['(Chương chưa có nội dung)'];
    final paragraphs = text.split(RegExp(r'\n+'));
    final pages = <String>[];
    final buf = StringBuffer();
    for (final p in paragraphs) {
      if (buf.length + p.length > charsPerPage && buf.isNotEmpty) {
        pages.add(buf.toString().trim());
        buf.clear();
      }
      buf.writeln(p);
      buf.writeln();
    }
    if (buf.isNotEmpty) pages.add(buf.toString().trim());
    return pages.isEmpty ? const ['(Chương chưa có nội dung)'] : pages;
  }

  void _openOverlaySheet({int initialTab = 0}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => _ReaderOverlaySheet(
        initialTab: initialTab,
        chapterTitle: _content?.displayTitle ?? '',
        canPrev: _currentIndex > 0,
        canNext: _currentIndex >= 0 && _currentIndex < _chapters.length - 1,
        onPrev: () {
          Navigator.pop(sheetCtx);
          _goRelativeChapter(-1);
        },
        onNext: () {
          Navigator.pop(sheetCtx);
          _goRelativeChapter(1);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(readerSettingsProvider);
    final theme = settings.colorTheme;
    final title = _content?.displayTitle ?? 'Đang tải...';
    final percentText = '${(_progress * 100).round()}%';

    return Scaffold(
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
                  Text(
                    percentText,
                    style: TextStyle(color: theme.muted, fontSize: 12),
                  ),
                  if (_translating)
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
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _openOverlaySheet(initialTab: 0),
                      child: settings.isPagedMode
                          ? _buildPagedBody(settings, theme, title)
                          : _buildScrollBody(settings, theme, title),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScrollBody(
    ReaderSettings settings,
    ReaderColorTheme theme,
    String title,
  ) {
    return SelectionArea(
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                color: theme.foreground,
                fontSize: settings.fontSize + 4,
                fontWeight: FontWeight.bold,
                fontFamily: settings.fontFamily,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              _renderedText.isNotEmpty
                  ? _renderedText
                  : (_fetchError ?? '(Chương chưa tải nội dung)'),
              style: TextStyle(
                color: theme.foreground,
                fontSize: settings.fontSize,
                height: settings.lineHeight,
                fontFamily: settings.fontFamily,
              ),
            ),
            if (_fetchError != null || _renderedText.isEmpty) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () =>
                    _loadChapter(_activeChapterId, forceFetch: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Thử tải lại chương'),
              ),
            ],
            const SizedBox(height: 32),
            Row(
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
          ],
        ),
      ),
    );
  }

  Widget _buildPagedBody(
    ReaderSettings settings,
    ReaderColorTheme theme,
    String title,
  ) {
    final pages = _paginateText(_renderedText);
    return PageView.builder(
      itemCount: pages.length,
      onPageChanged: (index) {
        setState(() {
          _progress = pages.length <= 1 ? 1.0 : index / (pages.length - 1);
        });
      },
      itemBuilder: (context, index) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (index == 0) ...[
                  Text(
                    title,
                    style: TextStyle(
                      color: theme.foreground,
                      fontSize: settings.fontSize + 4,
                      fontWeight: FontWeight.bold,
                      fontFamily: settings.fontFamily,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                Text(
                  pages[index],
                  style: TextStyle(
                    color: theme.foreground,
                    fontSize: settings.fontSize,
                    height: settings.lineHeight,
                    fontFamily: settings.fontFamily,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ReaderOverlaySheet extends ConsumerWidget {
  const _ReaderOverlaySheet({
    required this.initialTab,
    required this.chapterTitle,
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
  });

  final int initialTab;
  final String chapterTitle;
  final bool canPrev;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(readerSettingsProvider);
    final notifier = ref.read(readerSettingsProvider.notifier);

    return DefaultTabController(
      length: 2,
      initialIndex: initialTab,
      child: SafeArea(
        child: SizedBox(
          height: 360,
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
                    // Tab 1: Thông tin & Điều hướng chương
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                        ],
                      ),
                    ),
                    // Tab 2: Cài đặt (Chế độ đọc, Cỡ chữ, 8 màu nền, 7 font SIL OFL 1.1)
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
                        const SizedBox(height: 12),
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
                                onChanged: notifier.setFontSize,
                              ),
                            ),
                            Text('${settings.fontSize.round()}'),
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
