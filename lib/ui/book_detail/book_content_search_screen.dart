import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';

/// Màn hình Tìm kiếm toàn nội dung chương đã tải/dịch trong 1 bộ truyện (GĐ 16.2).
class BookContentSearchScreen extends ConsumerStatefulWidget {
  const BookContentSearchScreen({required this.bookId, super.key});

  final String bookId;

  @override
  ConsumerState<BookContentSearchScreen> createState() =>
      _BookContentSearchScreenState();
}

class _BookContentSearchScreenState
    extends ConsumerState<BookContentSearchScreen> {
  final _queryCtrl = TextEditingController();
  List<BookChapterSearchHit> _hits = const [];
  bool _searching = false;
  bool _hasSearched = false;

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final q = _queryCtrl.text.trim();
    if (q.isEmpty) {
      setState(() {
        _hits = const [];
        _hasSearched = false;
      });
      return;
    }
    setState(() => _searching = true);
    try {
      final hits = await ref.read(bookRepositoryProvider).searchChaptersInBook(
            bookId: widget.bookId,
            query: q,
          );
      if (!mounted) return;
      setState(() {
        _hits = hits;
        _hasSearched = true;
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tìm kiếm trong truyện')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _queryCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _runSearch(),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Nhập tên nhân vật, chiêu thức hoặc câu thoại...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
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
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: !_hasSearched
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Tìm nhanh từ khóa trên toàn bộ chương đã tải hoặc đã dịch cục bộ (0 token AI).',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : _hits.isEmpty
                    ? const Center(
                        child: Text('Không tìm thấy chương nào khớp từ khóa.'),
                      )
                    : ListView.separated(
                        itemCount: _hits.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final hit = _hits[index];
                          return ListTile(
                            title: Text(
                              hit.chapterTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              hit.snippet,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Chip(
                              label: Text(
                                hit.isFromTranslation ? 'Dịch' : 'Gốc',
                                style: const TextStyle(fontSize: 11),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            onTap: () => context.push(
                              '/reader/${widget.bookId}/${hit.chapterId}',
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
