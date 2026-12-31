import 'dart:convert';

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

  for (final baseUrl in [
    'file:///etc/passwd',
    'ftp://source.example.invalid',
    'https://',
    'https://[broken',
  ]) {
    test('rejects source base_url without a valid HTTP host: $baseUrl', () async {
      final manager = SourceRepoManager(db: appDb.db);

      await expectLater(
        manager.importFromJsonString(jsonEncode({
          'id': 'unsafe-source',
          'name': 'Sample',
          'base_url': baseUrl,
        })),
        throwsFormatException,
      );
      expect(await manager.listRepos(), isEmpty);
      expect(await manager.listSources(), isEmpty);
    });
  }

  test('filters unsafe mirror URLs and preserves valid HTTP mirrors', () async {
    final manager = SourceRepoManager(db: appDb.db);

    await manager.importFromJsonString(jsonEncode({
      'id': 'safe-source',
      'name': 'Sample',
      'base_url': 'https://source.example.invalid',
      'mirror_urls': [
        'file:///etc/passwd',
        'javascript:alert(1)',
        'ftp://mirror.example.invalid',
        'https://',
        'https://[broken',
        '/relative',
        '',
        ' https://mirror.example.invalid/path ',
        'http://mirror2.example.invalid',
      ],
    }));

    final source = (await manager.getSourceById('safe-source'))!;
    expect(source.mirrorUrls, [
      'https://mirror.example.invalid/path',
      'http://mirror2.example.invalid',
    ]);
  });

  test('validates repo URL before calling the fetcher', () async {
    var fetched = false;
    final manager = SourceRepoManager(
      db: appDb.db,
      fetcher: (_) async {
        fetched = true;
        return '{}';
      },
    );

    for (final url in ['https://', 'https://[broken', 'file:///etc/passwd']) {
      await expectLater(manager.importFromUrl(url), throwsFormatException);
    }
    expect(fetched, isFalse);
  });

  test('limits imported JSON by UTF-8 byte length before persisting', () async {
    final manager = SourceRepoManager(db: appDb.db);
    // The string has fewer than 10 MB code units, but more than 10 MB in UTF-8.
    final oversized = jsonEncode({
      'id': 'large-source',
      'name': List.filled(4 * 1024 * 1024, '中').join(),
      'base_url': 'https://source.example.invalid',
    });

    await expectLater(
      manager.importFromJsonString(oversized),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('10 MB'),
      )),
    );
    expect(await manager.listSources(), isEmpty);
    expect(await manager.listRepos(), isEmpty);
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

  test('reimport updates source configuration without deleting related data', () async {
    var now = DateTime.utc(2026, 12, 31);
    final manager = SourceRepoManager(db: appDb.db, clock: () => now);
    const repoUrl = 'https://index.example.invalid/sources.json';
    const initialSource = <String, Object?>{
      'id': 's1',
      'name': 'Sample source v1',
      'base_url': 'https://primary.example.invalid',
      'rule': {'content': '#content-v1'},
      'version': 1,
    };
    final initialImport = await manager.importFromJsonString(
      jsonEncode({
        'repo_name': 'Sample repo v1',
        'sources': [
          initialSource,
          {...initialSource, 'id': 's2'},
        ],
      }),
      repoUrl: repoUrl,
    );
    final foreignKeys = await appDb.db.rawQuery('PRAGMA foreign_keys');
    expect(foreignKeys.single.values.single, 1);
    await appDb.db.insert('books', {
      'id': 'b1',
      'source_id': 's1',
      'url': '/book/1',
      'book_identity_key': 'sample-book-1',
      'title': 'Sample book',
    });
    await manager.saveExploreSection(
      sourceId: 's1',
      section: 'featured',
      items: const [
        ExploreBookItem(sourceId: 's1', url: '/book/1', title: 'Sample book'),
      ],
    );
    final cacheBefore = await appDb.db.query('explore_cache');
    await appDb.db.update('source_repos', {'trusted': 1});
    await manager.toggleSourceEnabled('s1', false);
    await manager.updateSourceHealth('s1', 'needs_cookie');
    await manager.markRequiresWebviewCookieStrippingPlainCookies('s1');

    now = now.add(const Duration(minutes: 1));
    final updatedImport = await manager.importFromJsonString(
      jsonEncode({
        'repo_name': 'Sample repo v2',
        'sources': [
          {
            ...initialSource,
            'name': 'Sample source v2',
            'base_url': 'https://updated.example.invalid',
            'mirror_urls': ['https://mirror.example.invalid'],
            'lang': 'zh',
            'type': 'custom',
            'charset': 'gb18030',
            'headers': {'Referer': 'https://updated.example.invalid/'},
            'timeout_ms': 12000,
            'requires_webview_cookie': false,
            'rule': {'content': '#content-v2'},
            'version': 2,
          },
        ],
      }),
      repoUrl: repoUrl,
    );

    expect(updatedImport.repoId, initialImport.repoId);
    expect(updatedImport.importedCount, 1);
    final book = (await appDb.db.query('books')).single;
    expect(book['source_id'], 's1');
    expect(await appDb.db.query('explore_cache'), cacheBefore);
    final updated = (await manager.getSourceById('s1'))!;
    expect(updated.name, 'Sample source v2');
    expect(jsonDecode(updated.ruleJson), {'content': '#content-v2'});
    expect(updated.version, 2);
    expect(updated.repoId, initialImport.repoId);
    expect(updated.baseUrl, 'https://updated.example.invalid');
    expect(updated.mirrorUrls, ['https://mirror.example.invalid']);
    expect(updated.lang, 'zh');
    expect(updated.type, 'custom');
    expect(updated.charset, 'gb18030');
    expect(updated.headers, {'Referer': 'https://updated.example.invalid/'});
    expect(updated.timeoutMs, 12000);
    expect(updated.enabled, isFalse);
    expect(updated.healthStatus, 'needs_cookie');
    expect(updated.requiresWebviewCookie, isTrue);
    // A source absent from the refresh must keep its repo foreign key too.
    expect((await manager.getSourceById('s2'))!.repoId, initialImport.repoId);
    final repo = (await manager.listRepos()).single;
    expect(repo.name, 'Sample repo v2');
    expect(repo.url, repoUrl);
    expect(repo.trusted, isTrue);
    expect(repo.lastSyncAt, now.millisecondsSinceEpoch);
  });

  test('reuses an existing repo with the same URL and a different id', () async {
    final now = DateTime.utc(2026, 12, 31);
    const repoUrl = 'https://index.example.invalid/legacy.json';
    await appDb.db.insert('source_repos', {
      'id': 'legacy-repo',
      'url': repoUrl,
      'name': 'Legacy repo',
      'trusted': 1,
      'last_sync_at': 0,
    });
    await appDb.db.insert('sources', {
      'id': 'legacy-source',
      'repo_id': 'legacy-repo',
      'name': 'Legacy source',
      'base_url': 'https://legacy.example.invalid',
      'rule_json': '{}',
    });
    final manager = SourceRepoManager(db: appDb.db, clock: () => now);
    const sourceJson = '''
    {
      "repo_name": "Updated repo",
      "sources": [{
        "id": "s1",
        "name": "Sample source",
        "base_url": "https://primary.example.invalid"
      }]
    }
    ''';

    final result = await manager.importFromJsonString(
      sourceJson,
      repoUrl: repoUrl,
    );

    expect(result.repoId, 'legacy-repo');
    final repo = (await manager.listRepos()).single;
    expect(repo.id, 'legacy-repo');
    expect(repo.name, 'Updated repo');
    expect(repo.trusted, isTrue);
    expect(repo.lastSyncAt, now.millisecondsSinceEpoch);
    expect(
      (await manager.getSourceById('legacy-source'))!.repoId,
      'legacy-repo',
    );
    final source = (await manager.getSourceById('s1'))!;
    expect(source.repoId, 'legacy-repo');
    expect(source.enabled, isTrue);
    expect(source.healthStatus, 'unknown');
    expect(source.requiresWebviewCookie, isFalse);
  });

  test('reimport can enable a newly required WebView cookie', () async {
    final manager = SourceRepoManager(db: appDb.db);
    const source = <String, Object?>{
      'id': 's1',
      'name': 'Sample source',
      'base_url': 'https://primary.example.invalid',
    };
    await manager.importFromJsonString(jsonEncode(source));
    expect((await manager.getSourceById('s1'))!.requiresWebviewCookie, isFalse);

    await manager.importFromJsonString(jsonEncode({
      ...source,
      'requires_webview_cookie': true,
    }));

    expect((await manager.getSourceById('s1'))!.requiresWebviewCookie, isTrue);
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
