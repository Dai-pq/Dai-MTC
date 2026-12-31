import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ai/model_catalog_service.dart';
import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';

/// Màn hình thống kê lượng Token & chi phí AI ước tính theo truyện và theo ngày (GĐ 15.2).
class TokenStatsScreen extends ConsumerStatefulWidget {
  const TokenStatsScreen({super.key});

  @override
  ConsumerState<TokenStatsScreen> createState() => _TokenStatsScreenState();
}

class _TokenStatsScreenState extends ConsumerState<TokenStatsScreen> {
  TokenUsageSummary? _summary;
  ModelCatalog _catalog = ModelCatalog.builtInDefault;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final repo = ref.read(bookRepositoryProvider);
      final summary = await repo.getTokenUsageSummary();
      final catalog =
          await ref.read(modelCatalogServiceProvider).loadCachedOrDefault();
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _catalog = catalog;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  double _computeEstimatedCost(
    TokenUsageSummary summary, {
    bool batchDiscount = false,
  }) {
    var total = 0.0;
    summary.byModel.forEach((modelId, usage) {
      total += _catalog.estimateCostUsd(
        modelId: modelId,
        tokensIn: usage.tokensIn,
        tokensOut: usage.tokensOut,
        batchDiscount: batchDiscount,
      );
    });
    return total;
  }

  String _fmtInt(int n) {
    final s = n.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final remaining = s.length - i;
      if (i > 0 && remaining % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thống kê Token & Chi phí AI'),
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : summary == null || summary.translatedChapters == 0
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Chưa có chương nào được dịch bằng AI.\n'
                      'Nguồn tiếng Việt không tốn token AI.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Tổng quan sử dụng',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Đã dịch: ${_fmtInt(summary.translatedChapters)} chương',
                            ),
                            Text(
                              'Tổng Token: ${_fmtInt(summary.totalTokens)} '
                              '(Vào: ${_fmtInt(summary.totalTokensIn)} • Ra: ${_fmtInt(summary.totalTokensOut)})',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Chi phí ước tính (tiêu chuẩn): '
                              '\$${_computeEstimatedCost(summary).toStringAsFixed(4)} USD',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              'Nếu dùng Batch API (-50%): '
                              '\$${_computeEstimatedCost(summary, batchDiscount: true).toStringAsFixed(4)} USD',
                              style: TextStyle(
                                color: Colors.green.shade300,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Theo từng bộ truyện',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final b in summary.byBook)
                      Card(
                        child: ListTile(
                          title: Text(b.title),
                          subtitle: Text(
                            '${b.translatedChapters} chương • Model: ${b.lastModel}\n'
                            'Vào ${_fmtInt(b.tokensIn)} / Ra ${_fmtInt(b.tokensOut)} token',
                          ),
                          trailing: Text(
                            '\$${_catalog.estimateCostUsd(modelId: b.lastModel, tokensIn: b.tokensIn, tokensOut: b.tokensOut).toStringAsFixed(4)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    if (summary.recentDays.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        '7 ngày gần đây',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      for (final d in summary.recentDays)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.calendar_today, size: 18),
                          title: Text(d.dateKey),
                          subtitle: Text('${d.translatedChapters} chương'),
                          trailing: Text('${_fmtInt(d.totalTokens)} token'),
                        ),
                    ],
                  ],
                ),
    );
  }
}
