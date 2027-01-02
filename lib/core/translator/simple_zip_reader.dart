import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Bộ giải nén tệp `.zip` thuần Dart (0 dependency ngoài, tương thích GPL-3.0).
/// Hỗ trợ phương thức nén STORED (0) và DEFLATE (8) qua `dart:io` `ZLibCodec(raw: true)`.
/// Tích hợp giới hạn chống ZIP bomb và chặn path traversal (`..`, đường dẫn tuyệt đối).
class SimpleZipReader {
  static const int defaultMaxEntryBytes = 25 * 1024 * 1024;
  static const int defaultMaxTotalBytes = 50 * 1024 * 1024;
  static const int defaultMaxEntries = 100;

  static const int _sigLocalFileHeader = 0x04034b50;
  static const int _sigCentralDirectory = 0x02014b50;
  static const int _sigEndOfCentralDir = 0x06054b50;

  /// Nhận diện nhanh dữ liệu ZIP bằng magic bytes `PK\x03\x04` hoặc `PK\x05\x06`.
  static bool isZipBytes(Uint8List bytes) {
    if (bytes.length < 4) return false;
    if (bytes[0] != 0x50 || bytes[1] != 0x4B) return false;
    return (bytes[2] == 0x03 && bytes[3] == 0x04) ||
        (bytes[2] == 0x05 && bytes[3] == 0x06);
  }

  /// Giải nén toàn bộ tệp (bỏ qua mục thư mục) thành `Map<entryPath, Uint8List>`.
  static Map<String, Uint8List> extractFiles(
    Uint8List zipBytes, {
    int maxEntryBytes = defaultMaxEntryBytes,
    int maxTotalBytes = defaultMaxTotalBytes,
    int maxEntries = defaultMaxEntries,
  }) {
    if (zipBytes.length < 22) {
      throw const FormatException('Tệp ZIP không hợp lệ (quá ngắn).');
    }

    final data = ByteData.sublistView(zipBytes);
    final eocdOffset = _findEocdOffset(zipBytes, data);
    if (eocdOffset < 0) {
      throw const FormatException(
        'Không tìm thấy phần mục lục cuối tệp ZIP (EOCD).',
      );
    }

    final totalEntries = data.getUint16(eocdOffset + 10, Endian.little);
    final cdSize = data.getUint32(eocdOffset + 12, Endian.little);
    final cdOffset = data.getUint32(eocdOffset + 16, Endian.little);

    if (totalEntries > maxEntries) {
      throw FormatException(
        'Gói ZIP chứa quá nhiều mục ($totalEntries > $maxEntries).',
      );
    }
    if (cdOffset < 0 ||
        cdSize < 0 ||
        cdOffset + cdSize > zipBytes.length) {
      throw const FormatException('Cấu trúc Central Directory của ZIP bị lỗi.');
    }

    final out = <String, Uint8List>{};
    var pos = cdOffset;
    var totalDecodedBytes = 0;

    for (var i = 0; i < totalEntries; i++) {
      if (pos + 46 > zipBytes.length) {
        throw const FormatException('Central Directory bị cắt cụt.');
      }
      final sig = data.getUint32(pos, Endian.little);
      if (sig != _sigCentralDirectory) {
        throw const FormatException('Chữ ký mục Central Directory không hợp lệ.');
      }

      final method = data.getUint16(pos + 10, Endian.little);
      final compressedSize = data.getUint32(pos + 20, Endian.little);
      final uncompressedSize = data.getUint32(pos + 24, Endian.little);
      final nameLen = data.getUint16(pos + 28, Endian.little);
      final extraLen = data.getUint16(pos + 30, Endian.little);
      final commentLen = data.getUint16(pos + 32, Endian.little);
      final localHeaderOffset = data.getUint32(pos + 42, Endian.little);

      final nameStart = pos + 46;
      final nameEnd = nameStart + nameLen;
      final nextPos = nameEnd + extraLen + commentLen;
      if (nextPos > zipBytes.length) {
        throw const FormatException('Tên tệp trong ZIP vượt quá kích thước gói.');
      }

      final rawName = utf8.decode(
        Uint8List.sublistView(zipBytes, nameStart, nameEnd),
        allowMalformed: true,
      );
      pos = nextPos;

      final normalized = _validateAndNormalizeEntryName(rawName);
      if (normalized.isEmpty || normalized.endsWith('/')) {
        continue;
      }

      if (uncompressedSize > maxEntryBytes) {
        throw FormatException(
          'Tệp "$normalized" trong ZIP vượt quá giới hạn dung lượng cho phép.',
        );
      }
      if (totalDecodedBytes + uncompressedSize > maxTotalBytes) {
        throw const FormatException(
          'Tổng dung lượng giải nén của gói ZIP vượt quá giới hạn cho phép.',
        );
      }

      if (localHeaderOffset + 30 > zipBytes.length) {
        throw FormatException('Local header của "$normalized" không hợp lệ.');
      }
      if (data.getUint32(localHeaderOffset, Endian.little) !=
          _sigLocalFileHeader) {
        throw FormatException(
          'Chữ ký Local File Header của "$normalized" không hợp lệ.',
        );
      }

      final localNameLen =
          data.getUint16(localHeaderOffset + 26, Endian.little);
      final localExtraLen =
          data.getUint16(localHeaderOffset + 28, Endian.little);
      final payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen;
      final payloadEnd = payloadStart + compressedSize;
      if (payloadStart < 0 || payloadEnd > zipBytes.length) {
        throw FormatException(
          'Dữ liệu nén của "$normalized" vượt quá kích thước tệp ZIP.',
        );
      }

      final compressedSlice =
          Uint8List.sublistView(zipBytes, payloadStart, payloadEnd);
      final List<int> decoded;
      if (method == 0) {
        decoded = compressedSlice;
      } else if (method == 8) {
        decoded = ZLibCodec(raw: true).decode(compressedSlice);
      } else {
        throw FormatException(
          'Không hỗ trợ phương thức nén ZIP ($method) cho "$normalized".',
        );
      }

      if (decoded.length > maxEntryBytes) {
        throw FormatException(
          'Tệp "$normalized" sau giải nén vượt quá giới hạn dung lượng.',
        );
      }
      totalDecodedBytes += decoded.length;
      if (totalDecodedBytes > maxTotalBytes) {
        throw const FormatException(
          'Tổng dung lượng giải nén thực tế vượt quá giới hạn cho phép.',
        );
      }

      out[normalized] = Uint8List.fromList(decoded);
    }

    return out;
  }

  static int _findEocdOffset(Uint8List bytes, ByteData data) {
    final minOffset = bytes.length > 65557 ? bytes.length - 65557 : 0;
    for (var i = bytes.length - 22; i >= minOffset; i--) {
      if (data.getUint32(i, Endian.little) == _sigEndOfCentralDir) {
        final commentLen = data.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLen == bytes.length) {
          return i;
        }
      }
    }
    return -1;
  }

  static String _validateAndNormalizeEntryName(String rawName) {
    final normalized = rawName.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) return '';
    if (normalized.startsWith('/') || normalized.contains(':')) {
      throw FormatException(
        'Tên tệp trong ZIP không an toàn (đường dẫn tuyệt đối): $rawName',
      );
    }
    final segments = normalized.split('/');
    for (final seg in segments) {
      if (seg == '..') {
        throw FormatException(
          'Tên tệp trong ZIP không an toàn (path traversal): $rawName',
        );
      }
    }
    return normalized;
  }

  /// Nén `Map<entryName, Uint8List>` thành gói `.zip` hợp lệ (STORED hoặc DEFLATE raw)
  /// thuần Dart 0 thư viện ngoài — đọc lại trực tiếp bằng [extractFiles].
  static Uint8List encodeFiles(
    Map<String, Uint8List> files, {
    bool deflate = true,
  }) {
    final out = BytesBuilder(copy: false);
    final centralDir = BytesBuilder(copy: false);
    var entryCount = 0;

    for (final entry in files.entries) {
      final safeName = _validateAndNormalizeEntryName(entry.key);
      if (safeName.isEmpty || safeName.endsWith('/')) continue;
      final nameBytes = Uint8List.fromList(utf8.encode(safeName));
      final raw = entry.value;
      final crc = _crc32(raw);
      final compressed = deflate
          ? Uint8List.fromList(ZLibCodec(raw: true).encode(raw))
          : raw;
      final method = deflate ? 8 : 0;
      final localOffset = out.length;

      final local = ByteData(30);
      local.setUint32(0, _sigLocalFileHeader, Endian.little);
      local.setUint16(4, 20, Endian.little);
      local.setUint16(6, 0x0800, Endian.little); // UTF-8 filename flag
      local.setUint16(8, method, Endian.little);
      local.setUint32(14, crc, Endian.little);
      local.setUint32(18, compressed.length, Endian.little);
      local.setUint32(22, raw.length, Endian.little);
      local.setUint16(26, nameBytes.length, Endian.little);
      out.add(local.buffer.asUint8List());
      out.add(nameBytes);
      out.add(compressed);

      final cd = ByteData(46);
      cd.setUint32(0, _sigCentralDirectory, Endian.little);
      cd.setUint16(4, 20, Endian.little);
      cd.setUint16(6, 20, Endian.little);
      cd.setUint16(8, 0x0800, Endian.little);
      cd.setUint16(10, method, Endian.little);
      cd.setUint32(16, crc, Endian.little);
      cd.setUint32(20, compressed.length, Endian.little);
      cd.setUint32(24, raw.length, Endian.little);
      cd.setUint16(28, nameBytes.length, Endian.little);
      cd.setUint32(42, localOffset, Endian.little);
      centralDir.add(cd.buffer.asUint8List());
      centralDir.add(nameBytes);
      entryCount++;
    }

    final cdOffset = out.length;
    final cdBytes = centralDir.takeBytes();
    out.add(cdBytes);

    final eocd = ByteData(22);
    eocd.setUint32(0, _sigEndOfCentralDir, Endian.little);
    eocd.setUint16(8, entryCount, Endian.little);
    eocd.setUint16(10, entryCount, Endian.little);
    eocd.setUint32(12, cdBytes.length, Endian.little);
    eocd.setUint32(16, cdOffset, Endian.little);
    out.add(eocd.buffer.asUint8List());

    return out.takeBytes();
  }

  static final Uint32List _crcTable = _buildCrcTable();

  static Uint32List _buildCrcTable() {
    final table = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[n] = c;
    }
    return table;
  }

  static int _crc32(Uint8List bytes) {
    var crc = 0xFFFFFFFF;
    for (final b in bytes) {
      crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}
