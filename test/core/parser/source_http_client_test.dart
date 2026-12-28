import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';

typedef _MockHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this.handler);

  final _MockHandler handler;
  final List<RequestOptions> recordedRequests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    recordedRequests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('SourceHttpClient', () {
    test('loads primary URL with custom headers and decodes UTF-8', () async {
      final adapter = _FakeHttpClientAdapter((options) async {
        return ResponseBody.fromBytes(
          utf8.encode('<html><body><h1>Truyện Mẫu</h1></body></html>'),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      );

      final result = await client.fetch(
        const SourceEndpointConfig(
          baseUrl: 'https://primary.example.test',
          headers: {'Referer': 'https://primary.example.test/'},
        ),
        '/book/1',
      );

      expect(result.isOk, isTrue);
      expect(result.usedMirrorIndex, 0);
      expect(result.html, contains('Truyện Mẫu'));
      expect(
        adapter.recordedRequests.first.headers['Referer'],
        'https://primary.example.test/',
      );
    });

    test('falls back to mirror_urls when primary times out and decodes GBK', () async {
      final adapter = _FakeHttpClientAdapter((options) async {
        if (options.uri.host == 'dead-primary.example.test') {
          throw DioException.connectionTimeout(
            timeout: const Duration(milliseconds: 500),
            requestOptions: options,
          );
        }
        final gbkBytes = gbk.encode('<html><meta charset="gbk"><body>第一章 镜源成功</body></html>');
        return ResponseBody.fromBytes(
          gbkBytes,
          200,
          headers: {
            Headers.contentTypeHeader: ['text/html; charset=gbk'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      );

      final result = await client.fetch(
        const SourceEndpointConfig(
          baseUrl: 'https://dead-primary.example.test',
          mirrorUrls: ['https://mirror1.example.test'],
          charset: 'auto',
        ),
        '/chapter/1.html',
      );

      expect(result.isOk, isTrue);
      expect(result.usedMirrorIndex, 1);
      expect(result.url.host, 'mirror1.example.test');
      expect(result.html, contains('第一章 镜源成功'));
      expect(adapter.recordedRequests.length, 2);
    });

    test('flags Cloudflare 403 challenge immediately without bypassing', () async {
      final adapter = _FakeHttpClientAdapter((options) async {
        return ResponseBody.fromBytes(
          utf8.encode('<html><title>Just a moment...</title></html>'),
          403,
          headers: {
            'cf-mitigated': ['challenge'],
            Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          },
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      );

      final result = await client.fetch(
        const SourceEndpointConfig(
          baseUrl: 'https://cf-gated.example.test',
          mirrorUrls: ['https://mirror-unused.example.test'],
        ),
        '/book/42',
      );

      expect(result.isCloudflareBlocked, isTrue);
      expect(result.isOk, isFalse);
      expect(result.statusCode, 403);
      // Không thử spam mirror khi gặp CF challenge
      expect(adapter.recordedRequests.length, 1);
    });

    test('throws SourceFetchException when all endpoints fail', () async {
      final adapter = _FakeHttpClientAdapter((options) async {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'DNS failed',
        );
      });

      final dio = Dio()..httpClientAdapter = adapter;
      final client = SourceHttpClient(
        dio: dio,
        minIntervalPerDomain: Duration.zero,
      );

      await expectLater(
        () => client.fetch(
          const SourceEndpointConfig(
            baseUrl: 'https://down1.example.test',
            mirrorUrls: ['https://down2.example.test'],
          ),
          '/book/99',
        ),
        throwsA(isA<SourceFetchException>()),
      );
      expect(adapter.recordedRequests.length, 2);
    });
  });
}
