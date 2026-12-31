import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../core/translator/translation_prompt_codec.dart';

/// Màn hình quản lý Từ điển thuật ngữ AI (Glossary): xem, thêm/sửa giới tính đại từ (`char_m`/`char_f`/`char_n`), khóa và xóa.
class GlossaryScreen extends ConsumerStatefulWidget {
  const GlossaryScreen({this.bookId, super.key});

  final String? bookId;

  @override
  ConsumerState<GlossaryScreen> createState() => _GlossaryScreenState();
}

class _GlossaryScreenState extends ConsumerState<GlossaryScreen> {
  static const List<String> _supportedTypes = [
    'char_m',
    'char_f',
    'char_n',
    'character',
    'place',
    'org',
    'skill',
    'realm',
    'term',
  ];

  List<GlossaryTermRecord> _terms = const [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final terms = await ref
        .read(bookRepositoryProvider)
        .listGlossaryTermRecords(bookId: widget.bookId);
    if (!mounted) return;
    setState(() {
      _terms = terms;
      _loading = false;
    });
  }

  Future<void> _showTermDialog({GlossaryTermRecord? existing}) async {
    final result = await showDialog<
        ({String src, String vi, String type, bool locked})>(
      context: context,
      builder: (_) => _GlossaryTermDialog(
        existing: existing,
        supportedTypes: _supportedTypes,
      ),
    );

    if (result == null || !mounted) return;
    final src = result.src.trim();
    final vi = result.vi.trim();
    if (src.isEmpty || vi.isEmpty) return;

    await ref.read(bookRepositoryProvider).upsertGlossaryTermRecord(
          GlossaryTermRecord(
            id: existing?.id ??
                'gl_${widget.bookId ?? 'global'}_${DateTime.now().microsecondsSinceEpoch}',
            bookId: existing?.bookId ?? widget.bookId,
            src: src,
            vi: vi,
            type: result.type,
            locked: result.locked,
            hits: existing?.hits ?? 1,
          ),
        );
    await _load();
  }

  Widget? _buildGenderChip(String type) {
    switch (type.toLowerCase()) {
      case 'char_m':
        return _miniTag('♂ Nam', Colors.lightBlueAccent);
      case 'char_f':
        return _miniTag('♀ Nữ', Colors.pinkAccent);
      case 'char_n':
        return _miniTag('◈ Phi nhân', Colors.tealAccent);
      default:
        return null;
    }
  }

  Widget _miniTag(String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.trim().isEmpty
        ? _terms
        : _terms.where((t) {
            final q = _query.toLowerCase();
            return t.src.toLowerCase().contains(q) ||
                t.vi.toLowerCase().contains(q);
          }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.bookId == null
              ? 'Từ điển Glossary (Tất cả)'
              : 'Glossary của truyện',
        ),
        actions: [
          IconButton(
            tooltip: 'Thêm thuật ngữ',
            icon: const Icon(Icons.add),
            onPressed: () => _showTermDialog(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Tìm theo từ gốc hoặc nghĩa tiếng Việt...',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.book_outlined, size: 52),
                              const SizedBox(height: 12),
                              const Text(
                                'Chưa có thuật ngữ Glossary nào',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Tên nhân vật (kèm giới tính Nam/Nữ/Phi nhân), địa danh, cảnh giới sẽ tự động trích xuất khi dịch AI '
                                'hoặc bạn có thể thêm/sửa thủ công và khóa lại tại đây.',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: () => _showTermDialog(),
                                icon: const Icon(Icons.add),
                                label: const Text('Thêm thuật ngữ'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final term = filtered[index];
                          final genderChip = _buildGenderChip(term.type);
                          return ListTile(
                            onTap: () => _showTermDialog(existing: term),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    '${term.src} → ${term.vi}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (genderChip != null) genderChip,
                              ],
                            ),
                            subtitle: Text(
                              'Loại: ${TranslationPromptCodec.genderDisplayLabel(term.type)} • '
                              'Lần gặp: ${term.hits} • '
                              '${term.locked ? 'Đã khóa' : 'Tự động'} (chạm để sửa)',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: term.locked
                                      ? 'Mở khóa thuật ngữ'
                                      : 'Khóa thuật ngữ',
                                  icon: Icon(
                                    term.locked ? Icons.lock : Icons.lock_open,
                                    color: term.locked ? Colors.amber : null,
                                  ),
                                  onPressed: () async {
                                    await ref
                                        .read(bookRepositoryProvider)
                                        .toggleGlossaryLock(
                                          term.id,
                                          !term.locked,
                                        );
                                    await _load();
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Xóa thuật ngữ',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    await ref
                                        .read(bookRepositoryProvider)
                                        .deleteGlossaryTerm(term.id);
                                    await _load();
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _GlossaryTermDialog extends StatefulWidget {
  const _GlossaryTermDialog({
    required this.existing,
    required this.supportedTypes,
  });

  final GlossaryTermRecord? existing;
  final List<String> supportedTypes;

  @override
  State<_GlossaryTermDialog> createState() => _GlossaryTermDialogState();
}

class _GlossaryTermDialogState extends State<_GlossaryTermDialog> {
  late final TextEditingController _srcCtrl;
  late final TextEditingController _viCtrl;
  late String _selectedType;
  late bool _locked;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _srcCtrl = TextEditingController(text: existing?.src ?? '');
    _viCtrl = TextEditingController(text: existing?.vi ?? '');
    _selectedType = (existing != null &&
            widget.supportedTypes.contains(existing.type))
        ? existing.type
        : 'char_m';
    _locked = existing?.locked ?? true;
  }

  @override
  void dispose() {
    _srcCtrl.dispose();
    _viCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null
            ? 'Thêm thuật ngữ Glossary'
            : 'Sửa thuật ngữ / giới tính',
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _srcCtrl,
              decoration: const InputDecoration(
                labelText: 'Từ gốc (Hán/Hàn/Anh/...)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _viCtrl,
              decoration: const InputDecoration(
                labelText: 'Nghĩa tiếng Việt cố định',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _selectedType,
              decoration: const InputDecoration(
                labelText: 'Phân loại & Khóa giới tính',
                border: OutlineInputBorder(),
              ),
              items: widget.supportedTypes
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(TranslationPromptCodec.genderDisplayLabel(t)),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _selectedType = v);
              },
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Khóa thuật ngữ (ưu tiên tuyệt đối)'),
              value: _locked,
              onChanged: (v) => setState(() => _locked = v),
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
            src: _srcCtrl.text,
            vi: _viCtrl.text,
            type: _selectedType,
            locked: _locked,
          )),
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}
