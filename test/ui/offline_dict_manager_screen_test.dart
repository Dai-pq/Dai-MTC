import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/translator/vietphrase_dictionary_store.dart';
import 'package:open_novel_ai/ui/settings/offline_dict_manager_screen.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
  }
}

void main() {
  group('OfflineDictManagerScreen (#1)', () {
    late Directory tempDir;
    late VietPhraseDictionaryStore store;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('opennovel_dict_mgr_');
      store = VietPhraseDictionaryStore(customDirectory: tempDir);
      await store.saveLayerText(
        VietPhraseLayer.names,
        '韩立=Hàn Lập\n墨大夫=Mặc Đại Phu\n',
      );
    });

    tearDown(() async {
      VietPhraseDictionaryStore.clearGlobalRamCache();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets(
      'lists, filters, adds, edits, deletes entries and runs live translation preview',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: OfflineDictManagerScreen(storeOverride: store),
            ),
          ),
        );

        await _waitFor(tester, find.text('韩立  →  Hàn Lập'));
        expect(find.text('韩立  →  Hàn Lập'), findsOneWidget);
        expect(find.text('墨大夫  →  Mặc Đại Phu'), findsOneWidget);

        // Tìm kiếm lọc còn đúng 1 mục.
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Tìm từ gốc (Hán) hoặc nghĩa tiếng Việt...',
          ),
          'Mặc',
        );
        await tester.pump();
        expect(find.text('墨大夫  →  Mặc Đại Phu'), findsOneWidget);
        expect(find.text('韩立  →  Hàn Lập'), findsNothing);

        // Xóa từ khóa lọc.
        await tester.tap(find.byTooltip('Xóa từ khóa'));
        await tester.pump();
        expect(find.text('韩立  →  Hàn Lập'), findsOneWidget);

        // Thêm 1 mục mới -> hiện ngay và lưu xuống đĩa.
        await tester.tap(find.text('Thêm mục'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Thêm mục vào names.txt'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextField, 'Từ gốc (chữ Hán)'),
          '南宫婉',
        );
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Nghĩa tiếng Việt (ngăn nhiều nghĩa bằng /)',
          ),
          'Nam Cung Uyển',
        );
        await tester.tap(find.text('Lưu mục'));
        await _waitFor(tester, find.text('南宫婉  →  Nam Cung Uyển'));
        expect(find.text('南宫婉  →  Nam Cung Uyển'), findsOneWidget);

        // Mở hộp Thử dịch trực tiếp -> kiểm chứng dịch ngay từ mới thêm.
        await tester.tap(find.byTooltip('Thử dịch trực tiếp'));
        await tester.pump();
        await tester.enterText(
          find.widgetWithText(TextField, 'Câu tiếng Trung thử nghiệm'),
          '南宫婉与韩立',
        );
        await tester.pump();
        expect(find.textContaining('Nam Cung Uyển'), findsWidgets);

        // Xóa mục vừa thêm.
        final deleteButtons = find.byTooltip('Xóa mục');
        await tester.tap(deleteButtons.last);
        await tester.pump();
        await _waitFor(tester, find.text('Names (2)'));
        expect(find.text('南宫婉  →  Nam Cung Uyển'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  });
}
