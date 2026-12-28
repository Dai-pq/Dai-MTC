import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/importer/novel_fever_shelf_importer.dart';
import '../../core/storage/providers.dart';

/// Màn hình Nhập nhanh kệ sách từ Novel Fever (MVP-1 / GĐ 2).
class ImportShelfScreen extends ConsumerStatefulWidget {
  const ImportShelfScreen({super.key});

  @override
  ConsumerState<ImportShelfScreen> createState() => _ImportShelfScreenState();
}

class _ImportShelfScreenState extends ConsumerState<ImportShelfScreen> {
  final _controller = TextEditingController();
  List<ImportedShelfEntry> _preview = const [];
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() {
      _preview = NovelFeverShelfImporter.parseText(value);
    });
  }

  Future<void> _save() async {
    if (_preview.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final repo = ref.read(bookRepositoryProvider);
      final inserted = await repo.importNovelFeverShelf(_controller.text);
      ref.invalidate(historyBooksProvider);
      ref.invalidate(bookmarkedBooksProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã thêm $inserted truyện vào Tủ Truyện (Chưa ghép nguồn).'),
        ),
      );
      Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Nhập nhanh kệ sách')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Dán danh sách truyện từ Novel Fever (mỗi dòng 1 truyện):',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Ví dụ:\n'
              'Quỷ Bí Chi Chủ | 372/1257\n'
              'Phàm Nhân Tu Tiên - Đã đọc 93/100\n'
              'Đấu Phá Thương Khung',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                controller: _controller,
                onChanged: _onChanged,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  hintText: 'Dán danh sách truyện tại đây...',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Phát hiện ${_preview.length} truyện hợp lệ',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: (_preview.isEmpty || _saving) ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_alt),
              label: const Text('Lưu vào Tủ Truyện'),
            ),
          ],
        ),
      ),
    );
  }
}
