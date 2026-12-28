import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/replacer/text_replacer.dart';
import '../../core/storage/providers.dart';

/// Màn quản lý quy tắc thay thế chữ lỗi (Non-destructive) cho 1 truyện hoặc toàn cục.
class ReplaceRulesScreen extends ConsumerStatefulWidget {
  const ReplaceRulesScreen({this.bookId, super.key});

  final String? bookId;

  @override
  ConsumerState<ReplaceRulesScreen> createState() => _ReplaceRulesScreenState();
}

class _ReplaceRulesScreenState extends ConsumerState<ReplaceRulesScreen> {
  List<ReplaceRule> _rules = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(bookRepositoryProvider);
    final rules = await repo.listReplaceRules(bookId: widget.bookId);
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _loading = false;
    });
  }

  Future<void> _openAddDialog() async {
    final patternCtrl = TextEditingController();
    final replaceCtrl = TextEditingController();
    var wholeWord = true;
    var isRegex = false;
    var scope = widget.bookId != null ? 'book' : 'global';

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Thêm quy tắc thay thế'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: patternCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Từ/cụm lỗi cần sửa',
                    hintText: 'Ví dụ: tu 6',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: replaceCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Thay bằng',
                    hintText: 'Ví dụ: tu vi',
                  ),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Khớp nguyên từ (whole_word)'),
                  value: wholeWord,
                  onChanged: (v) =>
                      setDialogState(() => wholeWord = v ?? true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Dùng Regex'),
                  value: isRegex,
                  onChanged: (v) => setDialogState(() => isRegex = v ?? false),
                ),
                if (widget.bookId != null)
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'book', label: Text('Truyện này')),
                      ButtonSegment(value: 'global', label: Text('Toàn app')),
                    ],
                    selected: {scope},
                    onSelectionChanged: (s) =>
                        setDialogState(() => scope = s.first),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogCtx, true),
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && patternCtrl.text.trim().isNotEmpty) {
      final repo = ref.read(bookRepositoryProvider);
      await repo.upsertReplaceRule(
        ReplaceRule(
          id: 'rr_${DateTime.now().microsecondsSinceEpoch}',
          scope: scope,
          bookId: scope == 'book' ? widget.bookId : null,
          pattern: patternCtrl.text.trim(),
          replacement: replaceCtrl.text,
          isRegex: isRegex,
          wholeWord: wholeWord,
        ),
      );
      await _load();
    }
    patternCtrl.dispose();
    replaceCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thay thế chữ lỗi (Non-destructive)'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openAddDialog,
        icon: const Icon(Icons.add),
        label: const Text('Thêm quy tắc'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _rules.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Chưa có quy tắc thay thế nào.\n'
                      'Quy tắc chỉ áp dụng khi hiển thị/xuất, không làm hỏng bản gốc.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: _rules.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final r = _rules[index];
                    return ListTile(
                      title: Text('"${r.pattern}" → "${r.replacement}"'),
                      subtitle: Text(
                        '${r.scope == 'book' ? 'Riêng truyện' : 'Toàn cục'}'
                        '${r.wholeWord ? ' • Nguyên từ' : ''}'
                        '${r.isRegex ? ' • Regex' : ''}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          await ref
                              .read(bookRepositoryProvider)
                              .deleteReplaceRule(r.id);
                          await _load();
                        },
                      ),
                    );
                  },
                ),
    );
  }
}
