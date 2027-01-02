import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/model_catalog_service.dart';
import '../../core/ai/translation_engine.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';
import '../../workers/notification_service.dart';

/// Màn hình Cài Đặt & Cấu hình AI (Tab 4).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _autoCheckEnabled = true;
  bool _checkingNow = false;
  bool _checkingUpdate = false;
  bool _cleaningCaches = false;

  @override
  void initState() {
    super.initState();
    _loadAutoCheck();
  }

  Future<void> _loadAutoCheck() async {
    try {
      final raw = await ref
          .read(bookRepositoryProvider)
          .getSetting(kAutoCheckSettingKey);
      if (!mounted) return;
      setState(() => _autoCheckEnabled = raw == null ? true : raw == '1');
    } catch (_) {}
  }

  Future<void> _toggleAutoCheck(bool value) async {
    setState(() => _autoCheckEnabled = value);
    try {
      await ref
          .read(bookRepositoryProvider)
          .setSetting(kAutoCheckSettingKey, value ? '1' : '0');
      if (value) {
        await NewChapterBackgroundScheduler.schedulePeriodicCheck();
      } else {
        await NewChapterBackgroundScheduler.cancelPeriodicCheck();
      }
    } catch (_) {}
  }

  Future<void> _checkNewChaptersNow() async {
    if (_checkingNow) return;
    setState(() => _checkingNow = true);
    try {
      final report = await ref.read(newChapterCheckRunnerProvider).runOnce();
      if (!mounted) return;
      final errSuffix = report.errorsByBookId.isNotEmpty
          ? ' (${report.errorsByBookId.length} lỗi)'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã kiểm tra ${report.checkedCount} truyện theo dõi: '
            '${report.updates.length} truyện có chương mới$errSuffix.',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi kiểm tra chương mới: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingNow = false);
    }
  }

  Future<void> _checkAppUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final result = await AppUpdateChecker().checkLatestRelease();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            result.hasUpdate
                ? 'Có phiên bản mới v${result.latestVersion}'
                : 'Đang dùng bản mới nhất (v${result.currentVersion})',
          ),
          content: SelectableText(
            result.hasUpdate
                ? '${result.releaseName}\n\nLink tải GitHub Releases:\n${result.releaseUrl}'
                : 'Phiên bản hiện tại v${result.currentVersion} đã là bản mới nhất trên GitHub Releases.',
          ),
          actions: [
            if (result.hasUpdate)
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: result.releaseUrl));
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Đã sao chép link GitHub Releases.'),
                    ),
                  );
                },
                child: const Text('Sao chép link'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Đóng'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không kiểm tra được cập nhật: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _cleanupCaches() async {
    if (_cleaningCaches) return;
    setState(() => _cleaningCaches = true);
    try {
      final result =
          await ref.read(bookRepositoryProvider).cleanupCachesAndVacuum(
                isQueueRunningInProcess:
                    ref.read(queueCoordinatorProvider).isRunning,
              );
      final coverCleaned =
          await ref.read(coverDiskCacheProvider).clearAll();
      if (!mounted) return;
      final vacuumStatus = result.vacuumError ??
          (result.vacuumCompleted ? 'VACUUM thành công.' : 'Đã bỏ qua VACUUM.');
      final coverNote = coverCleaned.deletedFiles > 0
          ? ', ảnh bìa ${coverCleaned.deletedFiles} tệp'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Đã xóa: render_cache ${result.renderCacheDeleted}, '
            'explore_cache ${result.exploreCacheDeleted}, '
            'download_queue ${result.downloadQueueDeleted} dòng$coverNote. $vacuumStatus',
          ),
        ),
      );
    } on QueueBusyForMaintenanceException catch (error) {
      _showCleanupError(error.toString());
    } on DatabaseMaintenanceException catch (error) {
      _showCleanupError(error.message);
    } catch (_) {
      _showCleanupError('Không thể dọn hoặc tối ưu DB. Hãy thử lại sau.');
    } finally {
      if (mounted) setState(() => _cleaningCaches = false);
    }
  }

  void _showCleanupError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final configAsync = ref.watch(savedAiConfigProvider);
    final autoConvertMetadata = ref.watch(autoConvertMetadataProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Cài Đặt & AI')),
      body: ListView(
        children: [
          configAsync.when(
            loading: () => const ListTile(
              leading: Icon(Icons.translate),
              title: Text('Đang tải cấu hình bộ lọc dịch...'),
            ),
            error: (e, _) => ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text('Lỗi tải cấu hình dịch: $e'),
            ),
            data: (cfg) {
              final preset = AiProviderPreset.onboardingPresets.firstWhere(
                (p) => p.kind == cfg.providerKind,
                orElse: () => AiProviderPreset.onboardingPresets.first,
              );
              final isOffline =
                  cfg.providerKind == AiProviderKind.vietphraseOffline;
              final status = isOffline
                  ? 'Mặc định • Offline miễn phí (0 API Key, Luật Nhân + VietPhrase)'
                  : (cfg.providerKind == AiProviderKind.ollama
                      ? 'AI cục bộ (${cfg.model})'
                      : (cfg.hasApiKey
                          ? 'AI nâng cao • Đã gắn API Key (${cfg.model})'
                          : 'AI nâng cao • Chưa gắn API Key (Chạm để thiết lập)'));
              return ListTile(
                leading: Icon(
                  isOffline ? Icons.translate : Icons.auto_awesome,
                ),
                title: Text(
                  isOffline
                      ? 'Bộ lọc dịch Offline (VietPhrase)'
                      : 'AI Dịch thuật: ${preset.displayName}',
                ),
                subtitle: Text(status),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/ai-setup'),
              );
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.subtitles_outlined),
            title: const Text('Tự động lọc tên truyện, văn án & mục lục'),
            subtitle: const Text(
              'Dùng bộ lọc offline (0 đồng API) để hiển thị tiếng Việt ngay khi lướt truyện Trung',
            ),
            value: autoConvertMetadata,
            onChanged: (v) =>
                ref.read(autoConvertMetadataProvider.notifier).setEnabled(v),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: const Text('Quản lý kho nguồn truyện (JSON)'),
            subtitle: const Text(
              'Thêm Remote Source Index hoặc dán JSON nguồn (không hardcode domain)',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/sources'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.cloud_download_outlined),
            title: const Text('Hàng đợi treo máy tải & dịch'),
            subtitle: const Text(
              'Theo dõi tiến độ chương, ngân sách token và tạm dừng/tiếp tục',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/queue'),
          ),
          const Divider(height: 1),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('Tự động kiểm tra chương mới'),
            subtitle: const Text(
              'Android: 6 giờ/lần khi có mạng • Windows: khi mở ứng dụng',
            ),
            value: _autoCheckEnabled,
            onChanged: _toggleAutoCheck,
          ),
          ListTile(
            leading: const Icon(Icons.sync),
            title: const Text('Kiểm tra chương mới ngay'),
            subtitle: const Text(
              'Kiểm tra các truyện đã bật biểu tượng chuông trong Chi tiết truyện',
            ),
            trailing: _checkingNow
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _checkingNow ? null : _checkNewChaptersNow,
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.book_outlined),
            title: const Text('Từ điển thuật ngữ AI (Glossary)'),
            subtitle: const Text(
              'Xem, thêm và khóa tên nhân vật, địa danh, cảnh giới',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/glossary'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.find_replace),
            title: const Text('Quy tắc thay thế chữ lỗi toàn cục'),
            subtitle: const Text(
              'Áp dụng sau quy tắc riêng của truyện, không sửa bản gốc',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/replace-rules'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('Nhập nhanh kệ sách từ Novel Fever'),
            subtitle: const Text('Dán danh sách truyện để chuyển nhà nhanh'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/library/import'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.bar_chart_outlined),
            title: const Text('Thống kê Token & Chi phí AI'),
            subtitle: const Text(
              'Theo dõi token đã dùng theo truyện/ngày & so sánh tiết kiệm Batch (-50%)',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/stats'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: const Text('Sao lưu & Khôi phục dữ liệu (JSON)'),
            subtitle: const Text(
              'Xuất/nhập Tủ Truyện, Glossary, Replace Rules (không chứa API Key & Cookie)',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/backup'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Dọn bộ nhớ đệm & Tối ưu DB (VACUUM)'),
            subtitle: const Text('Xóa cache và lịch sử hàng đợi cũ, thu gọn tệp DB'),
            trailing: _cleaningCaches
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _cleaningCaches ? null : _cleanupCaches,
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Nhật ký lỗi chẩn đoán'),
            subtitle: const Text(
              'Xem & sao chép 50 lỗi gần nhất trong phiên (đã ẩn API Key/Cookie)',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings/diagnostics'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.system_update_outlined),
            title: const Text('Kiểm tra cập nhật ứng dụng (v$kAppVersion)'),
            subtitle: const Text(
              'Đối chiếu bản phát hành mới nhất trên GitHub Releases',
            ),
            trailing: _checkingUpdate
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _checkingUpdate ? null : _checkAppUpdate,
          ),
          const Divider(height: 1),
          const ListTile(
            leading: Icon(Icons.gavel_outlined),
            title: Text('Giấy phép mã nguồn mở: GNU GPL-3.0'),
            subtitle: Text(
              'OpenNovelAI không tích hợp sẵn nguồn truyện hay nội dung có bản quyền.',
            ),
          ),
        ],
      ),
    );
  }
}
