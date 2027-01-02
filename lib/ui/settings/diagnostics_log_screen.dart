import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ai/model_catalog_service.dart';
import '../../core/diagnostics/app_error_buffer.dart';

/// Màn hình xem & sao chép nhật ký lỗi chẩn đoán (giữ tối đa 50 dòng trong RAM,
/// toàn bộ API Key/Cookie/Secret đã được lọc sạch bởi `SecretRedactor`).
class DiagnosticsLogScreen extends StatefulWidget {
  const DiagnosticsLogScreen({
    super.key,
    this.bufferOverride,
  });

  final AppErrorBuffer? bufferOverride;

  @override
  State<DiagnosticsLogScreen> createState() => _DiagnosticsLogScreenState();
}

class _DiagnosticsLogScreenState extends State<DiagnosticsLogScreen> {
  AppErrorBuffer get _buffer => widget.bufferOverride ?? AppErrorBuffer.instance;

  String _formatAllForClipboard(List<AppErrorEntry> entries) {
    final platform = kIsWeb ? 'web' : Platform.operatingSystem;
    final buf = StringBuffer()
      ..writeln('OpenNovelAI Diagnostics Report (v$kAppVersion • $platform)')
      ..writeln('Entries: ${entries.length} (secrets redacted)')
      ..writeln('---');
    for (final e in entries.reversed) {
      buf.writeln('[${e.timestamp.toIso8601String()}] (${e.source}) ${e.message}');
      if (e.stackTrace != null && e.stackTrace!.trim().isNotEmpty) {
        buf.writeln(e.stackTrace!.trim());
      }
      buf.writeln('---');
    }
    return buf.toString();
  }

  Future<void> _copyAll() async {
    final entries = _buffer.entries;
    if (entries.isEmpty) return;
    await Clipboard.setData(
      ClipboardData(text: _formatAllForClipboard(entries)),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Đã sao chép ${entries.length} dòng nhật ký chẩn đoán.'),
      ),
    );
  }

  void _clearAll() {
    _buffer.clear();
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã xóa nhật ký chẩn đoán trong phiên.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = _buffer.entries.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nhật ký lỗi chẩn đoán'),
        actions: [
          IconButton(
            tooltip: 'Sao chép báo lỗi',
            icon: const Icon(Icons.copy_all_outlined),
            onPressed: entries.isEmpty ? null : _copyAll,
          ),
          IconButton(
            tooltip: 'Xóa nhật ký',
            icon: const Icon(Icons.delete_outline),
            onPressed: entries.isEmpty ? null : _clearAll,
          ),
        ],
      ),
      body: entries.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_outlined, size: 52),
                    SizedBox(height: 12),
                    Text(
                      'Chưa ghi nhận lỗi nào trong phiên hiện tại',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Mọi lỗi không mong muốn đều được lọc ẩn API Key/Cookie '
                      'trước khi lưu tối đa 50 dòng gần nhất trong RAM để bạn dễ sao chép báo lỗi.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: entries.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final ts = entry.timestamp.toLocal().toString().split('.').first;
                return Card(
                  margin: EdgeInsets.zero,
                  child: ExpansionTile(
                    title: Text(
                      entry.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      '$ts • ${entry.source}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SelectableText(
                          entry.stackTrace?.trim().isNotEmpty == true
                              ? '${entry.message}\n\n${entry.stackTrace}'
                              : entry.message,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
