import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/storage/providers.dart';

/// Màn hình quản lý Remote Source Index & nguồn truyện JSON (không hardcode domain).
class SourceManagerScreen extends ConsumerStatefulWidget {
  const SourceManagerScreen({super.key});

  @override
  ConsumerState<SourceManagerScreen> createState() =>
      _SourceManagerScreenState();
}

class _SourceManagerScreenState extends ConsumerState<SourceManagerScreen> {
  bool _busy = false;
  String? _statusMessage;

  Future<void> _showImportDialog() async {
    final urlCtrl = TextEditingController();
    final jsonCtrl = TextEditingController();
    var useJsonMode = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Thêm kho nguồn truyện'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('URL Index')),
                    ButtonSegment(value: true, label: Text('Dán JSON')),
                  ],
                  selected: {useJsonMode},
                  onSelectionChanged: (s) =>
                      setDialogState(() => useJsonMode = s.first),
                ),
                const SizedBox(height: 12),
                if (useJsonMode)
                  TextField(
                    controller: jsonCtrl,
                    maxLines: 6,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'JSON nguồn / Remote Source Index',
                      hintText: '{"id": "src_1", "name": "...", "base_url": "https://..."}',
                      border: OutlineInputBorder(),
                    ),
                  )
                else
                  TextField(
                    controller: urlCtrl,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'URL file JSON kho nguồn',
                      hintText: 'https://example.com/sources.json',
                      border: OutlineInputBorder(),
                    ),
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
              child: const Text('Nhập nguồn'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });

    try {
      final manager = ref.read(sourceRepoManagerProvider);
      final result = useJsonMode
          ? await manager.importFromJsonString(jsonCtrl.text)
          : await manager.importFromUrl(urlCtrl.text);
      ref.invalidate(allSourcesProvider);
      ref.invalidate(enabledSourcesProvider);
      if (mounted) {
        final skippedNote = result.skippedCount > 0
            ? ' (bỏ qua ${result.skippedCount} nguồn dùng JS/không tương thích)'
            : '';
        setState(() {
          _statusMessage =
              'Đã nhập ${result.importedCount} nguồn từ "${result.repoName}"$skippedNote.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _statusMessage = AiErrorFormatter.formatSourceImportError(e),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sourcesAsync = ref.watch(allSourcesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Kho nguồn truyện (JSON)'),
        actions: [
          IconButton(
            tooltip: 'Thêm nguồn',
            icon: const Icon(Icons.add),
            onPressed: _busy ? null : _showImportDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_statusMessage != null)
            MaterialBanner(
              content: Text(_statusMessage!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _statusMessage = null),
                  child: const Text('Đóng'),
                ),
              ],
            ),
          Expanded(
            child: sourcesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('Lỗi tải danh sách nguồn: $e')),
              data: (sources) {
                if (sources.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.extension_outlined, size: 56),
                          const SizedBox(height: 12),
                          const Text(
                            'Chưa có nguồn truyện nào',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'OpenNovelAI không tích hợp sẵn tên miền web truyện. '
                            'Hãy dán JSON hoặc nhập URL Remote Source Index của bạn.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _busy ? null : _showImportDialog,
                            icon: const Icon(Icons.add),
                            label: const Text('Thêm nguồn JSON'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: sources.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final src = sources[index];
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text(src.lang.toUpperCase()),
                      ),
                      title: Text(src.name),
                      subtitle: Text(
                        '${src.baseUrl} • ${src.charset} • ${src.healthStatus}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: src.enabled,
                            onChanged: (v) async {
                              await ref
                                  .read(sourceRepoManagerProvider)
                                  .toggleSourceEnabled(src.id, v);
                              ref.invalidate(allSourcesProvider);
                              ref.invalidate(enabledSourcesProvider);
                            },
                          ),
                          IconButton(
                            tooltip: 'Xóa nguồn',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await ref
                                  .read(sourceRepoManagerProvider)
                                  .deleteSource(src.id);
                              ref.invalidate(allSourcesProvider);
                              ref.invalidate(enabledSourcesProvider);
                            },
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
