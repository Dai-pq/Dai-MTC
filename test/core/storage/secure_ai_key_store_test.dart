import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';

void main() {
  test('SecureAiKeyStore defaults to Gemini #1 and persists DeepSeek #2 safely',
      () async {
    final store = SecureAiKeyStore(InMemorySecretStore());

    final initial = await store.loadActiveConfig();
    expect(initial.providerKind, AiProviderKind.gemini);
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
}
