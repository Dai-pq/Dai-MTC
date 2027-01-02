import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

/// Trình chọn tệp từ điển cục bộ thuần Dart (`dart:io`, 0 thư viện ngoài).
/// Hỗ trợ duyệt các thư mục phổ biến trên Windows & Android (Download, Documents,
/// thư mục riêng của ứng dụng) để chọn nhanh tệp `.zip` / `.txt` bằng 1 chạm.
class LocalDictFilePickerDialog extends StatefulWidget {
  const LocalDictFilePickerDialog({
    super.key,
    required this.allowedExtensions,
    this.title = 'Chọn tệp từ điển trên máy',
    this.initialRoots,
  });

  final List<String> allowedExtensions;
  final String title;

  /// Danh sách thư mục gợi ý tùy chọn (dùng trong test hoặc truyền thêm thư mục app).
  final List<Directory>? initialRoots;

  static List<Directory> defaultCandidateRoots({Directory? appDictDir}) {
    if (kIsWeb) return const [];
    final paths = <String>[];
    if (appDictDir != null) {
      paths.add(appDictDir.path);
    }
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'] ?? '';
      if (home.isNotEmpty) {
        paths.add(p.join(home, 'Downloads'));
        paths.add(p.join(home, 'Documents'));
        paths.add(p.join(home, 'Desktop'));
      }
    } else if (Platform.isAndroid) {
      paths.addAll(const [
        '/storage/emulated/0/Download',
        '/sdcard/Download',
        '/storage/emulated/0/Documents',
      ]);
    } else {
      final home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) {
        paths.add(p.join(home, 'Downloads'));
        paths.add(p.join(home, 'Documents'));
      }
    }

    final seen = <String>{};
    final out = <Directory>[];
    for (final raw in paths) {
      final norm = p.normalize(raw);
      if (norm.isEmpty || !seen.add(norm.toLowerCase())) continue;
      final dir = Directory(norm);
      try {
        if (dir.existsSync()) {
          out.add(dir);
        }
      } catch (_) {
        // Bỏ qua thư mục không có quyền truy cập.
      }
    }
    return out;
  }

  @override
  State<LocalDictFilePickerDialog> createState() =>
      _LocalDictFilePickerDialogState();
}

class _LocalDictFilePickerDialogState extends State<LocalDictFilePickerDialog> {
  late final List<Directory> _roots;
  Directory? _currentDir;
  List<Directory> _subDirs = const [];
  List<({File file, int size})> _files = const [];
  bool _loading = true;
  String? _error;

  late final Set<String> _extSet = widget.allowedExtensions
      .map((e) => e.trim().toLowerCase())
      .map((e) => e.startsWith('.') ? e : '.$e')
      .toSet();

  @override
  void initState() {
    super.initState();
    _roots = widget.initialRoots ??
        LocalDictFilePickerDialog.defaultCandidateRoots();
    if (_roots.isNotEmpty) {
      _openDirectory(_roots.first);
    } else {
      _loading = false;
      _error =
          'Không tìm thấy thư mục truy cập được trên thiết bị. Bạn vẫn có thể dán URL hoặc đường dẫn tệp trực tiếp.';
    }
  }

  Future<void> _openDirectory(Directory dir) async {
    setState(() {
      _currentDir = dir;
      _loading = true;
      _error = null;
    });

    final dirs = <Directory>[];
    final files = <({File file, int size})>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is Directory) {
            final name = p.basename(entity.path);
            if (!name.startsWith('.')) {
              dirs.add(entity);
            }
          } else if (entity is File) {
            final ext = p.extension(entity.path).toLowerCase();
            if (_extSet.isEmpty || _extSet.contains(ext)) {
              var size = 0;
              try {
                size = await entity.length();
              } catch (_) {}
              files.add((file: entity, size: size));
            }
          }
        } catch (_) {
          // Bỏ qua từng entry lỗi quyền.
        }
      }
      dirs.sort((a, b) =>
          p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
      files.sort((a, b) => p
          .basename(a.file.path)
          .toLowerCase()
          .compareTo(p.basename(b.file.path).toLowerCase()));
      if (!mounted) return;
      setState(() {
        _subDirs = dirs;
        _files = files;
        _loading = false;
      });
    } on FileSystemException catch (e) {
      if (!mounted) return;
      setState(() {
        _subDirs = const [];
        _files = const [];
        _loading = false;
        _error =
            'Không thể đọc thư mục "${dir.path}" (${e.osError?.message ?? e.message}). '
            'Trên Android 11+, hãy dùng "Tải từ URL" hoặc chép tệp vào thư mục riêng của ứng dụng.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _subDirs = const [];
        _files = const [];
        _loading = false;
        _error = 'Lỗi duyệt thư mục: $e';
      });
    }
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final current = _currentDir;
    final parent = current?.parent;
    final canGoUp =
        current != null && parent != null && parent.path != current.path;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_roots.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final root in _roots)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(
                            p.basename(root.path).isNotEmpty
                                ? p.basename(root.path)
                                : root.path,
                          ),
                          selected: current != null &&
                              p.normalize(current.path).toLowerCase() ==
                                  p.normalize(root.path).toLowerCase(),
                          onSelected: (_) => _openDirectory(root),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (canGoUp)
                  IconButton(
                    tooltip: 'Thư mục cha',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.arrow_upward, size: 18),
                    onPressed: () => _openDirectory(parent),
                  ),
                Expanded(
                  child: Text(
                    current?.path ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
              ],
            ),
            const Divider(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.amber.shade300,
                            ),
                          ),
                        )
                      : (_subDirs.isEmpty && _files.isEmpty)
                          ? Center(
                              child: Text(
                                'Không có tệp (${_extSet.join(', ')}) trong thư mục này.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            )
                          : ListView(
                              children: [
                                for (final dir in _subDirs)
                                  ListTile(
                                    dense: true,
                                    leading: const Icon(
                                      Icons.folder_outlined,
                                      size: 20,
                                    ),
                                    title: Text(
                                      p.basename(dir.path),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    onTap: () => _openDirectory(dir),
                                  ),
                                for (final item in _files)
                                  ListTile(
                                    dense: true,
                                    leading: Icon(
                                      p.extension(item.file.path).toLowerCase() ==
                                              '.zip'
                                          ? Icons.folder_zip_outlined
                                          : Icons.description_outlined,
                                      size: 20,
                                    ),
                                    title: Text(
                                      p.basename(item.file.path),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(_formatSize(item.size)),
                                    onTap: () => Navigator.of(context)
                                        .pop(item.file.path),
                                  ),
                              ],
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}
