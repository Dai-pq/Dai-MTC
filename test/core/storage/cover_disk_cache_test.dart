import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/cover_disk_cache.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/ui/widgets/book_cover_image.dart';

/// 1x1 PNG hợp lệ (67 bytes).
final Uint8List _validPng1x1 = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _CountingImageAdapter implements HttpClientAdapter {
  _CountingImageAdapter(this.payload);

  final Uint8List payload;
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    await Future<void>.delayed(const Duration(milliseconds: 25));
    return ResponseBody.fromBytes(
      payload,
      200,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('CoverDiskCache (PERF-07)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('opennovel_cover_cache_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('rejects HTML error pages and caches valid image bytes with dedupe',
        () async {
      final htmlBytes = Uint8List.fromList(
        '<html><body>403 Cloudflare blocked</body></html>'.codeUnits,
      );
      expect(CoverDiskCache.looksLikeImageBytes(htmlBytes), isFalse);
      expect(CoverDiskCache.looksLikeImageBytes(_validPng1x1), isTrue);

      final adapter = _CountingImageAdapter(_validPng1x1);
      final dio = Dio()..httpClientAdapter = adapter;
      final cache = CoverDiskCache(customDirectory: tempDir, dio: dio);

      // Không lưu HTML lỗi.
      final rejected = await cache.putBytes(
        'https://cover.invalid/err.jpg',
        htmlBytes,
      );
      expect(rejected, isNull);

      // 3 yêu cầu tải cùng URL đồng thời được gộp thành đúng 1 request HTTP.
      const url = 'https://cover.invalid/book-1.png';
      final results = await Future.wait([
        cache.fetchAndCache(url),
        cache.fetchAndCache(url),
        cache.fetchAndCache(url),
      ]);
      expect(adapter.requests, 1);
      expect(results.every((f) => f != null && f.existsSync()), isTrue);

      // Lần đọc lại hoàn toàn offline (không gọi mạng thêm).
      final offlineHit = await cache.getCachedFile(url);
      expect(offlineHit, isNotNull);
      expect(adapter.requests, 1);

      final stats = await cache.getStats();
      expect(stats.fileCount, 1);
      expect(stats.totalBytes, _validPng1x1.length);

      final cleaned = await cache.clearAll();
      expect(cleaned.deletedFiles, 1);
      expect(await cache.getCachedFile(url), isNull);
    });

    test('evicts oldest cached covers when exceeding maxTotalBytes LRU cap',
        () async {
      // Tạo ảnh PNG hợp lệ kích thước 200 byte mỗi tệp; đặt trần 450 byte -> chỉ giữ <= 2 tệp.
      final paddedPng = Uint8List(200)..setRange(0, _validPng1x1.length, _validPng1x1);
      final cache = CoverDiskCache(
        customDirectory: tempDir,
        maxTotalBytes: 450,
      );

      final f1 = await cache.putBytes('https://cover.invalid/1.png', paddedPng);
      expect(f1, isNotNull);
      await f1!.setLastModified(DateTime.utc(2025, 1, 1));

      final f2 = await cache.putBytes('https://cover.invalid/2.png', paddedPng);
      expect(f2, isNotNull);
      await f2!.setLastModified(DateTime.utc(2025, 1, 2));

      final f3 = await cache.putBytes('https://cover.invalid/3.png', paddedPng);
      expect(f3, isNotNull);

      final stats = await cache.getStats();
      expect(stats.totalBytes, lessThanOrEqualTo(450));
      expect(await f1.exists(), isFalse);
      expect(await f3!.exists(), isTrue);
    });

    testWidgets(
      'BookCoverImage renders Image.file immediately from CoverDiskCache when offline',
      (tester) async {
        final cache = CoverDiskCache(customDirectory: tempDir);
        const url = 'https://offline-cover.invalid/cached.png';
        await tester.runAsync(() => cache.putBytes(url, _validPng1x1));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              coverDiskCacheProvider.overrideWithValue(cache),
            ],
            child: const MaterialApp(
              home: Center(
                child: BookCoverImage(
                  coverUrl: url,
                  width: 60,
                  height: 84,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final img = tester.widget<Image>(
          find.descendant(
            of: find.byType(BookCoverImage),
            matching: find.byType(Image),
          ),
        );
        expect(img.image, isA<ResizeImage>());
        final resized = img.image as ResizeImage;
        expect(resized.imageProvider, isA<FileImage>());
        expect(tester.takeException(), isNull);
      },
    );
  });
}
