import 'package:flutter/foundation.dart' show kDebugMode;

class SecretRedactor {
  static String redact(String text, {String? activeKey}) {
    var out = text;
    final cleanKey = activeKey?.replaceAll(RegExp(r'\s+'), '') ?? '';
    if (cleanKey.isNotEmpty) {
      out = out.replaceAll(cleanKey, '[REDACTED]');
    }
    out = out.replaceAll(
      RegExp(r'Bearer\s+\S+', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    out = out.replaceAll(
      RegExp(r'x-goog-api-key\s*[:=]\s*\S+', caseSensitive: false),
      'x-goog-api-key: [REDACTED]',
    );
    out = out.replaceAll(RegExp(r'AIza[0-9A-Za-z_\-]{10,}'), '[REDACTED]');
    out = out.replaceAll(
      RegExp(r'sk-(?:proj-|or-v1-)?[0-9A-Za-z_\-]{10,}'),
      '[REDACTED]',
    );
    return out;
  }

  static bool isAllowedLoopbackHost(
    String host, {
    bool allowAndroidEmulatorHost = kDebugMode,
  }) {
    final normalized = host.toLowerCase();
    return normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '::1' ||
        (allowAndroidEmulatorHost && normalized == '10.0.2.2');
  }
}
