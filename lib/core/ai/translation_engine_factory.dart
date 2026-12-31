import '../storage/secure_ai_key_store.dart';
import '../translator/vietphrase_dictionary_store.dart';
import '../translator/vietphrase_engine.dart';
import 'openai_compatible_engine.dart';
import 'translation_engine.dart';

/// Factory tập trung tạo [TranslationEngine] từ [SavedAiConfig]
/// (tự chọn [VietPhraseEngine] offline 0 API Key hoặc [OpenAiCompatibleEngine]).
class TranslationEngineFactory {
  static Future<TranslationEngine> create(
    SavedAiConfig config, {
    VietPhraseDictionaryStore? vietPhraseStore,
  }) async {
    if (config.providerKind == AiProviderKind.vietphraseOffline) {
      final store = vietPhraseStore ?? VietPhraseDictionaryStore();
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
    );
  }

  static bool requiresApiKeyFor(AiProviderKind kind) {
    return kind != AiProviderKind.ollama &&
        kind != AiProviderKind.vietphraseOffline;
  }
}
