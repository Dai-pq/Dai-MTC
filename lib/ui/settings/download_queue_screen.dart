import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../workers/download_queue_worker.dart';
import '../../workers/notification_service.dart';

/// Màn hình theo dõi tiến độ Hàng đợi treo máy tải & dịch nền (GĐ 5 / P0-5).
class DownloadQueueScreen extends ConsumerStatefulWidget {
  const DownloadQueueScreen({super.key});

  @override
  ConsumerState<DownloadQueueScreen> createState() =>
      _DownloadQueueScreenState();
}

class _DownloadQueueScreenState extends ConsumerState<DownloadQueueScreen> {
  List<QueueSessionOverview> _sessions = const [];
  bool _loading = true;
  String? _runningSessionId;
  bool _schedulingBackground = false;

  Future<bool> _canStartSession(String sessionId) async {
    final freshRunning = await DownloadQueueWorker.hasFreshRunningItems(
      ref.read(bookRepositoryProvider).db,
      sessionId: sessionId,
    );
    if (!mounted) return false;
    if (freshRunning) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Phiên này đang được xử lý ở tiến trình nền khác.'),
        ),
      );
    }
    return !freshRunning;
  }

  Future<void> _deleteSession(String sessionId) async {
    final repo = ref.read(bookRepositoryProvider);
    final freshRunning = await DownloadQueueWorker.hasFreshRunningItems(
      repo.db,
      sessionId: sessionId,
    );
    if (!mounted) return;
    if (_runningSessionId == sessionId || freshRunning) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Hãy tạm dừng phiên trước khi xóa.'),
        ),
      );
      return;
    }
    await repo.deleteQueueSession(sessionId);
    await _load();
  }

  Future<void> _runSession(
    QueueSessionOverview session, {
    bool resume = false,
  }) async {
    if (_runningSessionId != null || _schedulingBackground) return;
    final sessionId = session.id;
    setState(() => _runningSessionId = sessionId);
    try {
      if (session.wifiOnly || session.chargingOnly) {
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text(
              'Chạy trực tiếp bỏ qua điều kiện Wi-Fi / Sạc?',
            ),
            content: const Text(
              'Điều kiện Wi-Fi / Sạc chỉ tự động áp dụng khi dùng "Chạy nền" '
              '(WorkManager Android). Chọn "Vẫn chạy ngay" sẽ chạy trực tiếp '
              'ngay lập tức, bỏ qua các điều kiện này.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Vẫn chạy ngay'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      if (!await _canStartSession(sessionId)) return;
      if (resume) {
        await ref.read(bookRepositoryProvider).resumeQueueSession(sessionId);
        if (!mounted) return;
      }
      final coordinator = ref.read(queueCoordinatorProvider);
      final summary = await coordinator.runSession(
        sessionId,
        onProgress: (_) {
          if (mounted) unawaited(_load());
        },
      );
      await _load();
      if (mounted) {
        final reasonLabel = switch (summary.stopReason) {
          QueueStopReason.completed => 'Hoàn tất',
          QueueStopReason.chapterBudgetReached => 'Đạt giới hạn chương',
          QueueStopReason.tokenBudgetReached => 'Đạt ngân sách token',
          QueueStopReason.paused => 'Đã tạm dừng',
          QueueStopReason.systemTimeout => 'Dừng an toàn theo giới hạn hệ thống',
          QueueStopReason.constraintsNotMet =>
            'Chờ điều kiện Wi-Fi / Sạc pin phù hợp',
        };
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$reasonLabel: ${summary.completedInRun} xong, ${summary.failedInRun} lỗi.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi chạy hàng đợi: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _runningSessionId = null);
    }
  }

  Future<void> _scheduleBackgroundSession(QueueSessionOverview session) async {
    if (_runningSessionId != null || _schedulingBackground) return;
    setState(() => _schedulingBackground = true);
    try {
      if (!await _canStartSession(session.id)) return;
      final ok =
          await NewChapterBackgroundScheduler.scheduleBackgroundQueueSession(
        sessionId: session.id,
        wifiOnly: session.wifiOnly,
        chargingOnly: session.chargingOnly,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Đã giao phiên cho WorkManager chạy nền (độc lập UI).'
                : 'Không thể đăng ký chạy nền trên thiết bị này.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi đăng ký chạy nền: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _schedulingBackground = false);
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final sessions =
        await ref.read(bookRepositoryProvider).listQueueSessionOverviews();
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _loading = false;
    });
  }

  Future<void> _showBatteryGuide() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Giữ chạy nền ổn định trên Android'),
        content: const SingleChildScrollView(
          child: Text(
            'Các hãng Android thường tự tắt ứng dụng khi treo máy qua đêm. '
            'Hãy cấu hình 1 lần cho OpenNovelAI:\n\n'
            '• Xiaomi (MIUI / HyperOS):\n'
            '  Cài đặt → Ứng dụng → OpenNovelAI → Tiết kiệm pin → chọn "Không hạn chế" + bật "Tự khởi chạy".\n\n'
            '• OPPO / Realme (ColorOS) & OnePlus:\n'
            '  Quản lý ứng dụng → OpenNovelAI → Sử dụng pin → bật "Cho phép hoạt động nền".\n\n'
            '• Vivo (FuntouchOS / OriginOS):\n'
            '  Pin → Mức tiêu thụ pin nền cao → bật cho OpenNovelAI.\n\n'
            '• Samsung (One UI):\n'
            '  Thông tin ứng dụng → Pin → chọn "Không bị hạn chế".\n\n'
            'Lưu ý: Android 15 giới hạn dịch vụ nền tối đa 6 giờ/24 giờ; khi hết hạn OpenNovelAI sẽ tự lưu checkpoint an toàn để bạn tiếp tục sau.',
            style: TextStyle(fontSize: 13, height: 1.45),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Đã hiểu'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Hàng đợi treo máy'),
        actions: [
          IconButton(
            tooltip: 'Hướng dẫn tắt tối ưu pin (MIUI/ColorOS)',
            icon: const Icon(Icons.battery_saver_outlined),
            onPressed: _showBatteryGuide,
          ),
          IconButton(
            tooltip: 'Làm mới',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _sessions.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_download_outlined, size: 56),
                        SizedBox(height: 12),
                        Text(
                          'Chưa có phiên treo máy nào',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Hàng đợi hỗ trợ lưu checkpoint từng chương, giới hạn ngân sách '
                          'số chương & token AI, tự retry HTTP 429 và dừng an toàn khi chạm '
                          'giới hạn onTimeout của Android 15.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _sessions.length,
                  itemBuilder: (context, index) {
                    final s = _sessions[index];
                    final chProgress = s.maxChapters > 0
                        ? (s.doneCount / s.maxChapters).clamp(0.0, 1.0)
                        : 0.0;
                    final tokProgress = s.maxTokens > 0
                        ? (s.usedTokens / s.maxTokens).clamp(0.0, 1.0)
                        : 0.0;

                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Phiên ${s.id}',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                if (s.wifiOnly)
                                  const Padding(
                                    padding: EdgeInsets.only(right: 6),
                                    child: Icon(Icons.wifi, size: 16),
                                  ),
                                if (s.chargingOnly)
                                  const Icon(Icons.battery_charging_full,
                                      size: 16),
                              ],
                            ),
                            if (s.wifiOnly || s.chargingOnly)
                              const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: Text(
                                  'Lưu ý: điều kiện Wi-Fi/Sạc chỉ tự động áp dụng '
                                  'khi bấm "Chạy nền" (WorkManager Android).',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            const SizedBox(height: 10),
                            Text(
                              'Chương: ${s.doneCount} / ${s.maxChapters} '
                              '(Tổng trong hàng: ${s.totalItems})',
                            ),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(value: chProgress),
                            const SizedBox(height: 10),
                            Text(
                              s.maxTokens > 0
                                  ? 'Ngân sách Token: ${s.usedTokens} / ${s.maxTokens}'
                                  : 'Ngân sách Token: Không giới hạn (Offline 0 đồng)',
                            ),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(value: tokProgress),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Chip(
                                  label: Text('Xong: ${s.doneCount}'),
                                  visualDensity: VisualDensity.compact,
                                ),
                                Chip(
                                  label: Text('Chờ: ${s.pendingCount}'),
                                  visualDensity: VisualDensity.compact,
                                ),
                                if (s.runningCount > 0)
                                  Chip(
                                    label: Text('Đang chạy: ${s.runningCount}'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                if (s.pausedCount > 0)
                                  Chip(
                                    label: Text('Tạm dừng: ${s.pausedCount}'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                if (s.failedCount > 0)
                                  Chip(
                                    label: Text('Lỗi: ${s.failedCount}'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (s.hasActiveOrPending &&
                                    _runningSessionId != s.id)
                                  FilledButton.tonalIcon(
                                    onPressed: _runningSessionId == null &&
                                            !_schedulingBackground
                                        ? () => _runSession(s)
                                        : null,
                                    icon: const Icon(Icons.bolt, size: 18),
                                    label: const Text('Chạy'),
                                  ),
                                if (s.hasActiveOrPending &&
                                    !kIsWeb &&
                                    defaultTargetPlatform ==
                                        TargetPlatform.android &&
                                    _runningSessionId != s.id)
                                  OutlinedButton.icon(
                                    onPressed: _runningSessionId == null &&
                                            !_schedulingBackground
                                        ? () => _scheduleBackgroundSession(s)
                                        : null,
                                    icon: const Icon(
                                      Icons.schedule_send_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Chạy nền'),
                                  ),
                                if (s.hasActiveOrPending)
                                  OutlinedButton.icon(
                                    onPressed: () async {
                                      if (_runningSessionId == s.id) {
                                        ref
                                            .read(queueCoordinatorProvider)
                                            .requestPause();
                                      }
                                      await ref
                                          .read(bookRepositoryProvider)
                                          .pauseQueueSession(s.id);
                                      await _load();
                                    },
                                    icon: const Icon(Icons.pause, size: 18),
                                    label: const Text('Tạm dừng'),
                                  ),
                                if (s.hasPausedOrFailed)
                                  FilledButton.icon(
                                    onPressed: _runningSessionId == null &&
                                            !_schedulingBackground
                                        ? () => _runSession(s, resume: true)
                                        : null,
                                    icon: Icon(
                                      s.failedCount > 0 && s.pausedCount == 0
                                          ? Icons.refresh
                                          : Icons.play_arrow,
                                      size: 18,
                                    ),
                                    label: Text(
                                      s.failedCount > 0 && s.pausedCount == 0
                                          ? 'Thử lại lỗi'
                                          : 'Tiếp tục',
                                    ),
                                  ),
                                IconButton(
                                  tooltip: 'Xóa phiên',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: _runningSessionId == s.id
                                      ? null
                                      : () => _deleteSession(s.id),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
