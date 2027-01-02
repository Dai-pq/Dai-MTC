import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/translation_engine_factory.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/vietphrase_dictionary_store.dart';
import '../../core/translator/vietphrase_engine.dart';

/// Màn hình Quản lý, Tìm kiếm, Sửa/Xóa từng mục Từ điển Offline (`Names`, `LuatNhan`,
/// `VietPhrase`, `ChinesePhienAmWords`) kèm khung **Thử dịch trực tiếp** (0 API Key).
class OfflineDictManagerScreen extends ConsumerStatefulWidget {
  const OfflineDictManagerScreen({
    super.key,
    this.storeOverride,
  });

  /// Dùng trong test để cách ly thư mục từ điển tạm.
  final VietPhraseDictionaryStore? storeOverride;

  @override
  ConsumerState<OfflineDictManagerScreen> createState() =>
      _OfflineDictManagerScreenState();
}

class _OfflineDictManagerScreenState
    extends ConsumerState<OfflineDictManagerScreen>
    with SingleTickerProviderStateMixin {
  static const int _maxVisibleRows = 250;

  late final TabController _tabController = TabController(
    length: VietPhraseLayer.values.length,
    vsync: this,
  );
  final _searchCtrl = TextEditingController();
  final _sampleInputCtrl = TextEditingController(
    text: '韩立冷哼一声，挥动最强大的青竹蜂云剑，虽然敌人很多但是他毫不畏惧。',
  );

  VietPhraseDictionaryStore get _store =>
      widget.storeOverride ?? TranslationEngineFactory.sharedVietPhraseStore;

  VietPhraseLayer get _activeLayer =>
      VietPhraseLayer.values[_tabController.index];

  final Map<VietPhraseLayer, List<MapEntry<String, String>>> _entriesByLayer =
      {};
  VietPhraseDictionary? _liveDict;
  String _sampleOutput = '';
  int _previewStyleLevel = 2;
  bool _loading = true;
  bool _showLiveTester = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging && mounted) {
        setState(() {});
      }
    });
    unawaited(_reloadAll());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    _sampleInputCtrl.dispose();
    super.dispose();
  }

  Future<void> _reloadAll() async {
    setState(() => _loading = true);
    try {
      for (final layer in VietPhraseLayer.values) {
        _entriesByLayer[layer] = await _store.loadLayerEntries(layer);
      }
      _liveDict = await _store.loadDictionary();
      _recomputePreview();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _recomputePreview() {
    final dict = _liveDict;
    final raw = _sampleInputCtrl.text.trim();
    if (dict == null || raw.isEmpty) {
      _sampleOutput = '';
      return;
    }
    _sampleOutput = dict.translateText(raw, styleLevel: _previewStyleLevel);
  }

  Future<void> _openEditDialog({
    required VietPhraseLayer layer,
    String initialKey = '',
    String initialValue = '',
  }) async {
    final isEdit = initialKey.isNotEmpty;
    final res = await showDialog<({String key, String value})>(
      context: context,
      builder: (_) => _EditDictEntryDialog(
        layer: layer,
        initialKey: initialKey,
        initialValue: initialValue,
      ),
    );
    if (res == null || !mounted) return;
    try {
      if (isEdit && res.key.trim() != initialKey.trim()) {
        await _store.deleteSingleEntry(layer, initialKey);
      }
      await _store.upsertSingleEntry(layer, res.key, res.value);
      ref.invalidate(vietPhraseDictionaryProvider);
      await _reloadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Đã lưu "${res.key.trim()}" = "${res.value.trim()}" vào ${layer.fileName}.',
            ),
          ),
        );
      }
    } on FormatException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    }
  }

  Future<void> _deleteEntry(VietPhraseLayer layer, String key) async {
    final removed = await _store.deleteSingleEntry(layer, key);
    if (!removed || !mounted) return;
    ref.invalidate(vietPhraseDictionaryProvider);
    await _reloadAll();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Đã xóa "$key" khỏi ${layer.fileName}.')),
      );
    }
  }

  List<MapEntry<String, String>> _filteredEntries(VietPhraseLayer layer) {
    final all = _entriesByLayer[layer] ?? const <MapEntry<String, String>>[];
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all
        .where(
          (e) =>
              e.key.toLowerCase().contains(q) ||
              e.value.toLowerCase().contains(q),
        )
        .toList();
  }

  String _shortTabLabel(VietPhraseLayer layer) {
    final count = _entriesByLayer[layer]?.length ?? 0;
    return switch (layer) {
      VietPhraseLayer.names => 'Names ($count)',
      VietPhraseLayer.luatNhan => 'Luật Nhân ($count)',
      VietPhraseLayer.vietPhrase => 'VietPhrase ($count)',
      VietPhraseLayer.hanViet => 'Hán-Việt ($count)',
    };
  }

  Future<void> _exportDictZip() async {
    try {
      final exported = await _store.exportZipToFile();
      if (!mounted) return;
      final kb = (exported.byteLength / 1024).toStringAsFixed(1);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Đã xuất gói Từ điển (.ZIP)'),
          content: SelectableText(
            'Đã đóng gói ${exported.fileCount} tệp từ điển ($kb KB).\n\n'
            'Đường dẫn tệp:\n${exported.filePath}\n\n'
            'Bạn có thể chép tệp .zip này sang điện thoại hoặc máy tính khác rồi bấm "Tải gói .ZIP / URL" để nạp lại 1 chạm.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: exported.filePath));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Đã sao chép đường dẫn gói .ZIP.')),
                );
              },
              child: const Text('Sao chép đường dẫn'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Đóng'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không xuất được gói .ZIP: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Quản lý Từ điển Offline'),
        actions: [
          IconButton(
            tooltip: 'Xuất gói từ điển .ZIP',
            icon: const Icon(Icons.archive_outlined),
            onPressed: _loading ? null : _exportDictZip,
          ),
          IconButton(
            tooltip: 'Thử dịch trực tiếp',
            icon: Icon(
              _showLiveTester ? Icons.science : Icons.science_outlined,
            ),
            onPressed: () => setState(() => _showLiveTester = !_showLiveTester),
          ),
          IconButton(
            tooltip: 'Làm mới',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _reloadAll,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: [
            for (final layer in VietPhraseLayer.values)
              Tab(text: _shortTabLabel(layer)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditDialog(layer: _activeLayer),
        icon: const Icon(Icons.add),
        label: const Text('Thêm mục'),
      ),
      body: Column(
        children: [
          if (_showLiveTester)
            Card(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Thử dịch trực tiếp (0 đồng API)',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        SegmentedButton<int>(
                          segments: const [
                            ButtonSegment(value: 1, label: Text('M1')),
                            ButtonSegment(value: 2, label: Text('M2')),
                            ButtonSegment(value: 3, label: Text('M3')),
                          ],
                          selected: {_previewStyleLevel},
                          onSelectionChanged: (s) {
                            setState(() {
                              _previewStyleLevel = s.first;
                              _recomputePreview();
                            });
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _sampleInputCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Câu tiếng Trung thử nghiệm',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(_recomputePreview),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        _sampleOutput.isEmpty
                            ? '(Nhập câu tiếng Trung ở trên để xem kết quả)'
                            : _sampleOutput,
                        style: const TextStyle(fontSize: 13, height: 1.45),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Tìm từ gốc (Hán) hoặc nghĩa tiếng Việt...',
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Xóa từ khóa',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      ),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      for (final layer in VietPhraseLayer.values)
                        _buildLayerList(layer),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildLayerList(VietPhraseLayer layer) {
    final filtered = _filteredEntries(layer);
    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _query.trim().isEmpty
                ? 'Chưa có mục cá nhân nào trong ${layer.fileName}.\n'
                    'Bấm "Thêm mục" để thêm nhanh hoặc nạp gói .ZIP ở màn trước.'
                : 'Không tìm thấy mục nào khớp "$_query" trong ${layer.fileName}.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final capped = filtered.length > _maxVisibleRows;
    final visibleCount = capped ? _maxVisibleRows : filtered.length;

    return Column(
      children: [
        if (capped)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Text(
              'Đang hiển thị $_maxVisibleRows / ${filtered.length} mục. Hãy nhập từ khóa ở ô tìm kiếm để lọc nhanh.',
              style: TextStyle(fontSize: 12, color: Colors.amber.shade200),
            ),
          ),
        Expanded(
          child: ListView.separated(
            itemCount: visibleCount,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final entry = filtered[index];
              return ListTile(
                dense: true,
                title: Text(
                  '${entry.key}  →  ${entry.value}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _openEditDialog(
                  layer: layer,
                  initialKey: entry.key,
                  initialValue: entry.value,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Sửa mục',
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      onPressed: () => _openEditDialog(
                        layer: layer,
                        initialKey: entry.key,
                        initialValue: entry.value,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Xóa mục',
                      icon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: () => _deleteEntry(layer, entry.key),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _EditDictEntryDialog extends StatefulWidget {
  const _EditDictEntryDialog({
    required this.layer,
    this.initialKey = '',
    this.initialValue = '',
  });

  final VietPhraseLayer layer;
  final String initialKey;
  final String initialValue;

  @override
  State<_EditDictEntryDialog> createState() => _EditDictEntryDialogState();
}

class _EditDictEntryDialogState extends State<_EditDictEntryDialog> {
  late final TextEditingController _keyCtrl =
      TextEditingController(text: widget.initialKey);
  late final TextEditingController _valCtrl =
      TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _keyCtrl.dispose();
    _valCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialKey.isNotEmpty;
    final isLuatNhan = widget.layer == VietPhraseLayer.luatNhan;
    return AlertDialog(
      title: Text(
        isEdit
            ? 'Sửa mục (${widget.layer.fileName})'
            : 'Thêm mục vào ${widget.layer.fileName}',
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _keyCtrl,
              decoration: InputDecoration(
                labelText: isLuatNhan ? 'Mẫu gốc chứa {0}' : 'Từ gốc (chữ Hán)',
                hintText: isLuatNhan ? 'Vd: 最{0}的' : 'Vd: 韩立',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _valCtrl,
              decoration: InputDecoration(
                labelText: isLuatNhan
                    ? 'Mẫu thay thế tiếng Việt'
                    : 'Nghĩa tiếng Việt (ngăn nhiều nghĩa bằng /)',
                hintText: isLuatNhan ? 'Vd: {0} nhất' : 'Vd: Hàn Lập',
                border: const OutlineInputBorder(),
                isDense: true,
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
            key: _keyCtrl.text,
            value: _valCtrl.text,
          )),
          child: const Text('Lưu mục'),
        ),
      ],
    );
  }
}
