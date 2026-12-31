import 'dart:convert';

import 'package:dio/dio.dart';

import '../storage/book_repository.dart';
import 'translation_engine.dart';

const String kAppVersion = '0.2.0';
const String kDefaultModelCatalogUrl =
    'https://raw.githubusercontent.com/Dai-pq/Dai-MTC/main/assets/model-catalog.json';
const String kGithubLatestReleaseApiUrl =
    'https://api.github.com/repos/Dai-pq/Dai-MTC/releases/latest';

class ModelCatalogEntry {
  const ModelCatalogEntry({
    required this.providerKind,
    required this.modelId,
    required this.displayName,
    required this.inputPricePer1MUsd,
    required this.outputPricePer1MUsd,
    this.supportsBatchDiscount = false,
    this.note = '',
  });

  final AiProviderKind providerKind;
  final String modelId;
  final String displayName;
  final double inputPricePer1MUsd;
  final double outputPricePer1MUsd;
  final bool supportsBatchDiscount;
  final String note;

  double estimateCostUsd({
    required int tokensIn,
    required int tokensOut,
    bool batchDiscount = false,
  }) {
    final base = (tokensIn / 1000000.0) * inputPricePer1MUsd +
        (tokensOut / 1000000.0) * outputPricePer1MUsd;
    return (batchDiscount && supportsBatchDiscount) ? base * 0.5 : base;
  }

  static ModelCatalogEntry? tryFromMap(Map<String, dynamic> raw) {
    final providerStr = (raw['provider'] ?? '').toString().trim();
    final modelId = (raw['model_id'] ?? '').toString().trim();
    if (providerStr.isEmpty || modelId.isEmpty) return null;

    final kind = AiProviderKind.values.cast<AiProviderKind?>().firstWhere(
          (k) => k?.name.toLowerCase() == providerStr.toLowerCase(),
          orElse: () => null,
        );
    if (kind == null) return null;

    return ModelCatalogEntry(
      providerKind: kind,
      modelId: modelId,
      displayName: (raw['display_name'] ?? modelId).toString().trim(),
      inputPricePer1MUsd: _asDouble(raw['input_price_per_1m_usd']),
      outputPricePer1MUsd: _asDouble(raw['output_price_per_1m_usd']),
      supportsBatchDiscount: raw['supports_batch_discount'] == true,
      note: (raw['note'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toMap() => {
        'provider': providerKind.name,
        'model_id': modelId,
        'display_name': displayName,
        'input_price_per_1m_usd': inputPricePer1MUsd,
        'output_price_per_1m_usd': outputPricePer1MUsd,
        'supports_batch_discount': supportsBatchDiscount,
        'note': note,
      };

  static double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value') ?? 0.0;
  }
}

class ModelCatalog {
  const ModelCatalog({
    required this.updatedAt,
    required this.entries,
    this.isFromRemote = false,
    this.pricingVerifiedAt = '',
    this.pricingSources = const [],
  });

  final String updatedAt;
  final List<ModelCatalogEntry> entries;
  final bool isFromRemote;
  final String pricingVerifiedAt;
  final List<String> pricingSources;

  List<ModelCatalogEntry> forProvider(AiProviderKind kind) {
    return entries.where((e) => e.providerKind == kind).toList();
  }

  ModelCatalogEntry? findByModelId(String modelId) {
    final normalized = modelId.trim().toLowerCase();
    for (final entry in entries) {
      if (entry.modelId.toLowerCase() == normalized) return entry;
    }
    return null;
  }

  double estimateCostUsd({
    required String modelId,
    required int tokensIn,
    required int tokensOut,
    bool batchDiscount = false,
  }) {
    final matched = findByModelId(modelId);
    if (matched != null) {
      return matched.estimateCostUsd(
        tokensIn: tokensIn,
        tokensOut: tokensOut,
        batchDiscount: batchDiscount,
      );
    }
    // Mức ước tính dự phòng nhẹ (tương đương Flash tier: $0.15 in / $0.60 out).
    final base = (tokensIn / 1000000.0) * 0.15 + (tokensOut / 1000000.0) * 0.60;
    return batchDiscount ? base * 0.5 : base;
  }

  static const ModelCatalog builtInDefault = ModelCatalog(
    updatedAt: '2026-12-31',
    pricingVerifiedAt: '2026-12-31',
    pricingSources: [
      'https://ai.google.dev/gemini-api/docs/pricing',
      'https://ai.google.dev/gemini-api/docs/deprecations',
      'https://api-docs.deepseek.com/quick_start/pricing',
    ],
    entries: [
      ModelCatalogEntry(
        providerKind: AiProviderKind.gemini,
        modelId: 'gemini-3.5-flash-lite',
        displayName: 'Gemini 3.5 Flash-Lite (Tiết kiệm)',
        inputPricePer1MUsd: 0.30,
        outputPricePer1MUsd: 2.50,
        supportsBatchDiscount: true,
        note: 'Model active tối ưu dịch thuật; có Free Tier (Standard & Batch -50%).',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.gemini,
        modelId: 'gemini-3.8-flash',
        displayName: 'Gemini 3.8 Flash',
        inputPricePer1MUsd: 1.50,
        outputPricePer1MUsd: 7.50,
        supportsBatchDiscount: true,
        note: r'Flash mới nhất; giá Paid chuẩn từ 01/01/2027 ($0.75/$3.75 đến 31/12/2026).',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.gemini,
        modelId: 'gemini-3.6-flash',
        displayName: 'Gemini 3.6 Flash',
        inputPricePer1MUsd: 1.50,
        outputPricePer1MUsd: 7.50,
        supportsBatchDiscount: true,
        note: 'Giá Paid chuẩn từ 01/01/2027; bỏ qua temperature.',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.gemini,
        modelId: 'gemini-3.5-flash',
        displayName: 'Gemini 3.5 Flash (Deprecated -> 3.6 Flash)',
        inputPricePer1MUsd: 1.50,
        outputPricePer1MUsd: 7.50,
        supportsBatchDiscount: true,
        note: 'Deprecated 19/05/2026, tự động route sang gemini-3.6-flash.',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.gemini,
        modelId: 'gemini-2.5-flash-lite',
        displayName: 'Gemini 2.5 Flash-Lite',
        inputPricePer1MUsd: 0.10,
        outputPricePer1MUsd: 0.40,
        supportsBatchDiscount: true,
        note: 'Chưa deprecated, siêu rẻ, có Free Tier Standard.',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.deepseek,
        modelId: 'deepseek-flash',
        displayName: 'DeepSeek Flash (Truyện Trung)',
        inputPricePer1MUsd: 0.15,
        outputPricePer1MUsd: 0.60,
        note: r'Giá Off-Peak (Peak $0.30/$1.20 lúc 08:00-11:00 & 13:00-17:00 giờ VN T2-T6).',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.deepseek,
        modelId: 'deepseek-v4-pro',
        displayName: 'DeepSeek V4 Pro',
        inputPricePer1MUsd: 0.66,
        outputPricePer1MUsd: 1.98,
        note: r'Giá Off-Peak (Peak $1.32/$3.96). Văn phong mượt, giữ xưng hô dài kỳ tốt.',
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.openRouter,
        modelId: 'google/gemini-3.5-flash-lite',
        displayName: 'OpenRouter • Gemini 3.5 Flash-Lite',
        inputPricePer1MUsd: 0.30,
        outputPricePer1MUsd: 2.50,
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.openaiCompatible,
        modelId: 'gpt-4o-mini',
        displayName: 'GPT-4o mini',
        inputPricePer1MUsd: 0.15,
        outputPricePer1MUsd: 0.60,
        supportsBatchDiscount: true,
      ),
      ModelCatalogEntry(
        providerKind: AiProviderKind.ollama,
        modelId: 'qwen2.5:7b',
        displayName: 'Qwen 2.5 7B (Ollama Local)',
        inputPricePer1MUsd: 0.0,
        outputPricePer1MUsd: 0.0,
      ),
    ],
  );

  static ModelCatalog? tryParseJson(
    String rawJson, {
    bool isFromRemote = false,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final list = decoded['models'];
      if (list is! List) return null;
      final parsed = <ModelCatalogEntry>[];
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          final entry = ModelCatalogEntry.tryFromMap(item);
          if (entry != null) parsed.add(entry);
        }
      }
      if (parsed.isEmpty) return null;
      final rawSources = decoded['pricing_sources'];
      final sources = rawSources is List
          ? rawSources
              .map((s) => s.toString().trim())
              .where((s) => s.isNotEmpty)
              .toList()
          : const <String>[];
      return ModelCatalog(
        updatedAt: (decoded['updated_at'] ?? '').toString().trim(),
        pricingVerifiedAt:
            (decoded['pricing_verified_at'] ?? '').toString().trim(),
        pricingSources: sources,
        entries: parsed,
        isFromRemote: isFromRemote,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Quản lý Remote Model Catalog có cache trong SQLite `app_settings` (GĐ 15.1).
/// Không cần phát hành bản APK mới mỗi khi Google/DeepSeek đổi hoặc ngừng hỗ trợ model.
class ModelCatalogService {
  ModelCatalogService({
    required BookRepository bookRepo,
    Dio? dio,
    this.catalogUrl = kDefaultModelCatalogUrl,
  })  : _bookRepo = bookRepo,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 12),
                responseType: ResponseType.plain,
              ),
            );

  static const String _cacheKey = 'ai.model_catalog_json';

  final BookRepository _bookRepo;
  final Dio _dio;
  final String catalogUrl;

  Future<ModelCatalog> loadCachedOrDefault() async {
    try {
      final cached = await _bookRepo.getSetting(_cacheKey);
      if (cached != null && cached.trim().isNotEmpty) {
        final parsed = ModelCatalog.tryParseJson(cached, isFromRemote: true);
        if (parsed != null) return parsed;
      }
    } catch (_) {}
    return ModelCatalog.builtInDefault;
  }

  Future<ModelCatalog> refreshFromRemote() async {
    final uri = Uri.tryParse(catalogUrl);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      throw const FormatException('URL danh mục model phải dùng HTTPS.');
    }
    final res = await _dio.get<String>(catalogUrl);
    final raw = (res.data ?? '').trim();
    final parsed = ModelCatalog.tryParseJson(raw, isFromRemote: true);
    if (parsed == null) {
      throw const FormatException(
        'Danh mục model từ xa không đúng định dạng JSON.',
      );
    }
    await _bookRepo.setSetting(_cacheKey, raw);
    return parsed;
  }
}

class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.hasUpdate,
    required this.releaseUrl,
    required this.releaseName,
  });

  final String currentVersion;
  final String latestVersion;
  final bool hasUpdate;
  final String releaseUrl;
  final String releaseName;
}

/// Kiểm tra phiên bản mới từ GitHub Releases API (GĐ 15.1).
class AppUpdateChecker {
  AppUpdateChecker({
    Dio? dio,
    this.latestReleaseApiUrl = kGithubLatestReleaseApiUrl,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 10),
                headers: const {
                  'Accept': 'application/vnd.github+json',
                  'User-Agent': 'OpenNovelAI/$kAppVersion',
                },
              ),
            );

  final Dio _dio;
  final String latestReleaseApiUrl;

  Future<AppUpdateCheckResult> checkLatestRelease({
    String currentVersion = kAppVersion,
  }) async {
    final res = await _dio.get<dynamic>(latestReleaseApiUrl);
    final data = res.data;
    final map = data is Map<String, dynamic>
        ? data
        : (data is String
            ? jsonDecode(data) as Map<String, dynamic>
            : <String, dynamic>{});
    final tagName = (map['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty) {
      throw const FormatException('Không đọc được phiên bản mới từ GitHub.');
    }
    final htmlUrl = (map['html_url'] ??
            'https://github.com/Dai-pq/Dai-MTC/releases/latest')
        .toString()
        .trim();
    final releaseName = (map['name'] ?? tagName).toString().trim();
    final latestClean = tagName.replaceFirst(RegExp(r'^[vV]'), '');
    final currentClean = currentVersion.replaceFirst(RegExp(r'^[vV]'), '');

    return AppUpdateCheckResult(
      currentVersion: currentClean,
      latestVersion: latestClean,
      hasUpdate: compareSemver(latestClean, currentClean) > 0,
      releaseUrl: htmlUrl,
      releaseName: releaseName,
    );
  }

  /// So sánh 2 chuỗi semver (hỗ trợ tiền tố `v` và hậu tố `-beta`/`-rc`).
  /// Trả > 0 nếu [a] mới hơn [b], 0 nếu bằng nhau, < 0 nếu cũ hơn.
  static int compareSemver(String a, String b) {
    final pa = _parseVersion(a);
    final pb = _parseVersion(b);
    for (var i = 0; i < 3; i++) {
      final diff = pa.core[i].compareTo(pb.core[i]);
      if (diff != 0) return diff;
    }
    if (pa.preRelease.isEmpty && pb.preRelease.isEmpty) return 0;
    if (pa.preRelease.isEmpty) return 1; // bản stable mới hơn bản prerelease
    if (pb.preRelease.isEmpty) return -1;
    return pa.preRelease.compareTo(pb.preRelease);
  }

  static ({List<int> core, String preRelease}) _parseVersion(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final plusIdx = cleaned.indexOf('+');
    final withoutBuild = plusIdx >= 0 ? cleaned.substring(0, plusIdx) : cleaned;
    final dashIdx = withoutBuild.indexOf('-');
    final coreStr = dashIdx >= 0 ? withoutBuild.substring(0, dashIdx) : withoutBuild;
    final pre = dashIdx >= 0 ? withoutBuild.substring(dashIdx + 1) : '';
    final parts = coreStr.split('.');
    final nums = List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
    return (core: nums, preRelease: pre);
  }
}
