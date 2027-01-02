import 'package:dio/dio.dart';

import '../storage/secure_ai_key_store.dart';
import '../translator/vietphrase_dictionary_store.dart';
import '../translator/vietphrase_engine.dart';
import 'openai_compatible_engine.dart';
import 'translation_engine.dart';

/// Factory tập trung tạo [TranslationEngine] từ [SavedAiConfig]
/// (tự chọn [VietPhraseEngine] offline 0 API Key dùng chung RAM cache hoặc [OpenAiCompatibleEngine]),
/// tái sử dụng chung một instance [Dio] để giữ HTTP/TLS connection pool (PERF-06).
class TranslationEngineFactory {
  static final Dio sharedAiDio = Dio();
  static final VietPhraseDictionaryStore sharedVietPhraseStore =
      VietPhraseDictionaryStore();

  static Future<TranslationEngine> create(
    SavedAiConfig config, {
    Dio? dio,
    VietPhraseDictionaryStore? vietPhraseStore,
  }) async {
    if (config.providerKind == AiProviderKind.vietphraseOffline) {
      final store = vietPhraseStore ?? sharedVietPhraseStore;
      final dict = await store.loadDictionary();
      return VietPhraseEngine(dictionary: dict);
    }

    final preset = AiProviderPreset.onboardingPresets.firstWhere(
      (p) => p.kind == config.providerKind,
      orElse: () => AiProviderPreset.onboardingPresets.first,
    );
    return OpenAiCompatibleEngine(
      preset: preset,
      apiKey: config.apiKey,
      baseUrlOverride: config.baseUrl,
      modelOverride: config.model,
      dio: dio ?? sharedAiDio,
    );
  }

  static bool requiresApiKeyFor(AiProviderKind kind) {
    return kind != AiProviderKind.ollama &&
        kind != AiProviderKind.vietphraseOffline;
  }
}
