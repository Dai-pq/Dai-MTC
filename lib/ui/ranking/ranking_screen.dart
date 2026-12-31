import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/providers.dart';
import '../explore/explore_screen.dart';
import '../settings/cloudflare_verify_screen.dart';
import '../widgets/book_cover_image.dart';

/// Màn hình Xếp Hạng (Tab 3): Đọc nhiều / Đề cử / Hoàn thành từ `explore_cache`.
class RankingScreen extends ConsumerStatefulWidget {
  const RankingScreen({super.key});

  @override
  ConsumerState<RankingScreen> createState() => _RankingScreenState();
}

class _RankingScreenState extends ConsumerState<RankingScreen> {
  bool _refreshing = false;
  int _reloadTick = 0;

  Future<void> _refreshAllRankings(SourcePluginRecord source) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final manager = ref.read(sourceRepoManagerProvider);
      final service = ref.read(sourceServiceProvider);
      var total = 0;
      for (final sec in const ['rank_views', 'rank_votes', 'rank_completed']) {
        final items = await service.refreshExploreSection(
          repoManager: manager,
          source: source,
          section: sec,
        );
        total += items.length;
      }
      if (mounted) {
        setState(() => _reloadTick++);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Đã đồng bộ $total mục xếp hạng.')),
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
                  await _refreshAllRankings(source);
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
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sourcesAsync = ref.watch(enabledSourcesProvider);
    final selectedSourceId = ref.watch(selectedExploreSourceIdProvider);

    final activeSource = sourcesAsync.maybeWhen(
      data: (sources) => sources.isEmpty
          ? null
          : sources.firstWhere(
              (s) => s.id == selectedSourceId,
              orElse: () => sources.first,
            ),
      orElse: () => null,
    );

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Xếp Hạng'),
          actions: [
            if (activeSource != null)
              _refreshing
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Đồng bộ xếp hạng',
                      icon: const Icon(Icons.refresh),
                      onPressed: () => _refreshAllRankings(activeSource),
                    ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Đọc nhiều'),
              Tab(text: 'Đề cử'),
              Tab(text: 'Hoàn thành'),
            ],
          ),
        ),
        body: sourcesAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Lỗi tải nguồn: $e')),
          data: (sources) {
            if (sources.isEmpty || activeSource == null) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Chưa có nguồn truyện để xem bảng xếp hạng.'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => context.push('/settings/sources'),
                      child: const Text('Thêm kho nguồn (JSON)'),
                    ),
                  ],
                ),
              );
            }

            return TabBarView(
              children: [
                _RankingListTab(
                  source: activeSource,
                  section: 'rank_views',
                  reloadTick: _reloadTick,
                  onRefresh: () => _refreshAllRankings(activeSource),
                ),
                _RankingListTab(
                  source: activeSource,
                  section: 'rank_votes',
                  reloadTick: _reloadTick,
                  onRefresh: () => _refreshAllRankings(activeSource),
                ),
                _RankingListTab(
                  source: activeSource,
                  section: 'rank_completed',
                  reloadTick: _reloadTick,
                  onRefresh: () => _refreshAllRankings(activeSource),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RankingListTab extends ConsumerStatefulWidget {
  const _RankingListTab({
    required this.source,
    required this.section,
    required this.reloadTick,
    required this.onRefresh,
  });

  final SourcePluginRecord source;
  final String section;
  final int reloadTick;
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<_RankingListTab> createState() => _RankingListTabState();
}

class _RankingListTabState extends ConsumerState<_RankingListTab> {
  late Future<ExploreCacheEntry?> _sectionFuture;

  @override
  void initState() {
    super.initState();
    _sectionFuture = _loadSection();
  }

  @override
  void didUpdateWidget(covariant _RankingListTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source.id != widget.source.id ||
        oldWidget.section != widget.section ||
        oldWidget.reloadTick != widget.reloadTick) {
      _sectionFuture = _loadSection();
    }
  }

  Future<ExploreCacheEntry?> _loadSection() {
    return ref.read(sourceRepoManagerProvider).getExploreSection(
          sourceId: widget.source.id,
          section: widget.section,
        );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ExploreCacheEntry?>(
      future: _sectionFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = snapshot.data?.items ?? const <ExploreBookItem>[];
        if (items.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Chưa có dữ liệu xếp hạng trong cache.'),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: widget.onRefresh,
                  icon: const Icon(Icons.sync, size: 18),
                  label: const Text('Đồng bộ ngay'),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: widget.onRefresh,
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final item = items[index];
              return ListTile(
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 14,
                      child: Text(
                        '#${index + 1}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 8),
                    BookCoverImage(
                      coverUrl: item.coverUrl,
                      sourceId: item.sourceId,
                      width: 36,
                      height: 50,
                      iconSize: 18,
                    ),
                  ],
                ),
                title: Text(item.title),
                subtitle: Text(
                  [
                    if (item.author.isNotEmpty) item.author,
                    if (item.genre.isNotEmpty) item.genre,
                  ].join(' • '),
                ),
                trailing: item.rating > 0
                    ? Text(
                        item.rating.toStringAsFixed(1),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      )
                    : null,
                onTap: () => ExploreScreen.openExploreBook(context, ref, item),
              );
            },
          ),
        );
      },
    );
  }
}
