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
}
