import 'dart:io';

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
class VietPhraseDictionaryStore {
  VietPhraseDictionaryStore({Directory? customDirectory})
      : _customDirectory = customDirectory;

  final Directory? _customDirectory;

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

  Future<int> saveLayerText(VietPhraseLayer layer, String rawText) async {
    final dir = await _resolveDir();
    final file = File(p.join(dir.path, layer.fileName));
    await file.writeAsString(rawText);
    return VietPhraseDictionary.parseKeyValueText(rawText).length;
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
    return VietPhraseDictionary(
      names: VietPhraseDictionary.parseKeyValueText(namesRaw),
      vietPhrase: VietPhraseDictionary.parseKeyValueText(vpRaw),
      hanViet: VietPhraseDictionary.parseKeyValueText(hvRaw),
    );
  }

  Future<VietPhraseDictionaryStats> loadStats() async {
    final dict = await loadDictionary();
    return VietPhraseDictionaryStats(
      namesCount: dict.namesCount,
      vietPhraseCount: dict.vietPhraseCount,
      hanVietCount: dict.hanVietCount,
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
