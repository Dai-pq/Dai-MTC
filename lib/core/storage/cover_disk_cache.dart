import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class CoverCacheStats {
  const CoverCacheStats({
    required this.fileCount,
    required this.totalBytes,
  });

  final int fileCount;
  final int totalBytes;
}

class CoverCacheCleanupResult {
  const CoverCacheCleanupResult({
    required this.deletedFiles,
    required this.freedBytes,
  });

  final int deletedFiles;
  final int freedBytes;
}

/// Bộ nhớ đệm ảnh bìa trên đĩa thuần Dart (0 thư viện ngoài, tương thích GPL-3.0, PERF-07):
/// - Lưu tệp đã xác thực magic-bytes ảnh thật tại `<dbDir>/cover_cache/<sha256>.img`.
/// - Giới hạn dung lượng tối đa mặc định **50 MB** theo LRU (`mtime`), chặn ảnh > 5 MB.
/// - Ghi atomic qua `.tmp` rồi rename; dedupe các yêu cầu tải trùng URL cùng lúc.
class CoverDiskCache {
  static const int defaultMaxTotalBytes = 50 * 1024 * 1024;
  static const int defaultMaxSingleFileBytes = 5 * 1024 * 1024;

  CoverDiskCache({
    Directory? customDirectory,
    Dio? dio,
    this.maxTotalBytes = defaultMaxTotalBytes,
    this.maxSingleFileBytes = defaultMaxSingleFileBytes,
  })  : _customDirectory = customDirectory,
        _dio = dio;

  final Directory? _customDirectory;
  final Dio? _dio;
  final int maxTotalBytes;
  final int maxSingleFileBytes;

  Directory? _cachedDir;
  final Map<String, Future<File?>> _inFlight = {};
  final Map<String, File> _memoryPathIndex = {};

  /// Băm SHA-256 URL thành tên tệp an toàn (không thể path traversal).
  static String cacheFileNameForUrl(String url) {
    final digest = sha256.convert(utf8.encode(url.trim())).toString();
    return '$digest.img';
  }

  /// Kiểm tra nhanh magic bytes để tránh cache trang HTML lỗi (403/503/Cloudflare).
  static bool looksLikeImageBytes(Uint8List bytes) {
    if (bytes.length < 12) return false;
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return true;
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    // GIF: GIF87a / GIF89a
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return true;
    }
    // WebP: RIFF....WEBP
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    // BMP: BM
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return true;
    }
    // AVIF / HEIF: ....ftyp
    if (bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return true;
    }
    return false;
  }

  Future<Directory?> resolveDirectory() async {
    if (kIsWeb) return null;
    if (_cachedDir != null) return _cachedDir;
    try {
      final Directory dir;
      if (_customDirectory != null) {
        dir = _customDirectory;
      } else {
        final String baseDir;
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
          sqfliteFfiInit();
          baseDir = await databaseFactoryFfi.getDatabasesPath();
        } else {
          baseDir = await sqflite.getDatabasesPath();
        }
        dir = Directory(p.join(baseDir, 'cover_cache'));
      }
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cachedDir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// Trả về tệp ảnh bìa đã lưu sẵn trên đĩa nếu tồn tại (0 mạng, phục vụ Offline tức thì).
  File? peekCachedFileSync(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final indexed = _memoryPathIndex[trimmed];
    if (indexed != null) {
      try {
        if (indexed.existsSync() && indexed.lengthSync() > 0) {
          return indexed;
        }
      } catch (_) {}
      _memoryPathIndex.remove(trimmed);
    }
    final dir = _cachedDir ?? _customDirectory;
    if (dir == null) return null;
    final file = File(p.join(dir.path, cacheFileNameForUrl(trimmed)));
    try {
      if (file.existsSync() && file.lengthSync() > 0) {
        _memoryPathIndex[trimmed] = file;
        return file;
      }
    } catch (_) {}
    return null;
  }

  /// Kiểm tra bất đồng bộ tệp ảnh bìa trên đĩa (tự khởi tạo thư mục cache nếu chưa mở).
  Future<File?> getCachedFile(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || kIsWeb) return null;
    final quick = peekCachedFileSync(trimmed);
    if (quick != null) return quick;

    final dir = await resolveDirectory();
    if (dir == null) return null;
    final file = File(p.join(dir.path, cacheFileNameForUrl(trimmed)));
    try {
      if (await file.exists() && await file.length() > 0) {
        _memoryPathIndex[trimmed] = file;
        return file;
      }
    } catch (_) {}
    return null;
  }

  /// Lưu trực tiếp byte ảnh vào đĩa (atomic `.tmp` -> rename) và kiểm tra trần LRU.
  Future<File?> putBytes(String url, Uint8List bytes) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || kIsWeb) return null;
    if (bytes.isEmpty || bytes.length > maxSingleFileBytes) return null;
    if (!looksLikeImageBytes(bytes)) return null;

    final dir = await resolveDirectory();
    if (dir == null) return null;

    final target = File(p.join(dir.path, cacheFileNameForUrl(trimmed)));
    final tmp = File(
      '${target.path}.tmp_${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      try {
        await tmp.rename(target.path);
      } on FileSystemException {
        if (await target.exists()) {
          await target.delete();
        }
        await tmp.rename(target.path);
      }
      _memoryPathIndex[trimmed] = target;
      await _evictLruIfNeeded(dir);
      return target;
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return null;
    }
  }

  /// Tải ảnh bìa từ mạng về lưu vào đĩa (có dedupe URL đang tải trùng nhau).
  Future<File?> fetchAndCache(
    String url, {
    Map<String, String> headers = const {},
    CancelToken? cancelToken,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || kIsWeb) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      return null;
    }

    final existing = await getCachedFile(trimmed);
    if (existing != null) return existing;

    final ongoing = _inFlight[trimmed];
    if (ongoing != null) return await ongoing;

    final future = _downloadAndStore(
      trimmed,
      headers: headers,
      cancelToken: cancelToken,
    );
    _inFlight[trimmed] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[trimmed], future)) {
        // ignore: unawaited_futures
        _inFlight.remove(trimmed);
      }
    }
  }

  Future<File?> _downloadAndStore(
    String url, {
    required Map<String, String> headers,
    CancelToken? cancelToken,
  }) async {
    final client = _dio;
    if (client == null) return null;
    try {
      final resp = await client.get<List<int>>(
        url,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 15),
          validateStatus: (code) => code != null && code >= 200 && code < 300,
        ),
      );
      final data = resp.data;
      if (data == null || data.isEmpty || data.length > maxSingleFileBytes) {
        return null;
      }
      final bytes = data is Uint8List ? data : Uint8List.fromList(data);
      return await putBytes(url, bytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> _evictLruIfNeeded(Directory dir) async {
    if (maxTotalBytes <= 0) return;
    final entries = <({File file, int size, DateTime modified})>[];
    var total = 0;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        if (!entity.path.endsWith('.img')) continue;
        try {
          final stat = await entity.stat();
          total += stat.size;
          entries.add(
            (file: entity, size: stat.size, modified: stat.modified),
          );
        } catch (_) {}
      }
    } catch (_) {
      return;
    }
    if (total <= maxTotalBytes) return;

    // Xóa cũ nhất trước cho tới khi tổng dung lượng <= 85% trần để tránh dọn liên tục.
    entries.sort((a, b) => a.modified.compareTo(b.modified));
    final targetLimit = (maxTotalBytes * 0.85).round();
    for (final entry in entries) {
      if (total <= targetLimit) break;
      try {
        await entry.file.delete();
        total -= entry.size;
        _memoryPathIndex.removeWhere((_, f) => f.path == entry.file.path);
      } catch (_) {}
    }
  }

  Future<CoverCacheStats> getStats() async {
    final dir = await resolveDirectory();
    if (dir == null) {
      return const CoverCacheStats(fileCount: 0, totalBytes: 0);
    }
    var count = 0;
    var total = 0;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.img')) continue;
        try {
          total += await entity.length();
          count++;
        } catch (_) {}
      }
    } catch (_) {}
    return CoverCacheStats(fileCount: count, totalBytes: total);
  }

  Future<CoverCacheCleanupResult> clearAll() async {
    _memoryPathIndex.clear();
    final dir = await resolveDirectory();
    if (dir == null) {
      return const CoverCacheCleanupResult(deletedFiles: 0, freedBytes: 0);
    }
    var deleted = 0;
    var freed = 0;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          final size = await entity.length();
          await entity.delete();
          deleted++;
          freed += size;
        } catch (_) {}
      }
    } catch (_) {}
    return CoverCacheCleanupResult(deletedFiles: deleted, freedBytes: freed);
  }
}
