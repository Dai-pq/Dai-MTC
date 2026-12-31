import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/batch_translation_service.dart';
import 'package:open_novel_ai/core/ai/openai_compatible_engine.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';

class _BatchMockAdapter implements HttpClientAdapter {
  _BatchMockAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  final geminiPreset = AiProviderPreset.onboardingPresets.first;

  const securityJobs = [
    BatchChapterJob(
      customId: 'sample',
      request: TranslationRequest(
        rawTitle: 'Sample',
        paragraphs: ['Sample text.'],
        sourceLang: 'en',
      ),
    ),
  ];

  for (final stage in ['upload', 'submit', 'poll', 'download', 'gemini']) {
    test('wraps and redacts DioException during Batch $stage', () async {
      final seenPaths = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _BatchMockAdapter((options) async {
          seenPaths.add(options.uri.path);
          final path = options.uri.path;
          final shouldFail =
              (stage == 'upload' && path.endsWith('/files')) ||
                  (stage == 'submit' && path.endsWith('/batches')) ||
                  (stage == 'poll' && path.endsWith('/batches/sample')) ||
                  (stage == 'download' && path.endsWith('/content')) ||
                  (stage == 'gemini' && path.endsWith(':batchGenerateContent'));
          if (shouldFail) {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.badResponse,
              response: Response<dynamic>(
                requestOptions: options,
                statusCode: 503,
              ),
              message: 'Unavailable custom-secret sk-0123456789_example '
                  'AIza0123456789_example x-goog-api-key: header123 '
                  'bEaReR token123',
            );
          }
          return ResponseBody.fromString(
            jsonEncode({
              'id': 'file_input',
              'status': 'completed',
              'output_file_id': 'file_output',
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        });
      final service = BatchTranslationService(
        preset: geminiPreset,
        apiKey: ' custom-\nsecret ',
        baseUrlOverride: 'https://batch.example.invalid/v1',
        dio: dio,
      );
      final Future<Object> operation;
      if (stage == 'poll' || stage == 'download') {
        operation = service.pollOpenAiCompatibleBatch('sample');
      } else if (stage == 'gemini') {
        operation = service.submitGeminiInlineBatch(
          securityJobs,
          geminiApiRoot: 'https://batch.example.invalid/v1beta',
        );
      } else {
        operation = service.submitOpenAiCompatibleBatch(securityJobs);
      }

      await expectLater(
        operation,
        throwsA(
          isA<AiEngineException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having(
                (e) => e.message,
                'redacted message',
                allOf(
                  contains('[REDACTED]'),
                  isNot(contains('custom-secret')),
                  isNot(contains('sk-0123456789_example')),
                  isNot(contains('AIza0123456789_example')),
                  isNot(contains('header123')),
                  isNot(contains('token123')),
                ),
              ),
        ),
      );
      expect(
        seenPaths,
        hasLength(stage == 'submit' || stage == 'download' ? 2 : 1),
      );
    });
  }

  test('redacts inactive provider keys in Batch output errors', () {
    final service = BatchTranslationService(
      preset: geminiPreset,
      apiKey: 'custom-secret',
    );
    final outputs = service.parseOpenAiBatchOutputJsonl(
      jsonEncode({
        'custom_id': 'sample',
        'error': 'sk-or-v1-0123456789_example AIza0123456789_example custom-secret',
      }),
    );
    expect(outputs.single.error, '[REDACTED] [REDACTED] [REDACTED]');
  });

  test('BatchTranslationService executes OpenAI-compatible 4-step Batch lifecycle and parses outputs', () async {
    final seenPaths = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _BatchMockAdapter((opts) async {
        seenPaths.add('${opts.method} ${opts.uri.path}');
        if (opts.uri.path.endsWith('/files') && opts.method == 'POST') {
          return ResponseBody.fromString(
            jsonEncode({'id': 'file_in_123'}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (opts.uri.path.endsWith('/batches') && opts.method == 'POST') {
          return ResponseBody.fromString(
            jsonEncode({'id': 'batch_999', 'status': 'in_progress'}),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (opts.uri.path.endsWith('/batches/batch_999')) {
          return ResponseBody.fromString(
            jsonEncode({
              'id': 'batch_999',
              'status': 'completed',
              'output_file_id': 'file_out_456',
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        if (opts.uri.path.endsWith('/files/file_out_456/content')) {
          final jsonl = [
            jsonEncode({
              'custom_id': 'ch_1',
              'response': {
                'body': {
                  'choices': [
                    {
                      'message': {
                        'content':
                            'TITLE: Chương 1: Đại Hoang\n[1] Đêm buông xuống nơi Đại Hoang.\n<<<META\n{"new_terms":[{"src":"大荒","vi":"Đại Hoang","type":"location"}],"summary":"Mở đầu tại Đại Hoang"}\nMETA>>>',
                      },
                    },
                  ],
                  'usage': {'prompt_tokens': 300, 'completion_tokens': 180},
                },
              },
            }),
          ].join('\n');
          return ResponseBody.fromString(jsonl, 200);
        }
        return ResponseBody.fromString('not found', 404);
      });

    final service = BatchTranslationService(
      preset: geminiPreset,
      apiKey: 'AIzaSyBatchSecretKey12345',
      baseUrlOverride: 'https://api.openai.com/v1',
      modelOverride: 'gpt-4o-mini',
      dio: dio,
    );

    const jobs = [
      BatchChapterJob(
        customId: 'ch_1',
        request: TranslationRequest(
          rawTitle: '第一章 大荒',
          paragraphs: ['夜幕降临在大荒。'],
          sourceLang: 'zh',
          glossary: [
            TranslationTerm(src: '大荒', vi: 'Đại Hoang', type: 'location'),
            TranslationTerm(src: '无关词', vi: 'Không Liên Quan', type: 'term'),
          ],
        ),
      ),
    ];

    final jsonl = service.buildOpenAiBatchJsonl(jobs);
    expect(jsonl, contains('Đại Hoang'));
    expect(jsonl, isNot(contains('Không Liên Quan')));

    final submitted = await service.submitOpenAiCompatibleBatch(jobs);
    expect(submitted.batchId, 'batch_999');
    expect(submitted.inputFileId, 'file_in_123');

    final polled = await service.pollOpenAiCompatibleBatch(
      submitted.batchId,
      fallbackTitlesByCustomId: const {'ch_1': 'Chương 1'},
    );
    expect(polled.isCompleted, isTrue);
    expect(polled.outputs.length, 1);
    expect(polled.outputs.first.isSuccess, isTrue);
    expect(polled.outputs.first.result!.translatedTitle, 'Chương 1: Đại Hoang');
    expect(polled.outputs.first.result!.tokensIn, 300);
    expect(polled.outputs.first.result!.tokensOut, 180);
    expect(seenPaths.length, 4);
  });

  test('BatchTranslationService submits Gemini inline batch and blocks insecure HTTP', () async {
    final insecureService = BatchTranslationService(
      preset: geminiPreset,
      apiKey: 'AIzaSySecretTest999',
      baseUrlOverride: 'http://insecure.example.invalid/v1',
    );
    await expectLater(
      () => insecureService.submitOpenAiCompatibleBatch(const [
        BatchChapterJob(
          customId: 'ch_1',
          request: TranslationRequest(
            rawTitle: 'T',
            paragraphs: ['P'],
            sourceLang: 'zh',
          ),
        ),
      ]),
      throwsA(isA<AiEngineException>()),
    );

    final dio = Dio()
      ..httpClientAdapter = _BatchMockAdapter((opts) async {
        expect(opts.headers['x-goog-api-key'], 'AIzaSySecretTest999');
        expect(opts.uri.path, contains(':batchGenerateContent'));
        return ResponseBody.fromString(
          jsonEncode({
            'name': 'batches/gemini_123',
            'metadata': {'state': 'JOB_STATE_PENDING'},
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

    final geminiBatch = BatchTranslationService(
      preset: geminiPreset,
      apiKey: 'AIzaSySecretTest999',
      modelOverride: 'gemini-3.5-flash',
      dio: dio,
    );
    final res = await geminiBatch.submitGeminiInlineBatch(const [
      BatchChapterJob(
        customId: 'ch_1',
        request: TranslationRequest(
          rawTitle: '序章',
          paragraphs: ['内容'],
          sourceLang: 'zh',
        ),
      ),
    ]);
    expect(res.batchId, 'batches/gemini_123');
    expect(res.status, 'JOB_STATE_PENDING');
  });
}
