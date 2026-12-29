import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/translation_engine.dart';
import '../../core/storage/providers.dart';

/// Wizard Onboarding 3 bước cho người không biết code:
/// 1. Chọn nhà cung cấp AI (Google Gemini mặc định #1, DeepSeek #2, OpenRouter, OpenAI, Ollama)
/// 2. Dán API Key (lưu an toàn trong `flutter_secure_storage`)
/// 3. Xác nhận model & lưu cấu hình
class AiOnboardingScreen extends ConsumerStatefulWidget {
  const AiOnboardingScreen({super.key});

  @override
  ConsumerState<AiOnboardingScreen> createState() => _AiOnboardingScreenState();
}

class _AiOnboardingScreenState extends ConsumerState<AiOnboardingScreen> {
  AiProviderPreset _selected = AiProviderPreset.onboardingPresets.first;
  final _apiKeyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();
  bool _obscureKey = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _applyPreset(_selected);
    _loadExisting();
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _baseUrlCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(AiProviderPreset preset) {
    _selected = preset;
    _modelCtrl.text = preset.defaultModel;
    _baseUrlCtrl.text = preset.defaultBaseUrl;
  }

  Future<void> _loadExisting() async {
    final cfg = await ref.read(secureAiKeyStoreProvider).loadActiveConfig();
    if (!mounted) return;
    final preset = AiProviderPreset.onboardingPresets.firstWhere(
      (p) => p.kind == cfg.providerKind,
      orElse: () => AiProviderPreset.onboardingPresets.first,
    );
    setState(() {
      _selected = preset;
      _apiKeyCtrl.text = cfg.apiKey;
      _modelCtrl.text = cfg.model;
      _baseUrlCtrl.text = cfg.baseUrl;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(secureAiKeyStoreProvider).saveConfig(
            providerKind: _selected.kind,
            apiKey: _apiKeyCtrl.text,
            model: _modelCtrl.text,
            baseUrl: _baseUrlCtrl.text,
          );
      ref.invalidate(savedAiConfigProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã lưu cấu hình ${_selected.displayName} an toàn.'),
        ),
      );
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final needsKey = _selected.kind != AiProviderKind.ollama;

    return Scaffold(
      appBar: AppBar(title: const Text('Thiết lập AI Dịch (BYOK)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Bước 1: Chọn nhà cung cấp AI',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final preset in AiProviderPreset.onboardingPresets)
            RadioListTile<AiProviderKind>(
              value: preset.kind,
              groupValue: _selected.kind,
              title: Text(preset.displayName),
              subtitle: Text(preset.note, style: const TextStyle(fontSize: 12)),
              onChanged: (_) => setState(() => _applyPreset(preset)),
            ),
          const SizedBox(height: 16),
          Text(
            'Bước 2: Nhập API Key (lưu mã hóa cục bộ)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (needsKey)
            TextField(
              controller: _apiKeyCtrl,
              obscureText: _obscureKey,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              decoration: InputDecoration(
                labelText: 'API Key',
                hintText: 'Dán API Key của bạn vào đây...',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscureKey ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
            )
          else
            const Text('Ollama chạy cục bộ trên máy tính, không cần API Key.'),
          const SizedBox(height: 16),
          Text(
            'Bước 3: Model & Endpoint',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _modelCtrl,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Tên Model',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _baseUrlCtrl,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Base URL (chuẩn OpenAI)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.lock_outline),
            label: const Text('Lưu cấu hình AI'),
          ),
        ],
      ),
    );
  }
}
