import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../widgets/book_cover_image.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Tủ Truyện'),
          actions: [
            IconButton(
              tooltip: 'Tìm kiếm truyện',
              icon: const Icon(Icons.search),
              onPressed: () => context.push('/search'),
            ),
            IconButton(
              tooltip: 'Nhập nhanh kệ sách',
              icon: const Icon(Icons.playlist_add),
              onPressed: () => context.push('/library/import'),
            ),
            IconButton(
              tooltip: 'Sắp xếp tủ truyện',
              icon: const Icon(Icons.tune),
              onPressed: () => context.push('/library/sort'),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Lịch sử'),
              Tab(text: 'Đánh dấu'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _BookListTab(isBookmarkTab: false),
            _BookListTab(isBookmarkTab: true),
          ],
        ),
      ),
    );
  }
}

class _BookListTab extends ConsumerWidget {
  const _BookListTab({required this.isBookmarkTab});

  final bool isBookmarkTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final booksAsync = ref.watch(
      isBookmarkTab ? bookmarkedBooksProvider : historyBooksProvider,
    );

    return booksAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Lỗi tải tủ truyện: $err'),
        ),
      ),
      data: (books) {
        if (books.isEmpty) {
          final sources = ref.watch(enabledSourcesProvider).valueOrNull ?? const [];
          final aiCfg = ref.watch(savedAiConfigProvider).valueOrNull;
          final hasSources = sources.isNotEmpty;
          final hasAi = aiCfg != null &&
              (aiCfg.hasApiKey ||
                  aiCfg.providerKind == AiProviderKind.ollama ||
                  aiCfg.providerKind == AiProviderKind.vietphraseOffline);

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
              const SizedBox(height: 12),
              const Icon(Icons.menu_book_outlined, size: 52, color: Colors.grey),
              const SizedBox(height: 10),
              Text(
                isBookmarkTab
                    ? 'Chưa có truyện nào được đánh dấu.'
                    : 'Tủ Truyện đang trống.',
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              if (!isBookmarkTab && (!hasSources || !hasAi)) ...[
                const SizedBox(height: 18),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Bắt đầu nhanh trong 2 bước',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 10),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: Icon(
                            hasSources
                                ? Icons.check_circle
                                : Icons.looks_one_outlined,
                            color: hasSources ? Colors.green : Colors.amber,
                          ),
                          title: const Text('Bước 1: Thêm kho nguồn truyện (JSON)'),
                          subtitle: Text(
                            hasSources
                                ? 'Đã sẵn sàng ${sources.length} nguồn'
                                : 'Nhập URL hoặc dán JSON nguồn để tìm & đọc truyện',
                          ),
                          trailing: hasSources
                              ? null
                              : FilledButton.tonal(
                                  onPressed: () =>
                                      context.push('/settings/sources'),
                                  child: const Text('Thêm nguồn'),
                                ),
                        ),
                        const Divider(height: 12),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          leading: Icon(
                            hasAi
                                ? Icons.check_circle
                                : Icons.looks_two_outlined,
                            color: hasAi ? Colors.green : Colors.blueAccent,
                          ),
                          title: const Text('Bước 2: Bộ lọc dịch Offline (0 phí API)'),
                          subtitle: Text(
                            hasAi
                                ? (aiCfg.providerKind ==
                                        AiProviderKind.vietphraseOffline
                                    ? 'Đã sẵn sàng • Dịch miễn phí bằng VietPhrase / Luật Nhân'
                                    : 'Đã thiết lập • ${aiCfg.model}')
                                : 'Tùy chỉnh từ điển lọc offline hoặc gắn AI API tùy chọn',
                          ),
                          trailing: OutlinedButton(
                            onPressed: () =>
                                context.push('/settings/ai-setup'),
                            child: Text(hasAi ? 'Tùy chỉnh' : 'Thiết lập'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (hasSources)
                FilledButton.icon(
                  onPressed: () => context.go('/explore'),
                  icon: const Icon(Icons.explore_outlined),
                  label: const Text('Mở Khám Phá chọn truyện'),
                ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => context.push('/library/import'),
                icon: const Icon(Icons.playlist_add),
                label: const Text('Nhập nhanh kệ sách Novel Fever'),
              ),
                  ],
                ),
              ),
            ),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: books.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final book = books[index];
            return _ShelfBookTile(book: book);
          },
        );
      },
    );
  }
}

class _ShelfBookTile extends ConsumerWidget {
  const _ShelfBookTile({required this.book});

  final BookRecord book;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final autoConvert = ref.watch(autoConvertMetadataProvider);
    final dict = autoConvert
        ? ref.watch(vietPhraseDictionaryProvider).valueOrNull
        : null;
    final displayTitle =
        dict != null ? dict.translateMetadata(book.title) : book.title;
    final progressLabel = book.totalChapters > 0
        ? 'Đã đọc ${book.lastReadChapterIdx}/${book.totalChapters} chương'
        : (book.lastReadChapterIdx > 0
            ? 'Đã đọc chương ${book.lastReadChapterIdx}'
            : 'Chưa đọc');

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: BookCoverImage(
        coverUrl: book.coverUrl,
        sourceId: book.sourceId,
        width: 48,
        height: 64,
        placeholderIcon: Icons.book,
      ),
      title: Text(
        displayTitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Text(
            progressLabel,
            style: TextStyle(color: Colors.grey.shade400, fontSize: 13),
          ),
          if (book.isPendingMatch) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'Chưa ghép nguồn',
                    style: TextStyle(color: Colors.amber, fontSize: 11),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () {
                    final q = Uri.encodeQueryComponent(book.title);
                    context.push('/search?q=$q&bindBookId=${book.id}');
                  },
                  child: Text(
                    'Tìm nguồn',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      trailing: IconButton(
        icon: const Icon(Icons.more_vert),
        onPressed: () => _showBookMenu(context, ref, book),
      ),
      onTap: () => context.push('/book/${book.id}'),
    );
  }

  Future<void> _showBookMenu(
    BuildContext context,
    WidgetRef ref,
    BookRecord book,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  book.author.isNotEmpty ? book.author : 'Chưa rõ tác giả',
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.download_outlined),
                title: const Text('Tải truyện về máy'),
                subtitle: const Text('Thêm 20 chương chưa tải vào hàng đợi'),
                onTap: () async {
                  final router = GoRouter.of(context);
                  final messenger = ScaffoldMessenger.of(context);
                  Navigator.pop(sheetCtx);
                  if (book.isPendingMatch || book.sourceId == null) {
                    messenger.clearSnackBars();
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Hãy ghép nguồn truyện trước khi tải.'),
                      ),
                    );
                    return;
                  }
                  try {
                    final sessionId = await ref
                        .read(queueCoordinatorProvider)
                        .enqueueBookChapters(
                          bookId: book.id,
                          action: 'fetch',
                          limit: 20,
                        );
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
                    messenger.clearSnackBars();
                    messenger.showSnackBar(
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
                },
              ),
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('Nhận thông báo chương mới'),
                value: book.notifyEnabled,
                onChanged: (val) async {
                  await ref.read(bookRepositoryProvider).toggleNotify(book.id, val);
                  ref.invalidate(historyBooksProvider);
                  ref.invalidate(bookmarkedBooksProvider);
                  if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                title: const Text(
                  'Xóa khỏi Tủ Truyện',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onTap: () async {
                  await ref.read(bookRepositoryProvider).removeFromShelf(book.id);
                  ref.invalidate(historyBooksProvider);
                  ref.invalidate(bookmarkedBooksProvider);
                  if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}
