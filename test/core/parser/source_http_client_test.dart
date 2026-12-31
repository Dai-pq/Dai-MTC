import 'dart:async';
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

_FakeHttpClientAdapter _successfulAdapter() {
  return _FakeHttpClientAdapter((_) async {
    return ResponseBody.fromString(
      '<html><body>Sample</body></html>',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  });
}

void main() {
  group('SourceHttpClient', () {
    for (final baseUrl in [
      'file:///etc/passwd',
      'ftp://source.example.invalid',
      'https://',
      'https://[broken',
    ]) {
      test('rejects invalid base URL before sending: $baseUrl', () async {
        final adapter = _successfulAdapter();
        final client = SourceHttpClient(
          dio: Dio()..httpClientAdapter = adapter,
          minIntervalPerDomain: Duration.zero,
        );

        await expectLater(
          client.fetch(SourceEndpointConfig(baseUrl: baseUrl), '/book'),
          throwsA(isA<SourceFetchException>()),
        );
        expect(adapter.recordedRequests, isEmpty);
      });
    }

    for (final path in ['file:///etc/passwd', 'https://[broken']) {
      test('rejects invalid absolute request URL: $path', () async {
        final adapter = _successfulAdapter();
        final client = SourceHttpClient(
          dio: Dio()..httpClientAdapter = adapter,
          minIntervalPerDomain: Duration.zero,
        );

        await expectLater(
          client.fetch(
            const SourceEndpointConfig(baseUrl: 'https://source.example.invalid'),
            path,
          ),
          throwsA(isA<SourceFetchException>()),
        );
        expect(adapter.recordedRequests, isEmpty);
      });
    }

    test('rejects invalid mirrors before sending a request', () async {
      final adapter = _successfulAdapter();
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: Duration.zero,
      );

      await expectLater(
        client.fetch(
          const SourceEndpointConfig(
            baseUrl: 'https://source.example.invalid',
            mirrorUrls: ['file:///etc/passwd'],
          ),
          '/book',
        ),
        throwsA(isA<SourceFetchException>()),
      );
      expect(adapter.recordedRequests, isEmpty);
    });

    test('rejects content-length above 10 MB before reading the body', () async {
      var cancelled = false;
      final controller = StreamController<Uint8List>(
        onCancel: () {
          cancelled = true;
        },
      );
      addTearDown(() async {
        if (!controller.isClosed) await controller.close();
      });
      final adapter = _FakeHttpClientAdapter((_) async {
        return ResponseBody(controller.stream, 200, headers: {
          Headers.contentLengthHeader: [
            '${SourceHttpClient.maxResponseBytes + 1}',
          ],
        });
      });
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: Duration.zero,
      );

      await expectLater(
        client.fetch(
          const SourceEndpointConfig(baseUrl: 'https://source.example.invalid'),
          '/large',
        ),
        throwsA(isA<SourceFetchException>().having(
          (error) => error.message,
          'message',
          'Phản hồi từ nguồn vượt quá giới hạn 10 MB.',
        )),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cancelled, isTrue);
    });

    test('cancels chunked response as soon as body exceeds 10 MB', () async {
      var cancelled = false;
      Stream<Uint8List> body() async* {
        try {
          final chunk = Uint8List(SourceHttpClient.maxResponseBytes ~/ 2);
          yield chunk;
          yield chunk;
          yield Uint8List(1);
          fail('The oversized response should have been cancelled');
        } finally {
          cancelled = true;
        }
      }
      final adapter = _FakeHttpClientAdapter((_) async {
        return ResponseBody(body(), 200);
      });
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: Duration.zero,
      );

      await expectLater(
        client.fetch(
          const SourceEndpointConfig(baseUrl: 'https://source.example.invalid'),
          '/large',
        ),
        throwsA(isA<SourceFetchException>()),
      );
      expect(cancelled, isTrue);
    });

    for (final status in [500, 502, 503, 504]) {
      test('falls back to mirror for non-Cloudflare HTTP $status', () async {
        final adapter = _FakeHttpClientAdapter((options) async {
          return ResponseBody.fromString(
            '<p>Sample</p>',
            options.uri.host == 'primary.example.invalid' ? status : 200,
          );
        });
        final client = SourceHttpClient(
          dio: Dio()..httpClientAdapter = adapter,
          minIntervalPerDomain: Duration.zero,
        );

        final result = await client.fetch(
          const SourceEndpointConfig(
            baseUrl: 'https://primary.example.invalid',
            mirrorUrls: ['https://mirror.example.invalid'],
          ),
          'https://primary.example.invalid/chapter/1?part=2',
        );

        expect(result.isOk, isTrue);
        expect(result.usedMirrorIndex, 1);
        expect(result.url.toString(),
            'https://mirror.example.invalid/chapter/1?part=2');
        expect(adapter.recordedRequests, hasLength(2));
      });
    }

    test('returns Cloudflare 503 immediately without trying mirrors', () async {
      final adapter = _FakeHttpClientAdapter((_) async {
        return ResponseBody.fromString('Just a moment...', 503);
      });
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: Duration.zero,
      );

      final result = await client.fetch(
        const SourceEndpointConfig(
          baseUrl: 'https://primary.example.invalid',
          mirrorUrls: ['https://mirror.example.invalid'],
        ),
        '/chapter',
      );

      expect(result.isCloudflareBlocked, isTrue);
      expect(result.statusCode, 503);
      expect(adapter.recordedRequests, hasLength(1));
    });

    test('passes sourceLang through to decode undeclared Chinese GBK', () async {
      // Fewer than six replacement characters: only the zh hint triggers GBK.
      const html = '<p>中文</p>';
      final adapter = _FakeHttpClientAdapter((_) async {
        return ResponseBody.fromBytes(gbk.encode(html), 200);
      });
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: Duration.zero,
      );

      final result = await client.fetch(
        const SourceEndpointConfig(
          baseUrl: 'https://source.example.invalid',
          sourceLang: 'zh',
        ),
        '/chapter',
      );

      expect(result.html, html);
    });

    test('spaces sequential requests using the injected monotonic clock', () async {
      const interval = Duration(milliseconds: 1000);
      var elapsed = Duration.zero;
      final waits = <Duration>[];
      final adapter = _successfulAdapter();
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: interval,
        elapsedProvider: () => elapsed,
        delayFn: (duration) async {
          waits.add(duration);
          elapsed += duration;
        },
      );
      const config = SourceEndpointConfig(
        baseUrl: 'https://source.example.invalid',
      );

      await client.fetch(config, '/first');
      expect(waits, isEmpty);
      await client.fetch(config, '/second');

      expect(waits, [interval]);
      expect(elapsed, interval);
      expect(adapter.recordedRequests, hasLength(2));
    });

    test('reserves distinct slots for two parallel requests to one host', () async {
      const interval = Duration(milliseconds: 1000);
      var elapsed = Duration.zero;
      final waits = <Duration>[];
      final pendingDelays = <Completer<void>>[];
      final adapter = _successfulAdapter();
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: interval,
        elapsedProvider: () => elapsed,
        delayFn: (duration) {
          waits.add(duration);
          final pending = Completer<void>();
          pendingDelays.add(pending);
          return pending.future;
        },
      );
      const config = SourceEndpointConfig(
        baseUrl: 'https://source.example.invalid',
      );
      await client.fetch(config, '/seed');

      final first = client.fetch(config, '/first');
      final second = client.fetch(config, '/second');
      final results = Future.wait([first, second]);
      expect(waits, [interval, interval * 2]);
      expect(adapter.recordedRequests, hasLength(1));

      elapsed = interval;
      pendingDelays[0].complete();
      expect((await first).isOk, isTrue);
      expect(adapter.recordedRequests, hasLength(2));
      expect(adapter.recordedRequests.last.uri.path, '/first');

      elapsed = interval * 2;
      pendingDelays[1].complete();
      expect((await results).every((result) => result.isOk), isTrue);
      expect(adapter.recordedRequests.map((request) => request.uri.path), [
        '/seed',
        '/first',
        '/second',
      ]);
    });

    test('keeps waits bounded using only elapsed time and accepts expired slots', () async {
      const interval = Duration(seconds: 1);
      var elapsed = const Duration(hours: 2);
      final waits = <Duration>[];
      final adapter = _successfulAdapter();
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: interval,
        elapsedProvider: () => elapsed,
        delayFn: (duration) async {
          waits.add(duration);
          elapsed += duration;
        },
      );
      const config = SourceEndpointConfig(
        baseUrl: 'https://source.example.invalid',
      );

      await client.fetch(config, '/first');
      elapsed += const Duration(milliseconds: 250);
      await client.fetch(config, '/second');
      elapsed += const Duration(hours: 2);
      await client.fetch(config, '/after-idle');
      expect(waits, [const Duration(milliseconds: 750)]);
      elapsed += const Duration(milliseconds: 200);
      await client.fetch(config, '/fourth');
      elapsed += interval;
      await client.fetch(config, '/at-next-slot');

      expect(waits, [
        const Duration(milliseconds: 750),
        const Duration(milliseconds: 800),
      ]);
      expect(
        waits.every((wait) => wait > Duration.zero && wait <= interval),
        isTrue,
      );
      expect(adapter.recordedRequests, hasLength(5));
    });

    test('a queued request does not block a different host', () async {
      const interval = Duration(seconds: 1);
      var elapsed = Duration.zero;
      final waits = <Duration>[];
      final pending = Completer<void>();
      final adapter = _successfulAdapter();
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: interval,
        elapsedProvider: () => elapsed,
        delayFn: (duration) {
          waits.add(duration);
          return pending.future;
        },
      );
      const firstHost = SourceEndpointConfig(
        baseUrl: 'https://first.example.invalid',
      );
      const secondHost = SourceEndpointConfig(
        baseUrl: 'https://second.example.invalid',
      );
      await client.fetch(firstHost, '/seed');
      final queued = client.fetch(firstHost, '/queued');

      expect((await client.fetch(secondHost, '/independent')).isOk, isTrue);
      expect(waits, [interval]);
      expect(adapter.recordedRequests, hasLength(2));
      expect(adapter.recordedRequests.last.uri.host, 'second.example.invalid');

      elapsed = interval;
      pending.complete();
      expect((await queued).isOk, isTrue);
      expect(adapter.recordedRequests, hasLength(3));
    });

    test('a zero interval bypasses the clock and delay providers', () async {
      final adapter = _successfulAdapter();
      final client = SourceHttpClient(
        dio: Dio()..httpClientAdapter = adapter,
        minIntervalPerDomain: Duration.zero,
        elapsedProvider: () => throw StateError('Clock should not be read'),
        delayFn: (_) => throw StateError('Delay should not be used'),
      );
      const config = SourceEndpointConfig(
        baseUrl: 'https://source.example.invalid',
      );

      final results = await Future.wait([
        client.fetch(config, '/first'),
        client.fetch(config, '/second'),
      ]);

      expect(results.every((result) => result.isOk), isTrue);
      expect(adapter.recordedRequests, hasLength(2));
    });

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
