import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';

void main() {
  late AppDatabase appDb;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
  });

  tearDown(() async {
    await appDb.close();
  });

  test('imports Remote Source Index JSON and persists mirrors, charset, and headers', () async {
    const sampleIndexJson = '''
    {
      "repo_name": "Kho Nguồn Test",
      "sources": [
        {
          "id": "src_cn_sample",
          "name": "Nguồn Trung Mẫu",
          "base_url": "https://primary.example.invalid",
          "mirror_urls": ["https://mirror1.example.invalid"],
          "lang": "zh",
          "charset": "gb18030",
          "headers": {"Referer": "https://primary.example.invalid"},
          "timeout_ms": 12000,
          "rule": {"content": "#content"}
        }
      ]
    }
    ''';

    final manager = SourceRepoManager(
      db: appDb.db,
      fetcher: (_) async => sampleIndexJson,
    );

    final result = await manager.importFromUrl('https://index.example.invalid/sources.json');
    expect(result.repoName, 'Kho Nguồn Test');
    expect(result.importedCount, 1);

    final repos = await manager.listRepos();
    expect(repos, hasLength(1));
    expect(repos.first.name, 'Kho Nguồn Test');

    final sources = await manager.listSources();
    expect(sources, hasLength(1));
    expect(sources.first.id, 'src_cn_sample');
    expect(sources.first.charset, 'gb18030');
    expect(sources.first.mirrorUrls, ['https://mirror1.example.invalid']);
    expect(sources.first.headers['Referer'], 'https://primary.example.invalid');

    await manager.toggleSourceEnabled('src_cn_sample', false);
    expect(await manager.listSources(enabledOnly: true), isEmpty);
  });

  test('caches explore metadata with TTL (6-24h) and detects expiration', () async {
    var now = DateTime(2026, 12, 29, 10, 0);
    final manager = SourceRepoManager(
      db: appDb.db,
      clock: () => now,
    );

    await manager.importFromJsonString('''
    {
      "id": "src_vi_sample",
      "name": "Nguồn Việt Mẫu",
      "base_url": "https://vi.example.invalid"
    }
    ''');

    await manager.saveExploreSection(
      sourceId: 'src_vi_sample',
      section: 'featured',
      ttl: const Duration(hours: 12),
      items: const [
        ExploreBookItem(
          sourceId: 'src_vi_sample',
          url: '/truyen/kiem-lai',
          title: 'Kiếm Lai',
          author: 'Phong Hỏa Hí Chư Hầu',
          genre: 'Tiên Hiệp',
          rating: 4.8,
          totalChapters: 1200,
        ),
      ],
    );

    final fresh = await manager.getExploreSection(
      sourceId: 'src_vi_sample',
      section: 'featured',
    );
    expect(fresh, isNotNull);
    expect(fresh!.isExpired, isFalse);
    expect(fresh.items, hasLength(1));
    expect(fresh.items.first.title, 'Kiếm Lai');

    // Tiến đồng hồ quá 13 giờ -> hết hạn TTL.
    now = now.add(const Duration(hours: 13));
    final expired = await manager.getExploreSection(
      sourceId: 'src_vi_sample',
      section: 'featured',
    );
    expect(expired!.isExpired, isTrue);

    final deleted = await manager.clearExpiredExploreCache();
    expect(deleted, 1);
  });

  test('rejects invalid URL scheme and malformed JSON cleanly', () async {
    final manager = SourceRepoManager(db: appDb.db);

    await expectLater(
      manager.importFromUrl('ftp://bad.example.invalid/sources.json'),
      throwsFormatException,
    );
    await expectLater(
      manager.importFromJsonString('{"invalid": true}'),
      throwsFormatException,
    );
  });
}
