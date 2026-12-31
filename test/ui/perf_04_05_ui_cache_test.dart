import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/explore/explore_screen.dart';
import 'package:open_novel_ai/ui/ranking/ranking_screen.dart';
import 'package:open_novel_ai/ui/reader/reader_screen.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

class _SpySourceRepoManager extends SourceRepoManager {
  _SpySourceRepoManager({required super.db});

  final Map<String, int> getExploreCalls = {};

  @override
  Future<ExploreCacheEntry?> getExploreSection({
    required String sourceId,
    required String section,
  }) {
    final key = '$sourceId|$section';
    getExploreCalls.update(key, (v) => v + 1, ifAbsent: () => 1);
    return super.getExploreSection(sourceId: sourceId, section: section);
  }
}

class _SpyBookRepository extends BookRepository {
  _SpyBookRepository(super.db);

  int listChaptersCalls = 0;

  @override
  Future<List<ChapterRecord>> listChapters(String bookId) {
    listChaptersCalls++;
    return super.listChapters(bookId);
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('PERF-04 & PERF-05: SliverGrid, Ranking Future cache, Reader TOC cache', () {
    testWidgets(
      'ExploreScreen uses CustomScrollView + SliverGrid without shrinkWrap GridView',
      (tester) async {
        late AppDatabase appDb;
        await tester.runAsync(() async {
          appDb = await AppDatabase.openInMemory();
          final manager = SourceRepoManager(db: appDb.db);
          await manager.importFromJsonString('''
          {
            "id": "src_sliver",
            "name": "Nguồn Sliver",
            "base_url": "https://sliver.example.invalid",
            "lang": "vi"
          }
          ''');
          await manager.saveExploreSection(
            sourceId: 'src_sliver',
            section: 'featured',
            items: List.generate(
              15,
              (i) => ExploreBookItem(
                sourceId: 'src_sliver',
                url: '/book/f-$i',
                title: 'Đề cử #$i',
                author: 'Tác giả $i',
              ),
            ),
          );
          await manager.saveExploreSection(
            sourceId: 'src_sliver',
            section: 'latest',
            items: List.generate(
              15,
              (i) => ExploreBookItem(
                sourceId: 'src_sliver',
                url: '/book/l-$i',
                title: 'Mới nhất #$i',
                author: 'Tác giả $i',
              ),
            ),
          );
        });
        addTearDown(() async => tester.runAsync(() => appDb.close()));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(appDb),
              secretStoreProvider.overrideWithValue(InMemorySecretStore()),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const ExploreScreen(),
            ),
          ),
        );

        await _waitFor(tester, find.text('Đề cử #0'));
        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.byType(SliverGrid), findsWidgets);
        expect(find.byType(GridView), findsNothing);
      },
    );

    testWidgets(
      'RankingScreen caches section Future in State and does not re-query on parent rebuilds',
      (tester) async {
        late AppDatabase appDb;
        late _SpySourceRepoManager spyManager;
        await tester.runAsync(() async {
          appDb = await AppDatabase.openInMemory();
          spyManager = _SpySourceRepoManager(db: appDb.db);
          await spyManager.importFromJsonString('''
          {
            "id": "src_rank",
            "name": "Nguồn Rank",
            "base_url": "https://rank.example.invalid",
            "lang": "vi"
          }
          ''');
          await spyManager.saveExploreSection(
            sourceId: 'src_rank',
            section: 'rank_views',
            items: const [
              ExploreBookItem(
                sourceId: 'src_rank',
                url: '/book/r1',
                title: 'Truyện Top 1',
                author: 'Tác giả Top',
              ),
            ],
          );
        });
        addTearDown(() async => tester.runAsync(() => appDb.close()));

        final rebuildTick = ValueNotifier<int>(0);
        addTearDown(rebuildTick.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(appDb),
              sourceRepoManagerProvider.overrideWithValue(spyManager),
              secretStoreProvider.overrideWithValue(InMemorySecretStore()),
            ],
            child: ValueListenableBuilder<int>(
              valueListenable: rebuildTick,
              builder: (context, tick, _) => MaterialApp(
                theme: AppTheme.dark(),
                home: Stack(
                  children: [
                    const RankingScreen(),
                    Positioned(left: 0, top: 0, child: Text('tick-$tick')),
                  ],
                ),
              ),
            ),
          ),
        );

        await _waitFor(tester, find.text('Truyện Top 1'));
        expect(spyManager.getExploreCalls['src_rank|rank_views'], 1);

        // Kích hoạt 3 lần rebuild widget cha -> không được tạo lại Future gọi SQLite.
        rebuildTick.value = 1;
        await tester.pump();
        rebuildTick.value = 2;
        await tester.pump();
        rebuildTick.value = 3;
        await tester.pump();
        expect(spyManager.getExploreCalls['src_rank|rank_views'], 1);
      },
    );

    testWidgets(
      'ReaderScreen caches chapter list across chapter turns and invalidates on TOC update or source switch',
      (tester) async {
        late AppDatabase appDb;
        late _SpyBookRepository spyRepo;
        await tester.runAsync(() async {
          appDb = await AppDatabase.openInMemory();
          spyRepo = _SpyBookRepository(appDb.db);
          await appDb.db.insert('sources', {
            'id': 'src_a',
            'name': 'Nguồn A',
            'base_url': 'https://a.example.invalid',
            'lang': 'vi',
            'rule_json': '{}',
          });
          await appDb.db.insert('sources', {
            'id': 'src_b',
            'name': 'Nguồn B',
            'base_url': 'https://b.example.invalid',
            'lang': 'vi',
            'rule_json': '{}',
          });
          await spyRepo.upsertBook(
            const BookRecord(
              id: 'bk_cache',
              sourceId: 'src_a',
              url: 'https://a.example.invalid/book/1',
              bookIdentityKey: 'bk_cache',
              title: 'Truyện Cache TOC',
              totalChapters: 3,
            ),
          );
          await spyRepo.upsertChapters('bk_cache', const [
            ChapterRecord(
              id: 'c1',
              bookId: 'bk_cache',
              idx: 1,
              title: 'Chương 1',
              url: 'https://a.example.invalid/book/1/1',
            ),
            ChapterRecord(
              id: 'c2',
              bookId: 'bk_cache',
              idx: 2,
              title: 'Chương 2',
              url: 'https://a.example.invalid/book/1/2',
            ),
            ChapterRecord(
              id: 'c3',
              bookId: 'bk_cache',
              idx: 3,
              title: 'Chương 3',
              url: 'https://a.example.invalid/book/1/3',
            ),
          ]);
          for (var i = 1; i <= 3; i++) {
            await spyRepo.saveChapterRaw(
              chapterId: 'c$i',
              rawText: 'Nội dung chương $i.',
              rawHash: 'h$i',
            );
          }
        });
        addTearDown(() async => tester.runAsync(() => appDb.close()));

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(appDb),
              bookRepositoryProvider.overrideWithValue(spyRepo),
              secretStoreProvider.overrideWithValue(InMemorySecretStore()),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return MaterialApp(
                  theme: AppTheme.dark(),
                  home: const ReaderScreen(bookId: 'bk_cache', chapterId: 'c1'),
                );
              },
            ),
          ),
        );

        await _waitFor(tester, find.text('Nội dung chương 1.'));
        expect(spyRepo.listChaptersCalls, 1);

        // Chuyển sang Chương 2 -> phải dùng cache, KHÔNG gọi lại listChapters.
        await tester.tap(find.text('Chương sau'));
        await _waitFor(tester, find.text('Nội dung chương 2.'));
        expect(spyRepo.listChaptersCalls, 1);

        // Chuyển sang Chương 3 -> vẫn dùng cache.
        await tester.tap(find.text('Chương sau'));
        await _waitFor(tester, find.text('Nội dung chương 3.'));
        expect(spyRepo.listChaptersCalls, 1);

        // 1) Cập nhật mục lục (thêm Chương 4) + phát tín hiệu bookTocVersionProvider -> phải làm mới cache.
        await tester.runAsync(() async {
          await spyRepo.upsertChapters('bk_cache', const [
            ChapterRecord(
              id: 'c4',
              bookId: 'bk_cache',
              idx: 4,
              title: 'Chương 4 mới',
              url: 'https://a.example.invalid/book/1/4',
            ),
          ]);
          await spyRepo.saveChapterRaw(
            chapterId: 'c4',
            rawText: 'Nội dung chương 4 mới.',
            rawHash: 'h4',
          );
        });
        container.read(bookTocVersionProvider('bk_cache').notifier).state++;
        for (var i = 0; i < 25 && spyRepo.listChaptersCalls < 2; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
        expect(spyRepo.listChaptersCalls, 2);

        // Sau khi làm mới cache, nút Chương sau trên Chương 3 mở được Chương 4 mới!
        await tester.tap(find.text('Chương sau'));
        await _waitFor(tester, find.text('Nội dung chương 4 mới.'));
        expect(spyRepo.listChaptersCalls, 2);

        // 2) Đổi nguồn (thay source_id & url trong DB) -> lần tải tiếp theo phải tự phát hiện và làm mới cache.
        await tester.runAsync(() async {
          await spyRepo.bindPendingBook(
            bookId: 'bk_cache',
            sourceId: 'src_b',
            url: 'https://b.example.invalid/book/99',
          );
          await spyRepo.upsertChapters('bk_cache', const [
            ChapterRecord(
              id: 'b_c1',
              bookId: 'bk_cache',
              idx: 1,
              title: 'Nguồn B - Chương 1',
              url: 'https://b.example.invalid/book/99/1',
            ),
            ChapterRecord(
              id: 'b_c2',
              bookId: 'bk_cache',
              idx: 2,
              title: 'Nguồn B - Chương 2',
              url: 'https://b.example.invalid/book/99/2',
            ),
          ]);
          await spyRepo.saveChapterRaw(
            chapterId: 'b_c1',
            rawText: 'Nội dung nguồn B chương 1.',
            rawHash: 'hb1',
          );
        });
        // Quay lại Chương trước kích hoạt _loadChapter -> thấy sourceId/url đổi -> nạp lại TOC nguồn B.
        await tester.tap(find.text('Chương trước'));
        for (var i = 0; i < 25 && spyRepo.listChaptersCalls < 3; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
        expect(spyRepo.listChaptersCalls, 3);

        await tester.pumpWidget(const SizedBox.shrink());
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
      },
    );
  });
}
