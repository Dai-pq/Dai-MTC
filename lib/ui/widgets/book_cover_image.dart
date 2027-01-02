import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/parser/source_http_client.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/storage/providers.dart';

/// Hiển thị ảnh bìa truyện kèm header `Referer` / `User-Agent` theo cấu hình nguồn
/// (chống chặn hotlink 403) và giới hạn `cacheWidth` tiết kiệm RAM (GĐ 12.1).
class BookCoverImage extends ConsumerWidget {
  const BookCoverImage({
    required this.coverUrl,
    this.sourceId,
    this.width = 48,
    this.height = 64,
    this.borderRadius = 6,
    this.placeholderIcon = Icons.menu_book,
    this.iconSize = 24,
    super.key,
  });

  final String? coverUrl;
  final String? sourceId;
  final double width;
  final double height;
  final double borderRadius;
  final IconData placeholderIcon;
  final double iconSize;

  static int computeCacheWidth(
    double logicalWidth,
    double devicePixelRatio,
  ) {
    final safeDpr = devicePixelRatio.isFinite && devicePixelRatio > 0
        ? devicePixelRatio.clamp(1.0, 3.0)
        : 1.0;
    final safeWidth = logicalWidth.isFinite && logicalWidth > 0
        ? logicalWidth
        : 48.0;
    final scaled = safeWidth * safeDpr;
    if (!scaled.isFinite || scaled <= 0) return 1;
    return scaled.round().clamp(1, 4096);
  }

  static Map<String, String> buildHeadersForSource(SourcePluginRecord? source) {
    final headers = <String, String>{
      'User-Agent': SourceHttpClient.defaultUserAgent,
    };
    if (source == null) return headers;
    for (final entry in source.headers.entries) {
      if (entry.value.trim().isNotEmpty) {
        headers[entry.key] = entry.value;
      }
    }
    final hasReferer =
        headers.keys.any((k) => k.toLowerCase() == 'referer');
    if (!hasReferer && source.baseUrl.startsWith('http')) {
      headers['Referer'] = source.baseUrl;
    }
    return headers;
  }

  static String? resolveCoverUrl(String? rawCoverUrl, SourcePluginRecord? source) {
    final trimmed = rawCoverUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    if (source != null && source.baseUrl.startsWith('http')) {
      final base = Uri.tryParse(source.baseUrl);
      if (base != null) {
        return base.resolve(trimmed).toString();
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = sourceId?.trim();
    final source = (id != null && id.isNotEmpty)
        ? ref.watch(sourceByIdMapProvider.select((map) => map[id]))
        : null;

    final resolvedUrl = resolveCoverUrl(coverUrl, source);
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(placeholderIcon, size: iconSize, color: Colors.white54),
    );

    if (resolvedUrl == null) {
      return placeholder;
    }

    final cacheWidth = computeCacheWidth(
      width,
      MediaQuery.devicePixelRatioOf(context),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: width,
        height: height,
        child: Image.network(
          resolvedUrl,
          fit: BoxFit.cover,
          headers: buildHeadersForSource(source),
          cacheWidth: cacheWidth,
          errorBuilder: (_, __, ___) => placeholder,
        ),
      ),
    );
  }
}
