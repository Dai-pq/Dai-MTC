import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/core/translator/chapter_translation_coordinator.dart';
import 'package:open_novel_ai/ui/reader/reader_screen.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

class _DelayedChapterClient extends SourceHttpClient {
  final secondRequested = Completer<void>();
  final secondResponse = Completer<SourceFetchResult>();
  final requestedPaths = <String>[];

  SourceFetchResult response(int chapter) {
    final html = '<h1>Chương $chapter</h1>'
        '<div id="content">Nội dung chương $chapter.</div>';
    return SourceFetchResult(
      url: Uri.parse('https://example.invalid/b/$chapter'),
      statusCode: 200,
      bytes: Uint8List.fromList(utf8.encode(html)),
      html: html,
      headers: const {},
      isCloudflareBlocked: false,
      usedMirrorIndex: 0,
    );
  }

  @override
  Future<SourceFetchResult> fetch(
    SourceEndpointConfig config,
    String pathOrUrl, {
    CancelToken? cancelToken,
  }) async {
    final path = Uri.parse(pathOrUrl).path;
    requestedPaths.add(path);
    if (path == '/b/2') {
      secondRequested.complete();
      return secondResponse.future;
    }
    if (path == '/b/3') return response(3);
    throw StateError('Unexpected chapter request: $pathOrUrl');
  }
}

class _DelayedSecretStore extends InMemorySecretStore {
  final pendingRead = Completer<void>();
  final readCounts = <String, int>{};

  @override
  Future<String?> read(String key) async {
    readCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
    await pendingRead.future;
    return super.read(key);
  }
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _nextChapter(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Cài đặt trình đọc'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.tap(find.text('Thông tin'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.tap(
    find.ancestor(
      of: find.text('Chương sau'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    ),
  );
  // A chapter request can stay pending, so only advance the sheet animation.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _drainReaderIo(WidgetTester tester) async {
  // The visible chapter is already stable; late SQLite callbacks still need
  // frames to resume in the widget test's async zone.
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
}

void main() {
  late AppDatabase appDb;
  late BookRepository repo;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = BookRepository(appDb.db);

    await repo.upsertBook(
      const BookRecord(
        id: 'b_reader',
        bookIdentityKey: 'truyen_doc_thu',
        title: 'Truyện Đọc Thử',
        author: 'Tác Giả Mẫu',
        intro: 'Giới thiệu mẫu cho màn Chi Tiết.',
        inBookmark: true,
      ),
    );
    await repo.upsertChapters('b_reader', const [
      ChapterRecord(
        id: 'ch_1',
        bookId: 'b_reader',
        idx: 1,
        title: 'Chương 1: Khởi đầu',
        url: 'https://example.test/b/1',
      ),
    ]);
    await repo.saveChapterRaw(
      chapterId: 'ch_1',
      rawText: 'Ta gặp tên lỗi dịch trên đường tới thành cổ.',
      rawHash: 'hash_ch_1',
    );
    await appDb.db.insert('replace_rules', {
      'id': 'rr_1',
      'scope': 'book',
      'book_id': 'b_reader',
      'pattern': 'tên lỗi dịch',
      'replacement': 'Lâm Phong',
      'is_regex': 0,
      'whole_word': 1,
      'case_sensitive': 0,
      'priority': 10,
      'is_enabled': 1,
      'created_at': 1,
    });
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets('Late chapter 2 cannot overwrite chapter 3 or reading progress',
      (tester) async {
    final client = _DelayedChapterClient();
    addTearDown(() {
      if (!client.secondResponse.isCompleted) {
        client.secondResponse.complete(client.response(2));
      }
    });
    await tester.runAsync(() async {
      await appDb.db.insert('sources', {
        'id': 's_reader',
        'name': 'Nguồn mẫu',
        'base_url': 'https://example.invalid',
        'lang': 'vi',
        'rule_json': jsonEncode({
          'detail': {'title_selector': 'h1'},
          'toc': {'item_selector': 'a'},
          'chapter': {'content_selector': '#content'},
        }),
      });
      await appDb.db.update(
        'books',
        {'source_id': 's_reader'},
        where: 'id = ?',
        whereArgs: ['b_reader'],
      );
      await repo.upsertChapters('b_reader', const [
        ChapterRecord(
          id: 'ch_2',
          bookId: 'b_reader',
          idx: 2,
          title: 'Chương 2',
          url: 'https://example.invalid/b/2',
        ),
        ChapterRecord(
          id: 'ch_3',
          bookId: 'b_reader',
          idx: 3,
          title: 'Chương 3',
          url: 'https://example.invalid/b/3',
        ),
      ]);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          sourceHttpClientProvider.overrideWithValue(client),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ReaderScreen(bookId: 'b_reader', chapterId: 'ch_1'),
        ),
      ),
    );
    await _waitFor(tester, find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'));
    expect(find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'), findsOneWidget);
    await _nextChapter(tester);
    for (var i = 0; i < 30 && !client.secondRequested.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(client.secondRequested.isCompleted, isTrue);
    expect(client.secondResponse.isCompleted, isFalse);

    await _nextChapter(tester);
    await _waitFor(tester, find.text('Nội dung chương 3.'));
    expect(find.text('Nội dung chương 3.'), findsOneWidget);
    expect(client.requestedPaths, ['/b/2', '/b/3']);
    var progress = await tester.runAsync(() => repo.getReadingProgress('b_reader'));
    expect(progress?.chapterId, 'ch_3');

    client.secondResponse.complete(client.response(2));
    await _drainReaderIo(tester);
    final lateContent = await tester.runAsync(() => repo.getChapterContent('ch_2'));
    expect(lateContent?.rawText, 'Nội dung chương 2.');
    await tester.pumpAndSettle();
    expect(find.text('Nội dung chương 3.'), findsOneWidget);
    expect(find.text('Nội dung chương 2.'), findsNothing);
    progress = await tester.runAsync<ReadingProgressRecord?>(
      () => repo.getReadingProgress('b_reader'),
    );
    expect(progress?.chapterId, 'ch_3');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Joined translation finishes in background after changing chapters',
      (tester) async {
    final coordinator = ChapterTranslationCoordinator();
    late final Completer<TranslationResult> pendingTranslation;
    late final Future<TranslationResult> job;
    const result = TranslationResult(
      translatedTitle: 'Chương một đã dịch',
      paragraphs: ['Bản dịch chương một.'],
      newTerms: [],
      summary: '',
      model: 'test',
      tokensIn: 1,
      tokensOut: 1,
    );
    await tester.runAsync(() async {
      await repo.upsertChapters('b_reader', const [
        ChapterRecord(
          id: 'ch_2',
          bookId: 'b_reader',
          idx: 2,
          title: 'Chương 2',
          url: 'https://example.invalid/b/2',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'ch_2',
        rawText: 'Nội dung chương 2.',
        rawHash: 'hash_2',
      );
    });
    await tester.runAsync(() async {
      pendingTranslation = Completer<TranslationResult>();
      job = coordinator.runExclusive('ch_1', () async {
        final translated = await pendingTranslation.future;
        await repo.saveTranslation(
          bookId: 'b_reader',
          chapterId: 'ch_1',
          result: translated,
        );
        return translated;
      });
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        if (!pendingTranslation.isCompleted) pendingTranslation.complete(result);
        await job;
      });
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          chapterTranslationCoordinatorProvider.overrideWithValue(coordinator),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ReaderScreen(bookId: 'b_reader', chapterId: 'ch_1'),
        ),
      ),
    );
    await _waitFor(tester, find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'));
    await tester.tap(find.byIcon(Icons.translate));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await _nextChapter(tester);
    await _waitFor(tester, find.text('Nội dung chương 2.'));
    expect(find.text('Nội dung chương 2.'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Đang gửi chương tới AI dịch...'), findsNothing);

    await tester.runAsync(() async {
      pendingTranslation.complete(result);
      await job;
    });
    await _drainReaderIo(tester);
    expect(coordinator.isInFlight('ch_1'), isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Nội dung chương 2.'), findsOneWidget);
    expect(find.text('Bản dịch chương một.'), findsNothing);
    final translated = await tester.runAsync(() => repo.getChapterContent('ch_1'));
    expect(translated?.displayText, 'Bản dịch chương một.');
    final progress = await tester.runAsync(() => repo.getReadingProgress('b_reader'));
    expect(progress?.chapterId, 'ch_2');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Reader locks translation before a delayed config read on double tap',
      (tester) async {
    final secretStore = _DelayedSecretStore();
    addTearDown(() {
      if (!secretStore.pendingRead.isCompleted) {
        secretStore.pendingRead.complete();
      }
    });
    await tester.runAsync(() async {
      await appDb.db.insert('sources', {
        'id': 'source_zh',
        'name': 'Nguồn Trung mẫu',
        'base_url': 'https://reader.invalid',
        'lang': 'zh',
        'rule_json': '{}',
      });
      await appDb.db.update(
        'books',
        {'source_id': 'source_zh'},
        where: 'id = ?',
        whereArgs: ['b_reader'],
      );
      await repo.saveChapterRaw(
        chapterId: 'ch_1',
        rawText: '这是测试段落。',
        rawHash: 'hash_zh',
      );
      // Chọn rõ Gemini (chưa gắn key) để kiểm chứng khóa double-tap CON-02 + thông báo thiếu API key.
      await secretStore.write('open_novel_ai.active_provider', 'gemini');
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(secretStore),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ReaderScreen(bookId: 'b_reader', chapterId: 'ch_1'),
        ),
      ),
    );
    await _waitFor(tester, find.text('这是测试段落。'));
    expect(find.byIcon(Icons.translate), findsOneWidget);
    expect(secretStore.readCounts, isEmpty);

    // No frame between taps: both events can reach the old button callback.
    await tester.tap(find.byIcon(Icons.translate));
    await tester.tap(find.byIcon(Icons.translate));
    await tester.pump();
    expect(find.byIcon(Icons.translate), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Đang gửi chương tới AI dịch...'), findsOneWidget);
    expect(secretStore.pendingRead.isCompleted, isFalse);

    // Let SQLite finish its queue check while the config read stays blocked.
    await tester.runAsync(() async {
      for (var i = 0; i < 30 && secretStore.readCounts.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(secretStore.readCounts, {'open_novel_ai.active_provider': 1});

    secretStore.pendingRead.complete();
    await _waitFor(
      tester,
      find.text('Chưa thiết lập API Key AI để dịch chương.'),
    );
    expect(find.text('Chưa thiết lập API Key AI để dịch chương.'), findsOneWidget);
    expect(secretStore.readCounts, hasLength(4));
    expect(secretStore.readCounts.values, everyElement(1));
    expect(find.byIcon(Icons.translate), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('这是测试段落。'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    final content = await tester.runAsync(() => repo.getChapterContent('ch_1'));
    expect(content!.hasTranslation, isFalse);
  });

  testWidgets(
      'BookDetail opens Reader with non-destructive replace_rules and Settings sheet',
      (tester) async {
    final router = createAppRouter(initialLocation: '/book/b_reader');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(appDb)],
        child: MaterialApp.router(
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );
    await _waitFor(tester, find.text('Đọc ngay'));

    expect(find.text('Truyện Đọc Thử'), findsWidgets);
    expect(find.text('Đọc ngay'), findsOneWidget);

    await tester.tap(find.text('Đọc ngay'));
    await _waitFor(
      tester,
      find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'),
    );

    // Non-destructive replacement applied on screen
    expect(
      find.text('Ta gặp Lâm Phong trên đường tới thành cổ.'),
      findsOneWidget,
    );

    // Verify raw text in SQLite is NOT mutated
    final rawRows = await tester.runAsync(
      () => appDb.db.query(
        'chapter_raw',
        where: 'chapter_id = ?',
        whereArgs: ['ch_1'],
      ),
    );
    expect(
      rawRows!.first['raw_text'],
      'Ta gặp tên lỗi dịch trên đường tới thành cổ.',
    );

    // Open Reader Settings sheet: kiểm chứng đủ 3 font SIL OFL nhúng thật, thanh giãn dòng (B4) & chế độ Lật trang chuẩn TextPainter (GĐ 14.5).
    await tester.tap(find.byTooltip('Cài đặt trình đọc'));
    await tester.pumpAndSettle();
    expect(find.text('Lật trang'), findsOneWidget);
    expect(find.text('Giãn dòng'), findsOneWidget);
    expect(find.text('Noto Serif'), findsOneWidget);
    expect(find.text('Literata'), findsOneWidget);
    expect(find.text('Noto Sans'), findsOneWidget);
    await tester.tap(find.text('Lật trang'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Lật trang'))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsOneWidget);
    expect(find.textContaining('Trang 1 /'), findsOneWidget);

    for (final fontFile in const [
      'assets/fonts/NotoSerif-Regular.ttf',
      'assets/fonts/NotoSerif-Bold.ttf',
      'assets/fonts/Literata-Regular.ttf',
      'assets/fonts/Literata-Bold.ttf',
      'assets/fonts/NotoSans-Regular.ttf',
      'assets/fonts/NotoSans-Bold.ttf',
    ]) {
      expect(File(fontFile).existsSync(), isTrue, reason: 'Missing $fontFile');
    }
  });

  test('StreamPreviewThrottler throttles rapid SSE bursts to ~90ms while preserving latest text (PERF-02)',
      () async {
    final emitted = <String>[];
    final throttler = StreamPreviewThrottler(
      interval: const Duration(milliseconds: 90),
      onEmit: emitted.add,
    );
    addTearDown(throttler.dispose);

    for (var i = 1; i <= 25; i++) {
      throttler.push('chunk-$i');
    }
    // Lần đầu phát ngay; 24 lần dồn trong cùng cửa sổ bị gom lại.
    expect(emitted, ['chunk-1']);

    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(emitted, ['chunk-1', 'chunk-25']);
  });

  testWidgets('Scrolling updates Reader progress percentage via ValueNotifier without losing content (PERF-02)',
      (tester) async {
    final longBody = List.generate(
      80,
      (i) => 'Đoạn văn dài số ${i + 1}: Lâm Phong bước tiếp trên con đường tu tiên đầy chông gai.',
    ).join('\n\n');
    await tester.runAsync(() async {
      await repo.saveChapterRaw(
        chapterId: 'ch_1',
        rawText: longBody,
        rawHash: 'hash_long',
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ReaderScreen(bookId: 'b_reader', chapterId: 'ch_1'),
        ),
      ),
    );
    await _waitFor(tester, find.textContaining('Đoạn văn dài số 1:'));
    expect(find.text('0%'), findsOneWidget);
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(SliverList), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pump();
    expect(find.text('0%'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await _drainReaderIo(tester);
  });

  testWidgets(
      'ReaderScreen virtualizes 400 translated paragraphs with SliverList (PERF-02 / #6)',
      (tester) async {
    await tester.runAsync(() async {
      await repo.upsertBook(
        const BookRecord(
          id: 'b_sliver',
          bookIdentityKey: 'sliver|test',
          title: 'Truyện Siêu Dài',
        ),
      );
      await repo.upsertChapters('b_sliver', const [
        ChapterRecord(
          id: 'ch_sliver',
          bookId: 'b_sliver',
          idx: 1,
          title: 'Chương 1',
          url: '/sliver/1',
        ),
      ]);
      final rawParas = [
        for (var i = 1; i <= 400; i++) '第$i段原文内容很长用于测试虚拟列表滚动性能。',
      ];
      final trParas = [
        for (var i = 1; i <= 400; i++)
          'Đoạn dịch ảo hóa số $i với nội dung đầy đủ để kiểm chứng SliverList chỉ dựng quanh khung nhìn.',
      ];
      await repo.saveChapterRaw(
        chapterId: 'ch_sliver',
        rawText: rawParas.join('\n'),
        rawHash: 'hash_sliver',
      );
      await repo.saveTranslation(
        bookId: 'b_sliver',
        chapterId: 'ch_sliver',
        result: TranslationResult(
          translatedTitle: 'Chương 1 (400 đoạn)',
          paragraphs: trParas,
          newTerms: const [],
          summary: '',
          model: 'vietphrase-offline',
          tokensIn: 0,
          tokensOut: 0,
        ),
      );
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const ReaderScreen(bookId: 'b_sliver', chapterId: 'ch_sliver'),
        ),
      ),
    );
    await _waitFor(tester, find.textContaining('Đoạn dịch ảo hóa số 1 '));
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(SliverList), findsOneWidget);
    // Không dựng toàn bộ 400 đoạn cùng lúc — đoạn 390 chưa được mount ban đầu.
    expect(find.textContaining('Đoạn dịch ảo hóa số 390 '), findsNothing);
    final mountedParas =
        find.textContaining('Đoạn dịch ảo hóa số ').evaluate().length;
    expect(mountedParas, greaterThan(0));
    expect(mountedParas, lessThan(80));

    await tester.pumpWidget(const SizedBox.shrink());
    await _drainReaderIo(tester);
  });
}
