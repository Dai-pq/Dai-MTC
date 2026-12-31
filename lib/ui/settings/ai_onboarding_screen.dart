import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/model_catalog_service.dart';
import '../../core/ai/openai_compatible_engine.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/ai/translation_engine_factory.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/vietphrase_dictionary_store.dart';
import '../../core/translator/vietphrase_engine.dart';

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
  bool _testing = false;
  bool _refreshingCatalog = false;
  ModelCatalog _catalog = ModelCatalog.builtInDefault;
  VietPhraseDictionaryStats _vpStats = const VietPhraseDictionaryStats(
    namesCount: 0,
    vietPhraseCount: 0,
    hanVietCount: 0,
  );
  int _styleLevel = 2;
  String? _testMessage;

  @override
  void initState() {
    super.initState();
    _applyPreset(_selected);
    _loadExisting();
    _loadCatalog();
    _loadVietPhraseStats();
  }

  Future<void> _loadVietPhraseStats() async {
    try {
      final stats = await VietPhraseDictionaryStore().loadStats();
      if (!mounted) return;
      setState(() => _vpStats = stats);
    } catch (_) {}
  }

  Future<void> _importVietPhraseLayer(VietPhraseLayer layer) async {
    final result = await showDialog<({String filePath, String rawText})>(
      context: context,
      builder: (_) => _ImportVietPhraseDialog(layer: layer),
    );
    if (result == null || !mounted) return;
    try {
      final store = VietPhraseDictionaryStore();
      final filePath = result.filePath.trim();
      final int count;
      if (filePath.isNotEmpty) {
        count = await store.saveLayerFile(layer, filePath);
      } else {
        count = await store.saveLayerText(layer, result.rawText);
      }
      await _loadVietPhraseStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã lưu $count mục vào ${layer.displayLabel}.'),
          ),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không đọc được tệp từ điển. Hãy kiểm tra đường dẫn và bảng mã UTF-8.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _loadCatalog() async {
    try {
      final loaded =
          await ref.read(modelCatalogServiceProvider).loadCachedOrDefault();
      if (!mounted) return;
      setState(() => _catalog = loaded);
    } catch (_) {}
  }

  Future<void> _refreshCatalog() async {
    if (_refreshingCatalog) return;
    setState(() => _refreshingCatalog = true);
    try {
      final remote =
          await ref.read(modelCatalogServiceProvider).refreshFromRemote();
      if (!mounted) return;
      setState(() => _catalog = remote);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã cập nhật ${remote.entries.length} model AI (bản ${remote.updatedAt}).',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AiErrorFormatter.formatActionError(
                e,
                fallbackPrefix: 'Không tải được danh mục model',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingCatalog = false);
    }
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
    var savedStyle = 2;
    try {
      savedStyle = await ref.read(bookRepositoryProvider).getTranslationStyleLevel();
    } catch (_) {}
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
      _styleLevel = savedStyle;
    });
  }

  Future<void> _testConnection() async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _testMessage = null;
    });
    try {
      if (_selected.kind == AiProviderKind.vietphraseOffline) {
        final dict = await VietPhraseDictionaryStore().loadDictionary();
        final engine = VietPhraseEngine(dictionary: dict);
        final sample = await engine.translate(
          const TranslationRequest(
            rawTitle: '第一章',
            paragraphs: ['他冷哼一声，灵力运转。'],
            sourceLang: 'zh',
          ),
        );
        if (!mounted) return;
        setState(() {
          _testMessage =
              'VietPhrase Offline sẵn sàng! Thử nghiệm: "${sample.paragraphs.first}"';
        });
        return;
      }
      if (TranslationEngineFactory.requiresApiKeyFor(_selected.kind) &&
          _apiKeyCtrl.text.trim().isEmpty) {
        if (!mounted) return;
        setState(() {
          _testMessage =
              'Vui lòng nhập API Key trước khi kiểm tra kết nối ${_selected.displayName}.';
        });
        return;
      }
      final engine = OpenAiCompatibleEngine(
        preset: _selected,
        apiKey: _apiKeyCtrl.text,
        baseUrlOverride: _baseUrlCtrl.text,
        modelOverride: _modelCtrl.text,
        dio: ref.read(aiDioProvider),
      );
      final ok = await engine.testConnection();
      if (!mounted) return;
      setState(() {
        _testMessage = ok
            ? 'Kết nối ${_selected.displayName} thành công!'
            : 'Phản hồi rỗng từ mô hình.';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _testMessage = AiErrorFormatter.formatAiError(e).message);
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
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
      try {
        await ref.read(bookRepositoryProvider).setTranslationStyleLevel(_styleLevel);
      } catch (_) {}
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
    final needsKey =
        TranslationEngineFactory.requiresApiKeyFor(_selected.kind);
    final isVietPhrase = _selected.kind == AiProviderKind.vietphraseOffline;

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
          if (_selected.kind == AiProviderKind.gemini)
            Card(
              color: Colors.amber.withValues(alpha: 0.12),
              margin: const EdgeInsets.only(top: 6),
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, color: Colors.amber, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Lưu ý gói miễn phí Google AI Studio: có giới hạn lượt/phút (dễ gặp HTTP 429 khi dịch liên tục) '
                        'và theo điều khoản của Google, dữ liệu gói miễn phí có thể được dùng để cải thiện mô hình. '
                        'Nếu cần riêng tư tuyệt đối, hãy dùng gói trả phí hoặc Ollama cục bộ.',
                        style: TextStyle(fontSize: 12, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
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
          else if (isVietPhrase)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'VietPhrase Offline chạy 100% cục bộ (0 API Key, 0 token). '
                      'Đã tích hợp sẵn bộ từ khóa cơ bản và hỗ trợ nạp thêm 3 file từ điển cá nhân:',
                      style: TextStyle(fontSize: 12.5, height: 1.4),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Từ điển đã nạp: Names (${_vpStats.namesCount}) • '
                      'VietPhrase (${_vpStats.vietPhraseCount}) • '
                      'Hán-Việt (${_vpStats.hanVietCount})',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.tealAccent.shade100,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final layer in VietPhraseLayer.values)
                          OutlinedButton.icon(
                            onPressed: () => _importVietPhraseLayer(layer),
                            icon: const Icon(Icons.upload_file, size: 16),
                            label: Text('Nạp ${layer.fileName}'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else
            const Text('Ollama chạy cục bộ trên máy tính, không cần API Key.'),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Bước 3: Model & Endpoint',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              TextButton.icon(
                onPressed: _refreshingCatalog ? null : _refreshCatalog,
                icon: _refreshingCatalog
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_sync_outlined, size: 18),
                label: const Text('Cập nhật model'),
              ),
            ],
          ),
          if (_catalog.forProvider(_selected.kind).isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final entry in _catalog.forProvider(_selected.kind))
                  ChoiceChip(
                    label: Text(entry.modelId),
                    selected: _modelCtrl.text.trim() == entry.modelId,
                    onSelected: (_) {
                      setState(() => _modelCtrl.text = entry.modelId);
                    },
                  ),
              ],
            ),
          ],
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
          const SizedBox(height: 16),
          Text(
            'Bước 4: Văn phong & mức Hán-Việt',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('Thuần Việt')),
              ButtonSegment(value: 2, label: Text('Cân bằng')),
              ButtonSegment(value: 3, label: Text('Đậm Hán-Việt')),
            ],
            selected: {_styleLevel},
            onSelectionChanged: (s) => setState(() => _styleLevel = s.first),
          ),
          const SizedBox(height: 6),
          Text(
            _styleLevel == 1
                ? 'Mức 1: Dễ đọc cho người mới, hạn chế từ Hán-Việt cổ.'
                : (_styleLevel == 3
                    ? 'Mức 3: Giữ tối đa sắc thái cổ phong (Tiên hiệp) hoặc thuật ngữ gốc (Hunter Hàn).'
                    : 'Mức 2 (Khuyên dùng): Giữ chất Tiên hiệp/Murim mượt mà, tự động dùng văn phong hiện đại cho Đô thị/Hunter.'),
            style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
          ),
          const SizedBox(height: 16),
          if (_testMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _testMessage!,
                style: TextStyle(
                  color: (_testMessage!.contains('thành công') ||
                          _testMessage!.contains('sẵn sàng'))
                      ? Colors.green.shade300
                      : Colors.amber.shade300,
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (_saving || _testing) ? null : _testConnection,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check),
                  label: const Text('Kiểm tra kết nối'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: (_saving || _testing) ? null : _save,
                  icon: const Icon(Icons.lock_outline),
                  label: const Text('Lưu cấu hình AI'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImportVietPhraseDialog extends StatefulWidget {
  const _ImportVietPhraseDialog({required this.layer});

  final VietPhraseLayer layer;

  @override
  State<_ImportVietPhraseDialog> createState() =>
      _ImportVietPhraseDialogState();
}

class _ImportVietPhraseDialogState extends State<_ImportVietPhraseDialog> {
  final _textCtrl = TextEditingController();
  final _pathCtrl = TextEditingController();

  @override
  void dispose() {
    _textCtrl.dispose();
    _pathCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Nạp ${widget.layer.displayLabel}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _pathCtrl,
                decoration: const InputDecoration(
                  labelText: 'Đường dẫn tệp .txt cục bộ (dùng cho từ điển lớn)',
                  hintText:
                      r'Vd: /sdcard/Download/VietPhrase.txt hoặc E:\Dict\VietPhrase.txt',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Hoặc dán nhanh danh sách từ bên dưới (ưu tiên đọc từ tệp nếu có nhập đường dẫn):',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _textCtrl,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText:
                      'Định dạng chuẩn:\n韩立=Hàn Lập\n筑基期=Trúc Cơ kỳ/Trúc Cơ giai đoạn',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            filePath: _pathCtrl.text,
            rawText: _textCtrl.text,
          )),
          child: const Text('Lưu từ điển'),
        ),
      ],
    );
  }
}
