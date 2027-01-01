import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/translation_engine_factory.dart';
import '../../core/parser/source_http_client.dart';
import '../../core/source/ai_auto_parser.dart';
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
    final result = await showDialog<
        ({bool useJsonMode, String url, String jsonText})>(
      context: context,
      builder: (_) => const _SourceImportDialog(),
    );

    if (result == null || !mounted) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });

    try {
      final manager = ref.read(sourceRepoManagerProvider);
      final importRes = result.useJsonMode
          ? await manager.importFromJsonString(result.jsonText)
          : await manager.importFromUrl(result.url);
      ref.invalidate(allSourcesProvider);
      ref.invalidate(enabledSourcesProvider);
      if (mounted) {
        final skippedNote = importRes.skippedCount > 0
            ? ' (bỏ qua ${importRes.skippedCount} nguồn dùng JS/không tương thích)'
            : '';
        setState(() {
          _statusMessage =
              'Đã nhập ${importRes.importedCount} nguồn từ "${importRes.repoName}"$skippedNote.';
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

  Future<void> _showAutoParserDialog() async {
    final input = await showDialog<
        ({
          String detailUrl,
          String chapterUrl,
          String name,
          bool allowAiFallback,
        })>(
      context: context,
      builder: (_) => const _AutoParserDialog(),
    );

    if (input == null || !mounted) return;
    final detailUri = Uri.tryParse(input.detailUrl.trim());
    if (detailUri == null || !detailUri.hasScheme || detailUri.host.isEmpty) {
      setState(() => _statusMessage = 'URL trang chi tiết không hợp lệ.');
      return;
    }

    setState(() {
      _busy = true;
      _statusMessage = 'Đang tải trang mẫu & chạy Auto-Parser...';
    });

    try {
      final httpClient = ref.read(sourceHttpClientProvider);
      final detailPort = detailUri.hasPort &&
              detailUri.port !=
                  (detailUri.scheme.toLowerCase() == 'https' ? 443 : 80)
          ? ':${detailUri.port}'
          : '';
      final baseOrigin = '${detailUri.scheme}://${detailUri.host}$detailPort';
      final detailResp = await httpClient.fetch(
        SourceEndpointConfig(baseUrl: baseOrigin),
        detailUri.toString(),
      );
      if (detailResp.isCloudflareBlocked) {
        if (mounted) {
          setState(
            () => _statusMessage =
                'Trang đang bị Cloudflare chặn (HTTP ${detailResp.statusCode}), chưa thể tự phân tích HTML tĩnh.',
          );
        }
        return;
      }

      Uri? chapterUri;
      String? chapterHtml;
      final chapUrlRaw = input.chapterUrl.trim();
      if (chapUrlRaw.isNotEmpty) {
        chapterUri = Uri.tryParse(chapUrlRaw);
        if (chapterUri != null && chapterUri.hasScheme && chapterUri.host.isNotEmpty) {
          final chapPort = chapterUri.hasPort &&
                  chapterUri.port !=
                      (chapterUri.scheme.toLowerCase() == 'https' ? 443 : 80)
              ? ':${chapterUri.port}'
              : '';
          final chapOrigin =
              '${chapterUri.scheme}://${chapterUri.host}$chapPort';
          final chapResp = await httpClient.fetch(
            SourceEndpointConfig(baseUrl: chapOrigin),
            chapterUri.toString(),
          );
          if (chapResp.isOk) {
            chapterHtml = chapResp.html;
          }
        }
      }

      AutoParserAiCaller? aiCaller;
      if (input.allowAiFallback) {
        final cfg =
            await ref.read(secureAiKeyStoreProvider).loadActiveConfig();
        if (cfg.hasApiKey ||
            !TranslationEngineFactory.requiresApiKeyFor(cfg.providerKind)) {
          if (cfg.baseUrl.startsWith('http')) {
            aiCaller = AiAutoParser.buildOpenAiCaller(
              baseUrl: cfg.baseUrl,
              model: cfg.model,
              apiKey: cfg.apiKey,
            );
          }
        }
      }

      final parsed = await AiAutoParser.analyzePages(
        detailUri: detailResp.url,
        detailHtml: detailResp.html,
        chapterUri: chapterUri,
        chapterHtml: chapterHtml,
        sourceNameOverride: input.name.trim(),
        aiCaller: aiCaller,
      );

      if (!mounted) return;
      if (!parsed.isSuccess || parsed.sourceJson == null) {
        setState(() => _statusMessage = parsed.message);
        return;
      }

      final saveConfirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Kết quả Auto-Parser'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(parsed.message),
                  if (parsed.preview != null) ...[
                    const SizedBox(height: 10),
                    Text('• Tên truyện: ${parsed.preview!.bookTitle}'),
                    if (parsed.preview!.author.isNotEmpty)
                      Text('• Tác giả: ${parsed.preview!.author}'),
                    Text('• Số chương phát hiện: ${parsed.preview!.tocCount}'),
                    if (parsed.preview!.chapterSample.isNotEmpty)
                      Text(
                        '• Mẫu chương: ${parsed.preview!.chapterSample}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Lưu vào Kho nguồn'),
            ),
          ],
        ),
      );

      if (saveConfirmed == true && mounted) {
        final manager = ref.read(sourceRepoManagerProvider);
        await manager.importFromJsonString(parsed.sourceJson!);
        ref.invalidate(allSourcesProvider);
        ref.invalidate(enabledSourcesProvider);
        setState(() {
          _statusMessage = 'Đã lưu nguồn mới từ Auto-Parser: ${parsed.message}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _statusMessage = AiErrorFormatter.formatSourceError(e),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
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
            tooltip: 'Tạo nguồn tự động từ URL (Auto-Parser)',
            icon: const Icon(Icons.auto_fix_high),
            onPressed: _busy ? null : _showAutoParserDialog,
          ),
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
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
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
                              'Hãy dán JSON, nhập URL Remote Source Index hoặc dùng Auto-Parser từ URL mẫu.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _busy ? null : _showImportDialog,
                              icon: const Icon(Icons.add),
                              label: const Text('Thêm nguồn JSON'),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _showAutoParserDialog,
                              icon: const Icon(Icons.auto_fix_high),
                              label: const Text('Tạo nguồn tự động từ URL'),
                            ),
                          ],
                        ),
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

class _SourceImportDialog extends StatefulWidget {
  const _SourceImportDialog();

  @override
  State<_SourceImportDialog> createState() => _SourceImportDialogState();
}

class _SourceImportDialogState extends State<_SourceImportDialog> {
  final _urlCtrl = TextEditingController();
  final _jsonCtrl = TextEditingController();
  var _useJsonMode = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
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
              selected: {_useJsonMode},
              onSelectionChanged: (s) =>
                  setState(() => _useJsonMode = s.first),
            ),
            const SizedBox(height: 12),
            if (_useJsonMode)
              TextField(
                controller: _jsonCtrl,
                maxLines: 6,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'JSON nguồn / Remote Source Index',
                  hintText:
                      '{"id": "src_1", "name": "...", "base_url": "https://..."}',
                  border: OutlineInputBorder(),
                ),
              )
            else
              TextField(
                controller: _urlCtrl,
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            useJsonMode: _useJsonMode,
            url: _urlCtrl.text,
            jsonText: _jsonCtrl.text,
          )),
          child: const Text('Nhập nguồn'),
        ),
      ],
    );
  }
}

class _AutoParserDialog extends StatefulWidget {
  const _AutoParserDialog();

  @override
  State<_AutoParserDialog> createState() => _AutoParserDialogState();
}

class _AutoParserDialogState extends State<_AutoParserDialog> {
  final _detailUrlCtrl = TextEditingController();
  final _chapterUrlCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  var _allowAiFallback = true;

  @override
  void dispose() {
    _detailUrlCtrl.dispose();
    _chapterUrlCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tạo nguồn tự động từ URL (Auto-Parser)'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Ưu tiên Readability Heuristic (0 token AI) + tiền kiểm SPA. '
                'Chỉ gửi khung DOM rút gọn cho AI (tối đa 2 vòng tự sửa) nếu heuristic không tách được.',
                style: TextStyle(fontSize: 12.5, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _detailUrlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'URL trang chi tiết truyện (bắt buộc)',
                  hintText: 'https://example.invalid/book/123/',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _chapterUrlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText:
                      'URL 1 chương mẫu (tùy chọn — giúp đo selector chính xác)',
                  hintText: 'https://example.invalid/book/123/ch-1.html',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Tên hiển thị nguồn (tùy chọn)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Dùng AI nếu Heuristic (0 token) thất bại'),
                value: _allowAiFallback,
                onChanged: (v) => setState(() => _allowAiFallback = v),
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
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop((
            detailUrl: _detailUrlCtrl.text,
            chapterUrl: _chapterUrlCtrl.text,
            name: _nameCtrl.text,
            allowAiFallback: _allowAiFallback,
          )),
          icon: const Icon(Icons.auto_fix_high, size: 16),
          label: const Text('Phân tích'),
        ),
      ],
    );
  }
}
