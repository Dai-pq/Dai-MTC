import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/reader/reader_paginator.dart';
import 'package:open_novel_ai/ui/reader/reader_screen.dart';

class _RecordingSettingsRepository extends BookRepository {
  _RecordingSettingsRepository(super.db);

  final writes = <MapEntry<String, String>>[];
  final _pendingWrites = <Future<void>>[];
  int completedWrites = 0;
  int inFlightIo = 0;

  @override
  Future<void> setSetting(String key, String value) {
    writes.add(MapEntry(key, value));
    inFlightIo++;
    final write = super.setSetting(key, value).then((_) {
      completedWrites++;
    }).whenComplete(() => inFlightIo--);
    _pendingWrites.add(write);
    return write;
  }

  @override
  Future<void> saveReadingProgress({
    required String bookId,
    required String chapterId,
    required int chapterIdx,
    required double scrollPercent,
    double scrollOffset = 0.0,
    bool markInHistory = true,
  }) {
    inFlightIo++;
    final future = super
        .saveReadingProgress(
          bookId: bookId,
          chapterId: chapterId,
          chapterIdx: chapterIdx,
          scrollPercent: scrollPercent,
          scrollOffset: scrollOffset,
          markInHistory: markInHistory,
        )
        .whenComplete(() => inFlightIo--);
    _pendingWrites.add(future);
    return future;
  }

  Future<void> drainWrites() async {
    await Future.wait(_pendingWrites);
  }
}

double _textHeight(String text, TextStyle style, double width) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  );
  try {
    painter.layout(maxWidth: width);
    return painter.height;
  } finally {
    painter.dispose();
  }
}

void _expectValidUtf16(String text) {
  final units = text.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final unit = units[i];
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      expect(i + 1, lessThan(units.length));
      expect(units[++i], inInclusiveRange(0xDC00, 0xDFFF));
    } else {
      expect(unit, isNot(inInclusiveRange(0xDC00, 0xDFFF)));
    }
  }
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Cài đặt trình đọc'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.text('Cỡ chữ'), findsOneWidget);
}

Future<void> _drainSettingsWrites(
  WidgetTester tester,
  _RecordingSettingsRepository repo,
) async {
  // Progress transactions can outlive settings writes and still hold SQLite's
  // lock. Alternate real I/O with fake-zone microtasks until both are finished.
  for (var i = 0;
      i < 60 &&
          (repo.completedWrites < repo.writes.length || repo.inFlightIo != 0);
      i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  expect(repo.completedWrites, repo.writes.length);
  expect(repo.inFlightIo, 0);
}

Slider _settingsSlider(WidgetTester tester, String label) {
  return tester.widget<Slider>(
    find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)),
      matching: find.byType(Slider),
    ),
  );
}

void main() {
  testWidgets('ReaderPaginator splits long Vietnamese text accurately by TextPainter metrics',
      (tester) async {
    final longBody = List.generate(
      18,
      (i) => 'Đoạn văn thứ ${i + 1}: Gió sớm thổi nhẹ qua sân đá, '
          'Lâm Phong tĩnh tâm điều tức linh khí trong đan điền để chuẩn bị đột phá cảnh giới mới.',
    ).join('\n\n');

    final smallFontPages = ReaderPaginator.paginate(
      title: 'Chương 1: Khởi Hành',
      bodyText: longBody,
      titleStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      bodyStyle: const TextStyle(fontSize: 14, height: 1.5),
      maxWidth: 320,
      maxHeight: 420,
    );

    final largeFontPages = ReaderPaginator.paginate(
      title: 'Chương 1: Khởi Hành',
      bodyText: longBody,
      titleStyle: const TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
      bodyStyle: const TextStyle(fontSize: 26, height: 1.7),
      maxWidth: 320,
      maxHeight: 420,
    );

    expect(smallFontPages.length, greaterThan(1));
    expect(largeFontPages.length, greaterThan(smallFontPages.length));
    expect(smallFontPages.first.isFirstPage, isTrue);
    expect(smallFontPages.first.title, 'Chương 1: Khởi Hành');
    expect(smallFontPages[1].isFirstPage, isFalse);

    // Đảm bảo không làm mất đoạn cuối khi phân trang.
    final combined = smallFontPages.map((p) => p.body).join('\n\n');
    expect(combined, contains('Đoạn văn thứ 1:'));
    expect(combined, contains('Đoạn văn thứ 18:'));
  });

  group('PERF-03: one layout per remaining fragment', () {
    const style = TextStyle(fontSize: 18, height: 1);
    const width = 180.0;

    for (final body in ['', ' \n\t\r\n   ']) {
      testWidgets('empty or whitespace body ${body.length}', (tester) async {
        var layouts = 0;
        final pages = ReaderPaginator.paginate(
          title: 'Tiêu đề',
          bodyText: body,
          titleStyle: style,
          bodyStyle: style,
          maxWidth: width,
          maxHeight: 140,
          onTextPainterLayout: () => layouts++,
        );

        expect(pages, hasLength(1));
        expect(pages.single.isFirstPage, isTrue);
        expect(pages.single.title, 'Tiêu đề');
        expect(pages.single.body, '(Chương chưa tải nội dung)');
        expect(layouts, 0);
      });
    }

    testWidgets('three-page paragraph layouts equal title plus three fragments',
        (tester) async {
      final body = List.filled(800, 'a').join();
      final height = _textHeight(body, style, width) / 2.5;
      expect(height, greaterThan(80));
      var layouts = 0;
      final pages = ReaderPaginator.paginate(
        title: 'T',
        bodyText: body,
        titleStyle: style,
        bodyStyle: style,
        maxWidth: width,
        maxHeight: height,
        titleGap: 0,
        onTextPainterLayout: () {
          expect(++layouts, lessThanOrEqualTo(10));
        },
      );

      expect(pages, hasLength(3));
      expect(layouts, 4);
      expect(pages.map((p) => p.body).join(), body);
      for (final page in pages) {
        final titleHeight = page.isFirstPage ? _textHeight('T', style, width) : 0;
        expect(
          _textHeight(page.body, style, width) + titleHeight,
          lessThanOrEqualTo(height + 0.01),
        );
      }
    });

    for (final length in [30, 800]) {
      testWidgets('reuses layout after flushing a nearly full page ($length)',
          (tester) async {
        const titleStyle = TextStyle(fontSize: 70, height: 1);
        final nextParagraph = List.filled(length, 'b').join();
        final height = _textHeight('T', titleStyle, width) +
            _textHeight('a', style, width) +
            12 +
            9;
        var layouts = 0;
        final pages = ReaderPaginator.paginate(
          title: 'T',
          bodyText: 'a\n$nextParagraph',
          titleStyle: titleStyle,
          bodyStyle: style,
          maxWidth: width,
          maxHeight: height,
          titleGap: 0,
          onTextPainterLayout: () {
            expect(++layouts, lessThanOrEqualTo(length + 2));
          },
        );

        expect(pages.first.body, 'a');
        expect(pages.skip(1).map((p) => p.body).join(), nextParagraph);
        expect(layouts, pages.length + 1);
        expect(pages.length, length == 30 ? 2 : greaterThan(3));
      });
    }

    final cases = {
      'very long paragraph': List.filled(250, 'Đoạn văn giả lập rất dài.').join(' '),
      '800-character word': List.filled(800, 'a').join(),
      'Vietnamese accents':
          List.filled(100, 'Nguyễn Ánh Tuyết ngắm ánh nắng.').join(' '),
      'combining accents':
          List.filled(100, 'Nguye\u0302\u0303n A\u0301nh Tuye\u0302\u0301t').join(' '),
      'CJK without spaces': List.filled(150, '林风站在青云峰巅').join(),
      'emoji surrogate pairs': List.filled(200, '😀🚀🌸a').join(),
    };
    for (final entry in cases.entries) {
      testWidgets('preserves ${entry.key} across more than three pages',
          (tester) async {
        var layouts = 0;
        final pages = ReaderPaginator.paginate(
          title: 'T',
          bodyText: entry.value,
          titleStyle: style,
          bodyStyle: style,
          maxWidth: width,
          maxHeight: 140,
          onTextPainterLayout: () {
            // Fail promptly if a regression stops consuming the remaining text.
            expect(++layouts, lessThanOrEqualTo(entry.value.length + 1));
          },
        );

        expect(pages.length, greaterThan(3));
        expect(layouts, pages.length + 1);
        final combined = pages.map((p) => p.body).join();
        expect(
          combined.replaceAll(RegExp(r'\s'), ''),
          entry.value.replaceAll(RegExp(r'\s'), ''),
        );
        if (!entry.value.contains(' ')) {
          expect(combined, entry.value);
        }
        for (final page in pages) {
          expect(page.body, isNotEmpty);
          _expectValidUtf16(page.body);
          final titleHeight =
              page.isFirstPage ? _textHeight('T', style, width) + 16 : 0;
          expect(
            _textHeight(page.body, style, width) + titleHeight,
            lessThanOrEqualTo(140.01),
          );
        }
      });
    }

    testWidgets('oversized title moves body without laying it out twice',
        (tester) async {
      var layouts = 0;
      final pages = ReaderPaginator.paginate(
        title: 'T',
        bodyText: 'Nội dung',
        titleStyle: const TextStyle(fontSize: 160),
        bodyStyle: style,
        maxWidth: width,
        maxHeight: 100,
        onTextPainterLayout: () => layouts++,
      );

      expect(pages, hasLength(2));
      expect(pages.first.body, isEmpty);
      expect(pages.last.body, 'Nội dung');
      expect(layouts, 2);
    });

    testWidgets('a glyph larger than the viewport still makes UTF-16 safe progress',
        (tester) async {
      const body = '😀a🚀林';
      var layouts = 0;
      final pages = ReaderPaginator.paginate(
        title: '',
        bodyText: body,
        titleStyle: style,
        bodyStyle: const TextStyle(fontSize: 100),
        textScaler: const TextScaler.linear(2),
        maxWidth: 41,
        maxHeight: 81,
        onTextPainterLayout: () {
          expect(++layouts, lessThanOrEqualTo(body.length + 1));
        },
      );

      expect(pages.map((p) => p.body).join(), body);
      for (final page in pages) {
        _expectValidUtf16(page.body);
      }
    });
  });

  group('PERF-03: deferred ReaderSettings SQLite writes', () {
    late AppDatabase appDb;
    late _RecordingSettingsRepository repo;

    setUp(() async {
      appDb = await AppDatabase.openInMemory();
      repo = _RecordingSettingsRepository(appDb.db);
    });

    tearDown(() async {
      await repo.drainWrites();
      await appDb.close();
    });

    for (final flush in [false, true]) {
      test('ten font ticks write once on ${flush ? 'flush' : 'change end'}',
          () async {
        final notifier = ReaderSettingsNotifier(repo);
        addTearDown(notifier.dispose);
        for (var i = 0; i < 10; i++) {
          final size = 17.0 + i;
          notifier.setFontSize(size, persist: false);
          expect(notifier.state.fontSize, size);
        }
        expect(repo.writes, isEmpty);
        expect(await repo.getAllSettings(), isEmpty);

        if (flush) {
          notifier.flushPendingPersistence();
        } else {
          notifier.setFontSize(26.0, persist: true);
        }
        notifier.flushPendingPersistence();
        await repo.drainWrites();

        expect(repo.writes, hasLength(1));
        expect(repo.writes.single.key, 'reader.font_size');
        expect(repo.writes.single.value, '26.0');
        expect(await repo.getAllSettings(), {'reader.font_size': '26.0'});
      });

      test('ten line height ticks write once on ${flush ? 'flush' : 'change end'}',
          () async {
        final notifier = ReaderSettingsNotifier(repo);
        addTearDown(notifier.dispose);
        for (var i = 0; i < 10; i++) {
          final height = 1.2 + i / 10;
          notifier.setLineHeight(height, persist: false);
          expect(notifier.state.lineHeight, height);
        }
        expect(repo.writes, isEmpty);
        expect(await repo.getAllSettings(), isEmpty);

        if (flush) {
          notifier.flushPendingPersistence();
        } else {
          notifier.setLineHeight(2.1, persist: true);
        }
        notifier.flushPendingPersistence();
        await repo.drainWrites();

        expect(repo.writes, hasLength(1));
        expect(await repo.getAllSettings(), {'reader.line_height': '2.10'});
      });
    }

    test('legacy setters persist immediately and retain clamping', () async {
      final notifier = ReaderSettingsNotifier(repo);
      addTearDown(notifier.dispose);
      notifier.setFontSize(100);
      notifier.setLineHeight(0);
      notifier.flushPendingPersistence();
      await repo.drainWrites();

      expect(notifier.state.fontSize, 32);
      expect(notifier.state.lineHeight, 1.2);
      expect(repo.writes, hasLength(2));
      expect(await repo.getAllSettings(), {
        'reader.font_size': '32.0',
        'reader.line_height': '1.20',
      });
    });

    test('disposing the provider flushes both pending values once', () async {
      final container = ProviderContainer(overrides: [
        bookRepositoryProvider.overrideWithValue(repo),
      ]);
      final notifier = container.read(readerSettingsProvider.notifier);
      notifier.setFontSize(26, persist: false);
      notifier.setLineHeight(2, persist: false);
      notifier.setFontSize(100, persist: false);
      notifier.setLineHeight(0, persist: false);
      expect(repo.writes, isEmpty);

      container.dispose();
      await repo.drainWrites();
      expect(repo.writes, hasLength(2));
      expect(await repo.getAllSettings(), {
        'reader.font_size': '32.0',
        'reader.line_height': '1.20',
      });
    });
  });

  testWidgets(
      'PERF-03: deferred ReaderSettings SQLite writes sliders save at release, sheet dismissal and reader exit',
      (tester) async {
    late AppDatabase appDb;
    late _RecordingSettingsRepository repo;
    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
      repo = _RecordingSettingsRepository(appDb.db);
    });
    addTearDown(() => tester.runAsync(() async {
          await repo.drainWrites();
          await appDb.close();
        }));
    await tester.runAsync(() async {
      await repo.upsertBook(const BookRecord(
        id: 'perf03_book',
        bookIdentityKey: 'perf03',
        title: 'Truyện giả lập',
      ));
      await repo.upsertChapters('perf03_book', const [
        ChapterRecord(
          id: 'perf03_chapter',
          bookId: 'perf03_book',
          idx: 1,
          title: 'Chương giả lập',
          url: 'https://example.invalid/chapter/1',
        ),
      ]);
      await repo.saveChapterRaw(
        chapterId: 'perf03_chapter',
        rawText: 'Nội dung giả lập để kiểm tra cài đặt.',
        rawHash: 'perf03_hash',
      );
    });
    final showReader = ValueNotifier<bool>(true);
    addTearDown(showReader.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(appDb),
        bookRepositoryProvider.overrideWithValue(repo),
        secretStoreProvider.overrideWithValue(InMemorySecretStore()),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        home: ValueListenableBuilder<bool>(
          valueListenable: showReader,
          builder: (context, visible, _) => visible
              ? const ReaderScreen(
                  bookId: 'perf03_book',
                  chapterId: 'perf03_chapter',
                )
              : const SizedBox(),
        ),
      ),
    ));
    for (var i = 0; i < 40; i++) {
      if (find
          .text('Nội dung giả lập để kiểm tra cài đặt.')
          .evaluate()
          .isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('Nội dung giả lập để kiểm tra cài đặt.'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderScreen)),
    );
    await _openSettings(tester);

    // Exercise the production Slider callbacks with ten intermediate ticks.
    for (var i = 0; i < 10; i++) {
      _settingsSlider(tester, 'Cỡ chữ').onChanged!(17.0 + i);
      _settingsSlider(tester, 'Giãn dòng').onChanged!(1.2 + i / 10);
      await tester.pump();
    }
    expect(container.read(readerSettingsProvider).fontSize, 26);
    expect(container.read(readerSettingsProvider).lineHeight, 2.1);
    expect(_settingsSlider(tester, 'Cỡ chữ').value, 26);
    expect(_settingsSlider(tester, 'Giãn dòng').value, 2.1);
    expect(repo.writes, isEmpty);
    await tester.runAsync(() async {
      expect(await repo.getAllSettings(), isEmpty);
    });

    _settingsSlider(tester, 'Cỡ chữ').onChangeEnd!(26);
    _settingsSlider(tester, 'Giãn dòng').onChangeEnd!(2.1);
    await _drainSettingsWrites(tester, repo);
    expect(repo.writes, hasLength(2));
    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(repo.writes, hasLength(2));

    // Dismiss without invoking onChangeEnd; the sheet must flush both fields.
    await _openSettings(tester);
    _settingsSlider(tester, 'Cỡ chữ').onChanged!(28);
    _settingsSlider(tester, 'Giãn dòng').onChanged!(2.2);
    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _drainSettingsWrites(tester, repo);
    expect(repo.writes, hasLength(4));
    await tester.runAsync(() async {
      expect(await repo.getAllSettings(), {
        'reader.font_size': '28.0',
        'reader.line_height': '2.20',
      });
    });

    // Remove only ReaderScreen while its sheet and shared provider stay alive.
    await _openSettings(tester);
    _settingsSlider(tester, 'Cỡ chữ').onChanged!(30);
    _settingsSlider(tester, 'Giãn dòng').onChanged!(1.8);
    showReader.value = false;
    await tester.pump();
    await _drainSettingsWrites(tester, repo);
    expect(repo.writes, hasLength(6));
    expect(container.read(readerSettingsProvider).fontSize, 30);
    await tester.runAsync(() async {
      expect(await repo.getAllSettings(), {
        'reader.font_size': '30.0',
        'reader.line_height': '1.80',
      });
    });
    navigatorKey.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(repo.writes, hasLength(6));
    await tester.pumpWidget(const SizedBox());
    await _drainSettingsWrites(tester, repo);
  });
}
