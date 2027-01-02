import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'html_rule_parser.dart';

class SourceEndpointConfig {
  const SourceEndpointConfig({
    required this.baseUrl,
    this.mirrorUrls = const [],
    this.headers = const {},
    this.charset = 'auto',
    this.sourceLang,
    this.timeoutMs = 15000,
  });

  final String baseUrl;
  final List<String> mirrorUrls;
  final Map<String, String> headers;
  final String charset;
  final String? sourceLang;
  final int timeoutMs;
}

class SourceFetchResult {
  const SourceFetchResult({
    required this.url,
    required this.statusCode,
    required this.bytes,
    required this.html,
    required this.headers,
    required this.isCloudflareBlocked,
    required this.usedMirrorIndex,
  });

  final Uri url;
  final int statusCode;
  final Uint8List bytes;
  final String html;
  final Map<String, String> headers;
  final bool isCloudflareBlocked;
  final int usedMirrorIndex;

  bool get isOk => statusCode >= 200 && statusCode < 300 && !isCloudflareBlocked;
  bool get isRateLimited => statusCode == 429;
}

class SourceFetchException implements Exception {
  const SourceFetchException(this.message, {this.lastError});

  final String message;
  final Object? lastError;

  @override
  String toString() => 'SourceFetchException: $message';
}

class SourceFetchCancelledException implements Exception {
  const SourceFetchCancelledException([
    this.message = 'Yêu cầu tải đã bị hủy.',
  ]);

  final String message;

  @override
  String toString() => 'SourceFetchCancelledException: $message';
}

typedef MonotonicElapsedFn = Duration Function();
typedef DelayFn = Future<void> Function(Duration duration);

/// HTTP client cho nguồn truyện: hỗ trợ `mirror_urls[]` fallback, `headers_json`,
/// giải mã GB18030/UTF-8, giới hạn tần suất lịch sự theo domain và phát hiện Cloudflare (403/503).
class SourceHttpClient {
  static const int maxResponseBytes = 10 * 1024 * 1024;

  SourceHttpClient({
    Dio? dio,
    this.minIntervalPerDomain = const Duration(milliseconds: 1000),
    MonotonicElapsedFn? elapsedProvider,
    DelayFn? delayFn,
  })  : _dio = dio ?? Dio(),
        _delay = delayFn ?? ((duration) => Future<void>.delayed(duration)) {
    _elapsed = elapsedProvider ?? (() => _stopwatch.elapsed);
  }

  final Dio _dio;
  final Duration minIntervalPerDomain;
  final Stopwatch _stopwatch = Stopwatch()..start();
  late final MonotonicElapsedFn _elapsed;
  final DelayFn _delay;
  final Map<String, Duration> _nextAllowedByHost = {};

  /// PERF-10: giữ tập sub-token đang hoạt động theo từng `callerToken` qua `Expando`,
  /// chỉ đăng ký ĐÚNG 1 listener `whenCancel` duy nhất cho mỗi `callerToken` và dọn ngay trong `finally`.
  static final Expando<Set<CancelToken>> _activeSubTokensByCaller =
      Expando<Set<CancelToken>>();

  static void _attachSubCancelToken(CancelToken caller, CancelToken sub) {
    if (caller.isCancelled) {
      if (!sub.isCancelled) sub.cancel('Cancelled');
      return;
    }
    var set = _activeSubTokensByCaller[caller];
    if (set == null) {
      final created = <CancelToken>{};
      _activeSubTokensByCaller[caller] = created;
      set = created;
      unawaited(
        caller.whenCancel.then((err) {
          for (final child in List<CancelToken>.of(created)) {
            if (!child.isCancelled) {
              child.cancel(err.error ?? 'Cancelled');
            }
          }
          created.clear();
        }),
      );
    }
    set.add(sub);
  }

  static void _detachSubCancelToken(CancelToken? caller, CancelToken sub) {
    if (caller == null) return;
    _activeSubTokensByCaller[caller]?.remove(sub);
  }

  /// Trả về số sub-token đang gắn với [caller] (dùng trong unit test kiểm chứng chống rò rỉ).
  static int debugActiveSubTokenCount(CancelToken caller) =>
      _activeSubTokensByCaller[caller]?.length ?? 0;

  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// Tải đường dẫn (tương đối hoặc tuyệt đối) từ nguồn, tự động chuyển sang `mirrorUrls`
  /// khi gặp lỗi kết nối/timeout hoặc HTTP 500/502/503/504 không phải Cloudflare.
  Future<SourceFetchResult> fetch(
    SourceEndpointConfig config,
    String pathOrUrl, {
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const SourceFetchCancelledException();
    }
    final bases = <String>[
      config.baseUrl,
      ...config.mirrorUrls.where((m) => m.trim().isNotEmpty),
    ];
    final baseUris = bases.map(_validateHttpUrl).toList();
    final primaryUri = baseUris.first;
    Object? lastError;

    for (var i = 0; i < bases.length; i++) {
      final targetUri = _resolveForBase(
        pathOrUrl: pathOrUrl,
        primaryBase: primaryUri,
        candidateBase: baseUris[i],
      );

      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }
      await _respectRateLimit(targetUri.host);
      if (cancelToken?.isCancelled == true) {
        throw const SourceFetchCancelledException();
      }

      final requestCancelToken = CancelToken();
      if (cancelToken != null) {
        _attachSubCancelToken(cancelToken, requestCancelToken);
      }
      try {
        final mergedHeaders = <String, dynamic>{
          'User-Agent': defaultUserAgent,
          ...config.headers,
        };
        final timeout = Duration(milliseconds: config.timeoutMs);

        final response = await _dio.getUri<ResponseBody>(
          targetUri,
          cancelToken: requestCancelToken,
          options: Options(
            responseType: ResponseType.stream,
            headers: mergedHeaders,
            sendTimeout: timeout,
            receiveTimeout: timeout,
            validateStatus: (_) => true,
          ),
        );

        if (cancelToken?.isCancelled == true) {
          requestCancelToken.cancel('Cancelled');
          throw const SourceFetchCancelledException();
        }
        final statusCode = response.statusCode ?? 0;
        final body = response.data;
        final contentLength = int.tryParse(
          response.headers.value(Headers.contentLengthHeader) ?? '',
        );
        if (contentLength != null && contentLength > maxResponseBytes) {
          requestCancelToken.cancel('Response exceeded $maxResponseBytes bytes');
          throw const SourceFetchException(
            'Phản hồi từ nguồn vượt quá giới hạn 10 MB.',
          );
        }
        final bytes = BytesBuilder(copy: false);
        if (body != null) {
          await for (final chunk in body.stream) {
            if (cancelToken?.isCancelled == true) {
              requestCancelToken.cancel('Cancelled');
              throw const SourceFetchCancelledException();
            }
            if (bytes.length + chunk.length > maxResponseBytes) {
              requestCancelToken.cancel(
                'Response exceeded $maxResponseBytes bytes',
              );
              throw const SourceFetchException(
                'Phản hồi từ nguồn vượt quá giới hạn 10 MB.',
              );
            }
            bytes.add(chunk);
          }
        }
        if (cancelToken?.isCancelled == true) {
          throw const SourceFetchCancelledException();
        }
        final rawBytes = bytes.takeBytes();
        final flatHeaders = <String, String>{};
        response.headers.forEach((name, values) {
          flatHeaders[name.toLowerCase()] = values.join(', ');
        });

        final decoded = HtmlRuleParser.decodeHtmlBytes(
          rawBytes,
          configuredCharset: config.charset,
          contentTypeHeader: flatHeaders['content-type'],
          sourceLang: config.sourceLang,
        );

        final snippet =
            decoded.length > 2048 ? decoded.substring(0, 2048) : decoded;
        final isCf = HtmlRuleParser.isCloudflareChallenge(
          statusCode: statusCode,
          headers: flatHeaders,
          bodySnippet: snippet,
        );

        // Nếu Cloudflare chặn: trả ngay để UI mở WebView cho người dùng tự xác minh (RULES.md).
        if (isCf) {
          return SourceFetchResult(
            url: targetUri,
            statusCode: statusCode,
            bytes: rawBytes,
            html: decoded,
            headers: flatHeaders,
            isCloudflareBlocked: true,
            usedMirrorIndex: i,
          );
        }

        // Cloudflare đã được xử lý ở trên, chỉ fallback lỗi máy chủ thông thường.
        if (const [500, 502, 503, 504].contains(statusCode) &&
            i < bases.length - 1) {
          lastError = 'HTTP $statusCode tại $targetUri';
          continue;
        }

        return SourceFetchResult(
          url: targetUri,
          statusCode: statusCode,
          bytes: rawBytes,
          html: decoded,
          headers: flatHeaders,
          isCloudflareBlocked: false,
          usedMirrorIndex: i,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel &&
            cancelToken?.isCancelled == true) {
          throw const SourceFetchCancelledException();
        }
        lastError = e;
        if (i == bases.length - 1) {
          throw SourceFetchException(
            'Không thể tải $pathOrUrl sau ${bases.length} địa chỉ (lỗi: ${e.type.name})',
            lastError: e,
          );
        }
      } finally {
        _detachSubCancelToken(cancelToken, requestCancelToken);
      }
    }

    throw SourceFetchException(
      'Không có địa chỉ nguồn hợp lệ cho $pathOrUrl',
      lastError: lastError,
    );
  }

  Uri _resolveForBase({
    required String pathOrUrl,
    required Uri primaryBase,
    required Uri candidateBase,
  }) {
    try {
      final parsed = Uri.tryParse(pathOrUrl);
      if (parsed == null) {
        throw const SourceFetchException('URL nguồn không hợp lệ.');
      }
      if (parsed.hasScheme) {
        _validateHttpUrl(pathOrUrl);
        if (parsed.host == primaryBase.host) {
          final mirrored = parsed.replace(
            scheme: candidateBase.scheme,
            host: candidateBase.host,
            port: candidateBase.hasPort ? candidateBase.port : null,
          );
          return _validateHttpUrl(mirrored.toString());
        }
        return parsed;
      }
      return _validateHttpUrl(candidateBase.resolveUri(parsed).toString());
    } on FormatException catch (e) {
      throw SourceFetchException('URL nguồn không hợp lệ.', lastError: e);
    }
  }

  static Uri _validateHttpUrl(String url) {
    try {
      final uri = Uri.tryParse(url);
      if (uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty) {
        return uri;
      }
    } on FormatException catch (e) {
      throw SourceFetchException('URL nguồn không hợp lệ.', lastError: e);
    }
    throw const SourceFetchException(
      'URL nguồn phải dùng http:// hoặc https:// và có host hợp lệ.',
    );
  }

  Future<void> _respectRateLimit(String host) async {
    if (minIntervalPerDomain <= Duration.zero) return;
    final key = host.toLowerCase();
    final now = _elapsed();
    final scheduled = _nextAllowedByHost[key];
    if (scheduled == null || scheduled <= now) {
      _nextAllowedByHost[key] = now + minIntervalPerDomain;
      return;
    }
    // Reserve the slot before yielding so concurrent requests queue in order.
    _nextAllowedByHost[key] = scheduled + minIntervalPerDomain;
    final wait = scheduled - now;
    await _delay(wait);
  }
}
