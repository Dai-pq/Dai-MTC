import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../ai/translation_engine.dart';

/// Interface trừu tượng cho kho bí mật (cho phép mock an toàn trong unit/widget test).
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureSecretStore implements SecretStore {
  FlutterSecureSecretStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class InMemorySecretStore implements SecretStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);
}

class SavedAiConfig {
  const SavedAiConfig({
    required this.providerKind,
    required this.model,
    required this.baseUrl,
    required this.apiKey,
  });

  final AiProviderKind providerKind;
  final String model;
  final String baseUrl;
  final String apiKey;

  bool get hasApiKey => apiKey.trim().isNotEmpty;
}

/// Quản lý API Key & cấu hình AI strictly qua `flutter_secure_storage` (RULES.md).
/// Tuyệt đối không lưu API Key trong SQLite, log hay file sao lưu.
class SecureAiKeyStore {
  SecureAiKeyStore(this._store);

  final SecretStore _store;

  static const _kActiveProvider = 'open_novel_ai.active_provider';
  static String _kApiKey(AiProviderKind kind) => 'open_novel_ai.api_key.${kind.name}';
  static String _kModel(AiProviderKind kind) => 'open_novel_ai.model.${kind.name}';
  static String _kBaseUrl(AiProviderKind kind) => 'open_novel_ai.base_url.${kind.name}';

  Future<SavedAiConfig> loadActiveConfig() async {
    final savedKindName = await _store.read(_kActiveProvider);
    final preset = AiProviderPreset.onboardingPresets.firstWhere(
      (p) => p.kind.name == savedKindName,
      orElse: () => AiProviderPreset.onboardingPresets.first, // Gemini mặc định #1
    );

    final apiKey = (await _store.read(_kApiKey(preset.kind))) ?? '';
    final model = (await _store.read(_kModel(preset.kind))) ?? preset.defaultModel;
    final baseUrl =
        (await _store.read(_kBaseUrl(preset.kind))) ?? preset.defaultBaseUrl;

    return SavedAiConfig(
      providerKind: preset.kind,
      model: model,
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
  }

  Future<void> saveConfig({
    required AiProviderKind providerKind,
    required String apiKey,
    required String model,
    required String baseUrl,
  }) async {
    await _store.write(_kActiveProvider, providerKind.name);
    await _store.write(_kApiKey(providerKind), apiKey.trim());
    await _store.write(_kModel(providerKind), model.trim());
    await _store.write(_kBaseUrl(providerKind), baseUrl.trim());
  }

  Future<void> clearApiKey(AiProviderKind providerKind) async {
    await _store.delete(_kApiKey(providerKind));
  }
}
