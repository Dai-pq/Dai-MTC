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
    final result = await showDialog<
        ({
          String pattern,
          String replacement,
          bool wholeWord,
          bool isRegex,
          String scope,
        })>(
      context: context,
      builder: (_) => _AddReplaceRuleDialog(hasBookScope: widget.bookId != null),
    );

    if (result != null && result.pattern.trim().isNotEmpty && mounted) {
      final repo = ref.read(bookRepositoryProvider);
      await repo.upsertReplaceRule(
        ReplaceRule(
          id: 'rr_${DateTime.now().microsecondsSinceEpoch}',
          scope: result.scope,
          bookId: result.scope == 'book' ? widget.bookId : null,
          pattern: result.pattern.trim(),
          replacement: result.replacement,
          isRegex: result.isRegex,
          wholeWord: result.wholeWord,
        ),
      );
      await _load();
    }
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

class _AddReplaceRuleDialog extends StatefulWidget {
  const _AddReplaceRuleDialog({required this.hasBookScope});

  final bool hasBookScope;

  @override
  State<_AddReplaceRuleDialog> createState() => _AddReplaceRuleDialogState();
}

class _AddReplaceRuleDialogState extends State<_AddReplaceRuleDialog> {
  final _patternCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  var _wholeWord = true;
  var _isRegex = false;
  late String _scope = widget.hasBookScope ? 'book' : 'global';

  @override
  void dispose() {
    _patternCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Thêm quy tắc thay thế'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _patternCtrl,
              decoration: const InputDecoration(
                labelText: 'Từ/cụm lỗi cần sửa',
                hintText: 'Ví dụ: tu 6',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _replaceCtrl,
              decoration: const InputDecoration(
                labelText: 'Thay bằng',
                hintText: 'Ví dụ: tu vi',
              ),
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Khớp nguyên từ (whole_word)'),
              value: _wholeWord,
              onChanged: (v) => setState(() => _wholeWord = v ?? true),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Dùng Regex'),
              value: _isRegex,
              onChanged: (v) => setState(() => _isRegex = v ?? false),
            ),
            if (widget.hasBookScope)
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'book', label: Text('Truyện này')),
                  ButtonSegment(value: 'global', label: Text('Toàn app')),
                ],
                selected: {_scope},
                onSelectionChanged: (s) => setState(() => _scope = s.first),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            pattern: _patternCtrl.text,
            replacement: _replaceCtrl.text,
            wholeWord: _wholeWord,
            isRegex: _isRegex,
            scope: _scope,
          )),
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}
