import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/ai_error_formatter.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/main.dart';
import 'package:open_novel_ai/ui/settings/ai_onboarding_screen.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }
}

void main() {
  test('AiErrorFormatter strips raw Dart exception prefixes and redacts secrets', () {
    final queueMsg = AiErrorFormatter.formatActionError(
      StateError('Không còn chương nào để xếp hàng đợi.'),
      fallbackPrefix: 'Không tạo được hàng đợi',
    );
    expect(queueMsg, 'Không tạo được hàng đợi: Không còn chương nào để xếp hàng đợi.');
    expect(queueMsg, isNot(contains('Bad state:')));
    expect(queueMsg, isNot(contains('StateError')));

    final secretMsg = AiErrorFormatter.formatAiError(
      StateError('Authorization: Bearer sk-secret1234567890 failed'),
    ).message;
    expect(secretMsg, isNot(contains('Bad state:')));
    expect(secretMsg, isNot(contains('sk-secret1234567890')));
    expect(secretMsg, contains('[REDACTED]'));
  });

  testWidgets(
      'Fresh user tapping Test Connection without API key gets friendly Vietnamese guidance',
      (tester) async {
    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
    });
    addTearDown(() async => tester.runAsync(() => appDb.close()));

    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const MaterialApp(home: AiOnboardingScreen()),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pump();
    final testButton = find.text('Kiểm tra kết nối');
    await tester.scrollUntilVisible(
      testButton,
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(testButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.textContaining('Vui lòng nhập API Key trước khi kiểm tra kết nối'),
      findsOneWidget,
    );
    expect(find.textContaining('Bad state:'), findsNothing);
    expect(find.textContaining('StateError'), findsNothing);
    expect(find.textContaining('Exception'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets(
      'Fresh install with empty DB navigates all 4 tabs cleanly without exceptions',
      (tester) async {
    late AppDatabase appDb;
    await tester.runAsync(() async {
      appDb = await AppDatabase.openInMemory();
    });
    addTearDown(() async => tester.runAsync(() => appDb.close()));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
        ],
        child: const OpenNovelAiApp(),
      ),
    );
    await _waitFor(tester, find.text('Tủ Truyện'));

    for (final tab in ['Khám Phá', 'Xếp Hạng', 'Cài Đặt', 'Tủ Truyện']) {
      await tester.tap(find.text(tab).last);
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Tab $tab threw an exception');
    }

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
