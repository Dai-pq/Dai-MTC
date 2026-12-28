import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/parser/source_repo_manager.dart';
import '../../core/storage/providers.dart';

/// Màn hình Xếp Hạng (Tab 3): Đọc nhiều / Đề cử / Hoàn thành từ `explore_cache`.
class RankingScreen extends ConsumerWidget {
  const RankingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sourcesAsync = ref.watch(enabledSourcesProvider);
    final selectedSourceId = ref.watch(selectedExploreSourceIdProvider);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Xếp Hạng'),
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
            if (sources.isEmpty) {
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

            final activeSource = sources.firstWhere(
              (s) => s.id == selectedSourceId,
              orElse: () => sources.first,
            );

            return TabBarView(
              children: [
                _RankingListTab(
                  sourceId: activeSource.id,
                  section: 'rank_views',
                ),
                _RankingListTab(
                  sourceId: activeSource.id,
                  section: 'rank_votes',
                ),
                _RankingListTab(
                  sourceId: activeSource.id,
                  section: 'rank_completed',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RankingListTab extends ConsumerWidget {
  const _RankingListTab({
    required this.sourceId,
    required this.section,
  });

  final String sourceId;
  final String section;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ref.watch(sourceRepoManagerProvider);

    return FutureBuilder<ExploreCacheEntry?>(
      future: manager.getExploreSection(sourceId: sourceId, section: section),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = snapshot.data?.items ?? const <ExploreBookItem>[];
        if (items.isEmpty) {
          return const Center(
            child: Text('Chưa có dữ liệu xếp hạng trong cache.'),
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: items.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final item = items[index];
            return ListTile(
              leading: CircleAvatar(
                radius: 16,
                child: Text('#${index + 1}'),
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
            );
          },
        );
      },
    );
  }
}
