import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/openai_compatible_engine.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';

class _MockAiAdapter implements HttpClientAdapter {
  _MockAiAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  RequestOptions? lastRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastRequest = options;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const securityRequest = TranslationRequest(
    rawTitle: 'Sample',
    paragraphs: ['Sample text.'],
    sourceLang: 'en',
  );

  test('rejects the Android emulator HTTP host outside debug before sending',
      () async {
    var sent = false;
    final dio = Dio()
      ..httpClientAdapter = _MockAiAdapter((options) async {
        sent = true;
        throw StateError('Unexpected request');
      });
    final engine = OpenAiCompatibleEngine(
      preset: AiProviderPreset.onboardingPresets.first,
      apiKey: 'custom-secret',
      baseUrlOverride: 'http://10.0.2.2:11434/v1',
      allowAndroidEmulatorHost: false,
      dio: dio,
    );

    await expectLater(
      engine.translate(securityRequest),
      throwsA(isA<AiEngineException>()),
    );
    await expectLater(
      engine.translateStream(securityRequest).toList(),
      throwsA(isA<AiEngineException>()),
    );
    expect(sent, isFalse);
  });

  for (final failDuringStream in [false, true]) {
    test('redacts DioException in translateStream (body: $failDuringStream)',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _MockAiAdapter((options) async {
          final error = DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            message: 'Network failed: custom-secret sk-0123456789_example '
                'AIza0123456789_example Bearer token123 '
                'x-goog-api-key: header123',
          );
          if (!failDuringStream) throw error;
          return ResponseBody(Stream<Uint8List>.error(error), 200);
        });
      final engine = OpenAiCompatibleEngine(
        preset: AiProviderPreset.onboardingPresets.first,
        apiKey: ' custom-\nsecret ',
        dio: dio,
      );

      await expectLater(
        engine.translateStream(securityRequest).toList(),
        throwsA(
          isA<AiEngineException>().having(
            (e) => e.message,
            'redacted message',
            allOf(
              contains('[REDACTED]'),
              isNot(contains('custom-secret')),
              isNot(contains('sk-0123456789_example')),
              isNot(contains('AIza0123456789_example')),
              isNot(contains('token123')),
              isNot(contains('header123')),
            ),
          ),
        ),
      );
    });
  }

  test('OpenAiCompatibleEngine translates using Gemini default preset and tracks tokens',
      () async {
    final adapter = _MockAiAdapter((options) async {
      final body = jsonEncode({
        'choices': [
          {
            'message': {
              'content': 'TITLE: Chương 1: Mở đầu\n'
                  '[1] Xin chào thế giới.\n'
                  '<<<META\n'
                  '{"summary":"Mở đầu","terms":[]}\n'
                  'META>>>',
            },
          },
        ],
        'usage': {'prompt_tokens': 120, 'completion_tokens': 45},
      });
      return ResponseBody.fromBytes(
        utf8.encode(body),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final geminiPreset = AiProviderPreset.onboardingPresets.first;
    final engine = OpenAiCompatibleEngine(
      preset: geminiPreset,
      apiKey: 'secret-test-key',
      dio: dio,
    );

    final result = await engine.translate(
      const TranslationRequest(
        rawTitle: '第一章',
        paragraphs: ['你好世界。'],
        sourceLang: 'zh',
      ),
    );

    expect(result.translatedTitle, 'Chương 1: Mở đầu');
    expect(result.paragraphs, ['Xin chào thế giới.']);
    expect(result.tokensIn, 120);
    expect(result.tokensOut, 45);
    expect(adapter.lastRequest!.headers['Authorization'], 'Bearer secret-test-key');
    expect(adapter.lastRequest!.uri.toString(), contains('/chat/completions'));
  });

  test('never leaks API key in exception message on HTTP 401', () async {
    final adapter = _MockAiAdapter((options) async {
      return ResponseBody.fromBytes(
        utf8.encode(jsonEncode({'error': {'message': 'Invalid API key'}})),
        401,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final deepseekPreset = AiProviderPreset.onboardingPresets[1];
    final engine = OpenAiCompatibleEngine(
      preset: deepseekPreset,
      apiKey: 'sk-super-secret-value-999',
      dio: dio,
    );

    try {
      await engine.translate(
        const TranslationRequest(
          rawTitle: 'Test',
          paragraphs: ['测试'],
          sourceLang: 'zh',
        ),
      );
      fail('Expected AiEngineException');
    } on AiEngineException catch (e) {
      expect(e.statusCode, 401);
      expect(e.message, isNot(contains('sk-super-secret-value-999')));
    }
  });

  test('parses Google Gemini JSON array error payload without leaking API key', () async {
    String? capturedAuth;
    final adapter = _MockAiAdapter((options) async {
      capturedAuth = options.headers['Authorization']?.toString();
      return ResponseBody.fromBytes(
        utf8.encode(
          jsonEncode([
            {
              'error': {
                'code': 400,
                'message': 'Please pass a valid API key',
                'status': 'INVALID_ARGUMENT',
              },
            },
          ]),
        ),
        400,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final geminiPreset = AiProviderPreset.onboardingPresets.first;
    final engine = OpenAiCompatibleEngine(
      preset: geminiPreset,
      apiKey: '  AIzaSyTestSecretKey123456\n ',
      dio: dio,
    );

    try {
      await engine.translate(
        const TranslationRequest(
          rawTitle: 'Test',
          paragraphs: ['测试'],
          sourceLang: 'zh',
        ),
      );
      fail('Expected AiEngineException');
    } on AiEngineException catch (e) {
      expect(capturedAuth, 'Bearer AIzaSyTestSecretKey123456');
      expect(e.statusCode, 400);
      expect(e.message, contains('Please pass a valid API key'));
      expect(e.message, isNot(contains('AIzaSyTestSecretKey123456')));
    }
  });

  test('blocks sending API key over cleartext HTTP to non-loopback host', () async {
    var networkCalled = false;
    final adapter = _MockAiAdapter((options) async {
      networkCalled = true;
      return ResponseBody.fromBytes(utf8.encode('{}'), 200);
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final openaiPreset = AiProviderPreset.onboardingPresets[3];
    final engine = OpenAiCompatibleEngine(
      preset: openaiPreset,
      apiKey: 'sk-cleartext-secret-key',
      baseUrlOverride: 'http://api.example.invalid/v1',
      dio: dio,
    );

    try {
      await engine.translate(
        const TranslationRequest(
          rawTitle: 'Test',
          paragraphs: ['测试'],
          sourceLang: 'zh',
        ),
      );
      fail('Expected AiEngineException');
    } on AiEngineException catch (e) {
      expect(networkCalled, isFalse);
      expect(e.message, contains('HTTP không mã hóa'));
      expect(e.message, isNot(contains('sk-cleartext-secret-key')));
    }
  });

  test('allows local HTTP loopback for Ollama', () async {
    final adapter = _MockAiAdapter((options) async {
      final body = jsonEncode({
        'choices': [
          {
            'message': {
              'content': 'TITLE: Chương 1\n[1] Xin chào.',
            },
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
      });
      return ResponseBody.fromBytes(
        utf8.encode(body),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final ollamaPreset = AiProviderPreset.onboardingPresets.last;
    final engine = OpenAiCompatibleEngine(
      preset: ollamaPreset,
      apiKey: '',
      baseUrlOverride: 'http://127.0.0.1:11434/v1',
      dio: dio,
    );

    final result = await engine.translate(
      const TranslationRequest(
        rawTitle: '第一章',
        paragraphs: ['你好'],
        sourceLang: 'zh',
      ),
    );
    expect(result.paragraphs, ['Xin chào.']);
  });

  test('streams SSE chunks incrementally, hides <<<META in live preview, and parses final result',
      () async {
    final sseFrames = <String>[
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {'content': 'TITLE: Chương 1: Khởi đầu\n[1] Gió sớm thổi nhẹ.\n'},
          },
        ],
      })}\n\n',
      'data: ${jsonEncode({
        'choices': [
          {
            'delta': {
              'content': '[2] Lâm Phong bước ra sân.\n<<<META\n'
                  '{"summary":"Lâm Phong xuất hiện","terms":[{"src":"林风","vi":"Lâm Phong","type":"name"}]}\n'
                  'META>>>',
            },
          },
        ],
      })}\n\n',
      'data: ${jsonEncode({
        'choices': [],
        'usage': {'prompt_tokens': 85, 'completion_tokens': 42},
      })}\n\n',
      'data: [DONE]\n\n',
    ];

    final adapter = _MockAiAdapter((options) async {
      final stream = Stream<Uint8List>.fromIterable(
        sseFrames.map((f) => Uint8List.fromList(utf8.encode(f))),
      );
      return ResponseBody(
        stream,
        200,
        headers: {
          Headers.contentTypeHeader: ['text/event-stream; charset=utf-8'],
        },
      );
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final engine = OpenAiCompatibleEngine(
      preset: AiProviderPreset.onboardingPresets.first,
      apiKey: 'secret-sse-key',
      dio: dio,
    );

    final previews = <String>[];
    final result = await engine.translateWithStream(
      const TranslationRequest(
        rawTitle: '第一章',
        paragraphs: ['晨风轻拂。', '林风走出院子。'],
        sourceLang: 'zh',
      ),
      onDelta: previews.add,
    );

    expect(previews.length, 2);
    expect(previews.first, 'Gió sớm thổi nhẹ.');
    expect(previews.last, contains('Lâm Phong bước ra sân.'));
    expect(previews.last, isNot(contains('<<<META')));
    expect(result.translatedTitle, 'Chương 1: Khởi đầu');
    expect(result.paragraphs, ['Gió sớm thổi nhẹ.', 'Lâm Phong bước ra sân.']);
    expect(result.summary, 'Lâm Phong xuất hiện');
    expect(result.newTerms.single.vi, 'Lâm Phong');
    expect(result.tokensIn, 85);
    expect(result.tokensOut, 42);
    final payload = adapter.lastRequest!.data as Map<String, dynamic>;
    expect(payload['stream'], isTrue);
    expect(payload['stream_options'], {'include_usage': true});
  });

  test('retries HTTP 400 without stream_options before emitting any preview',
      () async {
    final payloads = <Map<String, dynamic>>[];
    final previews = <String>[];
    final adapter = _MockAiAdapter((options) async {
      payloads.add(options.data as Map<String, dynamic>);
      if (payloads.length == 1) {
        return ResponseBody.fromString('Unknown field: stream_options', 400);
      }
      expect(previews, isEmpty);
      return ResponseBody.fromString(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': 'TITLE: Sample\n[1] Translated text.'},
            },
          ],
        })}\n\ndata: [DONE]\n\n',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/event-stream'],
        },
      );
    });
    final engine = OpenAiCompatibleEngine(
      preset: AiProviderPreset.onboardingPresets.first,
      apiKey: 'test-key',
      dio: Dio()..httpClientAdapter = adapter,
    );

    final result = await engine.translateWithStream(
      securityRequest,
      onDelta: previews.add,
    );

    expect(payloads, hasLength(2));
    expect(payloads.first['stream_options'], {'include_usage': true});
    expect(payloads.last.containsKey('stream_options'), isFalse);
    expect(payloads.last['messages'], payloads.first['messages']);
    expect(result.paragraphs, ['Translated text.']);
    expect(previews, ['Translated text.']);
  });

  for (final scenario in [
    (status: 400, message: 'Unknown field: stream_options', attempts: 2),
    (status: 400, message: 'Quota exhausted', attempts: 1),
    (status: 401, message: 'Invalid API key', attempts: 1),
    (status: 500, message: 'Unknown stream_options', attempts: 1),
  ]) {
    test('bounds streaming retries for ${scenario.status}: ${scenario.message}',
        () async {
      var attempts = 0;
      final previews = <String>[];
      final adapter = _MockAiAdapter((options) async {
        attempts++;
        return ResponseBody.fromString(
          jsonEncode({'error': {'message': scenario.message}}),
          scenario.status,
        );
      });
      final engine = OpenAiCompatibleEngine(
        preset: AiProviderPreset.onboardingPresets.first,
        apiKey: 'test-key',
        dio: Dio()..httpClientAdapter = adapter,
      );

      await expectLater(
        engine.translateWithStream(securityRequest, onDelta: previews.add),
        throwsA(isA<AiEngineException>().having(
          (error) => error.statusCode,
          'statusCode',
          scenario.status,
        )),
      );
      expect(attempts, scenario.attempts);
      expect(previews, isEmpty);
    });
  }

  test('omits stream_options when streaming with Ollama', () async {
    final adapter = _MockAiAdapter((options) async {
      expect(
        (options.data as Map<String, dynamic>).containsKey('stream_options'),
        isFalse,
      );
      return ResponseBody.fromString(
        jsonEncode({
          'choices': [
            {'message': {'content': 'TITLE: Sample\n[1] Local translation.'}},
          ],
        }),
        200,
      );
    });
    final engine = OpenAiCompatibleEngine(
      preset: AiProviderPreset.onboardingPresets.last,
      apiKey: '',
      dio: Dio()..httpClientAdapter = adapter,
    );

    final result = await engine.translateWithStream(securityRequest);

    expect(result.paragraphs, ['Local translation.']);
  });

  test('captures abnormal finish_reason and missing paragraph indices in translate & stream',
      () async {
    final adapter = _MockAiAdapter((options) async {
      final body = jsonEncode({
        'choices': [
          {
            'finish_reason': 'length',
            'message': {
              'content': 'TITLE: Chương 9\n[1] Đoạn một bị cắt giữa chừng.',
            },
          },
        ],
        'usage': {'prompt_tokens': 50, 'completion_tokens': 20},
      });
      return ResponseBody.fromBytes(
        utf8.encode(body),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final dio = Dio()..httpClientAdapter = adapter;
    final engine = OpenAiCompatibleEngine(
      preset: AiProviderPreset.onboardingPresets.first,
      apiKey: 'secret-test-key',
      dio: dio,
    );

    final result = await engine.translate(
      const TranslationRequest(
        rawTitle: '第九章',
        paragraphs: ['第一段', '第二段'],
        sourceLang: 'zh',
      ),
    );
    expect(result.finishReason, 'length');
    expect(result.missingParagraphIndices, [2]);
  });

  test('LiveStreamPreviewBuilder parses incrementally with split markers and matches formatLiveStreamPreview (PERF-02)',
      () {
    final chunks = <String>[
      '```text\n',
      'TI',
      'TLE: Chương 10: Kiếm Ý\n',
      '[1',
      '] Gió ',
      'thu thổi qua sơn cốc.\n',
      '[2] Lâm Phong rút kiếm.\r\n',
      '<<<ME',
      'TA\n',
      '{"summary":"Tóm tắt","terms":[]}\n',
      'META>>>',
    ];
    final builder = LiveStreamPreviewBuilder();
    final raw = StringBuffer();
    for (final chunk in chunks) {
      raw.write(chunk);
      builder.append(chunk);
      final preview = builder.buildPreview();
      expect(preview, isNot(contains('<<<')));
      expect(preview, isNot(contains('TITLE')));
    }

    expect(
      builder.buildPreview(),
      OpenAiCompatibleEngine.formatLiveStreamPreview(raw.toString()),
    );
    expect(
      builder.buildPreview(),
      'Gió thu thổi qua sơn cốc.\n\nLâm Phong rút kiếm.',
    );
    // Dừng xử lý ngay sau khi gặp <<<META, không xử lý phần JSON phía sau.
    expect(builder.processedChars, lessThan(raw.length));
  });
}
