import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_novel_ai/core/parser/source_repo_manager.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/core/storage/secure_source_cookie_store.dart';
import 'package:open_novel_ai/ui/settings/cloudflare_verify_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('Cloudflare WebViews accept only HTTP(S) URLs with a host', () {
    for (final url in [
      'file:///etc/hosts',
      'javascript:alert(1)',
      'data:text/html,<h1>Sample</h1>',
      'https:',
      '/relative/path',
    ]) {
      expect(CloudflareVerifyScreen.isAllowedWebUrl(Uri.tryParse(url)), isFalse);
    }
    expect(CloudflareVerifyScreen.isAllowedWebUrl(null), isFalse);
    for (final url in ['https://example.invalid', 'http://example.invalid/path']) {
      expect(CloudflareVerifyScreen.isAllowedWebUrl(Uri.parse(url)), isTrue);
    }
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('rejects file URLs before creating a $platform WebView',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: CloudflareVerifyScreen(
              sourceId: 'sample',
              url: 'file:///etc/hosts',
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text(
          'URL không hợp lệ (chỉ hỗ trợ http:// hoặc https://): file:///etc/hosts',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('CloudflareCookieHelper & SourceRepoManager.updateSourceHeaders (GĐ 10.4)', () {
    test('normalizes quoted JS cookie strings cleanly', () {
      expect(
        CloudflareCookieHelper.normalizeJsString('"cf_clearance=abc123; sid=9"'),
        'cf_clearance=abc123; sid=9',
      );
      expect(CloudflareCookieHelper.normalizeJsString('null'), '');
      expect(CloudflareCookieHelper.normalizeJsString(null), '');
      expect(
        CloudflareCookieHelper.normalizeJsString('cf_clearance=xyz'),
        'cf_clearance=xyz',
      );
    });

    test('merges Cookie header without overwriting existing Referer header', () async {
      final db = await AppDatabase.openInMemory();
      addTearDown(db.close);

      final manager = SourceRepoManager(db: db.db);
      await manager.importFromJsonString('''
      {
        "id": "src_cf",
        "name": "CF Mock Source",
        "base_url": "https://cf-mock.invalid",
        "headers": { "Referer": "https://cf-mock.invalid/" }
      }
      ''');

      await manager.updateSourceHeaders('src_cf', {
        'Cookie': 'cf_clearance=test_token_123',
        'User-Agent': 'OpenNovelTestUA',
      });

      final updated = await manager.getSourceById('src_cf');
      expect(updated, isNotNull);
      expect(updated!.requiresWebviewCookie, isTrue);
      expect(updated.headers['Referer'], 'https://cf-mock.invalid/');
      expect(updated.headers['Cookie'], 'cf_clearance=test_token_123');
      expect(updated.headers['User-Agent'], 'OpenNovelTestUA');
    });

    testWidgets('desktop fallback screen saves manually pasted Cookie and pops true', (tester) async {
      late AppDatabase db;
      late SourceRepoManager manager;
      await tester.runAsync(() async {
        db = await AppDatabase.openInMemory();
        manager = SourceRepoManager(db: db.db);
        await manager.importFromJsonString('''
        {
          "id": "src_cf_ui",
          "name": "CF UI Source",
          "base_url": "https://cf-ui.invalid"
        }
        ''');
      });

      final secretStore = InMemorySecretStore();
      bool? popResult;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            secretStoreProvider.overrideWithValue(secretStore),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    popResult = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => const CloudflareVerifyScreen(
                          sourceId: 'src_cf_ui',
                          url: 'https://cf-ui.invalid/chapter/1',
                          forceDesktopFallback: true,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open CF'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open CF'));
      await tester.pumpAndSettle();

      expect(find.text('Xác minh Cloudflare thủ công'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).first,
        'cf_clearance=manual_session_ok',
      );
      await tester.tap(find.text('Đã xong & Lưu phiên'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();

      expect(popResult, isTrue);
      SourcePluginRecord? updated;
      Map<String, String>? secureHeaders;
      await tester.runAsync(() async {
        updated = await manager.getSourceById('src_cf_ui');
        secureHeaders = await SecureSourceCookieStore(secretStore)
            .loadSessionHeaders('src_cf_ui');
      });
      // Cookie phải nằm trong SecureSourceCookieStore, KHÔNG lưu plain-text trong SQLite (GĐ 14.4).
      expect(secureHeaders?['Cookie'], 'cf_clearance=manual_session_ok');
      expect(updated?.requiresWebviewCookie, isTrue);
      expect(updated?.headers.containsKey('Cookie'), isFalse);

      // Xóa cây widget & xả timer SnackBar trước khi đóng DB.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => db.close());
    });
  });
}
