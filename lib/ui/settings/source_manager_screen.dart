import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/ai/translation_engine_factory.dart';
import '../../core/parser/source_http_client.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/source/ai_auto_parser.dart';
import '../../core/source/source_rule.dart';
import '../../core/source/source_service.dart';
import '../../core/storage/providers.dart';
import 'webview_capture_screen.dart';

/// Màn hình quản lý Remote Source Index & tự lấy nguồn truyện 0-API (không hardcode domain).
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

  static String _originOf(Uri uri) {
    final defaultPort = uri.scheme.toLowerCase() == 'https' ? 443 : 80;
    final port = (uri.hasPort && uri.port != defaultPort) ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port';
  }

  Future<void> _showAutoParserDialog() async {
    final input = await showDialog<
        ({
          String detailUrl,
          String chapterUrl,
          String name,
          bool allowAiFallback,
          bool startWithWebView,
        })>(
      context: context,
      builder: (_) => const _AutoParserDialog(),
    );

    if (input == null || !mounted) return;
    final detailUri = Uri.tryParse(input.detailUrl.trim());
    if (detailUri == null ||
        (detailUri.scheme != 'http' && detailUri.scheme != 'https') ||
        detailUri.host.isEmpty) {
      setState(() => _statusMessage = 'URL trang chi tiết không hợp lệ (cần http:// hoặc https://).');
      return;
    }

    setState(() {
      _busy = true;
      _statusMessage = 'Đang tải trang truyện & tự dò cấu trúc (0 phí API)...';
    });

    try {
      final httpClient = ref.read(sourceHttpClientProvider);
      var resolvedDetailUri = detailUri;
      final String detailHtml;
      var capturedCookie = '';
      var capturedUa = SourceHttpClient.defaultUserAgent;

      if (input.startWithWebView) {
        final captured = await WebViewCaptureScreen.open(
          context,
          url: detailUri.toString(),
          title: 'Lấy trang truyện qua WebView',
        );
        if (!mounted) return;
        if (captured == null) {
          setState(() => _statusMessage = 'Đã hủy lấy trang qua WebView.');
          return;
        }
        resolvedDetailUri = captured.url;
        detailHtml = captured.html;
        capturedCookie = captured.cookie;
        capturedUa = captured.userAgent;
      } else {
        final detailResp = await httpClient.fetch(
          SourceEndpointConfig(baseUrl: _originOf(detailUri)),
          detailUri.toString(),
        );
        if (detailResp.isCloudflareBlocked) {
          if (!mounted) return;
          final useWebView = await _confirmWebViewFallback(
            'Trang bị Cloudflare/chặn tải tĩnh (HTTP ${detailResp.statusCode}). '
            'Bạn có muốn mở WebView để xem/xác minh và tự lấy HTML + Cookie không?',
          );
          if (!useWebView || !mounted) {
            setState(
              () => _statusMessage =
                  'Trang bị Cloudflare chặn (HTTP ${detailResp.statusCode}).',
            );
            return;
          }
          final captured = await WebViewCaptureScreen.open(
            context,
            url: detailUri.toString(),
            title: 'Xác minh & lấy trang truyện',
          );
          if (!mounted || captured == null) return;
          resolvedDetailUri = captured.url;
          detailHtml = captured.html;
          capturedCookie = captured.cookie;
          capturedUa = captured.userAgent;
        } else {
          resolvedDetailUri = detailResp.url;
          detailHtml = detailResp.html;
        }
      }

      var effectiveDetailHtml = detailHtml;
      // Nếu HTML tĩnh là khung SPA JS rỗng -> gợi ý chuyển ngay sang WebView lấy DOM sau render.
      if (!input.startWithWebView &&
          AiAutoParser.detectSpaOrEmptyShell(effectiveDetailHtml)
              .isSpaOrEmptyShell) {
        if (!mounted) return;
        final useWebView = await _confirmWebViewFallback(
          'Trang này render bằng JavaScript (SPA) nên HTML tĩnh bị rỗng. '
          'Mở WebView để đợi trang tải xong rồi lấy HTML phân tích 0-AI?',
        );
        if (useWebView && mounted) {
          final captured = await WebViewCaptureScreen.open(
            context,
            url: resolvedDetailUri.toString(),
            title: 'Render JS & lấy trang truyện',
          );
          if (!mounted) return;
          if (captured != null) {
            resolvedDetailUri = captured.url;
            effectiveDetailHtml = captured.html;
            capturedCookie = captured.cookie;
            capturedUa = captured.userAgent;
          }
        }
      }

      // Bước 2: Lấy tối đa 3 chương mẫu đầu tiên không trùng nhau để kiểm chứng độ ổn định & lọc rác lặp!
      final targetChapterLinks = <({Uri uri, String title})>[];
      final seenChapUrls = <String>{};
      final chapUrlRaw = input.chapterUrl.trim();
      if (chapUrlRaw.isNotEmpty) {
        final parsedChap = Uri.tryParse(chapUrlRaw);
        if (parsedChap != null &&
            (parsedChap.scheme == 'http' || parsedChap.scheme == 'https') &&
            parsedChap.host.isNotEmpty) {
          final key = parsedChap.removeFragment().toString();
          if (seenChapUrls.add(key)) {
            targetChapterLinks.add((uri: parsedChap, title: 'Chương mẫu nhập tay'));
          }
        }
      }
      final autoLinks = AiAutoParser.extractSampleChapterLinks(
        detailUri: resolvedDetailUri,
        detailHtml: effectiveDetailHtml,
        maxCount: 3,
      );
      for (final link in autoLinks) {
        if (targetChapterLinks.length >= 3) break;
        final key = link.uri.removeFragment().toString();
        if (seenChapUrls.add(key)) {
          targetChapterLinks.add(link);
        }
      }

      final sampleChapters = <SampleChapterPage>[];
      if (targetChapterLinks.isNotEmpty) {
        final headers = <String, String>{
          if (capturedCookie.isNotEmpty) 'Cookie': capturedCookie,
          if (capturedUa.isNotEmpty) 'User-Agent': capturedUa,
        };
        for (var i = 0; i < targetChapterLinks.length; i++) {
          final target = targetChapterLinks[i];
          if (mounted) {
            setState(
              () => _statusMessage =
                  'Đang tải chương mẫu ${i + 1}/${targetChapterLinks.length} để kiểm chứng độ ổn định & lọc rác...',
            );
          }
          try {
            final chapResp = await httpClient.fetch(
              SourceEndpointConfig(
                baseUrl: _originOf(target.uri),
                headers: headers,
              ),
              target.uri.toString(),
            );
            if (chapResp.isOk &&
                !AiAutoParser.detectSpaOrEmptyShell(chapResp.html)
                    .isSpaOrEmptyShell) {
              sampleChapters.add(
                SampleChapterPage(
                  uri: chapResp.url,
                  html: chapResp.html,
                  title: target.title.isNotEmpty
                      ? target.title
                      : 'Chương mẫu ${i + 1}',
                ),
              );
            }
          } catch (_) {
            // Bỏ qua chương mẫu lỗi mạng cục bộ, giữ lại các chương mẫu còn lại.
          }
        }
      }

      AutoParserAiCaller? aiCaller;
      if (input.allowAiFallback) {
        final cfg =
            await ref.read(secureAiKeyStoreProvider).loadEffectiveConfig();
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
        detailUri: resolvedDetailUri,
        detailHtml: effectiveDetailHtml,
        sampleChapters: sampleChapters,
        sourceNameOverride: input.name.trim(),
        aiCaller: aiCaller,
      );

      if (!mounted) return;
      if (parsed.draftSelectors == null && !parsed.isSuccess) {
        setState(() => _statusMessage = parsed.message);
        return;
      }

      // Bước 3: Mở màn Xem thử (chuyển nhanh tối đa 3 chương mẫu) & Chỉnh sửa Selector trực quan.
      final finalResult = await showDialog<AutoParseResult>(
        context: context,
        builder: (_) => _AutoParserPreviewEditorDialog(
          initialResult: parsed,
          detailUri: resolvedDetailUri,
          detailHtml: effectiveDetailHtml,
          sampleChapters: sampleChapters,
        ),
      );

      if (finalResult != null &&
          finalResult.isSuccess &&
          finalResult.sourceJson != null &&
          mounted) {
        final manager = ref.read(sourceRepoManagerProvider);
        await manager.importFromJsonString(finalResult.sourceJson!);
        if (capturedCookie.isNotEmpty &&
            finalResult.detectedSourceId != null &&
            finalResult.detectedSourceId!.isNotEmpty) {
          await ref.read(secureSourceCookieStoreProvider).saveSessionCookie(
                finalResult.detectedSourceId!,
                cookie: capturedCookie,
                userAgent: capturedUa,
              );
        }
        ref.invalidate(allSourcesProvider);
        ref.invalidate(enabledSourcesProvider);
        setState(() {
          _statusMessage =
              'Đã lưu nguồn mới (0 phí API): ${finalResult.message}';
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

  Future<void> _showEditSourceDialog(SourcePluginRecord source) async {
    final edited = await showDialog<
        ({
          String name,
          String baseUrl,
          String lang,
          String charset,
          String ruleJson,
        })>(
      context: context,
      builder: (_) => _EditSourceDialog(
        source: source,
        sourceService: ref.read(sourceServiceProvider),
        httpClient: ref.read(sourceHttpClientProvider),
      ),
    );
    if (edited == null || !mounted) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      await ref.read(sourceRepoManagerProvider).updateSourceConfig(
            sourceId: source.id,
            name: edited.name,
            baseUrl: edited.baseUrl,
            lang: edited.lang,
            charset: edited.charset,
            ruleJson: edited.ruleJson,
          );
      ref.invalidate(allSourcesProvider);
      ref.invalidate(enabledSourcesProvider);
      if (mounted) {
        setState(() {
          _statusMessage = 'Đã cập nhật cấu hình nguồn "${edited.name}".';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _statusMessage = AiErrorFormatter.formatSourceImportError(e),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmWebViewFallback(String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cần mở WebView để lấy trang'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.public, size: 16),
            label: const Text('Mở WebView'),
          ),
        ],
      ),
    );
    return ok == true;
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
                              'Bạn chỉ cần dán 1 link truyện bất kỳ để app tự dò nguồn (0 API), '
                              'hoặc nhập file/URL JSON nguồn ngoài.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _busy ? null : _showAutoParserDialog,
                              icon: const Icon(Icons.auto_fix_high),
                              label: const Text('Tự lấy nguồn từ 1 link truyện'),
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _showImportDialog,
                              icon: const Icon(Icons.add),
                              label: const Text('Thêm nguồn JSON / Legado'),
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
                            tooltip: 'Sửa nguồn',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed:
                                _busy ? null : () => _showEditSourceDialog(src),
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
                  hintText: 'https://example.invalid/sources.json',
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
  var _allowAiFallback = false;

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
      title: const Text('Tự lấy nguồn truyện (0 phí API)'),
      content: SizedBox(
        width: 450,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Chỉ cần dán 1 link trang chi tiết truyện: app tự dò tên, tác giả, văn án, mục lục, '
                'tự tải tối đa 3 chương mẫu đầu để đo độ ổn định & gộp lọc rác lặp lại, và tự dò ô tìm kiếm (0 đồng API).',
                style: TextStyle(fontSize: 12.5, height: 1.4),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _detailUrlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Link trang chi tiết truyện (bắt buộc)',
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
                      'Link 1 chương mẫu (tùy chọn — để trống sẽ tự lấy tối đa 3 chương đầu)',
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
                title: const Text('Cho phép AI hỗ trợ nếu dò 0-API thất bại'),
                subtitle: const Text(
                  'Tắt mặc định để đảm bảo 0 tốn phí API',
                  style: TextStyle(fontSize: 11.5),
                ),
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
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).pop((
            detailUrl: _detailUrlCtrl.text,
            chapterUrl: _chapterUrlCtrl.text,
            name: _nameCtrl.text,
            allowAiFallback: _allowAiFallback,
            startWithWebView: true,
          )),
          icon: const Icon(Icons.public, size: 16),
          label: const Text('Mở WebView'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop((
            detailUrl: _detailUrlCtrl.text,
            chapterUrl: _chapterUrlCtrl.text,
            name: _nameCtrl.text,
            allowAiFallback: _allowAiFallback,
            startWithWebView: false,
          )),
          icon: const Icon(Icons.auto_fix_high, size: 16),
          label: const Text('Tự phân tích'),
        ),
      ],
    );
  }
}

/// Màn Xem thử (chuyển nhanh tối đa 3 chương mẫu) & Chỉnh sửa CSS Selector trực quan (0 mạng, 0 AI).
class _AutoParserPreviewEditorDialog extends StatefulWidget {
  const _AutoParserPreviewEditorDialog({
    required this.initialResult,
    required this.detailUri,
    required this.detailHtml,
    required this.sampleChapters,
  });

  final AutoParseResult initialResult;
  final Uri detailUri;
  final String detailHtml;
  final List<SampleChapterPage> sampleChapters;

  @override
  State<_AutoParserPreviewEditorDialog> createState() =>
      _AutoParserPreviewEditorDialogState();
}

class _AutoParserPreviewEditorDialogState
    extends State<_AutoParserPreviewEditorDialog> {
  late AutoParseResult _current;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _titleSelCtrl;
  late final TextEditingController _authorSelCtrl;
  late final TextEditingController _introSelCtrl;
  late final TextEditingController _coverSelCtrl;
  late final TextEditingController _tocSelCtrl;
  late final TextEditingController _tocNextSelCtrl;
  late final TextEditingController _contentSelCtrl;
  late final TextEditingController _chapterNextSelCtrl;
  late final TextEditingController _removeSelCtrl;
  late final TextEditingController _searchUrlCtrl;
  late final TextEditingController _searchItemCtrl;
  late final TextEditingController _searchTitleCtrl;
  late String _lang;
  late String _searchEncoding;
  var _showEditor = false;
  var _selectedSampleIdx = 0;

  @override
  void initState() {
    super.initState();
    _current = widget.initialResult;
    final d = widget.initialResult.draftSelectors;
    _lang = d?.lang ?? 'zh';
    _searchEncoding = d?.searchQueryEncoding ?? 'utf-8';
    _nameCtrl = TextEditingController(text: d?.sourceName ?? widget.detailUri.host);
    _titleSelCtrl = TextEditingController(text: d?.titleSelector ?? '');
    _authorSelCtrl = TextEditingController(text: d?.authorSelector ?? '');
    _introSelCtrl = TextEditingController(text: d?.introSelector ?? '');
    _coverSelCtrl = TextEditingController(text: d?.coverSelector ?? '');
    _tocSelCtrl = TextEditingController(text: d?.tocSelector ?? '');
    _tocNextSelCtrl = TextEditingController(text: d?.tocNextPageSelector ?? '');
    _contentSelCtrl = TextEditingController(text: d?.contentSelector ?? '#content');
    _chapterNextSelCtrl =
        TextEditingController(text: d?.chapterNextPageSelector ?? '');
    _removeSelCtrl = TextEditingController(
      text: (d?.removeSelectors ?? const []).join(', '),
    );
    _searchUrlCtrl = TextEditingController(text: d?.searchUrlTemplate ?? '');
    _searchItemCtrl = TextEditingController(text: d?.searchItemSelector ?? '');
    _searchTitleCtrl = TextEditingController(text: d?.searchTitleSelector ?? '');
    _showEditor = !_current.isSuccess;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _titleSelCtrl.dispose();
    _authorSelCtrl.dispose();
    _introSelCtrl.dispose();
    _coverSelCtrl.dispose();
    _tocSelCtrl.dispose();
    _tocNextSelCtrl.dispose();
    _contentSelCtrl.dispose();
    _chapterNextSelCtrl.dispose();
    _removeSelCtrl.dispose();
    _searchUrlCtrl.dispose();
    _searchItemCtrl.dispose();
    _searchTitleCtrl.dispose();
    super.dispose();
  }

  void _retestSelectors() {
    final removeList = _removeSelCtrl.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final draft = AutoParseDraftSelectors(
      sourceName: _nameCtrl.text.trim(),
      lang: _lang,
      titleSelector: _titleSelCtrl.text.trim(),
      authorSelector: _authorSelCtrl.text.trim(),
      introSelector: _introSelCtrl.text.trim(),
      coverSelector: _coverSelCtrl.text.trim(),
      tocSelector: _tocSelCtrl.text.trim(),
      tocNextPageSelector: _tocNextSelCtrl.text.trim(),
      contentSelector: _contentSelCtrl.text.trim(),
      chapterNextPageSelector: _chapterNextSelCtrl.text.trim(),
      removeSelectors: removeList,
      searchUrlTemplate: _searchUrlCtrl.text.trim(),
      searchQueryEncoding: _searchEncoding,
      searchItemSelector: _searchItemCtrl.text.trim(),
      searchTitleSelector: _searchTitleCtrl.text.trim(),
    );
    final updated = AiAutoParser.buildAndPreviewFromSelectors(
      detailUri: widget.detailUri,
      detailHtml: widget.detailHtml,
      sampleChapters: widget.sampleChapters,
      selectors: draft,
    );
    setState(() {
      _current = updated;
      final count = updated.preview?.chapterPreviews.length ?? 0;
      if (_selectedSampleIdx >= count) _selectedSampleIdx = 0;
    });
  }

  Widget _field(TextEditingController ctrl, String label, {String? hint}) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: ctrl,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _current.preview;
    return AlertDialog(
      title: const Text('Xem thử & Chỉnh sửa nguồn (0 AI)'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _current.message,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _current.isSuccess
                      ? Colors.green.shade300
                      : Colors.amber.shade300,
                ),
              ),
              if (preview != null) ...[
                const SizedBox(height: 10),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('• Tên truyện: ${preview.bookTitle}'),
                        if (preview.author.isNotEmpty)
                          Text('• Tác giả: ${preview.author}'),
                        Text('• Số chương phát hiện: ${preview.tocCount}'),
                        if (preview.introSnippet.isNotEmpty)
                          Text(
                            '• Văn án: ${preview.introSnippet}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (preview.searchSummary.isNotEmpty)
                          Text(
                            '• Tự dò tìm kiếm: ${preview.searchSummary}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (preview.chapterPreviews.isNotEmpty) ...[
                          const Divider(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Xem thử chương mẫu (${preview.validChapterCount}/${preview.chapterPreviews.length} ổn định):',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (var i = 0;
                                  i < preview.chapterPreviews.length;
                                  i++)
                                ChoiceChip(
                                  avatar: Icon(
                                    preview.chapterPreviews[i].isValid
                                        ? Icons.check_circle_outline
                                        : Icons.warning_amber_rounded,
                                    size: 16,
                                    color: preview.chapterPreviews[i].isValid
                                        ? Colors.green.shade300
                                        : Colors.amber.shade300,
                                  ),
                                  label: Text('Ch. ${i + 1}'),
                                  selected: _selectedSampleIdx == i,
                                  onSelected: (_) =>
                                      setState(() => _selectedSampleIdx = i),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Builder(
                            builder: (context) {
                              final safeIdx = _selectedSampleIdx.clamp(
                                0,
                                preview.chapterPreviews.length - 1,
                              );
                              final sel = preview.chapterPreviews[safeIdx];
                              return Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.22),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${sel.title} (${sel.charCount} ký tự)',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    if (!sel.isValid && sel.error != null)
                                      Text(
                                        sel.error!,
                                        style: TextStyle(
                                          color: Colors.amber.shade300,
                                          fontSize: 12,
                                        ),
                                      )
                                    else
                                      Text(
                                        sel.sampleText,
                                        maxLines: 6,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          height: 1.4,
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ] else if (preview.chapterSample.isNotEmpty)
                          Text(
                            '• Mẫu chương (đã lọc rác): ${preview.chapterSample}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => setState(() => _showEditor = !_showEditor),
                icon: Icon(
                  _showEditor ? Icons.expand_less : Icons.tune,
                  size: 18,
                ),
                label: Text(
                  _showEditor
                      ? 'Thu gọn bộ chỉnh CSS Selector'
                      : 'Chỉnh sửa CSS Selector & lọc rác',
                ),
              ),
              if (_showEditor) ...[
                _field(_nameCtrl, 'Tên nguồn'),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _lang,
                  decoration: const InputDecoration(
                    labelText: 'Ngôn ngữ nguồn',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'zh', child: Text('Tiếng Trung (zh)')),
                    DropdownMenuItem(value: 'vi', child: Text('Tiếng Việt (vi)')),
                    DropdownMenuItem(value: 'ko', child: Text('Tiếng Hàn (ko)')),
                    DropdownMenuItem(value: 'en', child: Text('Tiếng Anh (en)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _lang = v);
                  },
                ),
                _field(_titleSelCtrl, 'Selector tiêu đề (title_selector)'),
                _field(_authorSelCtrl, 'Selector tác giả (author_selector)'),
                _field(_introSelCtrl, 'Selector văn án (intro_selector)'),
                _field(_coverSelCtrl, 'Selector ảnh bìa (cover_selector)'),
                _field(_tocSelCtrl, 'Selector mục lục thẻ <a> (toc_item_selector)'),
                _field(
                  _tocNextSelCtrl,
                  'Selector trang tiếp mục lục (toc.next_page_selector)',
                  hint: '.pagination a[rel="next"], a.next-page',
                ),
                _field(_contentSelCtrl, 'Selector nội dung chương (content_selector)'),
                _field(
                  _chapterNextSelCtrl,
                  'Selector trang tiếp trong chương (chapter.next_page_selector)',
                  hint: 'a#pb_next, a.nextpage (bỏ trống nếu không chia trang)',
                ),
                _field(
                  _removeSelCtrl,
                  'Selector xóa rác (phân cách bằng dấu phẩy)',
                  hint: 'script, style, .ads, .chapter-tips',
                ),
                _field(
                  _searchUrlCtrl,
                  'URL tìm kiếm chứa {query} (tùy chọn)',
                  hint: 'https://example.invalid/search?keyword={query}',
                ),
                _field(_searchItemCtrl, 'Selector mục kết quả tìm kiếm'),
                _field(_searchTitleCtrl, 'Selector tiêu đề kết quả tìm kiếm'),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: _retestSelectors,
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('Chạy thử selector ngay'),
                  ),
                ),
              ],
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
          onPressed: _current.isSuccess
              ? () => Navigator.of(context).pop(_current)
              : null,
          child: const Text('Lưu vào Kho nguồn'),
        ),
      ],
    );
  }
}

/// Dialog chỉnh sửa nguồn truyện đã lưu + nút "Thử tìm kiếm ngay" kiểm chứng live trước khi lưu.
class _EditSourceDialog extends StatefulWidget {
  const _EditSourceDialog({
    required this.source,
    required this.sourceService,
    required this.httpClient,
  });

  final SourcePluginRecord source;
  final SourceService sourceService;
  final SourceHttpClient httpClient;

  @override
  State<_EditSourceDialog> createState() => _EditSourceDialogState();
}

class _EditSourceDialogState extends State<_EditSourceDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _titleSelCtrl;
  late final TextEditingController _authorSelCtrl;
  late final TextEditingController _introSelCtrl;
  late final TextEditingController _coverSelCtrl;
  late final TextEditingController _tocItemCtrl;
  late final TextEditingController _tocNextCtrl;
  late final TextEditingController _contentSelCtrl;
  late final TextEditingController _chapterNextCtrl;
  late final TextEditingController _removeSelCtrl;
  late final TextEditingController _searchUrlCtrl;
  late final TextEditingController _searchItemCtrl;
  late final TextEditingController _searchTitleCtrl;
  late final TextEditingController _searchAuthorCtrl;
  late final TextEditingController _testQueryCtrl;
  late final TextEditingController _exploreUrlCtrl;

  late String _lang;
  late String _charset;
  late String _searchEncoding;
  var _exploreSectionKey = 'hot';
  Map<String, dynamic> _originalRuleMap = <String, dynamic>{};

  bool _testingSearch = false;
  String? _searchError;
  List<ExploreBookItem>? _searchResults;
  bool _detectingExplore = false;
  String? _exploreStatus;
  List<ExploreBookItem>? _explorePreviewItems;
  String? _validationError;
  CancelToken? _searchCancelToken;
  CancelToken? _exploreCancelToken;

  @override
  void initState() {
    super.initState();
    final s = widget.source;
    _lang = const ['zh', 'vi', 'ko', 'en'].contains(s.lang) ? s.lang : 'zh';
    _charset = const ['auto', 'utf-8', 'gbk', 'gb18030'].contains(s.charset)
        ? s.charset
        : 'auto';

    SourceRule? rule;
    try {
      final decoded = jsonDecode(s.ruleJson);
      if (decoded is Map<String, dynamic>) {
        _originalRuleMap = Map<String, dynamic>.from(decoded);
      }
      rule = SourceRule.fromJsonString(s.ruleJson);
    } catch (_) {}

    _nameCtrl = TextEditingController(text: s.name);
    _baseUrlCtrl = TextEditingController(text: s.baseUrl);
    _titleSelCtrl = TextEditingController(text: rule?.detail.titleSelector ?? '');
    _authorSelCtrl =
        TextEditingController(text: rule?.detail.authorSelector ?? '');
    _introSelCtrl = TextEditingController(text: rule?.detail.introSelector ?? '');
    _coverSelCtrl = TextEditingController(text: rule?.detail.coverSelector ?? '');
    _tocItemCtrl = TextEditingController(text: rule?.toc.itemSelector ?? '');
    _tocNextCtrl = TextEditingController(text: rule?.toc.nextPageSelector ?? '');
    _contentSelCtrl =
        TextEditingController(text: rule?.chapter.contentSelector ?? '');
    _chapterNextCtrl =
        TextEditingController(text: rule?.chapter.nextPageSelector ?? '');
    _removeSelCtrl = TextEditingController(
      text: (rule?.chapter.removeSelectors ?? const []).join(', '),
    );
    _searchUrlCtrl =
        TextEditingController(text: rule?.search?.urlTemplate ?? '');
    _searchEncoding =
        const ['utf-8', 'gbk'].contains(rule?.search?.queryEncoding)
            ? rule!.search!.queryEncoding
            : 'utf-8';
    _searchItemCtrl =
        TextEditingController(text: rule?.search?.listRule.itemSelector ?? '');
    _searchTitleCtrl =
        TextEditingController(text: rule?.search?.listRule.titleSelector ?? '');
    _searchAuthorCtrl =
        TextEditingController(text: rule?.search?.listRule.authorSelector ?? '');
    _testQueryCtrl = TextEditingController(
      text: _lang == 'zh' ? '仙' : 'tiên',
    );
    _exploreUrlCtrl = TextEditingController(
      text: rule?.explore['hot']?.url ?? '',
    );
  }

  @override
  void dispose() {
    _searchCancelToken?.cancel('edit_source_dialog_closed');
    _exploreCancelToken?.cancel('edit_source_dialog_closed');
    _nameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _titleSelCtrl.dispose();
    _authorSelCtrl.dispose();
    _introSelCtrl.dispose();
    _coverSelCtrl.dispose();
    _tocItemCtrl.dispose();
    _tocNextCtrl.dispose();
    _contentSelCtrl.dispose();
    _chapterNextCtrl.dispose();
    _removeSelCtrl.dispose();
    _searchUrlCtrl.dispose();
    _searchItemCtrl.dispose();
    _searchTitleCtrl.dispose();
    _searchAuthorCtrl.dispose();
    _testQueryCtrl.dispose();
    _exploreUrlCtrl.dispose();
    super.dispose();
  }

  String _buildMergedRuleJson() {
    final merged = Map<String, dynamic>.from(_originalRuleMap);
    merged['schema_version'] = 1;

    final origDetail = merged['detail'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(merged['detail'] as Map<String, dynamic>)
        : <String, dynamic>{};
    origDetail['title_selector'] = _titleSelCtrl.text.trim();
    origDetail['author_selector'] = _authorSelCtrl.text.trim();
    origDetail['intro_selector'] = _introSelCtrl.text.trim();
    final cover = _coverSelCtrl.text.trim();
    if (cover.isNotEmpty) {
      origDetail['cover_selector'] = cover;
    } else {
      origDetail.remove('cover_selector');
    }
    merged['detail'] = origDetail;

    final origToc = merged['toc'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(merged['toc'] as Map<String, dynamic>)
        : <String, dynamic>{};
    origToc['item_selector'] = _tocItemCtrl.text.trim();
    origToc['max_pages'] = origToc['max_pages'] ?? 5;
    final tocNext = _tocNextCtrl.text.trim();
    if (tocNext.isNotEmpty) {
      origToc['next_page_selector'] = tocNext;
    } else {
      origToc.remove('next_page_selector');
    }
    merged['toc'] = origToc;

    final origChapter = merged['chapter'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(merged['chapter'] as Map<String, dynamic>)
        : <String, dynamic>{};
    origChapter['content_selector'] = _contentSelCtrl.text.trim();
    origChapter['max_pages'] = origChapter['max_pages'] ?? 3;
    final chapNext = _chapterNextCtrl.text.trim();
    if (chapNext.isNotEmpty) {
      origChapter['next_page_selector'] = chapNext;
    } else {
      origChapter.remove('next_page_selector');
    }
    final removes = _removeSelCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (removes.isNotEmpty) {
      origChapter['remove_selectors'] = removes;
    } else {
      origChapter.remove('remove_selectors');
    }
    merged['chapter'] = origChapter;

    final searchUrl = _searchUrlCtrl.text.trim();
    final searchItem = _searchItemCtrl.text.trim();
    final searchTitle = _searchTitleCtrl.text.trim();
    final searchAuthor = _searchAuthorCtrl.text.trim();
    if (searchUrl.isNotEmpty || searchItem.isNotEmpty || searchTitle.isNotEmpty) {
      final origSearch = merged['search'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(merged['search'] as Map<String, dynamic>)
          : <String, dynamic>{};
      origSearch['url_template'] = searchUrl;
      origSearch['method'] = origSearch['method'] ?? 'GET';
      origSearch['query_encoding'] = _searchEncoding;
      origSearch['item_selector'] = searchItem;
      origSearch['title_selector'] = searchTitle;
      if (searchAuthor.isNotEmpty) {
        origSearch['author_selector'] = searchAuthor;
      } else {
        origSearch.remove('author_selector');
      }
      merged['search'] = origSearch;
    } else {
      merged.remove('search');
    }

    return const JsonEncoder.withIndent('  ').convert(merged);
  }

  Future<void> _runLiveSearchTest() async {
    final query = _testQueryCtrl.text.trim();
    if (query.isEmpty) {
      setState(() => _searchError = 'Hãy nhập từ khóa thử tìm kiếm.');
      return;
    }
    final ruleJson = _buildMergedRuleJson();
    final check = SourceRuleValidator.validateJsonString(ruleJson);
    if (!check.isValid) {
      setState(() {
        _searchError = 'Rule chưa hợp lệ: ${check.errors.join('; ')}';
        _searchResults = null;
      });
      return;
    }
    final baseUrl = _baseUrlCtrl.text.trim();
    final parsedUri = Uri.tryParse(baseUrl);
    if (parsedUri == null ||
        parsedUri.host.isEmpty ||
        (parsedUri.scheme.toLowerCase() != 'http' &&
            parsedUri.scheme.toLowerCase() != 'https')) {
      setState(() {
        _searchError = 'Base URL phải là http:// hoặc https:// hợp lệ.';
        _searchResults = null;
      });
      return;
    }

    _searchCancelToken?.cancel('restart_search_test');
    final token = CancelToken();
    _searchCancelToken = token;

    setState(() {
      _testingSearch = true;
      _searchError = null;
      _searchResults = null;
    });

    try {
      final draftRecord = SourcePluginRecord(
        id: widget.source.id,
        repoId: widget.source.repoId,
        name: _nameCtrl.text.trim().isNotEmpty
            ? _nameCtrl.text.trim()
            : widget.source.name,
        baseUrl: baseUrl,
        mirrorUrls: widget.source.mirrorUrls,
        lang: _lang,
        type: widget.source.type,
        charset: _charset,
        headers: widget.source.headers,
        requiresWebviewCookie: widget.source.requiresWebviewCookie,
        timeoutMs: widget.source.timeoutMs,
        ruleJson: ruleJson,
        version: widget.source.version,
        enabled: widget.source.enabled,
        healthStatus: widget.source.healthStatus,
      );
      final items = await widget.sourceService.search(
        draftRecord,
        query,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _searchResults = items;
        if (items.isEmpty) {
          _searchError =
              'Tải thành công nhưng khớp 0 truyện. Hãy kiểm tra lại item_selector / title_selector / query_encoding.';
        }
      });
    } on SourceFetchCancelledException {
      // Bỏ qua nếu người dùng đóng dialog hoặc bấm thử lại.
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _searchError = AiErrorFormatter.formatSourceError(e);
      });
    } finally {
      if (mounted && identical(_searchCancelToken, token)) {
        setState(() => _testingSearch = false);
      }
    }
  }

  Future<void> _detectExploreSection() async {
    final rawUrl = _exploreUrlCtrl.text.trim();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      setState(() {
        _exploreStatus = 'URL danh mục phải là http:// hoặc https:// hợp lệ.';
        _explorePreviewItems = null;
      });
      return;
    }

    _exploreCancelToken?.cancel('restart_explore_detect');
    final token = CancelToken();
    _exploreCancelToken = token;
    setState(() {
      _detectingExplore = true;
      _exploreStatus = null;
      _explorePreviewItems = null;
    });

    try {
      final resp = await widget.httpClient.fetch(
        SourceEndpointConfig(
          baseUrl: _baseUrlCtrl.text.trim().startsWith('http')
              ? _baseUrlCtrl.text.trim()
              : '${uri.scheme}://${uri.host}',
          headers: widget.source.headers,
          charset: _charset,
          sourceLang: _lang,
          timeoutMs: widget.source.timeoutMs,
        ),
        uri.toString(),
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      if (!resp.isOk) {
        setState(() {
          _exploreStatus = 'Không tải được trang danh mục (HTTP ${resp.statusCode}).';
        });
        return;
      }
      final detected = AiAutoParser.detectExploreSectionFromHtml(
        listUri: resp.url,
        listHtml: resp.html,
        sourceId: widget.source.id,
      );
      if (detected == null) {
        setState(() {
          _exploreStatus =
              'Chưa nhận diện được danh sách truyện trên trang này (hoặc trang render JS).';
        });
        return;
      }

      final exploreMap = _originalRuleMap['explore'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(
              _originalRuleMap['explore'] as Map<String, dynamic>,
            )
          : <String, dynamic>{};
      exploreMap[_exploreSectionKey] = detected.rule.toJson();
      _originalRuleMap['explore'] = exploreMap;

      setState(() {
        _explorePreviewItems = detected.sampleItems;
        _exploreStatus =
            'Đã tự dò mục "$_exploreSectionKey" (${detected.sampleItems.length} truyện, item="${detected.rule.itemSelector}"). Bấm "Lưu thay đổi" để áp dụng.';
      });
    } on SourceFetchCancelledException {
      // Bỏ qua khi đóng dialog.
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() => _exploreStatus = AiErrorFormatter.formatSourceError(e));
    } finally {
      if (mounted && identical(_exploreCancelToken, token)) {
        setState(() => _detectingExplore = false);
      }
    }
  }

  void _submitSave() {
    final name = _nameCtrl.text.trim();
    final baseUrl = _baseUrlCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _validationError = 'Tên nguồn không được để trống.');
      return;
    }
    final parsedUri = Uri.tryParse(baseUrl);
    if (parsedUri == null ||
        parsedUri.host.isEmpty ||
        (parsedUri.scheme.toLowerCase() != 'http' &&
            parsedUri.scheme.toLowerCase() != 'https')) {
      setState(() =>
          _validationError = 'Base URL phải bắt đầu bằng http:// hoặc https://.');
      return;
    }
    final ruleJson = _buildMergedRuleJson();
    final check = SourceRuleValidator.validateJsonString(ruleJson);
    if (!check.isValid) {
      setState(() =>
          _validationError = 'Rule chưa hợp lệ: ${check.errors.join('; ')}');
      return;
    }
    Navigator.of(context).pop((
      name: name,
      baseUrl: baseUrl,
      lang: _lang,
      charset: _charset,
      ruleJson: ruleJson,
    ));
  }

  Widget _field(TextEditingController ctrl, String label, {String? hint}) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: ctrl,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxDialogHeight =
        (MediaQuery.sizeOf(context).height * 0.62).clamp(240.0, 560.0);
    return AlertDialog(
      title: Text('Chỉnh sửa nguồn: ${widget.source.name}'),
      content: SizedBox(
        width: 500,
        height: maxDialogHeight,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_validationError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _validationError!,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.redAccent.shade100,
                    ),
                  ),
                ),
              _field(_nameCtrl, 'Tên hiển thị nguồn'),
              _field(_baseUrlCtrl, 'Base URL (http:// hoặc https://)'),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _lang,
                      decoration: const InputDecoration(
                        labelText: 'Ngôn ngữ',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'zh', child: Text('Trung (zh)')),
                        DropdownMenuItem(value: 'vi', child: Text('Việt (vi)')),
                        DropdownMenuItem(value: 'ko', child: Text('Hàn (ko)')),
                        DropdownMenuItem(value: 'en', child: Text('Anh (en)')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _lang = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _charset,
                      decoration: const InputDecoration(
                        labelText: 'Bảng mã',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'auto', child: Text('auto')),
                        DropdownMenuItem(value: 'utf-8', child: Text('utf-8')),
                        DropdownMenuItem(value: 'gbk', child: Text('gbk')),
                        DropdownMenuItem(
                            value: 'gb18030', child: Text('gb18030')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _charset = v);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Chi tiết, Mục lục & Chương',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              _field(_titleSelCtrl, 'detail.title_selector'),
              _field(_authorSelCtrl, 'detail.author_selector'),
              _field(_introSelCtrl, 'detail.intro_selector'),
              _field(_coverSelCtrl, 'detail.cover_selector'),
              _field(_tocItemCtrl, 'toc.item_selector (thẻ <a>)'),
              _field(_tocNextCtrl, 'toc.next_page_selector (tùy chọn)'),
              _field(_contentSelCtrl, 'chapter.content_selector'),
              _field(
                _chapterNextCtrl,
                'chapter.next_page_selector (tùy chọn)',
              ),
              _field(
                _removeSelCtrl,
                'chapter.remove_selectors (phân cách bằng dấu phẩy)',
              ),
              const SizedBox(height: 12),
              const Text(
                'Tìm kiếm & Thử tìm kiếm trực tiếp',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              _field(
                _searchUrlCtrl,
                'search.url_template (chứa {query})',
                hint: 'https://example.invalid/search?keyword={query}',
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _searchEncoding,
                decoration: const InputDecoration(
                  labelText: 'Mã hóa từ khóa tìm kiếm (query_encoding)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'utf-8', child: Text('utf-8')),
                  DropdownMenuItem(
                      value: 'gbk', child: Text('gbk (web Trung cổ)')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _searchEncoding = v);
                },
              ),
              _field(_searchItemCtrl, 'search.item_selector'),
              _field(_searchTitleCtrl, 'search.title_selector'),
              _field(_searchAuthorCtrl, 'search.author_selector (tùy chọn)'),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _testQueryCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Từ khóa thử tìm kiếm',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _testingSearch ? null : _runLiveSearchTest,
                    icon: _testingSearch
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search, size: 18),
                    label: const Text('Thử tìm kiếm ngay'),
                  ),
                ],
              ),
              if (_searchError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _searchError!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.amber.shade300,
                    ),
                  ),
                ),
              if (_searchResults != null && _searchResults!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Khớp ${_searchResults!.length} truyện (hiển thị tối đa 5):',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.green.shade300,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final item in _searchResults!.take(5))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              item.author.isNotEmpty
                                  ? '• ${item.title} — ${item.author}'
                                  : '• ${item.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              const Text(
                'Tự dò trang Khám Phá / Xếp Hạng (0 API)',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                initialValue: _exploreSectionKey,
                decoration: const InputDecoration(
                  labelText: 'Gắn vào mục Khám Phá / Xếp Hạng',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'hot', child: Text('Đề cử / Hot (hot)')),
                  DropdownMenuItem(value: 'new', child: Text('Mới cập nhật (new)')),
                  DropdownMenuItem(
                      value: 'completed', child: Text('Đã hoàn thành (completed)')),
                  DropdownMenuItem(
                      value: 'rank_hot', child: Text('BXH Hot (rank_hot)')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _exploreSectionKey = v);
                },
              ),
              _field(
                _exploreUrlCtrl,
                'Link trang danh mục / bảng xếp hạng',
                hint: 'https://example.invalid/danh-sach/truyen-hot/',
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: _detectingExplore ? null : _detectExploreSection,
                  icon: _detectingExplore
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.explore_outlined, size: 18),
                  label: const Text('Tự dò danh mục'),
                ),
              ),
              if (_exploreStatus != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _exploreStatus!,
                    style: TextStyle(
                      fontSize: 12,
                      color: (_explorePreviewItems != null &&
                              _explorePreviewItems!.isNotEmpty)
                          ? Colors.green.shade300
                          : Colors.amber.shade300,
                    ),
                  ),
                ),
              if (_explorePreviewItems != null &&
                  _explorePreviewItems!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final item in _explorePreviewItems!.take(5))
                        Text(
                          item.author.isNotEmpty
                              ? '• ${item.title} — ${item.author}'
                              : '• ${item.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                    ],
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
          onPressed: _submitSave,
          child: const Text('Lưu thay đổi'),
        ),
      ],
    );
  }
}
