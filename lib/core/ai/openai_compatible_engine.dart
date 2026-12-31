import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;

import '../translator/translation_prompt_codec.dart';
import 'secret_redactor.dart';
import 'translation_engine.dart';

class AiEngineException implements Exception {
  const AiEngineException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'AiEngineException($statusCode): $message';
}

/// Bộ dựng bản xem trước SSE theo từng chunk mới (`O(chunk.length)`) thay vì chạy lại
/// regex trên toàn bộ văn bản tích lũy mỗi token (`O(N^2)`) (PERF-02).
class LiveStreamPreviewBuilder {
  static const String _metaMarker = '<<<META';
  static final RegExp _titlePrefixRegex =
      RegExp(r'^TITLE\s*:', caseSensitive: false);
  static final RegExp _paraIndexPrefixRegex = RegExp(r'^\[\d+\]\s*');

  final StringBuffer _committed = StringBuffer();
  String _pendingLine = '';
  bool _metaReached = false;
  int _processedChars = 0;

  int get processedChars => _processedChars;

  /// Nạp thêm một mẩu text mới từ SSE delta. Trả về `true` nếu có dữ liệu trước `<<<META`.
  bool append(String piece) {
    if (_metaReached || piece.isEmpty) return false;
    _processedChars += piece.length;
    var chunk = _pendingLine.isEmpty ? piece : '$_pendingLine$piece';
    final metaIdx = chunk.indexOf(_metaMarker);
    if (metaIdx >= 0) {
      _metaReached = true;
      chunk = chunk.substring(0, metaIdx);
    }

    var start = 0;
    while (true) {
      final nl = chunk.indexOf('\n', start);
      if (nl < 0) break;
      _commitLine(chunk.substring(start, nl));
      start = nl + 1;
    }

    final tail = chunk.substring(start);
    if (_metaReached) {
      _commitLine(tail);
      _pendingLine = '';
    } else {
      _pendingLine = tail;
    }
    return true;
  }

  void _commitLine(String rawLine) {
    final cleaned = _cleanLine(rawLine);
    if (cleaned.isEmpty) return;
    if (_committed.isNotEmpty) {
      _committed.write('\n\n');
    }
    _committed.write(cleaned);
  }

  static String _cleanLine(String rawLine) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('```')) return '';
    if (_titlePrefixRegex.hasMatch(line)) return '';
    return line.replaceFirst(_paraIndexPrefixRegex, '');
  }

  static String _stripPartialMetaSuffix(String line) {
    final maxCheck = line.length < _metaMarker.length - 1
        ? line.length
        : _metaMarker.length - 1;
    for (var len = maxCheck; len >= 1; len--) {
      if (line.endsWith(_metaMarker.substring(0, len))) {
        return line.substring(0, line.length - len);
      }
    }
    return line;
  }

  static bool _isPartialControlPrefix(String trimmed) {
    if (trimmed.isEmpty) return true;
    // Giữ lại dấu mở đầu của TITLE:, ``` hoặc [12] cho đến khi đủ ký tự xác định.
    final upper = trimmed.toUpperCase();
    if (upper.length <= 6 && 'TITLE:'.startsWith(upper)) return true;
    if (trimmed == '`' || trimmed == '``') return true;
    if (RegExp(r'^\[\d*\]?$').hasMatch(trimmed)) return true;
    return false;
  }

  String buildPreview() {
    if (_metaReached || _pendingLine.isEmpty) {
      return _committed.toString();
    }
    final safeTail = _stripPartialMetaSuffix(_pendingLine);
    final trimmed = safeTail.trim();
    if (_isPartialControlPrefix(trimmed)) {
      return _committed.toString();
    }
    final cleanedTail = _cleanLine(safeTail);
    if (cleanedTail.isEmpty) {
      return _committed.toString();
    }
    if (_committed.isEmpty) return cleanedTail;
    return '${_committed.toString()}\n\n$cleanedTail';
  }
}

/// Adapter dùng chung chuẩn OpenAI `/chat/completions` cho:
/// - Google Gemini (mặc định #1)
/// - DeepSeek (#2)
/// - OpenRouter / OpenAI-compatible / Ollama cục bộ
class OpenAiCompatibleEngine implements TranslationEngine {
  OpenAiCompatibleEngine({
    required this.preset,
    required this.apiKey,
    String? baseUrlOverride,
    String? modelOverride,
    Dio? dio,
    this.allowAndroidEmulatorHost = kDebugMode,
  })  : baseUrl = (baseUrlOverride?.trim().isNotEmpty == true)
            ? baseUrlOverride!.trim()
            : preset.defaultBaseUrl,
        model = (modelOverride?.trim().isNotEmpty == true)
            ? modelOverride!.trim()
            : preset.defaultModel,
        _dio = dio ?? Dio();

  final AiProviderPreset preset;
  final String apiKey;
  final String baseUrl;
  final String model;
  final Dio _dio;
  final bool allowAndroidEmulatorHost;

  /// Truy cập [Dio] đang dùng (hữu ích cho kiểm thử tái sử dụng connection pool).
  Dio get dioClient => _dio;

  @override
  String get engineId => '${preset.kind.name}:$model';

  @override
  bool get requiresApiKey => preset.kind != AiProviderKind.ollama;

  String get _endpoint {
    final normalized = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return '$normalized/chat/completions';
  }

  Map<String, String> _buildHeaders() {
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    final sanitizedKey = apiKey.replaceAll(RegExp(r'\s+'), '');
    if (sanitizedKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer $sanitizedKey';
    }
    return headers;
  }

  /// Trích xuất thông điệp lỗi từ cả chuẩn OpenAI (`{"error": {"message": ...}}`)
  /// lẫn chuẩn Google Gemini OpenAI-compatible (`[{"error": {"message": ...}}]`),
  /// đồng thời đảm bảo không bao giờ lộ API key trong chuỗi trả về.
  String _extractErrorMessage(dynamic rawBody, int statusCode) {
    Map<String, dynamic>? errorMap;
    if (rawBody is Map) {
      final err = rawBody['error'];
      if (err is Map) {
        errorMap = err.map((k, v) => MapEntry(k.toString(), v));
      } else if (rawBody['message'] != null) {
        errorMap = rawBody.map((k, v) => MapEntry(k.toString(), v));
      }
    } else if (rawBody is List && rawBody.isNotEmpty) {
      final first = rawBody.first;
      if (first is Map) {
        final err = first['error'];
        if (err is Map) {
          errorMap = err.map((k, v) => MapEntry(k.toString(), v));
        } else if (first['message'] != null) {
          errorMap = first.map((k, v) => MapEntry(k.toString(), v));
        }
      }
    }
    final rawMsg = errorMap?['message']?.toString().trim();
    if (rawMsg != null && rawMsg.isNotEmpty) {
      return SecretRedactor.redact(rawMsg, activeKey: apiKey);
    }
    return 'HTTP $statusCode';
  }

  AiEngineException _networkException(DioException error) {
    return AiEngineException(
      SecretRedactor.redact(
        'Lỗi mạng khi gọi AI (${error.type.name}): ${error.message ?? ''}',
        activeKey: apiKey,
      ),
      statusCode: error.response?.statusCode,
    );
  }

  /// Chặn gửi API Key (`Authorization: Bearer`) qua HTTP không mã hóa ra ngoài loopback (GĐ 11.3).
  void _validateTransportSecurity(String endpointUrl) {
    final uri = Uri.tryParse(endpointUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const AiEngineException(
        'Base URL AI không hợp lệ. Vui lòng nhập địa chỉ HTTPS hợp lệ.',
      );
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return;
    if (scheme == 'http' &&
        SecretRedactor.isAllowedLoopbackHost(
          uri.host,
          allowAndroidEmulatorHost: allowAndroidEmulatorHost,
        )) {
      return;
    }
    if (scheme == 'http') {
      throw AiEngineException(
        'Từ chối gửi dữ liệu/API Key qua kết nối HTTP không mã hóa (${uri.host}). '
        'Hãy dùng HTTPS (HTTP chỉ được phép cho máy chủ cục bộ localhost/127.0.0.1).',
      );
    }
    throw AiEngineException(
      'Giao thức Base URL AI không được hỗ trợ ($scheme). Chỉ chấp nhận HTTPS.',
    );
  }

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    final sanitizedKey = apiKey.replaceAll(RegExp(r'\s+'), '');
    if (requiresApiKey && sanitizedKey.isEmpty) {
      throw const AiEngineException('Thiếu API Key cho nhà cung cấp AI.');
    }
    _validateTransportSecurity(_endpoint);

    final systemPrompt = TranslationPromptCodec.buildSystemPrompt(
      sourceLang: request.sourceLang,
      genreHint: request.genreHint,
      styleLevel: request.styleLevel,
    );
    final userPrompt = TranslationPromptCodec.buildUserPrompt(request);

    try {
      final response = await _dio.post<dynamic>(
        _endpoint,
        options: Options(
          headers: _buildHeaders(),
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 90),
          validateStatus: (_) => true,
        ),
        data: {
          'model': model,
          'temperature': 0.3,
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ],
        },
      );

      final code = response.statusCode ?? 0;
      final rawData = response.data;
      if (code < 200 || code >= 300 || rawData is! Map<String, dynamic>) {
        final errMsg = _extractErrorMessage(rawData, code);
        throw AiEngineException(
          'Lỗi gọi AI ($model): $errMsg',
          statusCode: code == 0 ? null : code,
        );
      }

      final data = rawData;

      final choices = data['choices'] as List<dynamic>?;
      final firstChoice = (choices != null && choices.isNotEmpty)
          ? choices.first as Map<String, dynamic>
          : null;
      final firstMsg = firstChoice?['message'] as Map<String, dynamic>?;
      final finishReason = firstChoice?['finish_reason']?.toString();
      final rawContent = (firstMsg?['content'] as String?) ?? '';

      final parsed = TranslationPromptCodec.parseResponse(
        rawContent,
        fallbackTitle: request.rawTitle,
        expectedParagraphCount: request.paragraphs.length,
      );

      final usage = data['usage'] as Map<String, dynamic>?;
      final tokensIn = (usage?['prompt_tokens'] as num?)?.toInt() ?? 0;
      final tokensOut = (usage?['completion_tokens'] as num?)?.toInt() ?? 0;

      return TranslationResult(
        translatedTitle: parsed.translatedTitle,
        paragraphs: parsed.paragraphs,
        newTerms: parsed.newTerms,
        summary: parsed.summary,
        model: model,
        tokensIn: tokensIn,
        tokensOut: tokensOut,
        finishReason: finishReason,
        missingParagraphIndices: parsed.missingParagraphIndices,
      );
    } on DioException catch (e) {
      throw _networkException(e);
    }
  }

  /// Kiểm tra kết nối nhanh với 1 request siêu nhỏ ở màn Onboarding.
  Future<bool> testConnection() async {
    final res = await translate(
      const TranslationRequest(
        rawTitle: 'Ping',
        paragraphs: ['你好'],
        sourceLang: 'zh',
      ),
    );
    return res.paragraphs.isNotEmpty;
  }

  /// Chuyển chuỗi đang stream (`TITLE: ...`, `[1] ...`, `<<<META ...`) thành bản xem trước sạch
  /// để hiển thị trực tiếp trên Trình Đọc mà không lộ phần JSON `<<<META`.
  static String formatLiveStreamPreview(String accumulatedRaw) {
    var text = accumulatedRaw;
    final metaIdx = text.indexOf('<<<META');
    if (metaIdx >= 0) {
      text = text.substring(0, metaIdx);
    }
    final lines = <String>[];
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('```')) continue;
      if (RegExp(r'^TITLE\s*:', caseSensitive: false).hasMatch(line)) {
        continue;
      }
      lines.add(line.replaceFirst(RegExp(r'^\[\d+\]\s*'), ''));
    }
    return lines.join('\n\n').trim();
  }

  /// Dịch chương bằng HTTP SSE (`stream: true`) thật, gọi [onDelta] mỗi khi có nội dung mới
  /// để Trình Đọc hiển thị từng đoạn sau ~2–3 giây, đồng thời trả về [TranslationResult] đầy đủ (GĐ 14.3).
  Future<TranslationResult> translateWithStream(
    TranslationRequest request, {
    void Function(String livePreviewText)? onDelta,
  }) async {
    final sanitizedKey = apiKey.replaceAll(RegExp(r'\s+'), '');
    if (requiresApiKey && sanitizedKey.isEmpty) {
      throw const AiEngineException('Thiếu API Key cho nhà cung cấp AI.');
    }
    _validateTransportSecurity(_endpoint);

    final systemPrompt = TranslationPromptCodec.buildSystemPrompt(
      sourceLang: request.sourceLang,
      genreHint: request.genreHint,
      styleLevel: request.styleLevel,
    );
    final userPrompt = TranslationPromptCodec.buildUserPrompt(request);

    try {
      var includeStreamOptions = preset.kind != AiProviderKind.ollama;
      late final ResponseBody body;
      while (true) {
        final response = await _postStream(
          systemPrompt,
          userPrompt,
          includeStreamOptions: includeStreamOptions,
        );
        final code = response.statusCode ?? 0;
        final streamBody = response.data;
        if (streamBody == null) {
          throw AiEngineException(
            'Phản hồi rỗng khi stream AI ($model).',
            statusCode: code == 0 ? null : code,
          );
        }
        if (code >= 200 && code < 300) {
          body = streamBody;
          break;
        }

        final rawErrorStr = await utf8.decoder.bind(streamBody.stream).join();
        // Chỉ thử lại trước khi đọc SSE/gọi onDelta, tối đa một lần.
        if (includeStreamOptions &&
            code == 400 &&
            RegExp(
              r'stream_options|include_usage|unknown|unrecognized|'
              r'additional properties|invalid|extra_forbidden|not supported',
              caseSensitive: false,
            ).hasMatch(rawErrorStr)) {
          includeStreamOptions = false;
          continue;
        }
        dynamic decodedErr;
        try {
          decodedErr = jsonDecode(rawErrorStr);
        } catch (_) {
          decodedErr = rawErrorStr;
        }
        final errMsg = _extractErrorMessage(decodedErr, code);
        throw AiEngineException(
          'Lỗi gọi AI ($model): $errMsg',
          statusCode: code == 0 ? null : code,
        );
      }

      final rawBuf = StringBuffer();
      final fallbackNonSseBuf = StringBuffer();
      final previewBuilder = onDelta != null ? LiveStreamPreviewBuilder() : null;
      var sawSseData = false;
      var tokensIn = 0;
      var tokensOut = 0;
      var lastPreview = '';
      String? finishReason;

      final lineStream = body.stream
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      await for (final rawLine in lineStream) {
        final line = rawLine.trim();
        if (line.isEmpty || line.startsWith(':')) continue;

        if (line.startsWith('data:')) {
          sawSseData = true;
          final payload = line.substring(5).trim();
          if (payload.isEmpty || payload == '[DONE]') continue;
          try {
            final decoded = jsonDecode(payload);
            if (decoded is Map<String, dynamic>) {
              final usage = decoded['usage'] as Map<String, dynamic>?;
              if (usage != null) {
                tokensIn = (usage['prompt_tokens'] as num?)?.toInt() ?? tokensIn;
                tokensOut =
                    (usage['completion_tokens'] as num?)?.toInt() ?? tokensOut;
              }
              final choices = decoded['choices'] as List<dynamic>?;
              if (choices != null && choices.isNotEmpty) {
                final first = choices.first as Map<String, dynamic>;
                final frameReason = first['finish_reason']?.toString();
                if (frameReason != null && frameReason.isNotEmpty) {
                  finishReason = frameReason;
                }
                final delta = first['delta'] as Map<String, dynamic>?;
                final msg = first['message'] as Map<String, dynamic>?;
                final piece = (delta?['content'] as String?) ??
                    (msg?['content'] as String?) ??
                    '';
                if (piece.isNotEmpty) {
                  rawBuf.write(piece);
                  if (previewBuilder != null && previewBuilder.append(piece)) {
                    final preview = previewBuilder.buildPreview();
                    if (preview.isNotEmpty && preview != lastPreview) {
                      lastPreview = preview;
                      onDelta!(preview);
                    }
                  }
                }
              }
            }
          } catch (_) {
            // Bỏ qua frame SSE không hoàn chỉnh nếu proxy cắt chunk lẻ.
          }
        } else if (!sawSseData) {
          fallbackNonSseBuf.writeln(rawLine);
        }
      }

      if (!sawSseData && fallbackNonSseBuf.isNotEmpty) {
        try {
          final decoded = jsonDecode(fallbackNonSseBuf.toString());
          if (decoded is Map<String, dynamic>) {
            final choices = decoded['choices'] as List<dynamic>?;
            final firstChoice = (choices != null && choices.isNotEmpty)
                ? choices.first as Map<String, dynamic>
                : null;
            final firstMsg = firstChoice?['message'] as Map<String, dynamic>?;
            finishReason = firstChoice?['finish_reason']?.toString() ?? finishReason;
            final content = (firstMsg?['content'] as String?) ?? '';
            rawBuf.write(content);
            final usage = decoded['usage'] as Map<String, dynamic>?;
            tokensIn = (usage?['prompt_tokens'] as num?)?.toInt() ?? 0;
            tokensOut = (usage?['completion_tokens'] as num?)?.toInt() ?? 0;
            if (onDelta != null && content.isNotEmpty) {
              onDelta(formatLiveStreamPreview(content));
            }
          }
        } catch (_) {}
      }

      final parsed = TranslationPromptCodec.parseResponse(
        rawBuf.toString(),
        fallbackTitle: request.rawTitle,
        expectedParagraphCount: request.paragraphs.length,
      );

      return TranslationResult(
        translatedTitle: parsed.translatedTitle,
        paragraphs: parsed.paragraphs,
        newTerms: parsed.newTerms,
        summary: parsed.summary,
        model: model,
        tokensIn: tokensIn,
        tokensOut: tokensOut,
        finishReason: finishReason,
        missingParagraphIndices: parsed.missingParagraphIndices,
      );
    } on DioException catch (e) {
      throw _networkException(e);
    }
  }

  Future<Response<ResponseBody>> _postStream(
    String systemPrompt,
    String userPrompt, {
    required bool includeStreamOptions,
  }) {
    return _dio.post<ResponseBody>(
      _endpoint,
      options: Options(
        headers: {
          ..._buildHeaders(),
          'Accept': 'text/event-stream',
        },
        responseType: ResponseType.stream,
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 120),
        validateStatus: (_) => true,
      ),
      data: {
        'model': model,
        'temperature': 0.3,
        'stream': true,
        if (includeStreamOptions) 'stream_options': {'include_usage': true},
        'messages': [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': userPrompt},
        ],
      },
    );
  }

  @override
  Stream<String> translateStream(TranslationRequest request) async* {
    final sanitizedKey = apiKey.replaceAll(RegExp(r'\s+'), '');
    if (requiresApiKey && sanitizedKey.isEmpty) {
      throw const AiEngineException('Thiếu API Key cho nhà cung cấp AI.');
    }
    _validateTransportSecurity(_endpoint);

    final systemPrompt = TranslationPromptCodec.buildSystemPrompt(
      sourceLang: request.sourceLang,
      genreHint: request.genreHint,
      styleLevel: request.styleLevel,
    );
    final userPrompt = TranslationPromptCodec.buildUserPrompt(request);

    try {
      final response = await _dio.post<ResponseBody>(
        _endpoint,
        options: Options(
          headers: {
            ..._buildHeaders(),
            'Accept': 'text/event-stream',
          },
          responseType: ResponseType.stream,
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 120),
          validateStatus: (_) => true,
        ),
        data: {
          'model': model,
          'temperature': 0.3,
          'stream': true,
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ],
        },
      );

      final code = response.statusCode ?? 0;
      final body = response.data;
      if (body == null || code < 200 || code >= 300) {
        final errText =
            body != null ? await utf8.decoder.bind(body.stream).join() : '';
        dynamic decoded;
        try {
          decoded = jsonDecode(errText);
        } catch (_) {
          decoded = errText;
        }
        throw AiEngineException(
          'Lỗi gọi AI ($model): ${_extractErrorMessage(decoded, code)}',
          statusCode: code == 0 ? null : code,
        );
      }

      final lineStream = body.stream
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final rawLine in lineStream) {
        final line = rawLine.trim();
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;
        try {
          final decoded = jsonDecode(payload);
          if (decoded is Map<String, dynamic>) {
            final choices = decoded['choices'] as List<dynamic>?;
            if (choices != null && choices.isNotEmpty) {
              final delta =
                  (choices.first as Map<String, dynamic>)['delta']
                      as Map<String, dynamic>?;
              final piece = delta?['content'] as String?;
              if (piece != null && piece.isNotEmpty) {
                yield piece;
              }
            }
          }
        } catch (_) {}
      }
    } on DioException catch (e) {
      throw _networkException(e);
    }
  }
}
