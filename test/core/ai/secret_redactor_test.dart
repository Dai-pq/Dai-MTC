import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/secret_redactor.dart';

void main() {
  group('SecretRedactor.redact', () {
    for (final key in [
      'AIza0123456789_example',
      'sk-0123456789_example',
      'sk-proj-0123456789_example',
      'sk-or-v1-0123456789_example',
    ]) {
      test('redacts $key without an active key', () {
        expect(SecretRedactor.redact('Invalid $key'), 'Invalid [REDACTED]');
      });
    }

    test('redacts Bearer and Google headers case insensitively', () {
      expect(
        SecretRedactor.redact('bEaReR token123\nX-Goog-Api-Key = google123'),
        'Bearer [REDACTED]\nx-goog-api-key: [REDACTED]',
      );
      expect(
        SecretRedactor.redact('x-goog-api-key: token456'),
        'x-goog-api-key: [REDACTED]',
      );
    });

    test('sanitizes active key whitespace and replaces every occurrence', () {
      expect(
        SecretRedactor.redact('custom123 custom123', activeKey: ' custom\n123 '),
        '[REDACTED] [REDACTED]',
      );
    });

    test('leaves ordinary text intact with null or blank active keys', () {
      expect(SecretRedactor.redact('Network unavailable'), 'Network unavailable');
      expect(
        SecretRedactor.redact('Network unavailable', activeKey: ' \n\t'),
        'Network unavailable',
      );
    });
  });

  test('allows loopback and restricts the Android emulator host to debug', () {
    for (final host in ['localhost', 'LOCALHOST', '127.0.0.1', '::1']) {
      expect(
        SecretRedactor.isAllowedLoopbackHost(
          host,
          allowAndroidEmulatorHost: false,
        ),
        isTrue,
      );
    }
    for (final allow in [false, true]) {
      expect(
        SecretRedactor.isAllowedLoopbackHost(
          '10.0.2.2',
          allowAndroidEmulatorHost: allow,
        ),
        allow,
      );
      for (final host in ['10.0.2.3', '192.168.1.1', 'example.invalid', '']) {
        expect(
          SecretRedactor.isAllowedLoopbackHost(
            host,
            allowAndroidEmulatorHost: allow,
          ),
          isFalse,
        );
      }
    }
  });
}
