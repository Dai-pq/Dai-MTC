import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../settings/cloudflare_verify_screen.dart';
import '../widgets/book_cover_image.dart';

/// Màn hình Khám Phá (Tab 2): chỉ hiển thị metadata từ `explore_cache` (6–24h TTL),
/// tiêu tốn 0 token AI khi mở ứng dụng (P0-1). Người dùng kéo xuống hoặc bấm Đồng bộ để làm mới.
class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  static Future<void> openExploreBook(
    BuildContext context,
    WidgetRef ref,
    ExploreBookItem item,
  ) async {
    final repo = ref.read(bookRepositoryProvider);
    final bookId = 'bk_${item.sourceId}_${item.url.hashCode.abs()}';
    await repo.upsertBookPreservingState(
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
            tooltip: 'Tìm kiếm truyện',
            icon: const Icon(Icons.search),
            onPressed: () => context.push('/search'),
          ),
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
            onTapBook: (item) => openExploreBook(context, ref, item),
          );
        },
      ),
    );
  }
}

class _ExploreSourceBody extends ConsumerStatefulWidget {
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
  ConsumerState<_ExploreSourceBody> createState() => _ExploreSourceBodyState();
}

class _ExploreSourceBodyState extends ConsumerState<_ExploreSourceBody> {
  bool _refreshing = false;
  int _reloadTick = 0;

  Future<void> _refreshExplore() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final manager = ref.read(sourceRepoManagerProvider);
      final service = ref.read(sourceServiceProvider);
      final featured = await service.refreshExploreSection(
        repoManager: manager,
        source: widget.activeSource,
        section: 'featured',
      );
      final latest = await service.refreshExploreSection(
        repoManager: manager,
        source: widget.activeSource,
        section: 'latest',
      );
      if (mounted) {
        setState(() => _reloadTick++);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Đã đồng bộ ${featured.length} đề cử, ${latest.length} mới cập nhật (0 token AI).',
            ),
          ),
        );
      }
    } on CloudflareBlockedException catch (e) {
      if (mounted) {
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
                  await _refreshExplore();
                }
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AiErrorFormatter.formatSourceError(e))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _refreshing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final manager = ref.watch(sourceRepoManagerProvider);

    return FutureBuilder<List<ExploreCacheEntry?>>(
      key: ValueKey('${widget.activeSource.id}_$_reloadTick'),
      future: Future.wait([
        manager.getExploreSection(
          sourceId: widget.activeSource.id,
          section: 'featured',
        ),
        manager.getExploreSection(
          sourceId: widget.activeSource.id,
          section: 'latest',
        ),
      ]),
      builder: (context, snapshot) {
        final featured = snapshot.data?[0]?.items ?? const <ExploreBookItem>[];
        final latest = snapshot.data?[1]?.items ?? const <ExploreBookItem>[];

        return RefreshIndicator(
          onRefresh: _refreshExplore,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  const Text(
                    'Nguồn:',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: widget.activeSource.id,
                      items: widget.sources
                          .map(
                            (s) => DropdownMenuItem(
                              value: s.id,
                              child: Text('${s.name} (${s.lang.toUpperCase()})'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) widget.onSelectSource(v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_refreshing)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    IconButton(
                      tooltip: 'Đồng bộ metadata',
                      icon: const Icon(Icons.refresh),
                      onPressed: _refreshExplore,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _SectionHeader(title: 'Đề cử', count: featured.length),
              if (featured.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Chưa có cache đề cử cho nguồn này (chỉ tải metadata khi đồng bộ).',
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _refreshing ? null : _refreshExplore,
                        icon: const Icon(Icons.sync, size: 18),
                        label: const Text('Đồng bộ ngay'),
                      ),
                    ],
                  ),
                )
              else
                ...featured.map(
                  (item) => _ExploreBookTile(
                    item: item,
                    onTap: () => widget.onTapBook(item),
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
                    onTap: () => widget.onTapBook(item),
                  ),
                ),
            ],
          ),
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
        leading: BookCoverImage(
          coverUrl: item.coverUrl,
          sourceId: item.sourceId,
          width: 42,
          height: 58,
          iconSize: 20,
        ),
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
