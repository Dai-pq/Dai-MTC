import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/ui/widgets/book_cover_image.dart';

void main() {
  test('sourceByIdMapProvider indexes sources and reacts to invalidation',
      () async {
    const original = SourcePluginRecord(
      id: 'source-a',
      name: 'Source A',
      baseUrl: 'https://original.example.invalid',
      headers: {'User-Agent': 'Original agent'},
    );
    const updated = SourcePluginRecord(
      id: 'source-a',
      name: 'Source A',
      baseUrl: 'https://updated.example.invalid',
      headers: {'User-Agent': 'Updated agent'},
    );
    const added = SourcePluginRecord(
      id: 'source-b',
      name: 'Source B',
      baseUrl: 'https://added.example.invalid',
    );
    var sources = <SourcePluginRecord>[original];
    final container = ProviderContainer(
      overrides: [
        allSourcesProvider.overrideWith((ref) async => sources),
      ],
    );
    addTearDown(container.dispose);
    final changes = <Map<String, SourcePluginRecord>>[];
    final subscription = container.listen(
      sourceByIdMapProvider,
      (_, next) => changes.add(next),
      fireImmediately: true,
    );
    addTearDown(subscription.close);

    expect(container.read(sourceByIdMapProvider), isEmpty);
    await container.read(allSourcesProvider.future);
    await Future<void>.delayed(Duration.zero);

    final initialMap = container.read(sourceByIdMapProvider);
    expect(initialMap, {'source-a': original});
    expect(initialMap['source-a'], same(original));
    expect(initialMap['missing'], isNull);
    expect(changes.last, same(initialMap));

    sources = [updated, added];
    container.invalidate(allSourcesProvider);
    await container.read(allSourcesProvider.future);
    await Future<void>.delayed(Duration.zero);

    final updatedMap = container.read(sourceByIdMapProvider);
    expect(updatedMap, {'source-a': updated, 'source-b': added});
    expect(updatedMap['source-a']!.baseUrl, updated.baseUrl);
    expect(updatedMap['source-a']!.headers, updated.headers);
    expect(updatedMap['source-b'], same(added));
    expect(changes.last, same(updatedMap));
    expect(initialMap['source-a'], same(original));

    sources = [];
    container.invalidate(allSourcesProvider);
    await container.read(allSourcesProvider.future);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(sourceByIdMapProvider), isEmpty);
    expect(changes.last, isEmpty);
  });

  group('BookCoverImage.computeCacheWidth', () {
    test('scales logical width with DPR clamped to 1 through 3', () {
      const expectedByDpr = <double, int>{
        0.5: 48,
        1.0: 48,
        2.0: 96,
        3.0: 144,
        4.0: 144,
        5.5: 144,
      };
      for (final entry in expectedByDpr.entries) {
        expect(
          BookCoverImage.computeCacheWidth(48, entry.key),
          entry.value,
          reason: 'DPR ${entry.key}',
        );
      }
      expect(BookCoverImage.computeCacheWidth(60, 3.5), 180);
      expect(BookCoverImage.computeCacheWidth(48.25, 2), 97);
    });

    test('uses safe defaults for invalid widths and DPRs', () {
      const invalidWidths = <double>[
        0,
        -10,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ];
      for (final width in invalidWidths) {
        expect(BookCoverImage.computeCacheWidth(width, 2), 96);
      }
      const invalidDprs = <double>[
        0,
        -2,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ];
      for (final dpr in invalidDprs) {
        expect(BookCoverImage.computeCacheWidth(60, dpr), 60);
      }
    });

    test('always returns an int in range, including overflow and tiny widths',
        () {
      const widths = <double>[
        0,
        -10,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        double.minPositive,
        0.1,
        48,
        1e9,
        double.maxFinite,
      ];
      const dprs = <double>[
        0,
        -2,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        double.minPositive,
        0.5,
        1,
        2,
        3,
        4,
        5.5,
        double.maxFinite,
      ];
      for (final width in widths) {
        for (final dpr in dprs) {
          final result = BookCoverImage.computeCacheWidth(width, dpr);
          expect(
            result,
            allOf(isA<int>(), inInclusiveRange(1, 4096)),
            reason: 'width=$width, DPR=$dpr',
          );
        }
      }
      expect(BookCoverImage.computeCacheWidth(1e9, 3), 4096);
      expect(BookCoverImage.computeCacheWidth(double.maxFinite, 3), 1);
      expect(BookCoverImage.computeCacheWidth(0.1, 1), 1);
    });
  });

  testWidgets('BookCoverImage uses DPR and refreshes source URL and headers',
      (tester) async {
    const original = SourcePluginRecord(
      id: 'cover-source',
      name: 'Cover source',
      baseUrl: 'https://original.example.invalid',
      headers: {'User-Agent': 'Original agent'},
    );
    const updated = SourcePluginRecord(
      id: 'cover-source',
      name: 'Cover source',
      baseUrl: 'https://updated.example.invalid',
      headers: {'User-Agent': 'Updated agent'},
    );
    var sources = <SourcePluginRecord>[original];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          allSourcesProvider.overrideWith((ref) async => sources),
        ],
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(devicePixelRatio: 3.5),
            child: Center(
              child: BookCoverImage(
                coverUrl: '/covers/sample.jpg',
                sourceId: ' cover-source ',
                width: 60,
              ),
            ),
          ),
        ),
      ),
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(BookCoverImage)),
      listen: false,
    );
    await container.read(allSourcesProvider.future);
    await tester.pump();

    // Inspect the image provider; the test binding blocks real HTTP requests.
    final imageFinder = find.descendant(
      of: find.byType(BookCoverImage),
      matching: find.byType(Image),
    );
    expect(imageFinder, findsOneWidget);
    final image = tester.widget<Image>(imageFinder);
    expect(image.image, isA<ResizeImage>());
    final resized = image.image as ResizeImage;
    expect(resized.width, BookCoverImage.computeCacheWidth(60, 3.5));
    expect(resized.width, 180);
    expect(resized.imageProvider, isA<NetworkImage>());
    final network = resized.imageProvider as NetworkImage;
    expect(network.url, '${original.baseUrl}/covers/sample.jpg');
    expect(network.headers?['Referer'], original.baseUrl);
    expect(network.headers?['User-Agent'], 'Original agent');

    sources = [updated];
    container.invalidate(allSourcesProvider);
    await container.read(allSourcesProvider.future);
    await tester.pump();

    expect(imageFinder, findsOneWidget);
    final refreshedImage = tester.widget<Image>(imageFinder);
    expect(refreshedImage.image, isA<ResizeImage>());
    final refreshedResize = refreshedImage.image as ResizeImage;
    expect(refreshedResize.width, 180);
    expect(refreshedResize.imageProvider, isA<NetworkImage>());
    final refreshedNetwork = refreshedResize.imageProvider as NetworkImage;
    expect(refreshedNetwork.url, '${updated.baseUrl}/covers/sample.jpg');
    expect(refreshedNetwork.headers?['Referer'], updated.baseUrl);
    expect(refreshedNetwork.headers?['User-Agent'], 'Updated agent');
    expect(tester.takeException(), isNull);
  });
}
