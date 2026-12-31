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
    final srcCtrl = TextEditingController(text: existing?.src ?? '');
    final viCtrl = TextEditingController(text: existing?.vi ?? '');
    final initialType = (existing != null && _supportedTypes.contains(existing.type))
        ? existing.type
        : 'char_m';
    var selectedType = initialType;
    var locked = existing?.locked ?? true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            existing == null
                ? 'Thêm thuật ngữ Glossary'
                : 'Sửa thuật ngữ / giới tính',
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: srcCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Từ gốc (Hán/Hàn/Anh/...)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: viCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nghĩa tiếng Việt cố định',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedType,
                  decoration: const InputDecoration(
                    labelText: 'Phân loại & Khóa giới tính',
                    border: OutlineInputBorder(),
                  ),
                  items: _supportedTypes
                      .map(
                        (t) => DropdownMenuItem(
                          value: t,
                          child: Text(TranslationPromptCodec.genderDisplayLabel(t)),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedType = v);
                  },
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Khóa thuật ngữ (ưu tiên tuyệt đối)'),
                  value: locked,
                  onChanged: (v) => setDialogState(() => locked = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;
    final src = srcCtrl.text.trim();
    final vi = viCtrl.text.trim();
    if (src.isEmpty || vi.isEmpty) return;

    await ref.read(bookRepositoryProvider).upsertGlossaryTermRecord(
          GlossaryTermRecord(
            id: existing?.id ??
                'gl_${widget.bookId ?? 'global'}_${DateTime.now().microsecondsSinceEpoch}',
            bookId: existing?.bookId ?? widget.bookId,
            src: src,
            vi: vi,
            type: selectedType,
            locked: locked,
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
