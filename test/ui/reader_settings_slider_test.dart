import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/reader/reader_screen.dart';

class _RecordingSettingsRepository extends BookRepository {
  _RecordingSettingsRepository(super.db);

  final writes = <MapEntry<String, String>>[];
  int completedWrites = 0;
  int inFlightIo = 0;

  @override
  Future<void> setSetting(String key, String value) {
    writes.add(MapEntry(key, value));
    inFlightIo++;
    return super.setSetting(key, value).then((_) {
      completedWrites++;
    }).whenComplete(() => inFlightIo--);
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
    return super
        .saveReadingProgress(
          bookId: bookId,
          chapterId: chapterId,
          chapterIdx: chapterIdx,
          scrollPercent: scrollPercent,
          scrollOffset: scrollOffset,
          markInHistory: markInHistory,
        )
        .whenComplete(() => inFlightIo--);
  }

  @override
  Future<Map<String, String>> getAllSettings() {
    inFlightIo++;
    return super.getAllSettings().whenComplete(() => inFlightIo--);
  }
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Cài đặt trình đọc'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.text('Cỡ chữ'), findsOneWidget);
}

Future<void> _drainIo(
  WidgetTester tester,
  _RecordingSettingsRepository repo,
) async {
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
  late AppDatabase appDb;
  late _RecordingSettingsRepository repo;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
    repo = _RecordingSettingsRepository(appDb.db);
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

  tearDown(() async {
    await appDb.close();
  });

  testWidgets(
    'PERF-03: deferred ReaderSettings SQLite writes sliders save at release, sheet dismissal and reader exit',
    timeout: const Timeout(Duration(seconds: 45)),
    (tester) async {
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
      await _drainIo(tester, repo);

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
      await _drainIo(tester, repo);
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
      await _drainIo(tester, repo);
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
      await _drainIo(tester, repo);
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
      await tester.pumpWidget(const SizedBox.shrink());
      await _drainIo(tester, repo);
    },
  );
}
