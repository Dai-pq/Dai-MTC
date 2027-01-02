import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/parser/source_http_client.dart';
import '../../core/parser/source_repo_manager.dart';
import '../../core/storage/cover_disk_cache.dart';
import '../../core/storage/providers.dart';

/// Hiển thị ảnh bìa truyện kèm header `Referer` / `User-Agent` theo cấu hình nguồn
/// (chống chặn hotlink 403), giới hạn `cacheWidth` tiết kiệm RAM (GĐ 12.1),
/// và tự động sử dụng/lưu disk cache cục bộ để hiển thị ảnh bìa khi đọc Offline (PERF-07).
class BookCoverImage extends ConsumerStatefulWidget {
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

  static String? resolveCoverUrl(
    String? rawCoverUrl,
    SourcePluginRecord? source,
  ) {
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
  ConsumerState<BookCoverImage> createState() => _BookCoverImageState();
}

class _BookCoverImageState extends ConsumerState<BookCoverImage> {
  String? _checkedUrl;
  File? _diskFile;
  String? _persistedTriggerUrl;

  void _syncDiskCache(String resolvedUrl, CoverDiskCache cache) {
    if (_checkedUrl == resolvedUrl) return;
    _checkedUrl = resolvedUrl;
    _persistedTriggerUrl = null;
    final quick = cache.peekCachedFileSync(resolvedUrl);
    _diskFile = quick;
    if (quick != null) return;

    unawaited(
      cache.getCachedFile(resolvedUrl).then((file) {
        if (!mounted || _checkedUrl != resolvedUrl || file == null) return;
        setState(() => _diskFile = file);
      }),
    );
  }

  void _schedulePersistToDisk(
    String resolvedUrl,
    Map<String, String> headers,
    CoverDiskCache cache,
  ) {
    if (_persistedTriggerUrl == resolvedUrl) return;
    _persistedTriggerUrl = resolvedUrl;
    unawaited(
      cache.fetchAndCache(resolvedUrl, headers: headers).then((file) {
        if (!mounted || _checkedUrl != resolvedUrl || file == null) return;
        if (_diskFile?.path != file.path) {
          setState(() => _diskFile = file);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.sourceId?.trim();
    final source = (id != null && id.isNotEmpty)
        ? ref.watch(sourceByIdMapProvider.select((map) => map[id]))
        : null;

    final resolvedUrl = BookCoverImage.resolveCoverUrl(widget.coverUrl, source);
    final placeholder = Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(widget.borderRadius),
      ),
      child: Icon(
        widget.placeholderIcon,
        size: widget.iconSize,
        color: Colors.white54,
      ),
    );

    if (resolvedUrl == null) {
      return placeholder;
    }

    final cache = ref.read(coverDiskCacheProvider);
    _syncDiskCache(resolvedUrl, cache);

    final cacheWidth = BookCoverImage.computeCacheWidth(
      widget.width,
      MediaQuery.devicePixelRatioOf(context),
    );

    final localFile = _diskFile;
    if (localFile != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: Image.file(
            localFile,
            fit: BoxFit.cover,
            cacheWidth: cacheWidth,
            errorBuilder: (_, __, ___) => placeholder,
          ),
        ),
      );
    }

    final headers = BookCoverImage.buildHeadersForSource(source);
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Image.network(
          resolvedUrl,
          fit: BoxFit.cover,
          headers: headers,
          cacheWidth: cacheWidth,
          frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
            if (frame != null || wasSynchronouslyLoaded) {
              _schedulePersistToDisk(resolvedUrl, headers, cache);
            }
            return child;
          },
          errorBuilder: (_, __, ___) => placeholder,
        ),
      ),
    );
  }
}
