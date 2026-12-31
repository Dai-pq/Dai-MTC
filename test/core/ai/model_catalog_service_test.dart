import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/model_catalog_service.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('assets/model-catalog.json parses cleanly and contains Gemini & DeepSeek presets', () {
    final raw = File('assets/model-catalog.json').readAsStringSync();
    final catalog = ModelCatalog.tryParseJson(raw, isFromRemote: true);
    expect(catalog, isNotNull);
    expect(catalog!.forProvider(AiProviderKind.gemini), isNotEmpty);
    expect(catalog.forProvider(AiProviderKind.deepseek), isNotEmpty);
    expect(catalog.findByModelId('gemini-3.5-flash')?.supportsBatchDiscount, isTrue);

    final normalCost = catalog.estimateCostUsd(
      modelId: 'gemini-3.5-flash',
      tokensIn: 1000000,
      tokensOut: 1000000,
    );
    final batchCost = catalog.estimateCostUsd(
      modelId: 'gemini-3.5-flash',
      tokensIn: 1000000,
      tokensOut: 1000000,
      batchDiscount: true,
    );
    expect(normalCost, closeTo(0.50, 0.001));
    expect(batchCost, closeTo(0.25, 0.001));
  });

  test('ModelCatalogService refreshes from HTTPS remote, caches to SQLite, and loads offline', () async {
    final db = await AppDatabase.openInMemory();
    addTearDown(db.close);
    final repo = BookRepository(db.db);

    const remotePayload = '''
    {
      "schema_version": 1,
      "updated_at": "2027-01-15",
      "models": [
        {
          "provider": "gemini",
          "model_id": "gemini-4.0-flash",
          "display_name": "Gemini 4.0 Flash",
          "input_price_per_1m_usd": 0.08,
          "output_price_per_1m_usd": 0.30,
          "supports_batch_discount": true
        }
      ]
    }
    ''';

    final dio = Dio(BaseOptions(responseType: ResponseType.plain))
      ..httpClientAdapter = _MockAdapter((_) async {
        return ResponseBody.fromString(remotePayload, 200);
      });

    final service = ModelCatalogService(
      bookRepo: repo,
      dio: dio,
      catalogUrl: 'https://example.invalid/model-catalog.json',
    );

    final refreshed = await service.refreshFromRemote();
    expect(refreshed.updatedAt, '2027-01-15');
    expect(refreshed.findByModelId('gemini-4.0-flash'), isNotNull);

    // Tạo instance mới offline: phải đọc lại được từ SQLite cache.
    final offlineService = ModelCatalogService(bookRepo: repo);
    final cached = await offlineService.loadCachedOrDefault();
    expect(cached.isFromRemote, isTrue);
    expect(cached.findByModelId('gemini-4.0-flash')?.inputPricePer1MUsd, 0.08);
  });

  test('AppUpdateChecker compares semver accurately and parses GitHub release payload', () async {
    expect(AppUpdateChecker.compareSemver('0.3.0', '0.2.0'), greaterThan(0));
    expect(AppUpdateChecker.compareSemver('0.2.0', '0.2.0-beta'), greaterThan(0));
    expect(AppUpdateChecker.compareSemver('v0.2.0', '0.2.0'), 0);
    expect(AppUpdateChecker.compareSemver('0.1.9', '0.2.0'), lessThan(0));

    final dio = Dio()
      ..httpClientAdapter = _MockAdapter((_) async {
        return ResponseBody.fromString(
          jsonEncode({
            'tag_name': 'v0.3.0',
            'name': 'OpenNovelAI v0.3.0',
            'html_url': 'https://github.com/Dai-pq/Dai-MTC/releases/tag/v0.3.0',
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

    final checker = AppUpdateChecker(dio: dio);
    final result = await checker.checkLatestRelease(currentVersion: '0.2.0');
    expect(result.hasUpdate, isTrue);
    expect(result.latestVersion, '0.3.0');
    expect(result.releaseUrl, contains('/releases/tag/v0.3.0'));
  });
}
