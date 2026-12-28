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
    if (apiKey.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${apiKey.trim()}';
    }
    return headers;
  }

  @override
  Future<TranslationResult> translate(TranslationRequest request) async {
    if (requiresApiKey && apiKey.trim().isEmpty) {
      throw const AiEngineException('Thiếu API Key cho nhà cung cấp AI.');
    }

    final systemPrompt = TranslationPromptCodec.buildSystemPrompt(
      sourceLang: request.sourceLang,
      genreHint: request.genreHint,
    );
    final userPrompt = TranslationPromptCodec.buildUserPrompt(request);

    try {
      final response = await _dio.post<Map<String, dynamic>>(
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
      final data = response.data;
      if (code < 200 || code >= 300 || data == null) {
        final errMsg = (data?['error'] is Map)
            ? ((data!['error'] as Map)['message']?.toString() ?? 'HTTP $code')
            : 'HTTP $code';
        // Không bao giờ đưa apiKey vào thông báo lỗi (RULES.md)
        throw AiEngineException('Lỗi gọi AI ($model): $errMsg', statusCode: code);
      }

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
      throw AiEngineException(
        'Lỗi mạng khi gọi AI (${e.type.name})',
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
