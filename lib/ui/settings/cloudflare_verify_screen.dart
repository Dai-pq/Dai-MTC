import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/parser/source_http_client.dart';
import '../../core/storage/providers.dart';

/// Tiện ích chuẩn hóa chuỗi trả về từ `WebViewController.runJavaScriptReturningResult`.
class CloudflareCookieHelper {
  static String normalizeJsString(Object? raw) {
    if (raw == null) return '';
    final text = raw.toString().trim();
    if (text.isEmpty || text == 'null' || text == 'undefined') return '';
    if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is String) return decoded.trim();
      } catch (_) {
        return text.substring(1, text.length - 1).trim();
      }
    }
    return text;
  }
}

/// Màn hình xác minh Cloudflare THỦ CÔNG (GĐ 10.4 / RULES.md):
/// - Tuyệt đối không tự động vượt CAPTCHA/Cloudflare.
/// - Android: hiển thị WebView thật để người dùng tự hoàn tất xác minh rồi bấm lưu Cookie phiên.
/// - Windows/Desktop: hiển thị URL để người dùng tự mở trình duyệt và dán Cookie nếu muốn.
class CloudflareVerifyScreen extends ConsumerStatefulWidget {
  const CloudflareVerifyScreen({
    required this.sourceId,
    required this.url,
    this.forceDesktopFallback = false,
    super.key,
  });

  final String sourceId;
  final String url;
  final bool forceDesktopFallback;

  static Future<bool> open(
    BuildContext context, {
    required String sourceId,
    required String url,
  }) async {
    final uri = Uri(
      path: '/cloudflare-verify',
      queryParameters: {'sourceId': sourceId, 'url': url},
    );
    final result = await context.push<bool>(uri.toString());
    return result == true;
  }

  @override
  ConsumerState<CloudflareVerifyScreen> createState() =>
      _CloudflareVerifyScreenState();
}

class _CloudflareVerifyScreenState
    extends ConsumerState<CloudflareVerifyScreen> {
  WebViewController? _webController;
  final _cookieCtrl = TextEditingController();
  final _userAgentCtrl = TextEditingController(
    text: SourceHttpClient.defaultUserAgent,
  );
  bool _pageLoading = true;
  bool _saving = false;
  String? _error;

  bool get _useWebView =>
      !widget.forceDesktopFallback &&
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    if (_useWebView) {
      final uri = Uri.tryParse(widget.url);
      if (uri != null && uri.hasScheme) {
        final controller = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setUserAgent(SourceHttpClient.defaultUserAgent)
          ..setNavigationDelegate(
            NavigationDelegate(
              onPageStarted: (_) {
                if (mounted) setState(() => _pageLoading = true);
              },
              onPageFinished: (_) {
                if (mounted) setState(() => _pageLoading = false);
              },
              onWebResourceError: (err) {
                if (mounted) {
                  setState(() {
                    _pageLoading = false;
                    _error = err.description;
                  });
                }
              },
            ),
          )
          ..loadRequest(uri);
        _webController = controller;
      } else {
        _pageLoading = false;
        _error = 'URL không hợp lệ: ${widget.url}';
      }
    } else {
      _pageLoading = false;
    }
  }

  @override
  void dispose() {
    _cookieCtrl.dispose();
    _userAgentCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveFromWebView() async {
    final controller = _webController;
    if (controller == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final rawCookie =
          await controller.runJavaScriptReturningResult('document.cookie');
      final rawUa =
          await controller.runJavaScriptReturningResult('navigator.userAgent');
      final cookie = CloudflareCookieHelper.normalizeJsString(rawCookie);
      final ua = CloudflareCookieHelper.normalizeJsString(rawUa);

      if (cookie.isEmpty) {
        if (mounted) {
          setState(() {
            _error = 'Chưa thấy cookie phiên từ trang web. '
                'Hãy hoàn tất xác minh Cloudflare và chờ trang tải xong trước khi bấm lưu.';
          });
        }
        return;
      }

      await _persistHeaders(cookie: cookie, userAgent: ua);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Không đọc được cookie phiên: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveManualDesktop() async {
    if (_saving) return;
    final cookie = _cookieCtrl.text.trim();
    if (cookie.isEmpty) {
      setState(() => _error = 'Vui lòng dán chuỗi Cookie sau khi xác minh.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _persistHeaders(
        cookie: cookie,
        userAgent: _userAgentCtrl.text.trim(),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Lỗi lưu cookie phiên: $e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _persistHeaders({
    required String cookie,
    required String userAgent,
  }) async {
    await ref.read(secureSourceCookieStoreProvider).saveSessionCookie(
          widget.sourceId,
          cookie: cookie,
          userAgent: userAgent,
        );
    await ref
        .read(sourceRepoManagerProvider)
        .markRequiresWebviewCookieStrippingPlainCookies(widget.sourceId);
    ref.invalidate(allSourcesProvider);
    ref.invalidate(enabledSourcesProvider);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Đã lưu phiên xác minh an toàn cho nguồn. Đang thử tải lại...'),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Xác minh Cloudflare thủ công'),
        actions: [
          if (_useWebView && _webController != null)
            IconButton(
              tooltip: 'Tải lại trang',
              icon: const Icon(Icons.refresh),
              onPressed: () {
                final c = _webController;
                if (c != null) unawaited(c.reload());
              },
            ),
        ],
      ),
      body: Column(
        children: [
          Material(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.verified_user_outlined, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _useWebView
                          ? 'Hoàn tất bước kiểm tra trên trang web bên dưới, sau đó bấm "Đã xong & Lưu phiên".'
                          : 'Nền tảng Desktop chưa nhúng WebView. Mở URL bằng trình duyệt để xác minh thủ công rồi dán Cookie tại đây.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_pageLoading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _error = null),
                  child: const Text('Đóng'),
                ),
              ],
            ),
          Expanded(
            child: _useWebView && _webController != null
                ? WebViewWidget(controller: _webController!)
                : _buildDesktopFallback(),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _saving
                      ? null
                      : (_useWebView ? _saveFromWebView : _saveManualDesktop),
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_outline),
                  label: const Text('Đã xong & Lưu phiên'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopFallback() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'URL bị chặn bởi Cloudflare:',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                widget.url,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            IconButton(
              tooltip: 'Sao chép URL',
              icon: const Icon(Icons.copy),
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: widget.url)));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Đã sao chép URL.')),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _cookieCtrl,
          maxLines: 3,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Cookie phiên (ví dụ cf_clearance=...)',
            hintText: 'Dán giá trị header Cookie từ trình duyệt...',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _userAgentCtrl,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'User-Agent tương ứng',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}
