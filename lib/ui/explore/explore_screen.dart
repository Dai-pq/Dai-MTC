import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/parser/source_repo_manager.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';

/// Màn hình Khám Phá (Tab 2): chỉ hiển thị metadata từ `explore_cache` (6–24h TTL),
/// tiêu tốn 0 token AI khi mở ứng dụng (P0-1).
class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  Future<void> _openBook(
    BuildContext context,
    WidgetRef ref,
    ExploreBookItem item,
  ) async {
    final repo = ref.read(bookRepositoryProvider);
    final bookId = 'bk_${item.sourceId}_${item.url.hashCode.abs()}';
    await repo.upsertBook(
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
    if (context.mounted) {
      await context.push('/book/$bookId');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sourcesAsync = ref.watch(enabledSourcesProvider);
    final selectedSourceId = ref.watch(selectedExploreSourceIdProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Khám Phá'),
        actions: [
          IconButton(
            tooltip: 'Quản lý kho nguồn',
            icon: const Icon(Icons.extension_outlined),
            onPressed: () => context.push('/settings/sources'),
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
                    const Icon(Icons.explore_outlined, size: 56),
                    const SizedBox(height: 12),
                    const Text(
                      'Chưa có nguồn truyện nào được bật',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Thêm kho nguồn JSON để xem danh sách Đề cử và Mới cập nhật. '
                      'Màn Khám Phá chỉ tải metadata (0 token AI khi mở app).',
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

          final activeSource = sources.firstWhere(
            (s) => s.id == selectedSourceId,
            orElse: () => sources.first,
          );

          return _ExploreSourceBody(
            sources: sources,
            activeSource: activeSource,
            onSelectSource: (id) =>
                ref.read(selectedExploreSourceIdProvider.notifier).state = id,
            onTapBook: (item) => _openBook(context, ref, item),
          );
        },
      ),
    );
  }
}

class _ExploreSourceBody extends ConsumerWidget {
  const _ExploreSourceBody({
    required this.sources,
    required this.activeSource,
    required this.onSelectSource,
    required this.onTapBook,
  });

  final List<SourcePluginRecord> sources;
  final SourcePluginRecord activeSource;
  final ValueChanged<String> onSelectSource;
  final ValueChanged<ExploreBookItem> onTapBook;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ref.watch(sourceRepoManagerProvider);

    return FutureBuilder<List<ExploreCacheEntry?>>(
      future: Future.wait([
        manager.getExploreSection(sourceId: activeSource.id, section: 'featured'),
        manager.getExploreSection(sourceId: activeSource.id, section: 'latest'),
      ]),
      builder: (context, snapshot) {
        final featured = snapshot.data?[0]?.items ?? const <ExploreBookItem>[];
        final latest = snapshot.data?[1]?.items ?? const <ExploreBookItem>[];

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                const Text('Nguồn:', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: activeSource.id,
                    items: sources
                        .map(
                          (s) => DropdownMenuItem(
                            value: s.id,
                            child: Text('${s.name} (${s.lang.toUpperCase()})'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) onSelectSource(v);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _SectionHeader(title: 'Đề cử', count: featured.length),
            if (featured.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Chưa có cache đề cử cho nguồn này (chỉ tải metadata khi đồng bộ).',
                ),
              )
            else
              ...featured.map(
                (item) => _ExploreBookTile(
                  item: item,
                  onTap: () => onTapBook(item),
                ),
              ),
            const SizedBox(height: 16),
            _SectionHeader(title: 'Mới cập nhật', count: latest.length),
            if (latest.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('Chưa có cache mục Mới cập nhật.'),
              )
            else
              ...latest.map(
                (item) => _ExploreBookTile(
                  item: item,
                  onTap: () => onTapBook(item),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        const SizedBox(width: 8),
        Text(
          '($count)',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _ExploreBookTile extends StatelessWidget {
  const _ExploreBookTile({required this.item, required this.onTap});

  final ExploreBookItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: ListTile(
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            if (item.author.isNotEmpty) item.author,
            if (item.genre.isNotEmpty) item.genre,
            if (item.totalChapters > 0) '${item.totalChapters} chương',
          ].join(' • '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: item.rating > 0
            ? Chip(
                label: Text(item.rating.toStringAsFixed(1)),
                visualDensity: VisualDensity.compact,
              )
            : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
