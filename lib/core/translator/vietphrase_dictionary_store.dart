import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'simple_zip_reader.dart';
import 'vietphrase_engine.dart';

enum VietPhraseLayer {
  names('names.txt', 'Names.txt (Tên riêng)'),
  luatNhan('luatnhan.txt', 'LuatNhan.txt (Luật Nhân {0})'),
  vietPhrase('vietphrase.txt', 'VietPhrase.txt (Cụm từ)'),
  hanViet('hanviet.txt', 'ChinesePhienAmWords.txt (Hán-Việt đơn)');

  const VietPhraseLayer(this.fileName, this.displayLabel);

  final String fileName;
  final String displayLabel;
}

class VietPhraseDictionaryStats {
  const VietPhraseDictionaryStats({
    required this.namesCount,
    this.luatNhanCount = 0,
    required this.vietPhraseCount,
    required this.hanVietCount,
  });

  final int namesCount;
  final int luatNhanCount;
  final int vietPhraseCount;
  final int hanVietCount;

  int get total => namesCount + luatNhanCount + vietPhraseCount + hanVietCount;
}

class VietPhraseZipImportResult {
  const VietPhraseZipImportResult({
    required this.namesCount,
    required this.luatNhanCount,
    required this.vietPhraseCount,
    required this.hanVietCount,
    required this.importedFiles,
  });

  final int namesCount;
  final int luatNhanCount;
  final int vietPhraseCount;
  final int hanVietCount;
  final List<String> importedFiles;

  int get totalEntries =>
      namesCount + luatNhanCount + vietPhraseCount + hanVietCount;
}

class _CachedDictEntry {
  const _CachedDictEntry({
    required this.fingerprint,
    required this.dictionary,
  });

  final String fingerprint;
  final VietPhraseDictionary dictionary;
}

/// Quản lý lưu/nạp bộ từ điển VietPhrase/Luật Nhân cục bộ (0 dependency ngoài, GPL-3.0).
/// - Parse từ điển chạy trong `Isolate.run` và có trần dung lượng tránh OOM (SEC-05).
/// - Cache `VietPhraseDictionary` trong RAM theo `(mtime, size)` để đọc/treo máy hàng trăm
///   chương không phải nạp lại từ ổ đĩa mỗi chương (PERF-06).
/// - Hỗ trợ nạp từng file `.txt`, gói `.zip` cục bộ, hoặc tải trực tiếp từ URL `.txt`/`.zip`.
class VietPhraseDictionaryStore {
  static const int maxLayerFileBytes = 25 * 1024 * 1024;
  static const int maxZipFileBytes = 30 * 1024 * 1024;

  static final Map<String, _CachedDictEntry> _ramCache = {};

  VietPhraseDictionaryStore({
    Directory? customDirectory,
    this.maxFileBytes = maxLayerFileBytes,
    this.maxZipBytes = maxZipFileBytes,
  }) : _customDirectory = customDirectory;

  final Directory? _customDirectory;
  final int maxFileBytes;
  final int maxZipBytes;

  Future<Directory> _resolveDir() async {
    if (_customDirectory != null) {
      if (!await _customDirectory.exists()) {
        await _customDirectory.create(recursive: true);
      }
      return _customDirectory;
    }
    final String baseDir;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      baseDir = await databaseFactoryFfi.getDatabasesPath();
    } else {
      baseDir = await sqflite.getDatabasesPath();
    }
    final dir = Directory(p.join(baseDir, 'vietphrase_dicts'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Trả về thư mục lưu bộ từ điển cục bộ của ứng dụng (tạo nếu chưa tồn tại).
  Future<Directory> resolveDirectory() => _resolveDir();

  /// Xóa bộ nhớ đệm Trie trong RAM của thư mục hiện tại (hoặc toàn bộ nếu chưa gắn thư mục).
  Future<void> invalidateCache() async {
    final dir = await _resolveDir();
    _ramCache.remove(dir.path);
  }

  static void clearGlobalRamCache() => _ramCache.clear();

  Future<String> _computeFingerprint(Directory dir) async {
    final parts = <String>[];
    for (final layer in VietPhraseLayer.values) {
      final file = File(p.join(dir.path, layer.fileName));
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) {
        parts.add('${layer.fileName}:0:0');
      } else {
        parts.add(
          '${layer.fileName}:${stat.size}:${stat.modified.microsecondsSinceEpoch}',
        );
      }
    }
    return parts.join('|');
  }

  /// Đọc tệp từ điển và parse trên Isolate riêng, chặn tệp vượt quá [maxFileBytes].
  Future<int> saveLayerFile(VietPhraseLayer layer, String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FormatException('Không tìm thấy tệp từ điển: $filePath');
    }
    final byteLen = await file.length();
    if (byteLen > maxFileBytes) {
      final limitMb = (maxFileBytes / (1024 * 1024)).toStringAsFixed(0);
      throw FormatException(
        'Tệp từ điển vượt quá giới hạn $limitMb MB. Hãy tách nhỏ hoặc lọc bớt mục thừa.',
      );
    }
    final rawText = await Isolate.run(() => File(filePath).readAsStringSync());
    return saveLayerText(layer, rawText);
  }

  Future<int> saveLayerText(VietPhraseLayer layer, String rawText) async {
    final byteLen = utf8.encode(rawText).length;
    if (byteLen > maxFileBytes) {
      final limitMb = (maxFileBytes / (1024 * 1024)).toStringAsFixed(0);
      throw FormatException(
        'Nội dung từ điển vượt quá giới hạn $limitMb MB.',
      );
    }
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, layer.fileName));
    await file.writeAsString(rawText);
    _ramCache.remove(dir.path);

    if (layer == VietPhraseLayer.luatNhan) {
      return Isolate.run(
        () => VietPhraseDictionary.parseLuatNhanText(rawText).length,
      );
    }
    return Isolate.run(
      () => VietPhraseDictionary.parseKeyValueText(rawText).length,
    );
  }

  /// Thêm hoặc cập nhật nhanh 1 mục `key=value` vào tệp từ điển cục bộ mà bảo toàn
  /// toàn bộ các dòng và chú thích hiện có, đồng thời xóa cache Trie trong RAM.
  Future<void> upsertSingleEntry(
    VietPhraseLayer layer,
    String rawKey,
    String rawValue,
  ) async {
    final key = rawKey.trim();
    final value = rawValue.trim();
    if (key.isEmpty ||
        key.contains('\n') ||
        key.contains('\r') ||
        key.contains('=')) {
      throw const FormatException(
        'Từ gốc không hợp lệ (không được rỗng hoặc chứa "=" / xuống dòng).',
      );
    }
    if (value.isEmpty || value.contains('\n') || value.contains('\r')) {
      throw const FormatException(
        'Nghĩa tiếng Việt không hợp lệ (không được rỗng hoặc chứa xuống dòng).',
      );
    }
    if (layer == VietPhraseLayer.luatNhan &&
        LuatNhanRule.tryParse(key, value) == null) {
      throw const FormatException(
        'Mẫu Luật Nhân phải chứa ít nhất 1 biến {0}..{2} kèm chữ cố định.',
      );
    }

    final dir = await _resolveDir();
    final file = File(p.join(dir.path, layer.fileName));
    var existing = '';
    if (await file.exists()) {
      existing = await file.readAsString();
    }
    final hadBom = existing.startsWith('\uFEFF');
    final body = hadBom ? existing.substring(1) : existing;
    final lines = body.isEmpty ? <String>[] : body.split(RegExp(r'\r?\n'));
    // Xóa dòng rỗng cuối thừa do split để không tăng dòng trống sau nhiều lần thêm.
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    var replaced = false;
    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed.isEmpty ||
          trimmed.startsWith('#') ||
          trimmed.startsWith('//')) {
        continue;
      }
      final eq = trimmed.indexOf('=');
      if (eq > 0 && trimmed.substring(0, eq).trim() == key) {
        lines[i] = '$key=$value';
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      lines.add('$key=$value');
    }

    final updated = '${hadBom ? '\uFEFF' : ''}${lines.join('\n')}\n';
    if (utf8.encode(updated).length > maxFileBytes) {
      final limitMb = (maxFileBytes / (1024 * 1024)).toStringAsFixed(0);
      throw FormatException('Nội dung từ điển vượt quá giới hạn $limitMb MB.');
    }
    await file.writeAsString(updated);
    _ramCache.remove(dir.path);
  }

  /// Đọc danh sách mục `key -> value` của 1 tầng từ điển (dùng `Isolate.run` khi tệp >= 64 KB).
  Future<List<MapEntry<String, String>>> loadLayerEntries(
    VietPhraseLayer layer,
  ) async {
    final raw = await readLayerText(layer);
    if (raw.trim().isEmpty) return const [];
    final isLuatNhan = layer == VietPhraseLayer.luatNhan;
    Map<String, String> parseSync(String text) => isLuatNhan
        ? VietPhraseDictionary.parseLuatNhanText(text, firstMeaningOnly: false)
        : VietPhraseDictionary.parseKeyValueText(text, firstMeaningOnly: false);

    final parsed = raw.length >= 64 * 1024
        ? await Isolate.run(() => parseSync(raw))
        : parseSync(raw);
    return parsed.entries.toList();
  }

  /// Xóa đúng 1 mục theo `key` trong tầng từ điển mà vẫn bảo toàn các dòng & comment khác.
  Future<bool> deleteSingleEntry(VietPhraseLayer layer, String rawKey) async {
    final key = rawKey.trim();
    if (key.isEmpty) return false;
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, layer.fileName));
    if (!await file.exists()) return false;

    final existing = await file.readAsString();
    final hadBom = existing.startsWith('\uFEFF');
    final body = hadBom ? existing.substring(1) : existing;
    final lines = body.isEmpty ? <String>[] : body.split(RegExp(r'\r?\n'));
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    var removed = false;
    final kept = <String>[];
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty &&
          !trimmed.startsWith('#') &&
          !trimmed.startsWith('//')) {
        final eq = trimmed.indexOf('=');
        if (eq > 0 && trimmed.substring(0, eq).trim() == key) {
          removed = true;
          continue;
        }
      }
      kept.add(line);
    }

    if (!removed) return false;
    final updated = kept.isEmpty
        ? ''
        : '${hadBom ? '\uFEFF' : ''}${kept.join('\n')}\n';
    await file.writeAsString(updated);
    _ramCache.remove(dir.path);
    return true;
  }

  /// Giải nén gói `.zip` từ bytes (trên Isolate riêng) và tự nhận diện 4 lớp từ điển chuẩn.
  Future<VietPhraseZipImportResult> importZipBytes(Uint8List zipBytes) async {
    if (zipBytes.length > maxZipBytes) {
      final limitMb = (maxZipBytes / (1024 * 1024)).toStringAsFixed(0);
      throw FormatException('Gói ZIP vượt quá giới hạn $limitMb MB.');
    }
    final maxEntry = maxFileBytes;
    final extracted = await Isolate.run(
      () => SimpleZipReader.extractFiles(
        zipBytes,
        maxEntryBytes: maxEntry,
      ),
    );

    final matched = <VietPhraseLayer, ({String name, Uint8List bytes})>{};
    for (final entry in extracted.entries) {
      final base = p.basename(entry.key).toLowerCase();
      VietPhraseLayer? layer;
      if (base == 'names.txt' ||
          (base == 'names2.txt' && !matched.containsKey(VietPhraseLayer.names))) {
        layer = VietPhraseLayer.names;
      } else if (base == 'luatnhan.txt') {
        layer = VietPhraseLayer.luatNhan;
      } else if (base == 'vietphrase.txt') {
        layer = VietPhraseLayer.vietPhrase;
      } else if (base == 'chinesephienamwords.txt' ||
          base == 'hanviet.txt' ||
          base == 'phienam.txt') {
        layer = VietPhraseLayer.hanViet;
      }
      if (layer != null) {
        matched[layer] = (name: entry.key, bytes: entry.value);
      }
    }

    if (matched.isEmpty) {
      throw const FormatException(
        'Không tìm thấy tệp từ điển hợp lệ trong gói ZIP '
        '(cần ít nhất 1 tệp: Names.txt, LuatNhan.txt, VietPhrase.txt hoặc ChinesePhienAmWords.txt).',
      );
    }

    var namesCount = 0;
    var luatNhanCount = 0;
    var vietPhraseCount = 0;
    var hanVietCount = 0;
    final importedFiles = <String>[];

    for (final entry in matched.entries) {
      final text = utf8.decode(entry.value.bytes, allowMalformed: true);
      final count = await saveLayerText(entry.key, text);
      importedFiles.add(entry.value.name);
      switch (entry.key) {
        case VietPhraseLayer.names:
          namesCount = count;
        case VietPhraseLayer.luatNhan:
          luatNhanCount = count;
        case VietPhraseLayer.vietPhrase:
          vietPhraseCount = count;
        case VietPhraseLayer.hanViet:
          hanVietCount = count;
      }
    }

    return VietPhraseZipImportResult(
      namesCount: namesCount,
      luatNhanCount: luatNhanCount,
      vietPhraseCount: vietPhraseCount,
      hanVietCount: hanVietCount,
      importedFiles: importedFiles,
    );
  }

  Future<VietPhraseZipImportResult> importZipFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FormatException('Không tìm thấy tệp ZIP: $filePath');
    }
    final byteLen = await file.length();
    if (byteLen > maxZipBytes) {
      final limitMb = (maxZipBytes / (1024 * 1024)).toStringAsFixed(0);
      throw FormatException('Gói ZIP vượt quá giới hạn $limitMb MB.');
    }
    final bytes = await file.readAsBytes();
    return importZipBytes(bytes);
  }

  /// Tải tệp `.txt` hoặc gói `.zip` từ URL (`http://` / `https://`) và tự nhập vào kho cục bộ.
  Future<({int totalEntries, List<String> importedFiles})> importFromUrl(
    String rawUrl, {
    VietPhraseLayer? targetLayer,
    Dio? dio,
  }) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException(
        'URL từ điển không hợp lệ (chỉ hỗ trợ http:// hoặc https://).',
      );
    }

    final client = dio ?? Dio();
    final ownsClient = dio == null;
    try {
      final resp = await client.get<List<int>>(
        uri.toString(),
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 45),
          sendTimeout: const Duration(seconds: 15),
        ),
      );
      final rawBytes = resp.data;
      if (rawBytes == null || rawBytes.isEmpty) {
        throw const FormatException('Tệp tải về từ URL bị rỗng.');
      }
      final bytes = Uint8List.fromList(rawBytes);
      if (bytes.length > maxZipBytes) {
        final limitMb = (maxZipBytes / (1024 * 1024)).toStringAsFixed(0);
        throw FormatException('Tệp tải về vượt quá giới hạn $limitMb MB.');
      }

      if (SimpleZipReader.isZipBytes(bytes)) {
        final zipRes = await importZipBytes(bytes);
        return (
          totalEntries: zipRes.totalEntries,
          importedFiles: zipRes.importedFiles,
        );
      }

      final layer = targetLayer ?? _guessLayerFromUrl(uri) ?? VietPhraseLayer.vietPhrase;
      final text = utf8.decode(bytes, allowMalformed: true);
      final count = await saveLayerText(layer, text);
      return (totalEntries: count, importedFiles: [layer.fileName]);
    } finally {
      if (ownsClient) client.close();
    }
  }

  static VietPhraseLayer? _guessLayerFromUrl(Uri uri) {
    final name = uri.pathSegments.isEmpty
        ? ''
        : uri.pathSegments.last.toLowerCase();
    if (name.contains('name')) return VietPhraseLayer.names;
    if (name.contains('luatnhan')) return VietPhraseLayer.luatNhan;
    if (name.contains('phienam') || name.contains('hanviet')) {
      return VietPhraseLayer.hanViet;
    }
    if (name.contains('vietphrase')) return VietPhraseLayer.vietPhrase;
    return null;
  }

  Future<String> readLayerText(VietPhraseLayer layer) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, layer.fileName));
    if (!await file.exists()) return '';
    return file.readAsString();
  }

  Future<VietPhraseDictionary> loadDictionary() async {
    final dir = await _resolveDir();
    final fingerprint = await _computeFingerprint(dir);
    final cached = _ramCache[dir.path];
    if (cached != null && cached.fingerprint == fingerprint) {
      return cached.dictionary;
    }

    final namesRaw = await readLayerText(VietPhraseLayer.names);
    final lnRaw = await readLayerText(VietPhraseLayer.luatNhan);
    final vpRaw = await readLayerText(VietPhraseLayer.vietPhrase);
    final hvRaw = await readLayerText(VietPhraseLayer.hanViet);
    final totalChars =
        namesRaw.length + lnRaw.length + vpRaw.length + hvRaw.length;
    final VietPhraseDictionary dict;
    if (totalChars == 0) {
      dict = VietPhraseDictionary();
    } else if (totalChars < 64 * 1024) {
      dict = VietPhraseDictionary(
        names: VietPhraseDictionary.parseKeyValueText(namesRaw),
        luatNhan: VietPhraseDictionary.parseLuatNhanText(lnRaw),
        vietPhrase: VietPhraseDictionary.parseKeyValueText(vpRaw),
        hanViet: VietPhraseDictionary.parseKeyValueText(hvRaw),
      );
    } else {
      dict = await Isolate.run(
        () => VietPhraseDictionary(
          names: VietPhraseDictionary.parseKeyValueText(namesRaw),
          luatNhan: VietPhraseDictionary.parseLuatNhanText(lnRaw),
          vietPhrase: VietPhraseDictionary.parseKeyValueText(vpRaw),
          hanViet: VietPhraseDictionary.parseKeyValueText(hvRaw),
        ),
      );
    }
    _ramCache[dir.path] = _CachedDictEntry(
      fingerprint: fingerprint,
      dictionary: dict,
    );
    return dict;
  }

  Future<VietPhraseDictionaryStats> loadStats() async {
    final namesRaw = await readLayerText(VietPhraseLayer.names);
    final lnRaw = await readLayerText(VietPhraseLayer.luatNhan);
    final vpRaw = await readLayerText(VietPhraseLayer.vietPhrase);
    final hvRaw = await readLayerText(VietPhraseLayer.hanViet);
    if (namesRaw.isEmpty &&
        lnRaw.isEmpty &&
        vpRaw.isEmpty &&
        hvRaw.isEmpty) {
      return const VietPhraseDictionaryStats(
        namesCount: 0,
        luatNhanCount: 0,
        vietPhraseCount: 0,
        hanVietCount: 0,
      );
    }
    final counts = await Isolate.run(() {
      return (
        names: VietPhraseDictionary.parseKeyValueText(namesRaw).length,
        ln: VietPhraseDictionary.parseLuatNhanText(lnRaw).length,
        vp: VietPhraseDictionary.parseKeyValueText(vpRaw).length,
        hv: VietPhraseDictionary.parseKeyValueText(hvRaw).length,
      );
    });
    return VietPhraseDictionaryStats(
      namesCount: counts.names,
      luatNhanCount: counts.ln,
      vietPhraseCount: counts.vp,
      hanVietCount: counts.hv,
    );
  }

  Future<void> clearAll() async {
    final dir = await _resolveDir();
    for (final layer in VietPhraseLayer.values) {
      final file = File(p.join(dir.path, layer.fileName));
      if (await file.exists()) {
        await file.delete();
      }
    }
    _ramCache.remove(dir.path);
  }

  static String _standardExportName(VietPhraseLayer layer) {
    return switch (layer) {
      VietPhraseLayer.names => 'Names.txt',
      VietPhraseLayer.luatNhan => 'LuatNhan.txt',
      VietPhraseLayer.vietPhrase => 'VietPhrase.txt',
      VietPhraseLayer.hanViet => 'ChinesePhienAmWords.txt',
    };
  }

  /// Đóng gói toàn bộ bộ từ điển cá nhân hiện có thành mảng byte `.zip` chuẩn QuickTranslator
  /// (chạy nén trên `Isolate.run` khi tổng dữ liệu >= 64 KB).
  Future<({Uint8List bytes, int fileCount})> exportZipBytes() async {
    final files = <String, Uint8List>{};
    var totalBytes = 0;
    for (final layer in VietPhraseLayer.values) {
      final raw = await readLayerText(layer);
      if (raw.trim().isEmpty) continue;
      final encoded = Uint8List.fromList(utf8.encode(raw));
      files[_standardExportName(layer)] = encoded;
      totalBytes += encoded.length;
    }
    if (files.isEmpty) {
      throw StateError(
        'Chưa có tệp từ điển cá nhân nào để xuất. Hãy thêm hoặc nạp ít nhất 1 mục trước.',
      );
    }
    final zipBytes = totalBytes >= 64 * 1024
        ? await Isolate.run(() => SimpleZipReader.encodeFiles(files))
        : SimpleZipReader.encodeFiles(files);
    return (bytes: zipBytes, fileCount: files.length);
  }

  /// Xuất gói từ điển cá nhân thành tệp `.zip` cục bộ (atomic `.tmp` -> rename)
  /// để chép giữa Windows ↔ Android và nạp lại 1 chạm.
  Future<({String filePath, int fileCount, int byteLength})> exportZipToFile({
    Directory? outputDir,
  }) async {
    final built = await exportZipBytes();
    final Directory targetDir;
    if (outputDir != null) {
      targetDir = outputDir;
    } else {
      final base = await _resolveDir();
      targetDir = Directory(p.join(base.path, 'exports'));
    }
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    final outFile = File(p.join(targetDir.path, 'OpenNovelAI-DictPack-$stamp.zip'));
    final tmpFile =
        File('${outFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}');
    try {
      await tmpFile.writeAsBytes(built.bytes, flush: true);
      try {
        await tmpFile.rename(outFile.path);
      } on FileSystemException {
        if (await outFile.exists()) await outFile.delete();
        await tmpFile.rename(outFile.path);
      }
      return (
        filePath: outFile.path,
        fileCount: built.fileCount,
        byteLength: built.bytes.length,
      );
    } catch (_) {
      try {
        if (await tmpFile.exists()) await tmpFile.delete();
      } catch (_) {}
      rethrow;
    }
  }
}
