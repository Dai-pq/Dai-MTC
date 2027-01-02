import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:open_novel_ai/core/ai/translation_engine_factory.dart';
import 'package:open_novel_ai/core/parser/source_http_client.dart';
import 'package:open_novel_ai/core/source/source_service.dart';
import 'package:open_novel_ai/core/storage/app_database.dart';
import 'package:open_novel_ai/core/storage/book_repository.dart';
import 'package:open_novel_ai/core/storage/providers.dart';
import 'package:open_novel_ai/core/storage/secure_ai_key_store.dart';
import 'package:open_novel_ai/core/storage/stable_id.dart';
import 'package:open_novel_ai/core/translator/vietphrase_dictionary_store.dart';
import 'package:open_novel_ai/ui/router/app_router.dart';
import 'package:open_novel_ai/ui/theme/app_theme.dart';

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxTries = 80,
}) async {
  for (var i = 0; i < maxTries; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'Windows Real E2E: Offline Filter default -> 1-URL 3-chapter Auto-Source -> Auto-convert metadata -> Offline Reader translate (0 API Key)',
      (tester) async {
    // 1. Dựng HTTP server thật cục bộ (127.0.0.1) mô phỏng 1 web truyện Trung hoàn chỉnh có 3 chương + rác lặp + form tìm kiếm.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => server.close(force: true));

    final requestedPaths = <String>[];
    server.listen((HttpRequest req) async {
      final path = req.uri.path;
      requestedPaths.add(path);
      String body;
      if (path == '/book/1/') {
        body = '''
<!DOCTYPE html>
<html>
  <head><meta charset="utf-8"><title>沧澜秘境</title></head>
  <body>
    <form action="/search" method="get">
      <input type="search" name="keyword" placeholder="搜索书名" />
    </form>
    <div class="book-info">
      <h1>沧澜秘境</h1>
      <a itemprop="author">林风</a>
      <div id="intro">他在大殿中修炼最强大的剑气，踏上修仙之路。</div>
    </div>
    <ul class="list-chapter">
      <li><a href="/book/1/ch-1.html">第一章 筑基初期</a></li>
      <li><a href="/book/1/ch-1.html#dup">第一章 筑基初期 (trùng)</a></li>
      <li><a href="/book/1/ch-2.html">第二章 秘境开启</a></li>
      <li><a href="/book/1/ch-3.html">第十二章 突破金丹</a></li>
      <li><a href="/book/1/ch-4.html">第十三章 宗门大比</a></li>
    </ul>
  </body>
</html>
''';
      } else if (path == '/book/1/ch-1.html') {
        body = '''
<html><body>
  <div id="content">
    <div class="site-promo">Quảng cáo lặp lại trên mọi chương cần tự động xóa bỏ</div>
    <p>陆清羽冷哼一声，他的长剑已经发出最强大的剑气，在大殿中运转灵力，突破筑基初期。</p>
    <p>他在秘境中看见妖兽，神识迅速发现前方的危险。</p>
  </div>
</body></html>
''';
      } else if (path == '/book/1/ch-2.html') {
        body = '''
<html><body>
  <div id="content">
    <div class="site-promo">Quảng cáo lặp lại trên mọi chương cần tự động xóa bỏ</div>
    <p>第二章内容很长，师兄拱手道，在山峰上修炼功法与丹药，实力越快越强。</p>
  </div>
</body></html>
''';
      } else if (path == '/book/1/ch-3.html') {
        body = '''
<html><body>
  <div id="content">
    <div class="site-promo">Quảng cáo lặp lại trên mọi chương cần tự động xóa bỏ</div>
    <p>第十二章内容很长，道友笑道，我的丹田已经突破金丹期，雷之力震撼天地。</p>
  </div>
</body></html>
''';
      } else if (path == '/search') {
        body = '''
<html><body>
  <div class="list-truyen">
    <div class="row">
      <h3 class="truyen-title"><a href="/book/1/">沧澜秘境</a></h3>
      <span class="author">林风</span>
    </div>
    <div class="row">
      <h3 class="truyen-title"><a href="/book/2/">青元剑典</a></h3>
      <span class="author">墨羽</span>
    </div>
  </div>
</body></html>
''';
      } else if (path == '/hot/') {
        body = '''
<html><body>
  <div class="header"><h1>Danh sách truyện đề cử nổi bật hôm nay</h1></div>
  <div class="list-truyen">
    <div class="row">
      <h3 class="truyen-title"><a href="/book/1/">沧澜秘境 — Thương Lan Bí Cảnh</a></h3>
      <span class="author">林风</span>
    </div>
    <div class="row">
      <h3 class="truyen-title"><a href="/book/2/">青元剑典 — Thanh Nguyên Kiếm Điển</a></h3>
      <span class="author">墨羽</span>
    </div>
    <div class="row">
      <h3 class="truyen-title"><a href="/book/3/">太古神王 — Thái Cổ Thần Vương</a></h3>
      <span class="author">净无痕</span>
    </div>
  </div>
</body></html>
''';
      } else {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }

      req.response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
      req.response.write(body);
      await req.response.close();
    });

    final baseUrl = 'http://127.0.0.1:${server.port}';
    final bookUrl = '$baseUrl/book/1/';

    final appDb = await AppDatabase.openInMemory();
    addTearDown(appDb.close);

    // Cô lập thư mục từ điển cục bộ để không đụng dữ liệu thật của người dùng.
    final tempDictDir =
        await Directory.systemTemp.createTemp('opennovel_e2e_dict_');
    addTearDown(() async {
      VietPhraseDictionaryStore.clearGlobalRamCache();
      if (await tempDictDir.exists()) {
        await tempDictDir.delete(recursive: true);
      }
    });
    final dictStore = VietPhraseDictionaryStore(customDirectory: tempDictDir);
    await dictStore.saveLayerText(
      VietPhraseLayer.names,
      '陆清羽=Lục Thanh Vũ\n沧澜=Thương Lan\n',
    );
    await dictStore.saveLayerText(
      VietPhraseLayer.luatNhan,
      '踏上{0}之路=bước lên con đường {0}\n',
    );

    final httpClient = SourceHttpClient(minIntervalPerDomain: Duration.zero);
    final router = createAppRouter(initialLocation: '/settings');

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          sourceHttpClientProvider.overrideWithValue(httpClient),
          sourceServiceProvider.overrideWithValue(
            SourceService(httpClient: httpClient),
          ),
          vietPhraseDictionaryProvider.overrideWith(
            (ref) => dictStore.loadDictionary(),
          ),
        ],
        child: MaterialApp.router(
          theme: AppTheme.dark(),
          routerConfig: router,
        ),
      ),
    );

    // === PHẦN 1: Kiểm tra Bộ lọc dịch Offline mặc định (0 API Key) ===
    await _pumpUntilFound(tester, find.text('Bộ lọc dịch Offline (VietPhrase)'));
    expect(find.text('Bộ lọc dịch Offline (VietPhrase)'), findsOneWidget);
    expect(
      find.text('Tự động lọc tên truyện, văn án & mục lục'),
      findsOneWidget,
    );

    // Mở màn hình Bộ lọc dịch & AI -> kiểm tra nút "Kiểm tra kết nối" chạy offline 0 đồng
    await tester.tap(find.text('Bộ lọc dịch Offline (VietPhrase)'));
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.text('Kiểm tra kết nối'));
    await tester.scrollUntilVisible(
      find.text('Kiểm tra kết nối'),
      300,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('Kiểm tra kết nối'));
    await _pumpUntilFound(
      tester,
      find.textContaining('Bộ lọc dịch Offline sẵn sàng'),
    );
    expect(
      find.textContaining('Bộ lọc dịch Offline sẵn sàng'),
      findsOneWidget,
    );
    expect(find.textContaining('Chương 12'), findsOneWidget);

    // Quay lại Cài Đặt -> mở Quản lý kho nguồn truyện
    await tester.tap(find.byIcon(Icons.arrow_back).last);
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.text('Quản lý kho nguồn truyện (JSON)'));
    await tester.tap(find.text('Quản lý kho nguồn truyện (JSON)'));
    await tester.pumpAndSettle();

    // === PHẦN 2: Tự lấy nguồn truyện 0-API chỉ từ 1 URL -> tải đủ 3 chương mẫu & lọc rác lặp ===
    await _pumpUntilFound(tester, find.text('Tự lấy nguồn từ 1 link truyện'));
    await tester.tap(find.text('Tự lấy nguồn từ 1 link truyện'));
    await tester.pumpAndSettle();

    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), bookUrl);
    await tester.enterText(fields.at(2), 'Nguồn Trung Tự Dò E2E');
    await tester.tap(find.text('Tự phân tích'));

    // Chờ tải xong trang chi tiết + đủ 3 chương mẫu và hiện màn xem thử
    await _pumpUntilFound(
      tester,
      find.text('Xem thử & Chỉnh sửa nguồn (0 AI)'),
      maxTries: 120,
    );
    expect(find.text('Xem thử & Chỉnh sửa nguồn (0 AI)'), findsOneWidget);
    expect(
      find.textContaining('Xem thử chương mẫu (3/3 ổn định):'),
      findsOneWidget,
    );
    expect(find.text('Ch. 1'), findsOneWidget);
    expect(find.text('Ch. 2'), findsOneWidget);
    expect(find.text('Ch. 3'), findsOneWidget);

    // Xác minh server thực sự chỉ bị gọi đúng 3 chương mẫu đầu (không gọi ch-4, không tải trùng ch-1)
    expect(requestedPaths, contains('/book/1/'));
    expect(requestedPaths, contains('/book/1/ch-1.html'));
    expect(requestedPaths, contains('/book/1/ch-2.html'));
    expect(requestedPaths, contains('/book/1/ch-3.html'));
    expect(requestedPaths, isNot(contains('/book/1/ch-4.html')));

    // Xác minh khối rác lặp `.site-promo` đã tự động bị xóa khỏi bản xem trước Ch. 1, Ch. 2, Ch. 3
    expect(find.textContaining('Quảng cáo lặp lại'), findsNothing);
    expect(find.textContaining('陆清羽'), findsOneWidget);

    // Bấm chuyển sang Ch. 2 và Ch. 3 ngay trên màn xem thử
    final ch2Chip = find.widgetWithText(ChoiceChip, 'Ch. 2');
    await tester.ensureVisible(ch2Chip);
    await tester.pumpAndSettle();
    await tester.tap(ch2Chip);
    await tester.pumpAndSettle();
    expect(find.textContaining('第二章内容很长'), findsOneWidget);
    expect(find.textContaining('Quảng cáo lặp lại'), findsNothing);

    final ch3Chip = find.widgetWithText(ChoiceChip, 'Ch. 3');
    await tester.ensureVisible(ch3Chip);
    await tester.pumpAndSettle();
    await tester.tap(ch3Chip);
    await tester.pumpAndSettle();
    expect(find.textContaining('第十二章内容很长'), findsOneWidget);
    expect(find.textContaining('Quảng cáo lặp lại'), findsNothing);

    // Lưu nguồn vào Kho nguồn
    await tester.tap(find.text('Lưu vào Kho nguồn'));
    await _pumpUntilFound(tester, find.text('Nguồn Trung Tự Dò E2E'));
    expect(find.text('Nguồn Trung Tự Dò E2E'), findsOneWidget);

    // === PHẦN 3: Mở truyện bằng nguồn vừa tạo -> tự lọc metadata 0 đồng + đọc dịch offline ===
    final sources = await appDb.db.query('sources');
    expect(sources.length, 1);
    final sourceId = sources.first['id'] as String;

    final repo = BookRepository(appDb.db);
    final bookId = stableBookId(sourceId, bookUrl);
    await repo.upsertBookPreservingState(
      BookRecord(
        id: bookId,
        bookIdentityKey: bookId,
        sourceId: sourceId,
        url: bookUrl,
        title: '沧澜秘境',
        author: '林风',
        intro: '他在大殿中修炼最强大的剑气，踏上修仙之路。',
        inHistory: true,
      ),
    );

    unawaited(router.push('/book/$bookId'));
    await tester.pumpAndSettle();

    // Chờ tự đồng bộ mục lục từ nguồn vừa tạo (4 chương) và kiểm tra metadata tự lọc sang tiếng Việt
    await _pumpUntilFound(tester, find.text('4 chương • Đang ra'));
    expect(find.textContaining('Thương Lan bí cảnh'), findsWidgets);
    expect(find.textContaining('Lâm phong'), findsOneWidget);
    expect(find.text('Đã lọc (0đ)'), findsOneWidget);
    expect(
      find.textContaining('bước lên con đường tu tiên'),
      findsOneWidget,
    );

    // Mở tab D.S Chương -> kiểm tra tên chương đã tự lọc sang tiếng Việt (0 API)
    await tester.tap(find.text('D.S Chương'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chương 1'), findsWidgets);
    expect(find.textContaining('Chương 12'), findsWidgets);

    // Mở Chương 1 trong ReaderScreen -> bấm Dịch Offline (0 API Key)
    await tester.tap(find.text('Đọc ngay'));
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.textContaining('陆清羽冷哼一声'));

    // Xác minh quảng cáo lặp `.site-promo` không xuất hiện khi tải chương thật
    expect(find.textContaining('Quảng cáo lặp lại'), findsNothing);

    // Bấm nút dịch (mặc định dùng Bộ lọc dịch Offline 0 API Key)
    expect(find.byIcon(Icons.translate), findsOneWidget);
    await tester.tap(find.byIcon(Icons.translate));
    await _pumpUntilFound(tester, find.textContaining('hừ lạnh một tiếng'));
    expect(find.textContaining('trường kiếm của hắn'), findsOneWidget);
    expect(find.textContaining('cường đại nhất'), findsOneWidget);
    expect(find.textContaining('Trúc Cơ sơ kỳ'), findsWidgets);

    // Xác minh hoàn toàn 0 token AI đã tiêu tốn trong SQLite `translations`
    final transRows = await appDb.db.query('translations');
    expect(transRows.length, 1);
    expect(transRows.first['tokens_in'], 0);
    expect(transRows.first['tokens_out'], 0);
    expect(transRows.first['model'], 'vietphrase-offline');

    // Xác nhận bộ lọc không làm mất bản gốc (non-destructive) và ReaderScreen dùng SliverList (#6)
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(SliverList), findsOneWidget);
    expect(
      TranslationEngineFactory.sharedVietPhraseStore,
      isNotNull,
    );

    // === PHẦN 4 (#7): Kiểm chứng màn Nhật ký lỗi chẩn đoán & Tự dò danh mục Khám Phá + Thử tìm kiếm trực tiếp ===
    router.go('/settings/diagnostics');
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.text('Nhật ký lỗi chẩn đoán'));
    expect(find.text('Nhật ký lỗi chẩn đoán'), findsOneWidget);

    router.go('/settings/sources');
    await tester.pumpAndSettle();
    await _pumpUntilFound(tester, find.byTooltip('Sửa nguồn'));
    await tester.tap(find.byTooltip('Sửa nguồn'));
    await tester.pumpAndSettle();
    expect(find.text('Chỉnh sửa nguồn: Nguồn Trung Tự Dò E2E'), findsOneWidget);

    // Cuộn xuống cuối dialog để thử "Thử tìm kiếm ngay" + "Tự dò danh mục" thật qua HTTP loopback.
    final dialogScroll = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(SingleChildScrollView),
    );
    for (var i = 0; i < 6; i++) {
      await tester.drag(dialogScroll, const Offset(0, -320));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Thử tìm kiếm ngay'));
    await _pumpUntilFound(
      tester,
      find.text('Khớp 2 truyện (hiển thị tối đa 5):'),
    );
    expect(find.text('Khớp 2 truyện (hiển thị tối đa 5):'), findsOneWidget);

    await tester.drag(dialogScroll, const Offset(0, -320));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Link trang danh mục / bảng xếp hạng'),
      '$baseUrl/hot/',
    );
    await tester.tap(find.text('Tự dò danh mục'));
    await _pumpUntilFound(
      tester,
      find.textContaining('Đã tự dò mục "hot" (3 truyện'),
    );
    expect(
      find.textContaining('Đã tự dò mục "hot" (3 truyện'),
      findsOneWidget,
    );

    await tester.tap(find.text('Lưu thay đổi'));
    await tester.pumpAndSettle();
    await _pumpUntilFound(
      tester,
      find.text('Đã cập nhật cấu hình nguồn "Nguồn Trung Tự Dò E2E".'),
    );
    expect(
      find.text('Đã cập nhật cấu hình nguồn "Nguồn Trung Tự Dò E2E".'),
      findsOneWidget,
    );
  });
}
