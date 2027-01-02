import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';

class _BrokenKeystore extends InMemorySecretStore {
  bool failReads = true;

  @override
  Future<String?> read(String key) async {
    if (failReads) throw PlatformException(code: 'BadPaddingException');
    return super.read(key);
  }
}

void main() {
  test('recovers from a keystore read error and allows saving a new key',
      () async {
    final secrets = _BrokenKeystore();
    final store = SecureAiKeyStore(secrets);

    final config = await store.loadActiveConfig();
    final preset = AiProviderPreset.onboardingPresets.first;
    expect(config.providerKind, AiProviderKind.gemini);
    expect(config.model, preset.defaultModel);
    expect(config.baseUrl, preset.defaultBaseUrl);
    expect(config.apiKey, isEmpty);
    expect(config.hasApiKey, isFalse);

    await store.saveConfig(
      providerKind: AiProviderKind.gemini,
      apiKey: 'replacement-test-key',
      model: preset.defaultModel,
      baseUrl: preset.defaultBaseUrl,
    );
    secrets.failReads = false;

    final saved = await store.loadActiveConfig();
    expect(saved.providerKind, AiProviderKind.gemini);
    expect(saved.apiKey, 'replacement-test-key');
    expect(saved.hasApiKey, isTrue);
  });

  test('SecureAiKeyStore defaults to Gemini #1 and persists DeepSeek #2 safely',
      () async {
    final store = SecureAiKeyStore(InMemorySecretStore());

    final initial = await store.loadActiveConfig();
    expect(initial.providerKind, AiProviderKind.gemini);
    expect(initial.model, 'gemini-3.5-flash-lite');
    expect(initial.hasApiKey, isFalse);

    await store.saveConfig(
      providerKind: AiProviderKind.deepseek,
      apiKey: 'sk-deepseek-test',
      model: 'deepseek-chat',
      baseUrl: 'https://api.deepseek.com/v1',
    );

    final loaded = await store.loadActiveConfig();
    expect(loaded.providerKind, AiProviderKind.deepseek);
    expect(loaded.hasApiKey, isTrue);
    expect(loaded.apiKey, 'sk-deepseek-test');

    await store.clearApiKey(AiProviderKind.deepseek);
    final cleared = await store.loadActiveConfig();
    expect(cleared.hasApiKey, isFalse);
  });

  test('SecureAiKeyStore preserves an existing saved Gemini model', () async {
    final secrets = InMemorySecretStore();
    final store = SecureAiKeyStore(secrets);
    await store.saveConfig(
      providerKind: AiProviderKind.gemini,
      apiKey: 'fake-key',
      model: 'gemini-3.8-flash',
      baseUrl: AiProviderPreset.onboardingPresets.first.defaultBaseUrl,
    );

    final loaded = await SecureAiKeyStore(secrets).loadActiveConfig();
    expect(loaded.providerKind, AiProviderKind.gemini);
    expect(loaded.model, 'gemini-3.8-flash');
    expect(loaded.apiKey, 'fake-key');
  });

  test('loadEffectiveConfig defaults to Offline Filter (0 API Key) and preserves saved AI providers', () async {
    final secrets = InMemorySecretStore();
    final store = SecureAiKeyStore(secrets);

    final fresh = await store.loadEffectiveConfig();
    expect(fresh.providerKind, AiProviderKind.vietphraseOffline);
    expect(fresh.model, 'vietphrase-offline');
    expect(fresh.hasApiKey, isFalse);

    await store.saveConfig(
      providerKind: AiProviderKind.gemini,
      apiKey: 'fake-gemini-key',
      model: 'gemini-3.5-flash-lite',
      baseUrl: AiProviderPreset.onboardingPresets.first.defaultBaseUrl,
    );
    final savedAi = await store.loadEffectiveConfig();
    expect(savedAi.providerKind, AiProviderKind.gemini);
    expect(savedAi.apiKey, 'fake-gemini-key');
  });
}
