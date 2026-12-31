import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Normalizes HTTP URLs for IDs without changing path case or query order.
String normalizeUrlForId(String rawUrl) {
  final trimmed = rawUrl.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return trimmed;
  }

  var path = uri.path;
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }

  // Uri also omits the default HTTP/HTTPS port when serializing.
  return uri
      .replace(
        scheme: uri.scheme.toLowerCase(),
        host: uri.host.toLowerCase(),
        path: path,
      )
      .removeFragment()
      .toString();
}

String stableShortHash(String input, {int hexLength = 16}) =>
    sha256.convert(utf8.encode(input)).toString().substring(0, hexLength);

String stableBookId(String sourceId, String url) =>
    'bk_${sourceId}_${stableShortHash('${sourceId.trim()}|${normalizeUrlForId(url)}')}';

String stableGlossaryId(String bookId, String src) =>
    'gl_${bookId}_${stableShortHash('${bookId.trim()}|${src.trim()}')}';

String stableLegadoSourceId(String hostSlug, String baseUrl) =>
    'legado_${hostSlug}_${stableShortHash(normalizeUrlForId(baseUrl))}';
