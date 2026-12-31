import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/ai_error_formatter.dart';
import '../../core/storage/backup_service.dart';
import '../../core/storage/providers.dart';
import '../../workers/download_queue_worker.dart';

/// Màn hình Sao lưu & Khôi phục dữ liệu cục bộ an toàn (GĐ 14.4).
/// Tuyệt đối không xuất API Key và Cookie Cloudflare.
class BackupRestoreScreen extends ConsumerStatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  ConsumerState<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends ConsumerState<BackupRestoreScreen> {
  final _restoreCtrl = TextEditingController();
  bool _busy = false;
  String? _statusMessage;
  BackupExportSummary? _lastExport;

  @override
  void dispose() {
    _restoreCtrl.dispose();
    super.dispose();
  }

  Future<void> _exportAndCopy() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final db = ref.read(appDatabaseProvider).db;
      final summary = await BackupService.exportBackup(db);
      await Clipboard.setData(ClipboardData(text: summary.jsonText));
      if (!mounted) return;
      setState(() {
        _lastExport = summary;
        _statusMessage =
            'Đã sao chép bản sao lưu JSON vào Clipboard (${summary.booksCount} truyện, '
            '${summary.sourcesCount} nguồn, ${summary.glossaryCount} Glossary, '
            '${summary.replaceRulesCount} quy tắc thay chữ).';
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _statusMessage = AiErrorFormatter.formatActionError(
            e,
            fallbackPrefix: 'Lỗi tạo bản sao lưu',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreFromJson() async {
    if (_busy) return;
    final raw = _restoreCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _statusMessage = 'Hãy dán nội dung JSON sao lưu trước khi khôi phục.');
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final db = ref.read(appDatabaseProvider).db;
      final coordinatorRunning = ref.read(queueCoordinatorProvider).isRunning;
      final hasFreshRunning = await DownloadQueueWorker.hasFreshRunningItems(db);
      if (coordinatorRunning || hasFreshRunning) {
        if (!mounted) return;
        setState(() {
          _statusMessage =
              'Không thể khôi phục sao lưu khi hàng đợi tải/dịch đang chạy. Hãy tạm dừng hàng đợi trước rồi thử lại.';
        });
        return;
      }
      final report = await BackupService.importBackup(db, raw);
      ref.invalidate(historyBooksProvider);
      ref.invalidate(bookmarkedBooksProvider);
      ref.invalidate(allSourcesProvider);
      ref.invalidate(enabledSourcesProvider);
      ref.invalidate(readerSettingsProvider);
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Khôi phục thành công: ${report.booksRestored} truyện, '
            '${report.sourcesRestored} nguồn, ${report.glossaryRestored} thuật ngữ Glossary, '
            '${report.replaceRulesRestored} quy tắc thay chữ.';
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _statusMessage = AiErrorFormatter.formatSourceImportError(e),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sao lưu & Khôi phục')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: Colors.green.withValues(alpha: 0.12),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.verified_user_outlined, color: Colors.green, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Phạm vi sao lưu & bảo mật:',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 1.4,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          '• Có sao lưu: Tủ Truyện, tiến độ đọc, kho nguồn, Glossary, quy tắc thay chữ và cài đặt đọc.\n'
                          '• Không sao lưu: nội dung chương đã tải/đã dịch, API Key và Cookie Cloudflare (để giữ tệp nhẹ, tôn trọng bản quyền & bảo mật).\n'
                          '• Khi chuyển sang thiết bị mới: cần nhập lại API Key và tải/dịch lại chương (dịch lại chương cũ sẽ dùng thêm token API). Khi khôi phục, app tự gộp tiến độ mới hơn và giữ nguyên Glossary đã khóa.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_statusMessage!, style: const TextStyle(fontSize: 13)),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            '1. Xuất sao lưu (Android ↔ Windows)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _exportAndCopy,
            icon: const Icon(Icons.copy_all_outlined),
            label: const Text('Tạo & Sao chép JSON sao lưu'),
          ),
          if (_lastExport != null) ...[
            const SizedBox(height: 8),
            Text(
              'Kích thước bản sao lưu: ${_lastExport!.jsonText.length} ký tự (đã chép vào Clipboard).',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const Divider(height: 32),
          Text(
            '2. Khôi phục từ JSON sao lưu',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _restoreCtrl,
            maxLines: 8,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Dán nội dung JSON sao lưu vào đây',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _restoreFromJson,
            icon: const Icon(Icons.restore),
            label: const Text('Khôi phục dữ liệu'),
          ),
        ],
      ),
    );
  }
}
