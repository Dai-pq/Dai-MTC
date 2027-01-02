import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/parser/source_http_client.dart';
import 'cloudflare_verify_screen.dart';

class WebViewCaptureResult {
  const WebViewCaptureResult({
    required this.url,
    required this.html,
    required this.cookie,
    required this.userAgent,
  });

  final Uri url;
  final String html;
  final String cookie;
  final String userAgent;
}

/// Màn hình WebView hỗ trợ lấy HTML đã render JavaScript + Cookie (sau khi người dùng tự xem/xác minh Cloudflare)
/// để Auto-Parser (0 AI) có thể phân tích cả những trang SPA hoặc trang bị chặn HTTP tĩnh.
/// Tuyệt đối không tự vượt CAPTCHA hay tự click challenge (RULES.md).
class WebViewCaptureScreen extends StatefulWidget {
  const WebViewCaptureScreen({
    required this.initialUrl,
    this.title = 'Lấy trang qua WebView',
    super.key,
  });

  final String initialUrl;
  final String title;

  static Future<WebViewCaptureResult?> open(
    BuildContext context, {
    required String url,
    String title = 'Lấy trang qua WebView',
  }) {
    return Navigator.of(context).push<WebViewCaptureResult>(
      MaterialPageRoute(
        builder: (_) => WebViewCaptureScreen(
          initialUrl: url,
          title: title,
        ),
      ),
    );
  }

  @override
  State<WebViewCaptureScreen> createState() => _WebViewCaptureScreenState();
}

class _WebViewCaptureScreenState extends State<WebViewCaptureScreen> {
  WebViewController? _mobileController;
  win_wv.WebviewController? _windowsController;
  StreamSubscription<win_wv.LoadingState>? _windowsLoadingSub;
  bool _windowsReady = false;
  bool _loading = true;
  bool _capturing = false;
  String? _error;

  bool get _useMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _useWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    final uri = Uri.tryParse(widget.initialUrl.trim());
    if (!CloudflareVerifyScreen.isAllowedWebUrl(uri)) {
      _loading = false;
      _error = 'URL không hợp lệ (chỉ hỗ trợ http:// hoặc https://).';
      return;
    }

    if (_useMobile) {
      final ctrl = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setUserAgent(SourceHttpClient.defaultUserAgent)
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (_) {
              if (mounted) setState(() => _loading = true);
            },
            onPageFinished: (_) {
              if (mounted) setState(() => _loading = false);
            },
            onWebResourceError: (err) {
              if (mounted) {
                setState(() {
                  _loading = false;
                  _error = err.description;
                });
              }
            },
          ),
        )
        ..loadRequest(uri!);
      _mobileController = ctrl;
    } else if (_useWindows) {
      unawaited(_initWindowsWebView(uri!));
    } else {
      _loading = false;
      _error = 'Nền tảng hiện tại chưa hỗ trợ WebView nhúng.';
    }
  }

  Future<void> _initWindowsWebView(Uri uri) async {
    final ctrl = win_wv.WebviewController();
    try {
      await ctrl.initialize();
      await ctrl.setUserAgent(SourceHttpClient.defaultUserAgent);
      _windowsLoadingSub = ctrl.loadingState.listen((state) {
        if (!mounted) return;
        setState(() {
          _loading = state == win_wv.LoadingState.loading;
        });
      });
      await ctrl.loadUrl(uri.toString());
      if (!mounted) {
        await _windowsLoadingSub?.cancel();
        await ctrl.dispose();
        return;
      }
      setState(() {
        _windowsController = ctrl;
        _windowsReady = true;
      });
    } catch (e) {
      await _windowsLoadingSub?.cancel();
      try {
        await ctrl.dispose();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Không khởi tạo được WebView2 trên Windows: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    unawaited(_windowsLoadingSub?.cancel());
    final winCtrl = _windowsController;
    _windowsController = null;
    if (winCtrl != null) {
      unawaited(winCtrl.dispose());
    }
    super.dispose();
  }

  Future<void> _captureNow() async {
    if (_capturing) return;
    setState(() {
      _capturing = true;
      _error = null;
    });
    try {
      String html = '';
      String cookie = '';
      String href = widget.initialUrl;
      String ua = SourceHttpClient.defaultUserAgent;

      if (_mobileController != null) {
        final rawHtml = await _mobileController!.runJavaScriptReturningResult(
          'document.documentElement ? document.documentElement.outerHTML : ""',
        );
        final rawCookie = await _mobileController!
            .runJavaScriptReturningResult('document.cookie');
        final rawHref = await _mobileController!
            .runJavaScriptReturningResult('window.location.href');
        final rawUa = await _mobileController!
            .runJavaScriptReturningResult('navigator.userAgent');
        html = CloudflareCookieHelper.normalizeJsString(rawHtml);
        cookie = CloudflareCookieHelper.normalizeJsString(rawCookie);
        final parsedHref = CloudflareCookieHelper.normalizeJsString(rawHref);
        if (parsedHref.isNotEmpty) href = parsedHref;
        final parsedUa = CloudflareCookieHelper.normalizeJsString(rawUa);
        if (parsedUa.isNotEmpty) ua = parsedUa;
      } else if (_windowsController != null && _windowsReady) {
        final rawHtml = await _windowsController!.executeScript(
          'document.documentElement ? document.documentElement.outerHTML : ""',
        );
        final rawCookie =
            await _windowsController!.executeScript('document.cookie');
        final rawHref =
            await _windowsController!.executeScript('window.location.href');
        final rawUa =
            await _windowsController!.executeScript('navigator.userAgent');
        html = CloudflareCookieHelper.normalizeJsString(rawHtml);
        cookie = CloudflareCookieHelper.normalizeJsString(rawCookie);
        final parsedHref = CloudflareCookieHelper.normalizeJsString(rawHref);
        if (parsedHref.isNotEmpty) href = parsedHref;
        final parsedUa = CloudflareCookieHelper.normalizeJsString(rawUa);
        if (parsedUa.isNotEmpty) ua = parsedUa;
      }

      if (html.trim().length < 60) {
        if (mounted) {
          setState(
            () => _error =
                'Trang chưa tải đủ nội dung HTML (${html.trim().length} ký tự). '
                'Hãy đợi trang hiển thị xong hoặc hoàn tất xác minh rồi thử lại.',
          );
        }
        return;
      }

      final resolvedUri =
          Uri.tryParse(href) ?? Uri.parse(widget.initialUrl.trim());
      if (!CloudflareVerifyScreen.isAllowedWebUrl(resolvedUri)) {
        if (mounted) {
          setState(() => _error = 'URL hiện tại không hợp lệ: $href');
        }
        return;
      }

      if (!mounted) return;
      Navigator.of(context).pop(
        WebViewCaptureResult(
          url: resolvedUri,
          html: html,
          cookie: cookie,
          userAgent: ua,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Không lấy được HTML từ WebView: $e');
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (_mobileController != null)
            IconButton(
              tooltip: 'Tải lại',
              icon: const Icon(Icons.refresh),
              onPressed: () => _mobileController!.reload(),
            )
          else if (_windowsController != null && _windowsReady)
            IconButton(
              tooltip: 'Tải lại',
              icon: const Icon(Icons.refresh),
              onPressed: () => _windowsController!.reload(),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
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
            child: _mobileController != null
                ? WebViewWidget(controller: _mobileController!)
                : (_windowsController != null && _windowsReady)
                    ? win_wv.Webview(_windowsController!)
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _error ?? 'Đang khởi tạo WebView...',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: (_capturing ||
                    (_mobileController == null && !_windowsReady))
                ? null
                : _captureNow,
            icon: _capturing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_done),
            label: Text(
              _capturing
                  ? 'Đang trích xuất HTML...'
                  : 'Lấy HTML & Cookie trang này (0 AI)',
            ),
          ),
        ),
      ),
    );
  }
}
