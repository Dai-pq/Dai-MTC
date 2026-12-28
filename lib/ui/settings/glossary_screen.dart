import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';

/// Màn hình quản lý Từ điển thuật ngữ AI (Glossary): xem, thêm, khóa/mở khóa và xóa.
class GlossaryScreen extends ConsumerStatefulWidget {
  const GlossaryScreen({this.bookId, super.key});

  final String? bookId;

  @override
  ConsumerState<GlossaryScreen> createState() => _GlossaryScreenState();
}

class _GlossaryScreenState extends ConsumerState<GlossaryScreen> {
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

  Future<void> _showAddTermDialog() async {
    final srcCtrl = TextEditingController();
    final viCtrl = TextEditingController();
    var selectedType = 'character';
    var locked = true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Thêm thuật ngữ Glossary'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: srcCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Từ gốc (Hán/Anh/...)',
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
                  value: selectedType,
                  decoration: const InputDecoration(
                    labelText: 'Phân loại',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'character', child: Text('Nhân vật')),
                    DropdownMenuItem(value: 'place', child: Text('Địa danh / Tông môn')),
                    DropdownMenuItem(value: 'skill', child: Text('Công pháp / Cảnh giới')),
                    DropdownMenuItem(value: 'term', child: Text('Thuật ngữ khác')),
                  ],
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
            id: 'gl_${widget.bookId ?? 'global'}_${DateTime.now().microsecondsSinceEpoch}',
            bookId: widget.bookId,
            src: src,
            vi: vi,
            type: selectedType,
            locked: locked,
          ),
        );
    await _load();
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
            onPressed: _showAddTermDialog,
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
                                'Tên nhân vật, địa danh, cảnh giới sẽ tự động trích xuất khi dịch AI '
                                'hoặc bạn có thể thêm thủ công và khóa lại tại đây.',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _showAddTermDialog,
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
                          return ListTile(
                            title: Text('${term.src} → ${term.vi}'),
                            subtitle: Text(
                              'Loại: ${term.type} • Lần gặp: ${term.hits} • '
                              '${term.locked ? 'Đã khóa' : 'Tự động'}',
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
