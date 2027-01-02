import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/parser/source_http_client.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../core/storage/stable_id.dart';
import '../widgets/book_cover_image.dart';
import '../widgets/book_filter_sheet.dart';

/// Màn hình Tìm Kiếm đa nguồn + chế độ ghép nguồn cho truyện `pending_match`.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({
    this.initialQuery,
    this.bindBookId,
    super.key,
  });

  final String? initialQuery;
  final String? bindBookId;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final TextEditingController _queryController;
  CancelToken? _searchCancelToken;
  String? _selectedSourceId;
  BookFilterCriteria _filter = const BookFilterCriteria();
  bool _searching = false;
  bool _hasSearched = false;
  MultiSourceSearchResult _result = const MultiSourceSearchResult(items: []);
  Map<String, String> _sourceNames = const {};
  Map<String, String> _sourceLangs = const {};

  bool get _isBindMode =>
      widget.bindBookId != null && widget.bindBookId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialQuery ?? '');
    if (_queryController.text.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSearch();
      });
    }
  }

  @override
  void dispose() {
    _searchCancelToken?.cancel('SearchScreen disposed');
    _searchCancelToken = null;
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final query = _queryController.text.trim();
    if (query.isEmpty || !mounted) return;

    _searchCancelToken?.cancel('Search replaced');
    final token = CancelToken();
    _searchCancelToken = token;

    try {
      final sources = await ref.read(sourceRepoManagerProvider).listSources(
            enabledOnly: true,
          );
      if (token.isCancelled || !mounted) return;
      final targets = _selectedSourceId == null
          ? sources
          : sources.where((s) => s.id == _selectedSourceId).toList();

      setState(() {
        _searching = true;
        _hasSearched = true;
        _sourceNames = {for (final s in sources) s.id: s.name};
        _sourceLangs = {for (final s in sources) s.id: s.lang};
      });

      final res = await ref.read(sourceServiceProvider).searchAcrossSources(
            targets,
            query,
            cancelToken: token,
          );
      if (token.isCancelled || !mounted) return;
      setState(() => _result = res);
    } on SourceFetchCancelledException {
      // Rời màn hình hoặc tìm kiếm mới không cần thông báo lỗi.
    } finally {
      if (mounted && identical(_searchCancelToken, token)) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _selectItem(ExploreBookItem item) async {
    try {
      final repo = ref.read(bookRepositoryProvider);
      if (_isBindMode) {
        final resolvedBookId = await repo.bindPendingBook(
          bookId: widget.bindBookId!,
          sourceId: item.sourceId,
          url: item.url,
          title: item.title,
          author: item.author,
          coverUrl: item.coverUrl,
          genre: item.genre,
          status: item.status,
          intro: item.intro,
        );
        ref.read(bookTocVersionProvider(widget.bindBookId!).notifier).state++;
        if (resolvedBookId != widget.bindBookId) {
          ref.read(bookTocVersionProvider(resolvedBookId).notifier).state++;
        }
        ref.invalidate(historyBooksProvider);
        ref.invalidate(bookmarkedBooksProvider);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã ghép nguồn cho "${item.title}". Đang mở chi tiết...'),
          ),
        );
        context.pushReplacement('/book/$resolvedBookId');
        return;
      }

      final bookId = stableBookId(item.sourceId, item.url);
      final resolvedBookId = await repo.upsertBookPreservingState(
        BookRecord(
          id: bookId,
          sourceId: item.sourceId,
          url: item.url,
          bookIdentityKey:
              '${item.title.toLowerCase().trim()}|${item.author.toLowerCase().trim()}',
          title: item.title,
          author: item.author,
          coverUrl: item.coverUrl,
          intro: item.intro,
          genre: item.genre,
          status: item.status,
          rating: item.rating,
          totalChapters: item.totalChapters,
        ),
      );
      if (mounted) {
        await context.push('/book/$resolvedBookId');
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể lưu truyện. Vui lòng thử lại.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final sourcesAsync = ref.watch(enabledSourcesProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(_isBindMode ? 'Ghép / Đổi nguồn truyện' : 'Tìm kiếm truyện'),
        actions: [
          IconButton(
            tooltip: 'Bộ lọc nâng cao',
            icon: Badge(
              isLabelVisible: _filter.isActive,
              label: Text('${_filter.activeCount}'),
              child: const Icon(Icons.filter_list),
            ),
            onPressed: () async {
              final next = await BookFilterSheet.show(
                context,
                initial: _filter,
              );
              if (next != null && mounted) {
                setState(() => _filter = next);
              }
            },
          ),
        ],
      ),
      body: sourcesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Lỗi tải nguồn: $e')),
        data: (sources) {
          if (sources.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.search_off, size: 52),
                    const SizedBox(height: 12),
                    const Text(
                      'Chưa có nguồn truyện nào được bật để tìm kiếm.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => context.push('/settings/sources'),
                      icon: const Icon(Icons.add),
                      label: const Text('Thêm kho nguồn (JSON)'),
                    ),
                  ],
                ),
              ),
            );
          }

          return Column(
            children: [
              if (_isBindMode)
                Container(
                  width: double.infinity,
                  color: Colors.amber.withValues(alpha: 0.14),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: const Row(
                    children: [
                      Icon(Icons.link, color: Colors.amber, size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Chọn đúng truyện bên dưới để ghép nguồn và giữ nguyên chương đang đọc.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _runSearch(),
                        decoration: InputDecoration(
                          hintText: 'Nhập tên truyện hoặc tác giả...',
                          prefixIcon: const Icon(Icons.search),
                          border: const OutlineInputBorder(),
                          isDense: true,
                          suffixIcon: _queryController.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 18),
                                  onPressed: () {
                                    _queryController.clear();
                                    setState(() {});
                                  },
                                )
                              : null,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _searching ? null : _runSearch,
                      child: const Text('Tìm'),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('Tất cả (${sources.length})'),
                        selected: _selectedSourceId == null,
                        onSelected: (_) =>
                            setState(() => _selectedSourceId = null),
                      ),
                    ),
                    for (final s in sources)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(s.name),
                          selected: _selectedSourceId == s.id,
                          onSelected: (_) =>
                              setState(() => _selectedSourceId = s.id),
                        ),
                      ),
                  ],
                ),
              ),
              if (_result.errorsBySourceId.isNotEmpty)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Card(
                    color: Colors.orange.withValues(alpha: 0.12),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final err in _result.errorsBySourceId.entries)
                            Text(
                              '• ${_sourceNames[err.key] ?? err.key}: ${err.value}',
                              style: const TextStyle(fontSize: 12),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: Builder(
                  builder: (context) {
                    final filteredItems = _filter.apply(
                      _result.items,
                      sourceLangBySourceId: _sourceLangs,
                    );
                    if (_searching) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (!_hasSearched) {
                      return const Center(
                        child: Text('Nhập từ khóa và nhấn Tìm để bắt đầu.'),
                      );
                    }
                    if (filteredItems.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('Không tìm thấy truyện phù hợp.'),
                            if (_filter.isActive) ...[
                              const SizedBox(height: 8),
                              TextButton(
                                onPressed: () => setState(
                                  () => _filter = const BookFilterCriteria(),
                                ),
                                child: const Text('Xóa bộ lọc nâng cao'),
                              ),
                            ],
                          ],
                        ),
                      );
                    }
                    final autoConvert = ref.watch(autoConvertMetadataProvider);
                    final offlineDict = autoConvert
                        ? ref.watch(vietPhraseDictionaryProvider).valueOrNull
                        : null;
                    return ListView.separated(
                      itemCount: filteredItems.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = filteredItems[index];
                        final srcName =
                            _sourceNames[item.sourceId] ?? item.sourceId;
                        final displayTitle = offlineDict != null
                            ? offlineDict.translateMetadata(item.title)
                            : item.title;
                        final displayAuthor =
                            offlineDict != null && item.author.isNotEmpty
                                ? offlineDict.translateMetadata(item.author)
                                : item.author;
                        return ListTile(
                          leading: BookCoverImage(
                            coverUrl: item.coverUrl,
                            sourceId: item.sourceId,
                            width: 42,
                            height: 58,
                            iconSize: 20,
                          ),
                          title: Text(
                            displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            [
                              srcName,
                              if (displayAuthor.isNotEmpty) displayAuthor,
                              if (item.genre.isNotEmpty) item.genre,
                              item.status == 'completed'
                                  ? 'Hoàn thành'
                                  : 'Đang ra',
                            ].join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: _isBindMode
                              ? const Chip(
                                  label: Text('Ghép'),
                                  visualDensity: VisualDensity.compact,
                                )
                              : const Icon(Icons.chevron_right),
                          onTap: () => _selectItem(item),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
