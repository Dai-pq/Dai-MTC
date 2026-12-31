import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'vietphrase_engine.dart';

enum VietPhraseLayer {
  names('names.txt', 'Names.txt (Tên riêng)'),
  vietPhrase('vietphrase.txt', 'VietPhrase.txt (Cụm từ)'),
  hanViet('hanviet.txt', 'ChinesePhienAmWords.txt (Hán-Việt đơn)');

  const VietPhraseLayer(this.fileName, this.displayLabel);

  final String fileName;
  final String displayLabel;
}

class VietPhraseDictionaryStats {
  const VietPhraseDictionaryStats({
    required this.namesCount,
    required this.vietPhraseCount,
    required this.hanVietCount,
  });

  final int namesCount;
  final int vietPhraseCount;
  final int hanVietCount;

  int get total => namesCount + vietPhraseCount + hanVietCount;
}

/// Quản lý lưu/nạp bộ từ điển VietPhrase cục bộ do người dùng nhập (0 dependency ngoài, GPL-3.0).
/// Parse từ điển chạy trong `Isolate.run` và có trần dung lượng để tránh treo UI / OOM (SEC-05).
class VietPhraseDictionaryStore {
  static const int maxLayerFileBytes = 25 * 1024 * 1024;

  VietPhraseDictionaryStore({
    Directory? customDirectory,
    this.maxFileBytes = maxLayerFileBytes,
  }) : _customDirectory = customDirectory;

  final Directory? _customDirectory;
  final int maxFileBytes;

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
    return Isolate.run(
      () => VietPhraseDictionary.parseKeyValueText(rawText).length,
    );
  }

  Future<String> readLayerText(VietPhraseLayer layer) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, layer.fileName));
    if (!await file.exists()) return '';
    return file.readAsString();
  }

  Future<VietPhraseDictionary> loadDictionary() async {
    final namesRaw = await readLayerText(VietPhraseLayer.names);
    final vpRaw = await readLayerText(VietPhraseLayer.vietPhrase);
    final hvRaw = await readLayerText(VietPhraseLayer.hanViet);
    return Isolate.run(
      () => VietPhraseDictionary(
        names: VietPhraseDictionary.parseKeyValueText(namesRaw),
        vietPhrase: VietPhraseDictionary.parseKeyValueText(vpRaw),
        hanViet: VietPhraseDictionary.parseKeyValueText(hvRaw),
      ),
    );
  }

  Future<VietPhraseDictionaryStats> loadStats() async {
    final namesRaw = await readLayerText(VietPhraseLayer.names);
    final vpRaw = await readLayerText(VietPhraseLayer.vietPhrase);
    final hvRaw = await readLayerText(VietPhraseLayer.hanViet);
    final counts = await Isolate.run(() {
      return (
        names: VietPhraseDictionary.parseKeyValueText(namesRaw).length,
        vp: VietPhraseDictionary.parseKeyValueText(vpRaw).length,
        hv: VietPhraseDictionary.parseKeyValueText(hvRaw).length,
      );
    });
    return VietPhraseDictionaryStats(
      namesCount: counts.names,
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
  }
}
