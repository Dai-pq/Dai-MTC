import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/model_catalog_service.dart';
import '../../core/ai/openai_compatible_engine.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/ai/translation_engine_factory.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/vietphrase_dictionary_store.dart';
import '../../core/translator/vietphrase_engine.dart';
import 'local_dict_file_picker_dialog.dart';

/// Màn hình thiết lập Bộ lọc dịch Offline (mặc định, 0 đồng API) & AI API (tùy chọn nâng cao).
class AiOnboardingScreen extends ConsumerStatefulWidget {
  const AiOnboardingScreen({super.key});

  @override
  ConsumerState<AiOnboardingScreen> createState() => _AiOnboardingScreenState();
}

class _AiOnboardingScreenState extends ConsumerState<AiOnboardingScreen> {
  static AiProviderPreset get _offlinePreset =>
      AiProviderPreset.onboardingPresets.firstWhere(
        (p) => p.kind == AiProviderKind.vietphraseOffline,
        orElse: () => AiProviderPreset.onboardingPresets.first,
      );

  static List<AiProviderPreset> get _aiApiPresets =>
      AiProviderPreset.onboardingPresets
          .where((p) => p.kind != AiProviderKind.vietphraseOffline)
          .toList();

  AiProviderPreset _selected = _offlinePreset;
  final _apiKeyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();
  final _baseUrlCtrl = TextEditingController();
  bool _obscureKey = true;
  bool _saving = false;
  bool _testing = false;
  bool _importingDict = false;
  bool _refreshingCatalog = false;
  bool _advancedAiExpanded = false;
  ModelCatalog _catalog = ModelCatalog.builtInDefault;
  VietPhraseDictionaryStats _vpStats = const VietPhraseDictionaryStats(
    namesCount: 0,
    luatNhanCount: 0,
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
      final stats =
          await TranslationEngineFactory.sharedVietPhraseStore.loadStats();
      if (!mounted) return;
      setState(() => _vpStats = stats);
    } catch (_) {}
  }

  Future<void> _importVietPhraseLayer(VietPhraseLayer layer) async {
    final result = await showDialog<
        ({String url, String filePath, String rawText})>(
      context: context,
      builder: (_) => _ImportVietPhraseDialog(layer: layer),
    );
    if (result == null || !mounted) return;
    setState(() => _importingDict = true);
    try {
      final store = TranslationEngineFactory.sharedVietPhraseStore;
      final url = result.url.trim();
      final filePath = result.filePath.trim();
      final String msg;
      if (url.isNotEmpty) {
        final imported = await store.importFromUrl(
          url,
          targetLayer: layer,
          dio: ref.read(aiDioProvider),
        );
        msg =
            'Đã tải & lưu ${imported.totalEntries} mục (${imported.importedFiles.join(', ')}).';
      } else if (filePath.isNotEmpty) {
        final count = await store.saveLayerFile(layer, filePath);
        msg = 'Đã lưu $count mục vào ${layer.displayLabel}.';
      } else {
        final count = await store.saveLayerText(layer, result.rawText);
        msg = 'Đã lưu $count mục vào ${layer.displayLabel}.';
      }
      ref.invalidate(vietPhraseDictionaryProvider);
      await _loadVietPhraseStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AiErrorFormatter.formatActionError(
                e,
                fallbackPrefix: 'Không nhập được từ điển',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importingDict = false);
    }
  }

  Future<void> _importZipOrUrlPack() async {
    final result = await showDialog<({String url, String filePath})>(
      context: context,
      builder: (_) => const _ImportZipPackDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _importingDict = true);
    try {
      final store = TranslationEngineFactory.sharedVietPhraseStore;
      final url = result.url.trim();
      final filePath = result.filePath.trim();
      if (url.isEmpty && filePath.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Vui lòng nhập URL tải về hoặc đường dẫn tệp .zip.'),
          ),
        );
        return;
      }
      final String msg;
      if (url.isNotEmpty) {
        final res = await store.importFromUrl(
          url,
          dio: ref.read(aiDioProvider),
        );
        msg =
            'Đã nhập ${res.totalEntries} mục từ URL (${res.importedFiles.join(', ')}).';
      } else {
        final res = await store.importZipFile(filePath);
        msg =
            'Đã nhập ${res.totalEntries} mục từ ZIP (${res.importedFiles.join(', ')}).';
      }
      ref.invalidate(vietPhraseDictionaryProvider);
      await _loadVietPhraseStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AiErrorFormatter.formatActionError(
                e,
                fallbackPrefix: 'Không nạp được gói từ điển',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _importingDict = false);
    }
  }

  Future<void> _clearUserDictionaries() async {
    await TranslationEngineFactory.sharedVietPhraseStore.clearAll();
    ref.invalidate(vietPhraseDictionaryProvider);
    await _loadVietPhraseStats();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Đã xóa từ điển người dùng (vẫn giữ bộ từ vựng & Luật Nhân khởi đầu).',
          ),
        ),
      );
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
    final cfg =
        await ref.read(secureAiKeyStoreProvider).loadEffectiveConfig();
    var savedStyle = 2;
    try {
      savedStyle =
          await ref.read(bookRepositoryProvider).getTranslationStyleLevel();
    } catch (_) {}
    if (!mounted) return;
    final preset = AiProviderPreset.onboardingPresets.firstWhere(
      (p) => p.kind == cfg.providerKind,
      orElse: () => _offlinePreset,
    );
    setState(() {
      _selected = preset;
      _apiKeyCtrl.text = cfg.apiKey;
      _modelCtrl.text = cfg.model;
      _baseUrlCtrl.text = cfg.baseUrl;
      _styleLevel = savedStyle;
      _advancedAiExpanded = preset.kind != AiProviderKind.vietphraseOffline;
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
        final dict = await TranslationEngineFactory.sharedVietPhraseStore
            .loadDictionary();
        final engine = VietPhraseEngine(dictionary: dict);
        final sample = await engine.translate(
          TranslationRequest(
            rawTitle: '第十二章 秘境',
            paragraphs: const ['他冷哼一声，挥动最强大的长剑，在秘境中运转灵力。'],
            sourceLang: 'zh',
            styleLevel: _styleLevel,
          ),
        );
        if (!mounted) return;
        setState(() {
          _testMessage =
              'Bộ lọc dịch Offline sẵn sàng! (${sample.translatedTitle}) • "${sample.paragraphs.first}"';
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
        await ref
            .read(bookRepositoryProvider)
            .setTranslationStyleLevel(_styleLevel);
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
      appBar: AppBar(title: const Text('Bộ lọc dịch & AI')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // 1. Chế độ mặc định: Bộ lọc dịch Offline (0 phí API)
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: isVietPhrase
                    ? Theme.of(context).colorScheme.primary
                    : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RadioListTile<AiProviderKind>(
                    contentPadding: EdgeInsets.zero,
                    value: AiProviderKind.vietphraseOffline,
                    groupValue: _selected.kind,
                    title: const Text(
                      'Bộ lọc dịch Offline (Mặc định • Miễn phí 0 API Key)',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Chuẩn QuickTranslator: Luật Nhân {0}/{1} + Names + VietPhrase + Hán-Việt + đảo ngữ Trung→Việt. '
                      'Tự lọc tên truyện, văn án, mục lục tức thì (0 đồng).',
                      style: TextStyle(fontSize: 12),
                    ),
                    onChanged: (_) => setState(() => _applyPreset(_offlinePreset)),
                  ),
                  const Divider(height: 16),
                  Text(
                    'Kho từ điển đã nạp: Names (${_vpStats.namesCount}) • '
                    'Luật Nhân (${_vpStats.luatNhanCount}) • '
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
                      FilledButton.tonalIcon(
                        onPressed: _importingDict ? null : _importZipOrUrlPack,
                        icon: _importingDict
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.folder_zip_outlined, size: 16),
                        label: const Text('Tải gói .ZIP / URL'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _importingDict
                            ? null
                            : () async {
                                await context.push('/settings/offline-dict');
                                if (mounted) {
                                  await _loadVietPhraseStats();
                                }
                              },
                        icon: const Icon(Icons.edit_note_outlined, size: 16),
                        label: const Text('Quản lý & Thử dịch'),
                      ),
                      for (final layer in VietPhraseLayer.values)
                        OutlinedButton.icon(
                          onPressed: _importingDict
                              ? null
                              : () => _importVietPhraseLayer(layer),
                          icon: const Icon(Icons.upload_file, size: 16),
                          label: Text('Nạp ${layer.fileName}'),
                        ),
                      if (_vpStats.total > 0)
                        TextButton.icon(
                          onPressed:
                              _importingDict ? null : _clearUserDictionaries,
                          icon: const Icon(Icons.delete_outline, size: 16),
                          label: const Text('Xóa từ điển'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 2. Tùy chọn nâng cao: Dịch bằng AI API (BYOK / Ollama)
          Card(
            child: ExpansionTile(
              initiallyExpanded: _advancedAiExpanded,
              onExpansionChanged: (v) =>
                  setState(() => _advancedAiExpanded = v),
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('Tùy chọn nâng cao: Dịch bằng AI API (BYOK / Ollama)'),
              subtitle: Text(
                isVietPhrase
                    ? 'Không bắt buộc — chỉ mở nếu bạn có sẵn API Key hoặc Ollama cục bộ'
                    : 'Đang chọn: ${_selected.displayName} (${_modelCtrl.text})',
                style: const TextStyle(fontSize: 12),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              children: [
                for (final preset in _aiApiPresets)
                  RadioListTile<AiProviderKind>(
                    contentPadding: EdgeInsets.zero,
                    value: preset.kind,
                    groupValue: _selected.kind,
                    title: Text(preset.displayName),
                    subtitle: Text(
                      preset.note,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onChanged: (_) => setState(() => _applyPreset(preset)),
                  ),
                if (!isVietPhrase) ...[
                  if (_selected.kind == AiProviderKind.gemini)
                    Card(
                      color: Colors.amber.withValues(alpha: 0.12),
                      margin: const EdgeInsets.only(top: 6, bottom: 10),
                      child: const Padding(
                        padding: EdgeInsets.all(10),
                        child: Text(
                          'Lưu ý gói miễn phí Google AI Studio: có giới hạn lượt/phút (dễ gặp HTTP 429). '
                          'Nếu không muốn tốn phí hay giới hạn, hãy giữ chế độ Bộ lọc dịch Offline.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      ),
                    ),
                  if (needsKey)
                    TextField(
                      controller: _apiKeyCtrl,
                      obscureText: _obscureKey,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.visiblePassword,
                      decoration: InputDecoration(
                        labelText: 'API Key (lưu mã hóa cục bộ)',
                        hintText: 'Dán API Key của bạn vào đây...',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureKey
                                ? Icons.visibility
                                : Icons.visibility_off,
                          ),
                          onPressed: () =>
                              setState(() => _obscureKey = !_obscureKey),
                        ),
                      ),
                    )
                  else
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Ollama chạy cục bộ trên máy tính, không cần API Key.',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Model & Endpoint',
                        style: TextStyle(fontWeight: FontWeight.w600),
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
                    const SizedBox(height: 8),
                  ],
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
                ],
              ],
            ),
          ),

          const SizedBox(height: 16),
          Text(
            'Văn phong & mức Hán-Việt',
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
                ? 'Mức 1: Dễ đọc cho người mới, ưu tiên thuần Việt.'
                : (_styleLevel == 3
                    ? 'Mức 3: Giữ tối đa sắc thái Hán-Việt / cổ phong.'
                    : 'Mức 2 (Khuyên dùng): Cân bằng mượt mà cho Tiên hiệp, Huyền huyễn & Đô thị.'),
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
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Lưu cấu hình'),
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
  final _urlCtrl = TextEditingController();
  final _textCtrl = TextEditingController();
  final _pathCtrl = TextEditingController();

  @override
  void dispose() {
    _urlCtrl.dispose();
    _textCtrl.dispose();
    _pathCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hint = widget.layer == VietPhraseLayer.luatNhan
        ? 'Định dạng Luật Nhân:\n最{0}的={0} nhất\n越{0}越{1}=càng {0} càng {1}\n{0}之力=chi lực {0}'
        : 'Định dạng chuẩn:\n韩立=Hàn Lập\n筑基期=Trúc Cơ kỳ/Trúc Cơ giai đoạn';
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
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Tải trực tiếp từ URL (.txt hoặc .zip)',
                  hintText: 'https://example.invalid/VietPhrase.txt',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pathCtrl,
                decoration: InputDecoration(
                  labelText: 'Hoặc đường dẫn tệp .txt cục bộ',
                  hintText:
                      r'Vd: /sdcard/Download/VietPhrase.txt hoặc E:\Dict\VietPhrase.txt',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: 'Chọn tệp trên máy',
                    icon: const Icon(Icons.folder_open_outlined),
                    onPressed: () async {
                      Directory? appDictDir;
                      try {
                        appDictDir = await TranslationEngineFactory
                            .sharedVietPhraseStore
                            .resolveDirectory();
                      } catch (_) {}
                      if (!context.mounted) return;
                      final picked = await showDialog<String>(
                        context: context,
                        builder: (_) => LocalDictFilePickerDialog(
                          allowedExtensions: const ['.txt'],
                          title: 'Chọn tệp ${widget.layer.fileName}',
                          initialRoots:
                              LocalDictFilePickerDialog.defaultCandidateRoots(
                            appDictDir: appDictDir,
                          ),
                        ),
                      );
                      if (picked != null && mounted) {
                        _pathCtrl.text = picked;
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Hoặc dán nhanh danh sách từ bên dưới:',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _textCtrl,
                maxLines: 7,
                decoration: InputDecoration(
                  hintText: hint,
                  border: const OutlineInputBorder(),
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
            url: _urlCtrl.text,
            filePath: _pathCtrl.text,
            rawText: _textCtrl.text,
          )),
          child: const Text('Lưu từ điển'),
        ),
      ],
    );
  }
}

class _ImportZipPackDialog extends StatefulWidget {
  const _ImportZipPackDialog();

  @override
  State<_ImportZipPackDialog> createState() => _ImportZipPackDialogState();
}

class _ImportZipPackDialogState extends State<_ImportZipPackDialog> {
  final _urlCtrl = TextEditingController();
  final _pathCtrl = TextEditingController();

  @override
  void dispose() {
    _urlCtrl.dispose();
    _pathCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nạp gói từ điển .ZIP / URL (1 chạm)'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Tự động giải nén & nhận diện Names.txt, LuatNhan.txt, VietPhrase.txt và ChinesePhienAmWords.txt trong gói .zip.',
              style: TextStyle(fontSize: 12.5, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'URL tải gói .zip (hoặc .txt)',
                hintText: 'https://example.invalid/vietphrase-pack.zip',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pathCtrl,
              decoration: InputDecoration(
                labelText: 'Hoặc đường dẫn tệp .zip trên máy',
                hintText: r'Vd: /sdcard/Download/QuickTranslator.zip',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: 'Chọn tệp trên máy',
                  icon: const Icon(Icons.folder_open_outlined),
                  onPressed: () async {
                    Directory? appDictDir;
                    try {
                      appDictDir = await TranslationEngineFactory
                          .sharedVietPhraseStore
                          .resolveDirectory();
                    } catch (_) {}
                    if (!context.mounted) return;
                    final picked = await showDialog<String>(
                      context: context,
                      builder: (_) => LocalDictFilePickerDialog(
                        allowedExtensions: const ['.zip', '.txt'],
                        title: 'Chọn gói từ điển .ZIP / .TXT',
                        initialRoots:
                            LocalDictFilePickerDialog.defaultCandidateRoots(
                          appDictDir: appDictDir,
                        ),
                      ),
                    );
                    if (picked != null && mounted) {
                      _pathCtrl.text = picked;
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            url: _urlCtrl.text,
            filePath: _pathCtrl.text,
          )),
          child: const Text('Nạp gói'),
        ),
      ],
    );
  }
}
