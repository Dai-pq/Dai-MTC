import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/ai/openai_compatible_engine.dart';
import 'package:open_novel_ai/core/ai/translation_engine.dart';
import 'package:open_novel_ai/core/ai/translation_engine_factory.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/ui/reader/replace_rules_screen.dart';
import 'package:open_novel_ai/ui/settings/glossary_screen.dart';
import 'package:open_novel_ai/ui/settings/source_manager_screen.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

void main() {
  group('PERF-06: Shared Dio & Dialog self-disposing TextEditingControllers', () {
    test('TranslationEngineFactory reuses a single Dio instance across engines',
        () async {
      const cfg = SavedAiConfig(
        providerKind: AiProviderKind.gemini,
        apiKey: 'test-key',
        model: 'gemini-3.5-flash-lite',
        baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      );

      final defaultEngine1 =
          await TranslationEngineFactory.create(cfg) as OpenAiCompatibleEngine;
      final defaultEngine2 =
          await TranslationEngineFactory.create(cfg) as OpenAiCompatibleEngine;
      expect(
        identical(defaultEngine1.dioClient, defaultEngine2.dioClient),
        isTrue,
      );
      expect(
        identical(defaultEngine1.dioClient, TranslationEngineFactory.sharedAiDio),
        isTrue,
      );

      final customDio = Dio();
      addTearDown(customDio.close);
      final injected1 = await TranslationEngineFactory.create(
        cfg,
        dio: customDio,
      ) as OpenAiCompatibleEngine;
      final injected2 = await TranslationEngineFactory.create(
        cfg,
        dio: customDio,
      ) as OpenAiCompatibleEngine;
      expect(identical(injected1.dioClient, customDio), isTrue);
      expect(identical(injected1.dioClient, injected2.dioClient), isTrue);
    });

    testWidgets(
        'Dialog StatefulWidgets dispose controllers safely after pop animation without use-after-dispose errors',
        (tester) async {
      late AppDatabase appDb;
      await tester.runAsync(() async {
        appDb = await AppDatabase.openInMemory();
      });
      addTearDown(() async => tester.runAsync(() => appDb.close()));

      // 1. ReplaceRulesScreen dialog: mở -> nhập -> lưu -> chờ pop animation kết thúc.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(appDb),
            secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const ReplaceRulesScreen(),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Thêm quy tắc'));
      await tester.pumpAndSettle();
      final ruleFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(ruleFields.at(0), 'tu 6');
      await tester.enterText(ruleFields.at(1), 'tu vi');
      await tester.tap(find.text('Lưu'));
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('"tu 6" → "tu vi"').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('"tu 6" → "tu vi"'), findsOneWidget);

      // 2. GlossaryScreen dialog: mở -> nhập -> lưu -> chờ pop animation kết thúc.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(appDb),
            secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const GlossaryScreen(),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Thêm thuật ngữ'));
      await tester.pumpAndSettle();
      final glossaryFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(glossaryFields.at(0), '林风');
      await tester.enterText(glossaryFields.at(1), 'Lâm Phong');
      await tester.tap(find.text('Lưu'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 3. SourceManagerScreen dialogs (Import + Auto-Parser): mở -> nhập -> hủy an toàn.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(appDb),
            secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const SourceManagerScreen(),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Thêm nguồn'));
      await tester.pumpAndSettle();
      final importFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(importFields.first, 'https://example.invalid/s.json');
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Tạo nguồn tự động từ URL (Auto-Parser)'));
      await tester.pumpAndSettle();
      final autoFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(autoFields.at(0), 'https://example.invalid/book/1');
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
