import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../translator/glossary_matcher.dart';
import '../translator/translation_prompt_codec.dart';
import 'openai_compatible_engine.dart';
import 'secret_redactor.dart';
import 'translation_engine.dart';

class BatchChapterJob {
  const BatchChapterJob({
    required this.customId,
    required this.request,
  });

  final String customId;
  final TranslationRequest request;
}

class BatchSubmitResult {
  const BatchSubmitResult({
    required this.batchId,
    required this.status,
    required this.jobCount,
    this.inputFileId,
  });

  final String batchId;
  final String status;
  final int jobCount;
  final String? inputFileId;
}

class BatchChapterOutput {
  const BatchChapterOutput({
    required this.customId,
    this.result,
    this.error,
  });

  final String customId;
  final TranslationResult? result;
  final String? error;

  bool get isSuccess => result != null && error == null;
}

class BatchPollResult {
  const BatchPollResult({
    required this.batchId,
    required this.status,
    required this.isCompleted,
    required this.isFailed,
    this.outputFileId,
    this.outputs = const [],
  });

  final String batchId;
  final String status;
  final bool isCompleted;
  final bool isFailed;
  final String? outputFileId;
  final List<BatchChapterOutput> outputs;
}

/// Adapter Batch API (-50% chi phí token) cho treo máy ≥ 10 chương (GĐ 15.2).
/// Hỗ trợ 2 chuẩn:
/// 1. OpenAI-compatible Batch API (`/files` JSONL + `/batches`).
/// 2. Google Gemini Native Batch REST (`/v1beta/models/{model}:batchGenerateContent`).
class BatchTranslationService {
  BatchTranslationService({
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

  static const int minRecommendedBatchSize = 10;

  final AiProviderPreset preset;
  final String apiKey;
  final String baseUrl;
  final String model;
  final Dio _dio;

  String get _normalizedBase => baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;

  String get _sanitizedKey => apiKey.replaceAll(RegExp(r'\s+'), '');

  void _ensureSecureHttps(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      throw const AiEngineException(
        'Batch API chỉ hỗ trợ kết nối HTTPS để bảo vệ API Key.',
      );
    }
    if (_sanitizedKey.isEmpty) {
      throw const AiEngineException('Thiếu API Key để gửi lô dịch Batch.');
    }
  }

  Map<String, String> _authHeaders() => {
        'Authorization': 'Bearer $_sanitizedKey',
      };

  /// Sinh nội dung JSONL chuẩn OpenAI Batch (`/v1/chat/completions`),
  /// đã tự động lọc Glossary theo từng chương bằng Aho-Corasick để giảm token tối đa.
  String buildOpenAiBatchJsonl(List<BatchChapterJob> jobs) {
    final lines = <String>[];
    for (final job in jobs) {
      final rawCombined =
          '${job.request.rawTitle}\n${job.request.paragraphs.join('\n')}';
      final filteredGlossary = job.request.glossary.isEmpty
          ? const <TranslationTerm>[]
          : GlossaryAhoCorasickMatcher(job.request.glossary)
              .findMatches(rawCombined);

      final slimRequest = TranslationRequest(
        rawTitle: job.request.rawTitle,
        paragraphs: job.request.paragraphs,
        sourceLang: job.request.sourceLang,
        genreHint: job.request.genreHint,
        previousSummary: job.request.previousSummary,
        glossary: filteredGlossary,
        styleLevel: job.request.styleLevel,
      );

      final sysPrompt = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: slimRequest.sourceLang,
        genreHint: slimRequest.genreHint,
        styleLevel: slimRequest.styleLevel,
      );
      final userPrompt = TranslationPromptCodec.buildUserPrompt(slimRequest);

      lines.add(
        jsonEncode({
          'custom_id': job.customId,
          'method': 'POST',
          'url': '/v1/chat/completions',
          'body': {
            'model': model,
            'temperature': 0.3,
            'messages': [
              {'role': 'system', 'content': sysPrompt},
              {'role': 'user', 'content': userPrompt},
            ],
          },
        }),
      );
    }
    return lines.join('\n');
  }

  /// Tải file JSONL lên `/files` và tạo job `/batches` theo chuẩn OpenAI Batch API.
  Future<BatchSubmitResult> submitOpenAiCompatibleBatch(
    List<BatchChapterJob> jobs,
  ) async {
    if (jobs.isEmpty) {
      throw const AiEngineException('Danh sách chương gửi Batch không được rỗng.');
    }
    final filesUrl = '$_normalizedBase/files';
    final batchesUrl = '$_normalizedBase/batches';
    _ensureSecureHttps(filesUrl);

    final jsonl = buildOpenAiBatchJsonl(jobs);
    final bytes = Uint8List.fromList(utf8.encode(jsonl));

    final formData = FormData.fromMap({
      'purpose': 'batch',
      'file': MultipartFile.fromBytes(
        bytes,
        filename: 'open_novel_ai_batch.jsonl',
      ),
    });

    try {
      final uploadRes = await _dio.post<dynamic>(
        filesUrl,
        data: formData,
        options: Options(
          headers: _authHeaders(),
          validateStatus: (_) => true,
        ),
      );
      final uploadCode = uploadRes.statusCode ?? 0;
      if (uploadCode < 200 || uploadCode >= 300 || uploadRes.data is! Map) {
        final detail = SecretRedactor.redact(
          '${uploadRes.data}',
          activeKey: apiKey,
        );
        throw AiEngineException(
          'Lỗi tải tệp Batch JSONL (HTTP $uploadCode): $detail',
          statusCode: uploadCode,
        );
      }
      final inputFileId =
          ((uploadRes.data as Map)['id'] ?? '').toString().trim();
      if (inputFileId.isEmpty) {
        throw const AiEngineException(
          'Không nhận được input_file_id từ máy chủ Batch.',
        );
      }

      final batchRes = await _dio.post<dynamic>(
        batchesUrl,
        data: {
          'input_file_id': inputFileId,
          'endpoint': '/v1/chat/completions',
          'completion_window': '24h',
        },
        options: Options(
          headers: {
            ..._authHeaders(),
            'Content-Type': 'application/json',
          },
          validateStatus: (_) => true,
        ),
      );
      final batchCode = batchRes.statusCode ?? 0;
      if (batchCode < 200 || batchCode >= 300 || batchRes.data is! Map) {
        final detail = SecretRedactor.redact(
          '${batchRes.data}',
          activeKey: apiKey,
        );
        throw AiEngineException(
          'Lỗi khởi tạo Batch job (HTTP $batchCode): $detail',
          statusCode: batchCode,
        );
      }
      final batchMap = batchRes.data as Map;
      return BatchSubmitResult(
        batchId: (batchMap['id'] ?? '').toString(),
        status: (batchMap['status'] ?? 'validating').toString(),
        jobCount: jobs.length,
        inputFileId: inputFileId,
      );
    } on DioException catch (e) {
      throw AiEngineException(
        SecretRedactor.redact(
          'Lỗi mạng khi gọi Batch API (${e.type.name}): ${e.message ?? ''}',
          activeKey: apiKey,
        ),
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// Kiểm tra tiến độ Batch job; nếu `completed` thì tự tải `output_file_id` và giải mã kết quả.
  Future<BatchPollResult> pollOpenAiCompatibleBatch(
    String batchId, {
    Map<String, String> fallbackTitlesByCustomId = const {},
  }) async {
    final pollUrl = '$_normalizedBase/batches/$batchId';
    _ensureSecureHttps(pollUrl);

    try {
      final res = await _dio.get<dynamic>(
        pollUrl,
        options: Options(
          headers: _authHeaders(),
          validateStatus: (_) => true,
        ),
      );
      final code = res.statusCode ?? 0;
      if (code < 200 || code >= 300 || res.data is! Map) {
        final detail = SecretRedactor.redact('${res.data}', activeKey: apiKey);
        throw AiEngineException(
          'Lỗi kiểm tra tiến độ Batch (HTTP $code): $detail',
          statusCode: code,
        );
      }
      final data = res.data as Map;
      final status = (data['status'] ?? '').toString().toLowerCase();
      final outputFileId = (data['output_file_id'] ?? '').toString().trim();
      final isFailed =
          status == 'failed' || status == 'expired' || status == 'cancelled';
      final isCompleted = status == 'completed';

      var outputs = const <BatchChapterOutput>[];
      if (isCompleted && outputFileId.isNotEmpty) {
        final dlRes = await _dio.get<String>(
          '$_normalizedBase/files/$outputFileId/content',
          options: Options(
            headers: _authHeaders(),
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        if ((dlRes.statusCode ?? 0) >= 200 && (dlRes.statusCode ?? 0) < 300) {
          outputs = parseOpenAiBatchOutputJsonl(
            dlRes.data ?? '',
            fallbackTitlesByCustomId: fallbackTitlesByCustomId,
          );
        }
      }

      return BatchPollResult(
        batchId: batchId,
        status: status,
        isCompleted: isCompleted,
        isFailed: isFailed,
        outputFileId: outputFileId.isEmpty ? null : outputFileId,
        outputs: outputs,
      );
    } on DioException catch (e) {
      throw AiEngineException(
        SecretRedactor.redact(
          'Lỗi mạng khi gọi Batch API (${e.type.name}): ${e.message ?? ''}',
          activeKey: apiKey,
        ),
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// Giải mã JSONL kết quả của OpenAI-compatible Batch API thành danh sách [BatchChapterOutput].
  List<BatchChapterOutput> parseOpenAiBatchOutputJsonl(
    String rawJsonl, {
    Map<String, String> fallbackTitlesByCustomId = const {},
  }) {
    final results = <BatchChapterOutput>[];
    for (final line in rawJsonl.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map<String, dynamic>) continue;
        final customId = (decoded['custom_id'] ?? '').toString();
        final err = decoded['error'];
        if (err != null) {
          results.add(
            BatchChapterOutput(
              customId: customId,
              error: SecretRedactor.redact('$err', activeKey: apiKey),
            ),
          );
          continue;
        }
        final response = decoded['response'] as Map<String, dynamic>?;
        final body = response?['body'] as Map<String, dynamic>?;
        final choices = body?['choices'] as List<dynamic>?;
        final firstMsg = (choices != null && choices.isNotEmpty)
            ? (choices.first as Map<String, dynamic>)['message']
                as Map<String, dynamic>?
            : null;
        final content = (firstMsg?['content'] as String?) ?? '';
        final usage = body?['usage'] as Map<String, dynamic>?;
        final parsed = TranslationPromptCodec.parseResponse(
          content,
          fallbackTitle: fallbackTitlesByCustomId[customId] ?? '',
        );
        results.add(
          BatchChapterOutput(
            customId: customId,
            result: TranslationResult(
              translatedTitle: parsed.translatedTitle,
              paragraphs: parsed.paragraphs,
              newTerms: parsed.newTerms,
              summary: parsed.summary,
              model: model,
              tokensIn: (usage?['prompt_tokens'] as num?)?.toInt() ?? 0,
              tokensOut: (usage?['completion_tokens'] as num?)?.toInt() ?? 0,
            ),
          ),
        );
      } catch (e) {
        results.add(
          BatchChapterOutput(
            customId: 'unknown',
            error: SecretRedactor.redact('$e', activeKey: apiKey),
          ),
        );
      }
    }
    return results;
  }

  /// Gửi lô dịch inline qua Google Gemini Native Batch REST API (`-50%` chi phí).
  Future<BatchSubmitResult> submitGeminiInlineBatch(
    List<BatchChapterJob> jobs, {
    String geminiApiRoot = 'https://generativelanguage.googleapis.com/v1beta',
  }) async {
    if (jobs.isEmpty) {
      throw const AiEngineException('Danh sách chương gửi Batch không được rỗng.');
    }
    final root = geminiApiRoot.endsWith('/')
        ? geminiApiRoot.substring(0, geminiApiRoot.length - 1)
        : geminiApiRoot;
    final endpoint = '$root/models/$model:batchGenerateContent';
    _ensureSecureHttps(endpoint);

    final requests = <Map<String, dynamic>>[];
    for (final job in jobs) {
      final rawCombined =
          '${job.request.rawTitle}\n${job.request.paragraphs.join('\n')}';
      final filteredGlossary = job.request.glossary.isEmpty
          ? const <TranslationTerm>[]
          : GlossaryAhoCorasickMatcher(job.request.glossary)
              .findMatches(rawCombined);
      final slim = TranslationRequest(
        rawTitle: job.request.rawTitle,
        paragraphs: job.request.paragraphs,
        sourceLang: job.request.sourceLang,
        genreHint: job.request.genreHint,
        previousSummary: job.request.previousSummary,
        glossary: filteredGlossary,
        styleLevel: job.request.styleLevel,
      );
      final sysPrompt = TranslationPromptCodec.buildSystemPrompt(
        sourceLang: slim.sourceLang,
        genreHint: slim.genreHint,
        styleLevel: slim.styleLevel,
      );
      final userPrompt = TranslationPromptCodec.buildUserPrompt(slim);

      requests.add({
        'metadata': {'key': job.customId},
        'request': {
          'systemInstruction': {
            'parts': [
              {'text': sysPrompt},
            ],
          },
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': userPrompt},
              ],
            },
          ],
          'generationConfig': {'temperature': 0.3},
        },
      });
    }

    try {
      final res = await _dio.post<dynamic>(
        endpoint,
        data: {
          'batch': {
            'display_name': 'open_novel_ai_${DateTime.now().millisecondsSinceEpoch}',
            'input_config': {
              'requests': {'requests': requests},
            },
          },
        },
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': _sanitizedKey,
          },
          validateStatus: (_) => true,
        ),
      );
      final code = res.statusCode ?? 0;
      if (code < 200 || code >= 300 || res.data is! Map) {
        final detail = SecretRedactor.redact('${res.data}', activeKey: apiKey);
        throw AiEngineException(
          'Lỗi gửi Gemini Batch (HTTP $code): $detail',
          statusCode: code,
        );
      }
      final map = res.data as Map;
      return BatchSubmitResult(
        batchId: (map['name'] ?? '').toString(),
        status: ((map['metadata'] as Map?)?['state'] ?? 'JOB_STATE_PENDING')
            .toString(),
        jobCount: jobs.length,
      );
    } on DioException catch (e) {
      throw AiEngineException(
        SecretRedactor.redact(
          'Lỗi mạng khi gọi Batch API (${e.type.name}): ${e.message ?? ''}',
          activeKey: apiKey,
        ),
        statusCode: e.response?.statusCode,
      );
    }
  }
}
