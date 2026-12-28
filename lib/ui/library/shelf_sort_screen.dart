import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/book_repository.dart';
import '../../core/storage/providers.dart';

class ShelfSortScreen extends ConsumerWidget {
  const ShelfSortScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(shelfSortProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Sắp xếp tủ truyện')),
      body: ListView(
        children: [
          for (final order in ShelfSortOrder.values)
            RadioListTile<ShelfSortOrder>(
              title: Text(order.label),
              value: order,
              groupValue: current,
              onChanged: (value) {
                if (value == null) return;
                ref.read(shelfSortProvider.notifier).state = value;
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }
}
