import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/source/source_rule.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/settings/local_dict_file_picker_dialog.dart';
import 'package:open_novel_ai/ui/settings/source_manager_screen.dart';
import 'package:path/path.dart' as p;

class _FakeSearchSourceService extends SourceService {
  _FakeSearchSourceService({required this.onSearch});

  final Future<List<ExploreBookItem>> Function(
    SourcePluginRecord source,
    String query,
  ) onSearch;

  @override
  Future<List<ExploreBookItem>> search(
    SourcePluginRecord source,
    String query, {
    CancelToken? cancelToken,
  }) {
    return onSearch(source, query);
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
  }
}

Future<void> _unmountAndDrain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
}

void main() {
  group('Source Editor & Live Search Test (Chặng 1)', () {
    late AppDatabase appDb;
    late SourceRepoManager repoManager;

    setUp(() async {
      appDb = await AppDatabase.openInMemory();
      repoManager = SourceRepoManager(db: appDb.db);
    });

    tearDown(() async {
      await appDb.close();
    });

    testWidgets(
      'edits saved source, runs live search preview, preserves explore block, and persists changes',
      (tester) async {
        final initialSourceJson = jsonEncode({
          'id': 'src_edit_1',
          'name': 'Nguồn Thử Cũ',
          'base_url': 'https://edit-fixture.invalid',
          'lang': 'zh',
          'charset': 'gbk',
          'rule': {
            'schema_version': 1,
            'detail': {
              'title_selector': 'h1',
              'author_selector': '.author',
              'intro_selector': '#intro',
            },
            'toc': {
              'item_selector': '#list dd a',
              'max_pages': 5,
            },
            'chapter': {
              'content_selector': '#content',
              'max_pages': 3,
              'remove_selectors': ['script', '.ads'],
            },
            'search': {
              'url_template': 'https://edit-fixture.invalid/search?q={query}',
              'method': 'GET',
              'query_encoding': 'gbk',
              'item_selector': '.result-item',
              'title_selector': 'h3 a',
              'author_selector': '.author',
            },
            'explore': {
              'hot': {
                'url': 'https://edit-fixture.invalid/hot/',
                'item_selector': '.hot-item',
                'title_selector': 'a',
              },
            },
          },
        });

        await tester.runAsync(
          () => repoManager.importFromJsonString(initialSourceJson),
        );

        String? capturedQuery;
        String? capturedSearchUrl;
        final fakeService = _FakeSearchSourceService(
          onSearch: (source, query) async {
            capturedQuery = query;
            final rule = SourceRule.fromJsonString(source.ruleJson);
            capturedSearchUrl = rule.search?.urlTemplate;
            return const [
              ExploreBookItem(
                sourceId: 'src_edit_1',
                url: 'https://edit-fixture.invalid/book/1',
                title: 'Phàm Nhân Tu Tiên Mẫu',
                author: 'Tác Giả A',
              ),
              ExploreBookItem(
                sourceId: 'src_edit_1',
                url: 'https://edit-fixture.invalid/book/2',
                title: 'Kiếm Đạo Độc Tôn Mẫu',
                author: 'Tác Giả B',
              ),
            ];
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(appDb),
              secretStoreProvider.overrideWithValue(InMemorySecretStore()),
              sourceServiceProvider.overrideWithValue(fakeService),
            ],
            child: const MaterialApp(home: SourceManagerScreen()),
          ),
        );

        await _waitFor(tester, find.text('Nguồn Thử Cũ'));
        expect(find.byTooltip('Sửa nguồn'), findsOneWidget);

        await tester.tap(find.byTooltip('Sửa nguồn'));
        await _waitFor(tester, find.text('Chỉnh sửa nguồn: Nguồn Thử Cũ'));

        // Chỉnh tên nguồn & thêm next_page_selector cho mục lục.
        await tester.enterText(
          find.widgetWithText(TextField, 'Tên hiển thị nguồn'),
          'Nguồn Thử Mới',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'toc.next_page_selector (tùy chọn)'),
          '.pagination a.next',
        );

        // Cuộn dialog xuống phần Tìm kiếm và bấm "Thử tìm kiếm ngay" để kiểm chứng live.
        final dialogScroll = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SingleChildScrollView),
        );
        final testSearchBtn = find.text('Thử tìm kiếm ngay');
        for (var i = 0; i < 6; i++) {
          await tester.drag(dialogScroll, const Offset(0, -300));
          await tester.pumpAndSettle();
        }
        await tester.tap(testSearchBtn);
        await _waitFor(
          tester,
          find.text('Khớp 2 truyện (hiển thị tối đa 5):'),
        );

        expect(capturedQuery, '仙');
        expect(
          capturedSearchUrl,
          'https://edit-fixture.invalid/search?q={query}',
        );
        expect(find.text('• Phàm Nhân Tu Tiên Mẫu — Tác Giả A'), findsOneWidget);
        expect(find.text('• Kiếm Đạo Độc Tôn Mẫu — Tác Giả B'), findsOneWidget);

        // Bấm Lưu thay đổi và kiểm chứng SQLite đã lưu chuẩn + giữ nguyên khối explore.
        await tester.tap(find.text('Lưu thay đổi'));
        await _waitFor(tester, find.text('Nguồn Thử Mới'));

        final updated = await tester.runAsync(
          () => repoManager.getSourceById('src_edit_1'),
        );
        expect(updated, isNotNull);
        expect(updated!.name, 'Nguồn Thử Mới');
        final decoded = jsonDecode(updated.ruleJson) as Map<String, dynamic>;
        expect(
          (decoded['toc'] as Map<String, dynamic>)['next_page_selector'],
          '.pagination a.next',
        );
        expect(decoded['explore'], isNotNull);

        await _unmountAndDrain(tester);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  });

  group('LocalDictFilePickerDialog (pure Dart, 0 external deps)', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('opennovel_picker_');
      final sub = Directory(p.join(tempRoot.path, 'DictPack'));
      await sub.create(recursive: true);
      await File(p.join(tempRoot.path, 'ignore_me.jpg'))
          .writeAsString('not a dict');
      await File(p.join(tempRoot.path, 'QuickTranslator.zip'))
          .writeAsBytes(const [1, 2, 3, 4]);
      await File(p.join(sub.path, 'VietPhrase.txt'))
          .writeAsString('修仙=tu tiên\n');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    testWidgets(
      'filters extensions, navigates into subfolder, and returns chosen file path',
      (tester) async {
        String? pickedPath;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      pickedPath = await showDialog<String>(
                        context: context,
                        builder: (_) => LocalDictFilePickerDialog(
                          allowedExtensions: const ['.zip', '.txt'],
                          initialRoots: [tempRoot],
                        ),
                      );
                    },
                    child: const Text('Mở trình chọn'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Mở trình chọn'));
        await _waitFor(tester, find.text('QuickTranslator.zip'));

        // Chỉ hiển thị .zip/.txt và thư mục con, ẩn .jpg.
        expect(find.text('QuickTranslator.zip'), findsOneWidget);
        expect(find.text('DictPack'), findsOneWidget);
        expect(find.text('ignore_me.jpg'), findsNothing);

        // Đi vào thư mục con DictPack -> chọn VietPhrase.txt.
        await tester.tap(find.text('DictPack'));
        await _waitFor(tester, find.text('VietPhrase.txt'));

        await tester.tap(find.text('VietPhrase.txt'));
        await tester.pumpAndSettle();

        expect(pickedPath, p.join(tempRoot.path, 'DictPack', 'VietPhrase.txt'));
        await _unmountAndDrain(tester);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  });
}
