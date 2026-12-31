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

  for (final preset in AiProviderPreset.onboardingPresets) {
    // VietPhrase dùng từ điển cục bộ, không có trong catalog model AI.
    if (preset.kind == AiProviderKind.vietphraseOffline) continue;

    test('${preset.kind.name} onboarding model exists and is not deprecated', () {
      final entry =
          ModelCatalog.builtInDefault.findByModelId(preset.defaultModel);
      expect(entry, isNotNull);
      expect(entry!.providerKind, preset.kind);
      expect(entry.displayName.toLowerCase(), isNot(contains('deprecated')));
      expect(entry.note.toLowerCase(), isNot(contains('deprecated')));
    });
  }

  test('Gemini and OpenRouter onboarding default to Flash-Lite', () {
    final presets = AiProviderPreset.onboardingPresets;
    expect(
      presets.firstWhere((p) => p.kind == AiProviderKind.gemini).defaultModel,
      'gemini-3.5-flash-lite',
    );
    expect(
      presets.firstWhere((p) => p.kind == AiProviderKind.openRouter).defaultModel,
      'google/gemini-3.5-flash-lite',
    );
  });

  test('assets/model-catalog.json parses cleanly with verified 2026-12-31 official pricing & sources', () {
    final raw = File('assets/model-catalog.json').readAsStringSync();
    final catalog = ModelCatalog.tryParseJson(raw, isFromRemote: true);
    expect(catalog, isNotNull);
    expect(catalog!.pricingVerifiedAt, '2026-12-31');
    expect(
      catalog.pricingSources,
      containsAll([
        'https://ai.google.dev/gemini-api/docs/pricing',
        'https://api-docs.deepseek.com/quick_start/pricing',
      ]),
    );
    expect(catalog.forProvider(AiProviderKind.gemini), isNotEmpty);
    expect(catalog.forProvider(AiProviderKind.deepseek), isNotEmpty);
    expect(catalog.findByModelId('gemini-3.5-flash-lite')?.supportsBatchDiscount, isTrue);
    expect(catalog.findByModelId('gemini-3.5-flash')?.supportsBatchDiscount, isTrue);

    final liteNormal = catalog.estimateCostUsd(
      modelId: 'gemini-3.5-flash-lite',
      tokensIn: 1000000,
      tokensOut: 1000000,
    );
    final liteBatch = catalog.estimateCostUsd(
      modelId: 'gemini-3.5-flash-lite',
      tokensIn: 1000000,
      tokensOut: 1000000,
      batchDiscount: true,
    );
    expect(liteNormal, closeTo(2.80, 0.001));
    expect(liteBatch, closeTo(1.40, 0.001));

    final flashNormal = catalog.estimateCostUsd(
      modelId: 'gemini-3.8-flash',
      tokensIn: 1000000,
      tokensOut: 1000000,
    );
    final flashBatch = catalog.estimateCostUsd(
      modelId: 'gemini-3.8-flash',
      tokensIn: 1000000,
      tokensOut: 1000000,
      batchDiscount: true,
    );
    expect(flashNormal, closeTo(9.00, 0.001));
    expect(flashBatch, closeTo(4.50, 0.001));

    final deepseekCost = catalog.estimateCostUsd(
      modelId: 'deepseek-flash',
      tokensIn: 1000000,
      tokensOut: 1000000,
    );
    expect(deepseekCost, closeTo(0.75, 0.001));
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
