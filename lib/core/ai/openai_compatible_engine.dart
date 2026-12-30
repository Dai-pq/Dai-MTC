import 'package:dio/dio.dart';

import '../translator/translation_prompt_codec.dart';
import 'translation_engine.dart';

class AiEngineException implements Exception {
  const AiEngineException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'AiEngineException($statusCode): $message';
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
      return _redactSecret(rawMsg);
    }
    return 'HTTP $statusCode';
  }

  String _redactSecret(String text) {
    var out = text;
    final cleanKey = apiKey.replaceAll(RegExp(r'\s+'), '');
    if (cleanKey.isNotEmpty) {
      out = out.replaceAll(cleanKey, '[REDACTED]');
    }
    out = out.replaceAll(RegExp(r'Bearer\s+\S+'), 'Bearer [REDACTED]');
    out = out.replaceAll(RegExp(r'AIza[0-9A-Za-z_\-]{10,}'), '[REDACTED]');
    return out;
  }

  static bool _isLoopbackHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '::1' ||
        normalized == '10.0.2.2';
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
    if (scheme == 'http' && _isLoopbackHost(uri.host)) return;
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
      final firstMsg = (choices != null && choices.isNotEmpty)
          ? (choices.first as Map<String, dynamic>)['message']
              as Map<String, dynamic>?
          : null;
      final rawContent = (firstMsg?['content'] as String?) ?? '';

      final parsed = TranslationPromptCodec.parseResponse(
        rawContent,
        fallbackTitle: request.rawTitle,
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
      );
    } on DioException catch (e) {
      final detail = e.error != null ? ' - ${_redactSecret(e.error.runtimeType.toString())}' : '';
      throw AiEngineException(
        'Lỗi mạng khi gọi AI (${e.type.name}$detail)',
        statusCode: e.response?.statusCode,
      );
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

  @override
  Stream<String> translateStream(TranslationRequest request) async* {
    final result = await translate(request);
    for (final p in result.paragraphs) {
      yield '$p\n\n';
    }
  }
}
