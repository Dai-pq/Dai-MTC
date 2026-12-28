import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';

class BookDetailScreen extends ConsumerStatefulWidget {
  const BookDetailScreen({required this.bookId, super.key});

  final String bookId;

  @override
  ConsumerState<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends ConsumerState<BookDetailScreen> {
  BookRecord? _book;
  List<ChapterRecord> _chapters = const [];
  bool _loading = true;
  bool _reverseToc = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(bookRepositoryProvider);
    final book = await repo.getBook(widget.bookId);
    final chapters = book != null
        ? await repo.listChapters(widget.bookId)
        : const <ChapterRecord>[];
    if (!mounted) return;
    setState(() {
      _book = book;
      _chapters = chapters;
      _loading = false;
    });
  }

  Future<void> _toggleBookmark() async {
    final book = _book;
    if (book == null) return;
    await ref
        .read(bookRepositoryProvider)
        .toggleBookmark(book.id, !book.inBookmark);
    ref.invalidate(bookmarkedBooksProvider);
    await _load();
  }

  void _openPrimaryChapter() {
    if (_chapters.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chưa có danh sách chương để đọc.')),
      );
      return;
    }
    final lastIdx = _book?.lastReadChapterIdx ?? 0;
    final target = _chapters.firstWhere(
      (c) => c.idx == lastIdx,
      orElse: () => _chapters.first,
    );
    context.push('/reader/${widget.bookId}/${target.id}');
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

    final displayedChapters =
        _reverseToc ? _chapters.reversed.toList() : _chapters;

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverAppBar(
              expandedHeight: 228,
              pinned: true,
              title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              actions: [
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
                      Container(
                        width: 64,
                        height: 84,
                        decoration: BoxDecoration(
                          color: Colors.white10,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.menu_book, size: 30),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              book.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              book.author.isNotEmpty
                                  ? 'Tác giả: ${book.author}'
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
                  Tab(text: 'Ghi Chú'),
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
                      child: const ListTile(
                        leading: Icon(Icons.link_off, color: Colors.amber),
                        title: Text('Truyện nhập từ Novel Fever chưa ghép nguồn'),
                        subtitle: Text(
                          'Vào tab Khám Phá để tìm và gắn nguồn tải chương.',
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    book.intro.isNotEmpty
                        ? book.intro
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
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _reverseToc = !_reverseToc),
                          icon: const Icon(Icons.swap_vert, size: 18),
                          label: Text(_reverseToc ? 'Mới nhất' : 'Cũ nhất'),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: displayedChapters.isEmpty
                        ? const Center(child: Text('Chưa có mục lục chương.'))
                        : ListView.separated(
                            itemCount: displayedChapters.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (context, i) {
                              final ch = displayedChapters[i];
                              final isCurrent =
                                  ch.idx == book.lastReadChapterIdx;
                              return ListTile(
                                dense: true,
                                title: Text(
                                  ch.title,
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
                                onTap: () => context
                                    .push('/reader/${book.id}/${ch.id}'),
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
                    leading: const Icon(Icons.find_replace),
                    title: const Text('Quy tắc thay thế chữ lỗi'),
                    subtitle: const Text(
                      'Sửa lỗi tên riêng / xưng hô không phá hủy bản gốc (Non-destructive)',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push('/replace-rules/${book.id}'),
                  ),
                ],
              ),
              // 4. Ghi Chú
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Ghi chú cá nhân cho truyện (lưu cục bộ trên máy).',
                    textAlign: TextAlign.center,
                  ),
                ),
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
