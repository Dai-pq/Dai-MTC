import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ai/translation_engine.dart';
import '../../core/storage/providers.dart';

/// Màn hình Cài Đặt & Cấu hình AI (Tab 4).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configAsync = ref.watch(savedAiConfigProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Cài Đặt & AI')),
      body: ListView(
        children: [
          configAsync.when(
            loading: () => const ListTile(
              leading: Icon(Icons.auto_awesome),
              title: Text('Đang tải cấu hình AI...'),
            ),
            error: (e, _) => ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text('Lỗi tải cấu hình AI: $e'),
            ),
            data: (cfg) {
              final preset = AiProviderPreset.onboardingPresets.firstWhere(
                (p) => p.kind == cfg.providerKind,
                orElse: () => AiProviderPreset.onboardingPresets.first,
              );
              final status = cfg.providerKind == AiProviderKind.ollama
                  ? 'Chạy cục bộ (${cfg.model})'
                  : (cfg.hasApiKey
                      ? 'Đã gắn API Key • ${cfg.model}'
                      : 'Chưa gắn API Key (Chạm để thiết lập)');
              return ListTile(
                leading: const Icon(Icons.auto_awesome),
                title: Text('AI Dịch thuật: ${preset.displayName}'),
                subtitle: Text(status),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/settings/ai-setup'),
              );
            },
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
