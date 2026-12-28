import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

void main() {
  late AppDatabase appDb;

  setUp(() async {
    appDb = await AppDatabase.openInMemory();
  });

  tearDown(() async {
    await appDb.close();
  });

  testWidgets('LibraryScreen imports Novel Fever shelf and displays pending_match book',
      (tester) async {
    final router = createAppRouter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(appDb)],
        child: MaterialApp.router(
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Empty state hiển thị nút nhập nhanh
    expect(find.text('Nhập nhanh kệ sách Novel Fever'), findsOneWidget);

    // Mở màn hình Nhập nhanh
    await tester.tap(find.text('Nhập nhanh kệ sách Novel Fever'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'Quỷ Bí Chi Chủ | 372/1257\nPhàm Nhân Tu Tiên - 93',
    );
    await tester.pumpAndSettle();
    expect(find.text('Phát hiện 2 truyện hợp lệ'), findsOneWidget);

    await tester.tap(find.text('Lưu vào Tủ Truyện'));
    await tester.pumpAndSettle();

    // Quay về Tủ Truyện và hiển thị truyện vừa nhập với nhãn Chưa ghép nguồn
    expect(find.text('Quỷ Bí Chi Chủ'), findsOneWidget);
    expect(find.text('Chưa ghép nguồn'), findsWidgets);
  });
}
