import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../core/storage/stable_id.dart';
import '../settings/cloudflare_verify_screen.dart';
import '../widgets/book_cover_image.dart';
import '../widgets/book_filter_sheet.dart';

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
    if (context.mounted) {
      await context.push('/book/$resolvedBookId');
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
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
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
  final Set<String> _autoTriedSourceIds = {};
  Future<List<ExploreCacheEntry?>>? _cacheFuture;
  BookFilterCriteria _filter = const BookFilterCriteria();

  @override
  void initState() {
    super.initState();
    _cacheFuture = _loadCache();
  }

  @override
  void didUpdateWidget(covariant _ExploreSourceBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeSource.id != widget.activeSource.id) {
      _cacheFuture = _loadCache();
    }
  }

  Future<List<ExploreCacheEntry?>> _loadCache() {
    final manager = ref.read(sourceRepoManagerProvider);
    return Future.wait([
      manager.getExploreSection(
        sourceId: widget.activeSource.id,
        section: 'featured',
      ),
      manager.getExploreSection(
        sourceId: widget.activeSource.id,
        section: 'latest',
      ),
    ]);
  }

  Future<void> _refreshExplore({bool showFeedback = true}) async {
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
        setState(() => _cacheFuture = _loadCache());
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Đã đồng bộ ${featured.length} đề cử, ${latest.length} mới cập nhật (0 token AI).',
              ),
            ),
          );
        }
      }
    } on CloudflareBlockedException catch (e) {
      if (mounted && showFeedback) {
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
                  await _refreshExplore(showFeedback: true);
                }
              },
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted && showFeedback) {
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

  void _maybeAutoLoadWhenEmpty(
    bool hasData,
    List<ExploreBookItem> featured,
    List<ExploreBookItem> latest,
  ) {
    if (!hasData || _refreshing) return;
    if (featured.isNotEmpty || latest.isNotEmpty) return;
    if (!_autoTriedSourceIds.add(widget.activeSource.id)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshExplore(showFeedback: false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<ExploreCacheEntry?>>(
      future: _cacheFuture,
      builder: (context, snapshot) {
        final rawFeatured =
            snapshot.data?[0]?.items ?? const <ExploreBookItem>[];
        final rawLatest =
            snapshot.data?[1]?.items ?? const <ExploreBookItem>[];
        _maybeAutoLoadWhenEmpty(snapshot.hasData, rawFeatured, rawLatest);
        final featured = _filter.apply(rawFeatured);
        final latest = _filter.apply(rawLatest);

        return LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 600 ? 5 : 3;
            final sliverGridDelegate =
                SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              childAspectRatio: 0.58,
              crossAxisSpacing: 10,
              mainAxisSpacing: 12,
            );

            return RefreshIndicator(
              onRefresh: () => _refreshExplore(showFeedback: true),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    sliver: SliverToBoxAdapter(
                      child: Row(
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
                                      child: Text(
                                        '${s.name} (${s.lang.toUpperCase()})',
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) widget.onSelectSource(v);
                              },
                            ),
                          ),
                          const SizedBox(width: 4),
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
                                showSourceLangFilter: false,
                              );
                              if (next != null && mounted) {
                                setState(() => _filter = next);
                              }
                            },
                          ),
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
                              onPressed: () =>
                                  _refreshExplore(showFeedback: true),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: _SectionHeader(
                        title: 'Đề cử',
                        count: featured.length,
                      ),
                    ),
                  ),
                  if (featured.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _filter.isActive && rawFeatured.isNotEmpty
                                  ? 'Không có truyện đề cử khớp bộ lọc nâng cao.'
                                  : (_refreshing
                                      ? 'Đang tự động tải danh sách đề cử (0 token AI)...'
                                      : 'Chưa có cache đề cử cho nguồn này (chỉ tải metadata khi đồng bộ).'),
                            ),
                            const SizedBox(height: 8),
                            if (_filter.isActive && rawFeatured.isNotEmpty)
                              OutlinedButton.icon(
                                onPressed: () => setState(
                                  () => _filter = const BookFilterCriteria(),
                                ),
                                icon:
                                    const Icon(Icons.filter_alt_off, size: 18),
                                label: const Text('Xóa bộ lọc'),
                              )
                            else
                              OutlinedButton.icon(
                                onPressed: _refreshing
                                    ? null
                                    : () =>
                                        _refreshExplore(showFeedback: true),
                                icon: const Icon(Icons.sync, size: 18),
                                label: const Text('Đồng bộ ngay'),
                              ),
                          ],
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverGrid.builder(
                        itemCount: featured.length,
                        gridDelegate: sliverGridDelegate,
                        itemBuilder: (context, index) {
                          final item = featured[index];
                          return _ExploreCoverCard(
                            item: item,
                            onTap: () => widget.onTapBook(item),
                          );
                        },
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: _SectionHeader(
                        title: 'Mới cập nhật',
                        count: latest.length,
                      ),
                    ),
                  ),
                  if (latest.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          _filter.isActive && rawLatest.isNotEmpty
                              ? 'Không có truyện mới cập nhật khớp bộ lọc nâng cao.'
                              : (_refreshing
                                  ? 'Đang tải mục Mới cập nhật...'
                                  : 'Chưa có cache mục Mới cập nhật.'),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      sliver: SliverGrid.builder(
                        itemCount: latest.length,
                        gridDelegate: sliverGridDelegate,
                        itemBuilder: (context, index) {
                          final item = latest[index];
                          return _ExploreCoverCard(
                            item: item,
                            onTap: () => widget.onTapBook(item),
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ExploreCoverCard extends ConsumerWidget {
  const _ExploreCoverCard({required this.item, required this.onTap});

  final ExploreBookItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final autoConvert = ref.watch(autoConvertMetadataProvider);
    final dict = autoConvert
        ? ref.watch(vietPhraseDictionaryProvider).valueOrNull
        : null;
    final displayTitle =
        dict != null ? dict.translateMetadata(item.title) : item.title;
    final displayAuthor = dict != null && item.author.isNotEmpty
        ? dict.translateMetadata(item.author)
        : item.author;
    final badgeText = item.rating > 0
        ? item.rating.toStringAsFixed(1)
        : (item.status == 'completed' ? 'Full' : null);

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => BookCoverImage(
                    coverUrl: item.coverUrl,
                    sourceId: item.sourceId,
                    width: constraints.maxWidth,
                    height: constraints.maxHeight,
                    borderRadius: 8,
                    iconSize: 28,
                  ),
                ),
                if (badgeText != null)
                  Positioned(
                    right: 4,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        badgeText,
                        style: const TextStyle(
                          color: Colors.amber,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              height: 1.25,
            ),
          ),
          if (displayAuthor.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              displayAuthor,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade400,
              ),
            ),
          ],
        ],
      ),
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
