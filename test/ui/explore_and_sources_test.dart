import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
  }
}

void main() {
  late AppDatabase appDb;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets('Explore shows empty state with zero hardcoded domains when no sources exist', (tester) async {
    final router = createAppRouter(initialLocation: '/explore');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await _waitFor(tester, find.text('Chưa có nguồn truyện nào được bật'));
    expect(find.text('Chưa có nguồn truyện nào được bật'), findsOneWidget);
    expect(find.text('Thêm kho nguồn (JSON)'), findsOneWidget);
  });

  testWidgets('Explore and Ranking render cached metadata without AI or network calls', (tester) async {
    await tester.runAsync(() async {
      final manager = SourceRepoManager(db: appDb.db);
      await manager.importFromJsonString('''
      {
        "id": "src_demo",
        "name": "Nguồn Demo",
        "base_url": "https://demo.example.invalid",
        "lang": "vi"
      }
      ''');
      await manager.saveExploreSection(
        sourceId: 'src_demo',
        section: 'featured',
        items: const [
          ExploreBookItem(
            sourceId: 'src_demo',
            url: '/book/demo-1',
            title: 'Phàm Nhân Tu Tiên',
            author: 'Vong Ngữ',
            genre: 'Tiên Hiệp',
            rating: 4.9,
            totalChapters: 2400,
          ),
        ],
      );
      await manager.saveExploreSection(
        sourceId: 'src_demo',
        section: 'rank_views',
        items: const [
          ExploreBookItem(
            sourceId: 'src_demo',
            url: '/book/demo-2',
            title: 'Quỷ Bí Chi Chủ',
            author: 'Ái Tiềm Thủy Đích Ô Tặc',
            genre: 'Huyền Huyễn',
            rating: 4.9,
          ),
        ],
      );
    });

    final router = createAppRouter(initialLocation: '/explore');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await _waitFor(tester, find.text('Phàm Nhân Tu Tiên'));
    expect(find.text('Phàm Nhân Tu Tiên'), findsOneWidget);

    // Chuyển sang tab Xếp Hạng -> thấy dữ liệu rank_views từ cache.
    await tester.tap(find.text('Xếp Hạng'));
    await _waitFor(tester, find.text('Quỷ Bí Chi Chủ'));
    expect(find.text('Quỷ Bí Chi Chủ'), findsOneWidget);
  });
}
