# PERF REVIEW — Thẩm định Hiệu năng, Độ ổn định & Tối ưu OpenNovelAI (`Dai-MTC`)

> **Phiên bản mã nguồn thẩm định:** `0.4.0+5`, nhánh `main` tại commit `10ead16` (sau khi merge toàn bộ 32/32 mã QA Hardening PR #1; CI run `53010480015` / `53012554440` xanh 100%).  
> **Đối chiếu tài liệu:** `docs/SPEC.md` (v1.2), `docs/TEST_PLAN.md`, `.agent/HANDOFF.md`, `pubspec.yaml`, `android/app/build.gradle.kts`, `.github/workflows/ci.yml`, toàn bộ mã nguồn `lib/`.  
> **Quy ước nhãn bắt buộc:**
> - **`[Đã đo]`**: Số đo thực tế thu được trong lượt thẩm định này (benchmark SQLite 3.49.1 trên schema v2 thật với 500 truyện / 100.000 chương; giải nén kiểm kê byte APK & Windows ZIP release thật từ `build_artifacts/v030_final` & CI run `53010480015`).
> - **`[Đọc code]`**: Xác minh trực tiếp từ mã nguồn kèm `file:dòng`.
> - **`[Suy đoán]`**: Hệ quả vận hành suy luận từ mã nguồn và cơ chế nền tảng Flutter/Android/Windows (chưa đo trực tiếp bằng Flutter DevTools trên thiết bị thật).
>
> **Giới hạn môi trường đo:** Flutter SDK cục bộ tại `E:\sdks\flutter` bị treo khi tạo `flutter_tools.snapshot`, và chưa kết nối thiết bị Android trong lượt này. Vì vậy **chưa đo được** frame time UI/Raster thật, biểu đồ RSS/PSS sau 1–2 giờ đọc, và mức hao pin thật (xem Mục 9 để tự đo).

---

## 1. Khởi động (Startup)

### PERF-01 — Windows khởi chạy `NewChapterCheckRunner.runOnce()` ngay lúc mở app không cooldown và thiếu cookie
- **Bằng chứng `[Đọc code]`:** `lib/main.dart:15-20` gọi `unawaited(NewChapterBackgroundScheduler.initializeOnStartup(database))` → `lib/workers/notification_service.dart:245-261` trên Windows tạo `SourceService()` **không truyền `cookieStore`**, rồi gọi ngay `runner.runOnce()` tuần tự trên mọi truyện `notify_enabled = 1` ở **mỗi lần mở app**, không kiểm tra `last_check_at`. Ngoài ra `AppDatabase.openDefault()` chạy `await` trước `runApp()` (`lib/main.dart:15`), và `ReaderSettingsNotifier._restore()` (`lib/core/storage/providers.dart:174-199`) đọc `app_settings` bất đồng bộ sau khi mở màn đầu.
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Trên Windows, nếu người dùng bật thông báo 30 truyện rồi đóng/mở app vài lần trong 10 phút, ứng dụng tự gửi hàng chục request HTTP nền ngay khi mở (tranh băng thông với thao tác mở chương/khám phá, dễ bị nguồn chặn 429), còn nguồn cần cookie Cloudflare luôn fail âm thầm. Trên Android, `initializeOnStartup` nhẹ hơn (chỉ đăng ký `Workmanager` `initialDelay: 15m` với `ExistingPeriodicWorkPolicy.keep`).
- **Cách sửa:** (1) Trên Windows, bỏ qua sách có `now - last_check_at < 6 giờ` trong `initializeOnStartup` và truyền `SecureSourceCookieStore(FlutterSecureSecretStore())` cho `SourceService`; (2) Trì hoãn kích hoạt 10–15 giây sau khung hình đầu tiên.
- **Công sức:** Nhỏ (~30 phút) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 100% số sách `notify_enabled = 1` bị gọi mạng ngay tại `t = 0s` mỗi lần mở Windows → Mục tiêu: 0 request mạng lúc khởi động nếu đã kiểm tra trong vòng 6 giờ gần nhất; trễ ≥ 10 giây sau frame đầu khi cần kiểm tra.

---

## 2. Giao diện (UI Rendering, Cuộn, Lật trang, Streaming, Rebuild thừa)

### PERF-02 — `ReaderScreen` cuộn dọc không ảo hóa (non-virtualized) + `setState` toàn màn hình mỗi 2% cuộn và trên MỖI gói SSE
- **Bằng chứng `[Đọc code]`:**
  1. `lib/ui/reader/reader_screen.dart:1463-1556`: `_buildScrollBody` bọc `SelectionArea` → `SingleChildScrollView` → `Column(children: [..._buildInteractiveTranslatedParagraphs(...)])`, dựng **tất cả** đoạn văn của chương cùng lúc (không dùng `ListView.builder` / `SliverList`).
  2. `lib/ui/reader/reader_screen.dart:135-144`: `_onScroll()` gọi `setState(() => _progress = pct)` mỗi khi cuộn lệch `>= 0.02` (~50 lần/chương), gây rebuild **toàn bộ `ReaderScreen`** (gồm cả `SelectionArea` và toàn bộ cây hàng trăm `GestureDetector` + `Column` + `Text`) chỉ để cập nhật chữ `percentText` trên thanh tiêu đề!
  3. `lib/ui/reader/reader_screen.dart:519-522` + `lib/core/ai/openai_compatible_engine.dart:332-336`: Trong khi stream SSE, mỗi token/delta về (`onDelta`) lại chạy `formatLiveStreamPreview(rawBuf.toString())` — chuyển toàn bộ `StringBuffer` sang `String`, tách dòng bằng `RegExp`, thay prefix trên **mọi dòng từ đầu chương** (`O(N^2)` theo số chunk), rồi gọi `setState(() => _streamingPreviewText = liveText)` không throttle, rebuild toàn bộ `ReaderScreen` hàng trăm lần/chương.
  4. `lib/ui/reader/reader_screen.dart:111-126`: Tự động cuộn dùng `Timer.periodic(const Duration(milliseconds: 40), ...)` (25 Hz cố định, không đồng bộ VSync) nên lệch nhịp với màn hình 60/90/120 Hz.
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Chương dài (>8.000 chữ hoặc >150 đoạn, nhất là chế độ Song ngữ gấp đôi số `Text`) bị khựng nhẹ mỗi 2% khi vuốt nhanh; khi dịch SSE trên máy Android tầm trung, UI giật rõ rệt và nóng máy do layout lại toàn văn bản liên tục; chế độ Tự động cuộn trông hơi rung (micro-stutter) ở 60/120 Hz.
- **Cách sửa:**
  1. Đổi `_progress` sang `ValueNotifier<double>` + `ValueListenableBuilder<double>` chỉ bọc đúng `Text(percentText)` trên header (xóa `setState` khỏi `_onScroll`).
  2. Throttle cập nhật `_streamingPreviewText` theo chu kỳ 80–100 ms (bằng `ValueNotifier<String?>`) và xử lý delta theo dòng mới thay vì re-regex toàn bộ `rawBuf` mỗi token.
  3. Chuyển `_buildScrollBody` sang `CustomScrollView` + `SliverList.builder` (với chế độ Cuộn dọc dài) để ảo hóa đoạn văn.
  4. Đổi `_autoScrollTimer` sang `Ticker` (`SingleTickerProviderStateMixin`) tính bước cuộn theo `elapsed` thực tế.
- **Công sức:** Trung bình (0,5–1 ngày) · **Rủi ro:** Trung bình (cần kiểm tra kỹ `SelectionArea` khi kết hợp `SliverList.builder` và khôi phục `scrollOffset`).
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` ~50 lần full-screen rebuild/chương khi cuộn + 200–400 lần full-screen rebuild & `O(N^2)` regex khi stream SSE + 25 Hz auto-scroll → Mục tiêu: 0 lần rebuild nội dung chính khi cập nhật `%`, tối đa 10–12 lần cập nhật UI/giây khi SSE stream, auto-scroll bám đúng nhịp VSync 60/120 Hz, `p99 frame build time < 16 ms` (đo bằng Flutter DevTools Profile).

### PERF-03 — `ReaderPaginator.paginate()` chạy đồng bộ trên UI thread trong `LayoutBuilder` & đo `TextPainter` 2 lần mỗi đoạn tràn trang
- **Bằng chứng `[Đọc code]`:**
  1. `lib/ui/reader/reader_screen.dart:1355-1378`: `ReaderPaginator.paginate(...)` chạy **đồng bộ ngay trong `LayoutBuilder.builder`** trên main UI isolate.
  2. `lib/ui/reader/reader_paginator.dart:63-91`: Với mỗi đoạn tràn sang trang tiếp theo, `_measureHeight()` tạo và `layout()` một `TextPainter`, sau đó `_findSplitOffset()` lại tạo và `layout()` **thêm một `TextPainter` nữa** trên cùng chuỗi văn bản.
  3. `lib/ui/reader/reader_screen.dart:1744-1767` + `lib/core/storage/providers.dart:206-220`: Khi kéo thanh trượt `Cỡ chữ` hoặc `Giãn dòng` trong chế độ Lật trang, mỗi tick `onChanged` vừa ghi SQLite `app_settings` ngay lập tức, vừa gọi `ReaderScreen.build()` chạy lại `ReaderPaginator.paginate()` đồng bộ toàn bộ chương!
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Mở chương dài (>5.000 chữ) ở chế độ Lật trang, xoay màn hình, hoặc kéo thanh trượt Cỡ chữ/Giãn dòng gây khựng khung hình rõ rệt (rớt frame khi kéo slider).
- **Cách sửa:** (1) Gộp `_measureHeight` và `_findSplitOffset` dùng chung 1 lần `TextPainter.layout()` cho mỗi đoạn; (2) Với thanh trượt Cỡ chữ / Giãn dòng: chỉ lưu SQLite ở `onChangeEnd` (không ghi DB ở mỗi tick kéo), và debounce nhẹ 50–80 ms cho lần chia lại trang hoặc chỉ chia trước trang hiện tại ± 2 trang khi đang kéo.
- **Công sức:** Nhỏ–Trung bình (3–4 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 2 lần `TextPainter.layout()` cho mỗi đoạn tràn trang + 10–20 lần ghi SQLite + phân trang lại toàn chương khi kéo slider → Mục tiêu: giảm 50% số lần `TextPainter.layout()` trên đoạn tràn, 1 lần ghi SQLite tại `onChangeEnd`, kéo slider mượt không rớt frame (đo bằng DevTools Timeline).

### PERF-04 — `ExploreScreen` dùng `GridView.builder(shrinkWrap: true)` trong `ListView`; `RankingScreen` tạo `Future` mới ngay trong `build()`; `SearchScreen` rebuild cả màn theo từng phím gõ
- **Bằng chứng `[Đọc code]`:**
  1. `lib/ui/explore/explore_screen.dart:245, 410-430`: `_ExploreCoverGrid` đặt `GridView.builder(shrinkWrap: true, physics: NeverScrollableScrollPhysics())` bên trong `ListView`, bên trong mỗi card còn lồng thêm `LayoutBuilder` (`explore_screen.dart:454`) và `BookCoverImage` lại `ref.watch(allSourcesProvider)` (`lib/ui/widgets/book_cover_image.dart:70`). `shrinkWrap: true` vô hiệu hóa hoàn toàn lazy building — dựng toàn bộ 100% thẻ bìa (vd. 60–100 truyện) và bắn đồng loạt toàn bộ HTTP tải ảnh bìa trong 1 frame duy nhất!
  2. `lib/ui/ranking/ranking_screen.dart:184-188`: `_RankingListTab` truyền `future: manager.getExploreSection(...)` trực tiếp vào `FutureBuilder` trong `build()`. Mọi lần rebuild của `RankingScreen` (như bấm refresh, hiện snackbar, đổi media query) đều chạy lại SQLite + `jsonDecode` và nháy spinner.
  3. `lib/ui/search/search_screen.dart:257`: `TextField.onChanged: (_) => setState(() {})` rebuild toàn bộ cây `SearchScreen` (và chạy lại `_filter.apply(...)`) trên mỗi ký tự gõ chỉ để bật/tắt nút xóa `X`.
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Mở Khám Phá có nhiều truyện gây khựng khung hình ban đầu + bão kết nối tải ảnh; màn Xếp Hạng chớp loading khi tương tác; gõ từ khóa Tìm Kiếm làm tính lại bộ lọc liên tục trên danh sách kết quả.
- **Cách sửa:** (1) Đổi `ExploreScreen` sang `CustomScrollView` với `SliverGrid.builder` (bỏ `shrinkWrap: true` và bỏ `LayoutBuilder` lồng trong từng card); (2) Tạo `FutureProvider.family` hoặc giữ `Future` trong `State` cho `_RankingListTab`; (3) Dùng `ValueListenableBuilder<TextEditingValue>(valueListenable: _queryController, ...)` cho riêng `suffixIcon` trong `SearchScreen`.
- **Công sức:** Nhỏ (2–3 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 100% card trong Khám Phá bị dựng ngay khi mở; 1 truy vấn SQLite thừa mỗi rebuild ở Xếp Hạng; 1 lần `_filter.apply` mỗi phím gõ ở Tìm Kiếm → Mục tiêu: chỉ dựng các card trong viewport + cacheExtent (~12–18 card), 0 truy vấn thừa khi rebuild Xếp Hạng, 0 rebuild danh sách kết quả khi đang gõ từ khóa.

### PERF-05 — Nạp lại toàn bộ danh sách chương (`listChapters`) và tạo bản sao ngược trong `build()`
- **Bằng chứng `[Đọc code]`:**
  1. `lib/ui/reader/reader_screen.dart:262`: `_loadChapter()` gọi `await repo.listChapters(widget.bookId)` trên **mỗi lần chuyển Chương sau / Chương trước**. Với truyện 5.000 chương, mỗi lần lật chương đọc và serialize lại 5.000 dòng SQLite chỉ để tính `_currentIndex + 1`.
  2. `lib/ui/book_detail/book_detail_screen.dart:72-76, 250-260`: Bấm Đánh dấu (`_toggleBookmark`) hoặc Chuông (`_toggleNotify`) gọi `_scheduleReload()` → nạp lại toàn bộ 5.000 chương + toàn bộ `listTranslatedTitlesByBookId`.
  3. `lib/ui/book_detail/book_detail_screen.dart:509-510`: `_reverseToc ? _chapters.reversed.toList() : _chapters` cấp phát một `List` mới chứa 5.000 phần tử ở **mỗi lần `build()`** khi đang đảo ngược mục lục.
- **Ảnh hưởng tới người đọc `[Đã đo]` + `[Suy đoán]`:** Riêng SQLite C đọc 5.000 chương mất `6.10 ms` `[Đã đo]`, nhưng qua platform channel `sqflite` (Android) / Isolate (Windows) + tạo 5.000 `ChapterRecord`, lặp lại mỗi lần chuyển chương gây trễ thêm cảm nhận được và tạo rác GC không cần thiết.
- **Cách sửa:** (1) Trong `ReaderScreen`, giữ cache `_chapters` theo `widget.bookId`, chỉ tải lại khi danh sách rỗng hoặc `forceFetch`/không tìm thấy `chapterId`; (2) Trong `BookDetailScreen`, `_toggleBookmark`/`_toggleNotify` chỉ cập nhật `_book` (không cần query lại 5.000 chương); (3) Bỏ `.reversed.toList()`, truy cập trực tiếp `_chapters[_reverseToc ? _chapters.length - 1 - i : i]` trong `itemBuilder`.
- **Công sức:** Nhỏ (1–2 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 5.000 dòng đọc từ DB trên mỗi lần chuyển chương / bấm Bookmark → Mục tiêu: 0 lần đọc lại `chapters` khi chuyển chương trong cùng truyện hoặc đổi cờ Bookmark/Notify.

---

## 3. Bộ nhớ (Memory, Ảnh bìa, Rò rỉ tài nguyên, Đọc liên tục 1–2 giờ)

### PERF-06 — 14 `TextEditingController` trong hộp thoại không bao giờ gọi `.dispose()` + cache tĩnh RAM không giới hạn
- **Bằng chứng `[Đọc code]`:**
  1. **14 `TextEditingController` bị rò rỉ** (tạo cục bộ trong hàm mở dialog, không `dispose()` sau `await showDialog`):
     - `lib/ui/reader/reader_screen.dart:733, 734` (`patternCtrl`, `replaceCtrl`)
     - `lib/ui/reader/reader_screen.dart:811, 812` (`srcCtrl`, `viCtrl`)
     - `lib/ui/reader/reader_screen.dart:967` (`noteCtrl`)
     - `lib/ui/settings/ai_onboarding_screen.dart:60, 61` (`textCtrl`, `pathCtrl`)
     - `lib/ui/settings/glossary_screen.dart:53, 54` (`srcCtrl`, `viCtrl`)
     - `lib/ui/settings/source_manager_screen.dart:24, 25, 125, 126, 127` (`urlCtrl`, `jsonCtrl`, `detailUrlCtrl`, `chapterUrlCtrl`, `nameCtrl`)
  2. `lib/ui/book_detail/book_detail_screen.dart:29`: `static final Map<String, String> _introTranslationCache = {};` là cache tĩnh toàn cục **không có giới hạn kích thước (LRU/cap)** — giữ vĩnh viễn trong RAM suốt phiên chạy, đồng thời lại mất sạch khi tắt app (khiến người đọc có thể phải dịch lại văn án tốn token sau khi mở lại).
  3. `lib/core/ai/translation_engine_factory.dart:25` + `lib/core/ai/openai_compatible_engine.dart:35`: Mỗi lần dịch 1 chương (cả trong `ReaderScreen` và trong vòng lặp `RealQueueExecutor.execute` 50–100 chương!), factory tạo một `OpenAiCompatibleEngine` mới với **`Dio()` mới** và **không bao giờ gọi `dio.close()`**. Tương tự, với chế độ `vietphraseOffline`, `TranslationEngineFactory.create` gọi `store.loadDictionary()` đọc và parse lại toàn bộ 3 tệp từ điển (tối đa 25 MB/tệp) từ ổ đĩa vào RAM **mỗi chương 1 lần**!
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Trong phiên đọc/treo máy 1–2 giờ, mỗi chương mở 1 `HttpClient`/pool socket mới không tái sử dụng TLS keep-alive (tăng độ trễ ~150–400 ms/request + giữ socket chờ idle timeout); nếu bật `VietPhrase` treo máy 100 chương với bộ từ điển 10–20 MB sẽ gây tăng vọt RAM (GC spike) và cực chậm do nạp lại từ điển 100 lần; mở/đóng hộp thoại nhiều lần tích lũy listener `ChangeNotifier` chưa giải phóng.
- **Cách sửa:**
  1. Bọc `try { ... } finally { ctrl.dispose(); }` (hoặc chuyển sang `StatefulWidget` dialog tự `dispose`) cho toàn bộ 14 controller trên.
  2. Dùng chung 1 `Dio` singleton (từ Riverpod `Provider` có `ref.onDispose(dio.close)`) truyền vào `OpenAiCompatibleEngine`, và cache `VietPhraseDictionary` theo `(mtime, size)` của 3 tệp từ điển thay vì nạp lại mỗi chương.
  3. Giới hạn `_introTranslationCache` tối đa 100 mục (LRU đơn giản bằng `LinkedHashMap`) hoặc lưu nhẹ vào `explore_cache`/bảng đệm có sẵn.
- **Công sức:** Nhỏ (2–3 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 14 controller rò rỉ; 1 `Dio()` mới/chương (100 lần/phiên treo máy); 1 lần đọc full `VietPhrase` từ đĩa/chương → Mục tiêu: 0 controller rò rỉ, tái sử dụng 1 `Dio` pool duy nhất (keep-alive), 1 lần nạp `VietPhraseDictionary` mỗi khi tệp thay đổi.

### PERF-07 — Ảnh bìa `BookCoverImage` không có cache đĩa cục bộ & xem `allSourcesProvider` theo kiểu tuyến tính trên mọi card
- **Bằng chứng `[Đọc code]`:**
  - `lib/ui/widgets/book_cover_image.dart:68-107`: Dùng `Image.network(..., cacheWidth: (width * 2).round())`. Đã có `cacheWidth` (tốt, tránh giải mã ảnh gốc 2000×3000px chiếm 24 MB RAM/ảnh), **nhưng**:
    1. `Image.network` chỉ cache bitmap trong RAM (`imageCache` mặc định 100 MB / 1.000 ảnh) và **không có disk cache** qua lần khởi động lại app (cột `books.cover_local_path` đã có trong schema `app_database.dart:138` và được kiểm tra trong `backup_service.dart:317`, nhưng `BookRecord` và `BookCoverImage` chưa hề đọc/ghi!).
    2. Mỗi `BookCoverImage` trong lưới/danh sách đều `ref.watch(allSourcesProvider)` rồi quét tuyến tính `for (final s in sources)` trên mỗi lần build.
    3. `cacheWidth: (width * 2).round()` cố định hệ số `2` thay vì `MediaQuery.devicePixelRatioOf(context)` (trên Windows 1.0x giải mã gấp 4× số pixel thừa; trên điện thoại 3.0x hơi mờ nhẹ).
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Mỗi lần mở lại app (hoặc cuộn qua lại sau khi `imageCache` đẩy ảnh cũ ra), Tủ Truyện 100–500 bộ và Khám Phá phải tải lại ảnh bìa qua mạng từ đầu; khi mất mạng (offline) ảnh bìa trên Tủ Truyện biến mất thành icon mặc định.
- **Cách sửa:** (1) Tạo `sourceByIdMapProvider` (`Provider<Map<String, SourcePluginRecord>>`) để tra cứu `O(1)` và chỉ `ref.watch(sourceByIdMapProvider.select((m) => m[sourceId]))`; (2) Nếu muốn ảnh bìa offline & không tốn băng thông mà không cần thêm thư viện ngoài: tự viết disk-cache gọn ~100 dòng lưu ảnh bìa đã thu nhỏ vào `cache/covers/<sha256>.img` có giới hạn dung lượng (vd. 50 MB LRU) và tái sử dụng cho Tủ Truyện; (3) Dùng `devicePixelRatio` clamp `[1.0, 3.0]` cho `cacheWidth`.
- **Công sức:** Nhỏ (phần provider/DPR: 1 giờ) · Trung bình (nếu thêm disk cache bìa tự viết: 4–5 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 0% ảnh bìa được giữ khi khởi động lại/offline; quét `O(S)` trên mỗi card → Mục tiêu: tra cứu nguồn `O(1)` + cache đĩa bìa có trần 50 MB (tỷ lệ hit >95% trên Tủ Truyện khi mở lại app).

---

## 4. SQLite — Benchmark thực tế 500 truyện & 100.000 chương

### Thiết lập benchmark `[Đã đo]`
- **Môi trường:** Python `sqlite3` (SQLite **3.49.1**), **exact DDL `schemaVersion = 2`** từ `lib/core/storage/app_database.dart:93-295`, bật `PRAGMA foreign_keys = ON`, `PRAGMA busy_timeout = 5000`, `PRAGMA journal_mode = WAL`.
- **Tập dữ liệu giả lập:** **500 truyện**, **100.000 chương** (`book_000` có 5.000 chương; 499 truyện còn lại 190–191 chương/truyện), **15.000 `chapter_raw`** (~3.000 chữ Hán/chương), **10.000 `translations`** (~4.500 ký tự Việt/chương), **4.000 `render_cache`** (giả lập 2 phiên bản rule cũ còn sót), **50 `queue_sessions`** với **10.000 `download_queue`**.
- **Dung lượng DB sau khi seed & WAL checkpoint `[Đã đo]`:** **`241.42 MB`**.

| Truy vấn / Kịch bản | Kế hoạch hiện tại (`EXPLAIN QUERY PLAN`) `[Đã đo]` | Thời gian hiện tại (median) `[Đã đo]` | Đề xuất tối ưu | Thời gian sau tối ưu (median) `[Đã đo]` |
|---|---|---:|---|---:|
| **Q6** `listQueueSessionOverviews()` (50 phiên × 10k queue) | `SCAN download_queue USING INDEX idx_queue_status` (×50 truy vấn N+1) | **68.56 ms** | 1 query `GROUP BY session_id, status` + index `(session_id, status, id)` | **0.90 ms** (**76× nhanh hơn**) |
| **Q8** `DELETE 50 chương` (`ON DELETE CASCADE` sang `download_queue`) | Full scan `download_queue` (10k dòng) **mỗi chương bị xóa** (thiếu index `chapter_id`) | **47.86 ms** *(suy ra ~4,8s cho 5.000 chương)* | Thêm index `download_queue(chapter_id)` | **2.31 ms** (**20,7× nhanh hơn**) |
| **Q7** `DownloadQueueWorker` claim & đếm `done` | `SEARCH idx_queue_status (status=?)` (duyệt qua mọi session) | **0.17 ms / 0.67 ms** | Index `(session_id, status, id)` (`COVERING INDEX`) | **0.01 ms / 0.01 ms** |
| **Q3** `EpubExporter` đọc 2.000 chương (`getChapterContent` N+1 × 3 query = 6.000 query) | 6.000 query tuần tự theo PK | **118.81 ms** *(chưa tính IPC Android/FFI)* | 1 truy vấn `LEFT JOIN` theo lô | **71.39 ms** *(và bỏ 5.999 vòng IPC!)* |
| **Q4** `searchChaptersInBook` tiếng Việt có dấu (5.000 chương, kết quả ở ch. 4.950) | `LIMIT 100 OFFSET ?` (51 trang, `O(N^2)` skip rows) | **315.41 ms** *(max 378.42 ms)* | Keyset pagination `WHERE c.idx > ? LIMIT 100` | **239.17 ms** *(loại bỏ `OFFSET`)* |
| **Q9** `upsertChapters` 1.000 chương mới | `INSERT OR IGNORE` + `SELECT changes()` mỗi dòng (2.000 round-trip) | **8.01 ms** *(chưa tính IPC)* | Batch / bỏ `SELECT changes()` từng dòng | **5.82 ms** *(giảm 50% IPC round-trip)* |
| **Q5** `getTokenUsageSummary` (10.000 `translations`) | `SCAN t` + `USE TEMP B-TREE FOR ORDER BY` trả **10.000 dòng** về Dart | **68.69 ms** *(+ chi phí serialize 10k Map sang Dart)* | Gom nhóm SQL bắt đầu từ `translations` (trả ~50–60 dòng) | **~25–40 ms** *(tránh chuyển 10k Map; lưu ý không viết để SQLite scan 100k `chapters` — đã đo thấy bị chậm lên 75.18 ms!)* |
| **Q1** `listHistoryBooks` (250/500 truyện) | `SEARCH idx_books_history` + `USE TEMP B-TREE FOR ORDER BY` | **1.04 ms** | **KHÔNG cần tối ưu** | — |
| **Q2** `listChapters(bookId)` (5.000 chương) | `SEARCH idx_chapters_book_idx (book_id=?)` | **6.10 ms** | Giữ nguyên index; chỉ bỏ gọi lặp trong UI (PERF-05) | — |

### PERF-08 — Thiếu 2 index quan trọng trên `download_queue` & truy vấn N+1 ở `listQueueSessionOverviews` / `EpubExporter`
- **Bằng chứng `[Đã đo]` + `[Đọc code]`:**
  - `lib/core/storage/app_database.dart:273-283` chỉ có `idx_queue_status(status, id)`, **thiếu `download_queue(session_id, status, id)`** và **thiếu `download_queue(chapter_id)`**.
  - `lib/core/storage/book_repository.dart:1580-1612`: `listQueueSessionOverviews()` chạy N+1 query (1 query `GROUP BY status` cho mỗi session) — đã đo **68.56 ms** với 50 phiên / 10k mục, giảm xuống **0.90 ms** khi gộp 1 query + thêm index.
  - Khi đổi nguồn (`bindPendingBook` xóa toàn bộ `chapters` của truyện tại `book_repository.dart:548-552`), `ON DELETE CASCADE` quét toàn bảng `download_queue` cho **từng chương bị xóa** — đã đo **47.86 ms** cho 50 chương → tương đương ~4,8 giây cho truyện 5.000 chương, giảm xuống **2.31 ms** (giảm 20,7×) chỉ bằng 1 index `download_queue(chapter_id)`.
  - `lib/core/exporter/epub_exporter.dart:51-62` gọi `getChapterContent(ch.id)` (3 SQL query riêng) trong vòng lặp cho từng chương → 6.000 IPC round-trip cho 2.000 chương!
- **Ảnh hưởng tới người đọc:** Mở màn `Hàng đợi treo máy` hoặc đổi nguồn truyện dài bị đơ vài giây; xuất EPUB truyện dài tốn thời gian dài gấp nhiều lần cần thiết.
- **Cách sửa:**
  - Thêm `CREATE INDEX IF NOT EXISTS idx_download_queue_session_status ON download_queue(session_id, status, id);` và `CREATE INDEX IF NOT EXISTS idx_download_queue_chapter ON download_queue(chapter_id);` (có thể tạo qua `CREATE INDEX IF NOT EXISTS` trong `onOpen` hoặc nâng `schemaVersion = 3` — **cần hỏi duyệt nếu đổi `schemaVersion`**; tạo bằng `CREATE INDEX IF NOT EXISTS` trong `onOpen` an toàn và không phá schema v2 nhưng chỉ chạy nhanh nếu DB chưa quá lớn).
  - Viết lại `listQueueSessionOverviews()` dùng 1 câu `SELECT session_id, status, COUNT(*) FROM download_queue GROUP BY session_id, status`.
  - Viết phương thức `BookRepository.listChaptersWithContentBatch(bookId, {afterIdx, limit})` dùng 1 `LEFT JOIN` theo lô 200 chương cho `EpubExporter` và `searchChaptersInBook` (dùng keyset `c.idx > lastIdx` thay `OFFSET`).
- **Công sức:** Nhỏ (2–3 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đã đo]` Q6 `68.56 ms` → `< 2 ms`; Q8 (50 ch.) `47.86 ms` → `< 3 ms`; Q3 (2.000 ch.) 6.000 query → 10 query theo lô; Q4 `315.41 ms` (`OFFSET`) → `≤ 240 ms` (keyset).

### PERF-09 — `getRenderedTranslatedParagraphs` bỏ qua `render_cache` hoàn toàn & spawn `Isolate` mới mỗi lần mở chương
- **Bằng chứng `[Đọc code]`:** `lib/ui/reader/reader_screen.dart:340-345` và `lib/core/storage/book_repository.dart:1076-1097`: Khi truyện đã dịch và có ít nhất 1 `replace_rule`, mọi lần mở chương hoặc bấm chuyển chế độ Dịch/Song ngữ đều gọi `getRenderedTranslatedParagraphs` → **không đọc và không ghi `render_cache`**, mà gọi thẳng `TextReplacerIsolate.applyBatchInIsolate` → `Isolate.spawn()` + serialize toàn bộ đoạn & rule sang Isolate mới!
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Trên Android tầm trung, `Isolate.spawn()` tốn ~20–60 ms + cấp phát bộ nhớ Isolate mới **mỗi lần chuyển chương** dù chương đó đã đọc rồi và `replace_rules` không hề thay đổi.
- **Cách sửa:** Lưu kết quả JSON danh sách đoạn đã áp rule vào `render_cache` (hoặc cache bằng chính `chapterId` + `rulesVersion` phân biệt prefix `paras:` hoặc tách key version) để lần mở lại hit cache SQLite (< 1 ms, 0 `Isolate.spawn`).
- **Công sức:** Nhỏ (1–2 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 1 `Isolate.spawn` trên 100% lượt mở chương đã dịch khi có `replace_rules` → Mục tiêu: 0 `Isolate.spawn` khi cache hit (chỉ chạy 1 lần mỗi `(chapterId, rulesVersion)`).

---

## 5. Mạng và AI (Request trùng, Timeout, Retry, Hủy khi rời màn, Cache, Token)

### PERF-10 — Không hủy (`CancelToken`) request HTTP/AI khi người dùng rời màn hình hoặc chuyển chương nhanh
- **Bằng chứng `[Đọc code]`:**
  - `lib/core/parser/source_http_client.dart:83, 118`: `fetch()` tự tạo `CancelToken` nội bộ chỉ để chặn `maxResponseBytes`, **không nhận `CancelToken?`** từ caller.
  - `lib/core/ai/openai_compatible_engine.dart:138, 224`: `translate()` và `translateWithStream()` **không nhận `CancelToken?`**.
  - Khi người dùng rời `SearchScreen`, rời `BookDetailScreen` giữa lúc đồng bộ 50 trang TOC (`source_service.dart:301-355`), hoặc chuyển nhanh chương trong `ReaderScreen` khi chương cũ đang tải/stream AI, toàn bộ HTTP/SSE stream cũ vẫn chạy ngầm tới khi timeout (15s–120s) hoặc tải xong toàn bộ 50 trang TOC!
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Người dùng bấm nhầm "Cập nhật mục lục" truyện 50 trang rồi quay ra vẫn bị chiếm slot rate-limit `1000ms/domain` trong 50 giây sau đó (làm chậm mọi trang khác của cùng nguồn); rời màn `ReaderScreen` khi AI đang stream có thể tiếp tục chạy tốn token (dù kết quả vẫn được lưu vào DB cho chương đó, nhưng khi người dùng chủ động hủy/đổi ý thì không dừng được).
- **Cách sửa:** (1) Truyền `CancelToken? cancelToken` vào `SourceHttpClient.fetch`, `SourceService.searchAcrossSources`, `fetchBookDetailAndToc`, `fetchAndSaveChapter` và gọi `cancelToken.cancel()` trong `dispose()` của `SearchScreen`, `BookDetailScreen` (cho TOC sync), và khi đổi `_loadGeneration` trong `ReaderScreen`; (2) Với AI dịch chương: cân nhắc giữ tiếp tục ngầm nếu người dùng chỉ chuyển sang chương kế để không mất token đã sinh, nhưng bổ sung nút **"Hủy dịch"** rõ ràng gắn `CancelToken` để dừng ngay nếu AI bị treo/chậm.
- **Công sức:** Trung bình (3–4 giờ) · **Rủi ro:** Thấp–Trung bình (cần đảm bảo `CancelToken` không làm `SourceHttpClient` chuyển nhầm sang mirror khi bị hủy chủ động).
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 0/4 luồng màn hình (`Search`, `BookDetail TOC`, `Reader fetch`, `AI stream`) hỗ trợ hủy request → Mục tiêu: 100% request tìm kiếm & đồng bộ TOC hủy ngay (< 100 ms) khi rời màn hình, giải phóng slot rate-limit ngay lập tức.

### PERF-11 — Phân tích chi phí Token/chương & Rebuild Aho-Corasick Trie mỗi chunk
- **Bằng chứng `[Đọc code]`:**
  - `lib/core/translator/translation_prompt_codec.dart:114-213`: Độ dài `systemPrompt` tiếng Trung Tiên hiệp Mức 2 đo thực tế là **~1.750 ký tự tiếng Việt (~550–650 token input)** gửi lặp lại ở **mỗi chunk** (chương 3.000 chữ Hán chia 2 chunk `maxCharsPerChunk = 2600` tại `translation_pipeline.dart:32` → trả phí system prompt 2 lần = ~1.200 token overhead; nếu chunk 1 có 1 đoạn lỗi kích hoạt retry `translation_pipeline.dart:293-330`, gửi thêm 1 lần system prompt + glossary + context nữa).
  - `lib/core/translator/translation_pipeline.dart:104-106, 160, 307`: `filterRelevantGlossary()` tạo mới `GlossaryAhoCorasickMatcher(runningGlossary)` ở **mỗi chunk** (thay vì giữ Trie chỉ build lại khi `runningGlossary` có từ mới).
  - `lib/core/ai/openai_compatible_engine.dart:22-35`: Không có cơ chế tận dụng explicit cache, nhưng nhờ `systemPrompt` giữ nguyên cố định theo `(sourceLang, genreHint, styleLevel)` trong toàn bộ truyện, Gemini Implicit Caching có thể tự hit ở mức provider (chưa kiểm chứng tỷ lệ hit thực tế do không gọi API trong lượt này).
- **Ảnh hưởng tới người đọc `[Đọc code]` + `[Suy đoán]`:** Chương 2.601–3.200 chữ Hán hiện bị cắt thành 2 chunk (chunk 2 chỉ còn 100–600 chữ) khiến phải gửi gấp đôi `systemPrompt` + `previousSummary` + `trailingContext` + `glossary` và gấp đôi số request (dễ đụng giới hạn RPM của Gemini Free Tier!).
- **Cách sửa:** (1) Thêm dung sai mềm (soft overflow, vd. cho phép gom đoạn cuối nếu tổng ≤ `3.200` ký tự thay vì cắt cứng `2.600` để tránh sinh chunk đuôi cụt 200 chữ) — **chỉ áp dụng sau khi test không vượt `max_output_tokens`**; (2) Chỉ build lại `GlossaryAhoCorasickMatcher` khi `runningGlossary.length` thay đổi.
- **Công sức:** Nhỏ (1–2 giờ) · **Rủi ro:** Thấp (với cache Trie); Trung bình (nếu đổi ngưỡng chunk — phải kiểm tra không gây `finish_reason = length`).
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` Cắt cứng 2.600 ký tự (chương 2.900 chữ tạo 2 request); rebuild Trie mỗi chunk → Mục tiêu: loại bỏ chunk đuôi < 600 ký tự ở chương ~3.000 chữ (giảm số request/chương cho chương 2.600–3.200 chữ), build Trie 1 lần/chương khi không có từ mới.

---

## 6. Tác vụ nền (Hàng đợi, Resume sau OS kill, Pin)

### PERF-12 — `PlatformWakelockGuard` bật `WakelockPlus.enable()` (GIỮ SÁNG MÀN HÌNH) trên Android dù đã có Foreground Service CPU WakeLock
- **Bằng chứng `[Đọc code]`:** `lib/workers/platform_wakelock_guard.dart:192-211`: Trên Android, `PlatformWakelockGuard.acquire()` gọi **cả** `_wakelockDriver.enable()` (`WakelockPlus.enable()` → gắn `FLAG_KEEP_SCREEN_ON` giữ màn hình điện thoại sáng liên tục!) **và** `_foregroundServiceDriver.start(...)` (mà `AndroidForegroundServiceDriver` tại dòng 89-90 ĐÃ bật `allowWakeLock: true, allowWifiLock: true` — giữ CPU & Wi-Fi thức khi tắt màn hình!).
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Treo máy tải/dịch 50–100 chương trong 1–2 giờ trên Android sẽ **khóa màn hình không tắt được** → đốt pin cực nặng (màn hình là thành phần ngốn pin nhất điện thoại), nóng máy và nguy cơ lưu ảnh (burn-in) màn OLED!
- **Cách sửa:** Chỉ gọi `WakelockPlus.enable()` trên **Desktop (Windows/Linux/macOS)** (`if (!isAndroid)`). Trên Android, chỉ dùng `AndroidForegroundServiceDriver` (`allowWakeLock: true, allowWifiLock: true`) để CPU & Wi-Fi chạy khi màn hình tắt bình thường.
- **Công sức:** Rất nhỏ (~15 phút) · **Rủi ro:** Thấp (vẫn cần kiểm chứng trên 1 máy Android thật xem tắt màn hình có giữ tải đều không).
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` `FLAG_KEEP_SCREEN_ON` bật 100% thời gian treo máy Android → Mục tiêu: màn hình tắt tự nhiên theo timeout hệ thống trong khi Foreground Service vẫn giữ CPU/Wi-Fi thức.

### PERF-13 — WorkManager chạy nền (`runDownloadQueueSession`) bị giới hạn 10 phút trên Android & không tự đặt lịch tiếp khi còn chương pending
- **Bằng chứng `[Đọc code]`:** `lib/workers/notification_service.dart:164-193`: `openNovelWorkmanagerDispatcher` chạy `worker.runSession(sessionId)` trong one-off `WorkManager` task (không có `setForegroundAsync`), và luôn `return true;` kể cả khi `summary.stopReason` là `systemTimeout` hoặc `constraintsNotMet`. Trên Android, `WorkManager` tiêu chuẩn bị hệ điều hành cắt sau **tối đa 10 phút** (`JobScheduler` timeout).
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Nếu người dùng tạo phiên dịch AI 50 chương (~15–20 phút) và bấm "Chạy nền", Android sẽ giết tiến trình tại phút thứ 10. Dữ liệu **không bị mất** nhờ checkpoint từng chương + cơ chế thu hồi `staleRunningThreshold = 120s`, **nhưng** 20–30 chương còn lại sẽ đứng yên ở `pending` cho đến khi người dùng tự mở app bấm chạy lại.
- **Cách sửa:** Trong `openNovelWorkmanagerDispatcher`, kiểm tra `summary.stopReason`: nếu còn mục `pending` và dừng do `constraintsNotMet` hoặc `systemTimeout`, trả `false` (để WorkManager tự retry với backoff theo ràng buộc Wi-Fi/Sạc) hoặc giới hạn mỗi lượt WorkManager tối đa ~8 phút rồi tự `registerOneOffTask` nối tiếp nếu vẫn còn `pending`.
- **Công sức:** Nhỏ–Trung bình (2–3 giờ) · **Rủi ro:** Trung bình (cần cẩn thận tránh vòng lặp vô hạn nếu lỗi mạng kéo dài — kiểm tra có tiến triển `completedInRun > 0` hoặc giới hạn số chuỗi).
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` Phiên nền >10 phút dừng hẳn sau 1 lượt WorkManager → Mục tiêu: tự nối tiếp an toàn cho tới khi xong hoặc chạm ngân sách `max_chapters`/`max_tokens` (tối đa N lượt).

---

## 7. Ổn định (Crash, ANR, Lỗi không bắt, Mất dữ liệu)

### PERF-14 — `EpubExporter` chạy nén ZIP/DEFLATE đồng bộ trên Main UI Isolate & giữ toàn bộ sách nhân 4–6× trong RAM (Nguy cơ ANR / OOM)
- **Bằng chứng `[Đọc code]`:** `lib/core/exporter/epub_exporter.dart:50-100, 155-315, 356-421`:
  1. `exportBookToBytes` tải toàn bộ chương vào `rawItems`, copy sang `sourceMap`, tạo `renderedMap`, tách đoạn vào `epubChapters`, dựng toàn bộ byte XHTML vào `entries`, rồi gọi `_encodeZip(entries)` chạy `ZLibCodec(raw: true).encode(...)` và `_crc32` **đồng bộ hoàn toàn trên Main UI Isolate**!
  2. Trên UI (`book_detail_screen.dart:417-423`), spinner `_exportingEpub` sẽ **đứng im hoàn toàn** suốt quá trình nén.
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Xuất EPUB cho truyện 2.000–5.000 chương (~20–50 MB văn bản) sẽ đóng băng giao diện nhiều giây → **Android hiện hộp thoại ANR ("App isn't responding")** hoặc bị hệ điều hành giết do OOM (ngốn tạm ~150–300 MB RAM trên điện thoại 4 GB RAM).
- **Cách sửa:** (1) Đọc DB theo lô 200 chương bằng 1 `LEFT JOIN` (xem PERF-08), giải phóng bản copy trung gian (`sourceMap`/`rawItems`) ngay sau khi dựng XHTML; (2) Đẩy toàn bộ `buildEpubBytes` (hoặc ghi ZIP trực tiếp ra `IOSink` theo từng chương để giảm RAM xuống `O(1)`!) vào `Isolate.run(...)`.
- **Công sức:** Trung bình (3–4 giờ) · **Rủi ro:** Thấp (dễ kiểm thử lại bằng toàn bộ unit test `epub_exporter_test.dart` hiện có).
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` 100% CPU nén ZIP chạy trên UI Isolate + 4–6 bản sao toàn truyện đồng thời trong RAM → Mục tiêu: 0 ms block UI Isolate khi nén EPUB, đỉnh RAM không vượt quá ~2× dung lượng tệp EPUB đầu ra.

### PERF-15 — Parse HTML DOM lớn chạy đồng bộ trên Main UI Isolate & thiếu Global Error Handler trong `main.dart`
- **Bằng chứng `[Đọc code]`:**
  1. `lib/core/source/source_service.dart:262, 287, 344` và `lib/core/parser/html_rule_parser.dart`: `html_parser.parse(res.html)` và giải mã `GB18030` chạy đồng bộ trên main UI isolate. Trang mục lục web Trung có 3.000–5.000 thẻ `<a>` (~1–2 MB HTML) làm khựng UI đáng kể khi parse.
  2. `lib/main.dart:13-27`: Không cấu hình `FlutterError.onError` và `PlatformDispatcher.instance.onError`. Mọi lỗi bất đồng bộ không được bắt ở release build không được ghi lại để chẩn đoán.
- **Ảnh hưởng tới người đọc `[Suy đoán]`:** Mở/đồng bộ truyện Trung 3.000 chương có thể gây khựng animation loading trong 200–800 ms; lỗi đột xuất ngoài dự kiến ở bản release khó truy vết vì không có log an toàn (đã lọc secret).
- **Cách sửa:** (1) Đẩy `decodeHtmlBytes` + `html_parser.parse` cho các HTML lớn (`bytes.length > 128 * 1024`) vào `Isolate.run(...)`; (2) Thêm `FlutterError.onError` và `PlatformDispatcher.instance.onError` trong `main.dart` (ghi thông báo đã qua `SecretRedactor.redact` vào ring buffer 50 dòng trong RAM để người dùng có thể copy báo lỗi nếu cần).
- **Công sức:** Nhỏ–Trung bình (2–3 giờ) · **Rủi ro:** Thấp.
- **Chỉ số trước → Mục tiêu sau:** `[Đọc code]` Parse HTML 1–2 MB trên UI thread; 0 global error handler → Mục tiêu: 0 ms block UI thread cho HTML >128 KB; 100% uncaught error được bắt và lọc secret.

---

## 8. Dung lượng (Kích thước APK, DB & Cache phình theo thời gian)

### Phân tích kích thước bản đóng gói thật `[Đã đo]`
Đo trực tiếp từ `build_artifacts/v030_final` và CI run `53010480015` (cùng dependencies với `main` `10ead16`):
- **Android `arm64-v8a` APK:** **`23.82 MB`** (`universal` APK: **`65.34 MB`**; artifact CI `open-novel-ai-android-apk` zip 2 bản: `44.85 MB`).
- **Windows x64 ZIP:** **`15.92 MB`** (CI `53010480015`: `16.03 MB`).
- **Cấu trúc các thành phần lớn nhất trong `OpenNovelAI-android-arm64-v8a.apk` (23.82 MB) `[Đã đo]`:**
  1. `lib/arm64-v8a/libflutter.so`: **10.82 MB** (Flutter engine, lưu không nén).
  2. `lib/arm64-v8a/libapp.so`: **8.44 MB** (Dart AOT + bảng mã `charset` GB18030 + symbol debug chưa tách).
  3. **`lib/arm64-v8a/libsqlite3.so`: `1.68 MB`** (tổng **~5 MB** trên bản `universal`!) — **bị đóng gói thừa trên Android** vì `pubspec.yaml:18` kéo `sqflite_common_ffi` (`sqlite3_flutter_libs` / native asset) trong khi `app_database.dart:24` trên Android dùng SQLite hệ thống của `sqflite`!
  4. `assets/fonts/*.ttf` (6 tệp Noto Serif, Noto Sans, Literata Regular/Bold): **1.38 MB nén / 2.92 MB giải nén**.
  5. `classes.dex`: **0.80 MB nén / 1.78 MB giải nén** (R8 đang chạy tốt).
  6. `libdartjni.so`: **0.13 MB** (từ `flutter_local_notifications` / plugin JNI).

### PERF-16 — DB & Cache phình vô hạn (không xóa `render_cache` cũ, không dọn `explore_cache`/`download_queue`, không công cụ giải phóng dung lượng)
- **Bằng chứng `[Đã đo]` + `[Đọc code]`:**
  - Benchmark 500 truyện / 100.000 chương (mới tải 15k raw + 10k dịch + 4k `render_cache` cũ): tệp `open_novel_ai.db` đã đạt **`241.42 MB`** `[Đã đo]`.
  - Quét toàn bộ `lib/` cho `VACUUM` / `DELETE FROM render_cache` (theo version cũ) / `DELETE FROM explore_cache` (hết hạn): **0 kết quả** `[Đọc code]`.
  - Mỗi lần người dùng sửa/bật/tắt 1 `replace_rule`, `rules_version` đổi mã hash → toàn bộ dòng `render_cache` của `rules_version` cũ nằm chết vĩnh viễn trong SQLite! Các phiên `download_queue` đã xong và `explore_cache` hết hạn cũng không bao giờ tự dọn.
- **Ảnh hưởng tới người đọc `[Đã đo]` + `[Suy đoán]`:** Sau vài tháng đọc 10–20 bộ truyện dài và chỉnh sửa quy tắc thay chữ vài lần, tệp DB dễ phình **500 MB – 1 GB+**, không thể tự thu nhỏ dung lượng trống trên ổ đĩa nếu không có dọn dẹp + `VACUUM`.
- **Cách sửa:**
  1. Khi `upsertReplaceRule` / `deleteReplaceRule` được gọi, xóa các dòng `render_cache` cũ của `book_id` tương ứng (hoặc toàn bộ nếu `scope == 'global'`).
  2. Định kỳ (vd. khi mở `SettingsScreen` hoặc mỗi 7 ngày) dọn `explore_cache WHERE expires_at < now` và `download_queue` của phiên hoàn tất cũ hơn 30 ngày.
  3. Thêm mục **"Dọn bộ nhớ đệm & Tối ưu DB"** trong `Cài Đặt`: hiển thị dung lượng hiện tại của DB/cache, cho phép xóa `render_cache`, xóa `chapter_raw` của chương cũ không đánh dấu (tùy chọn), rồi chạy `PRAGMA wal_checkpoint(TRUNCATE); VACUUM;`.
- **Công sức:** Nhỏ–Trung bình (2–3 giờ) · **Rủi ro:** Thấp (tránh chạy `VACUUM` khi hàng đợi đang hoạt động).
- **Chỉ số trước → Mục tiêu sau:** `[Đã đo]` `4.000` dòng `render_cache` mồ côi chiếm ~22 MB và tăng vô hạn theo số lần sửa rule → Mục tiêu: 0 dòng `render_cache` mồ côi sau khi đổi rule; người dùng chủ động thu hồi được dung lượng trống trên đĩa.

### PERF-17 — `libsqlite3.so` (~1,68 MB/ABI) thừa trong APK Android & chưa bật `--split-debug-info` trong CI
- **Bằng chứng `[Đã đo]` + `[Đọc code]`:**
  - `OpenNovelAI-android-arm64-v8a.apk` chứa `lib/arm64-v8a/libsqlite3.so` (`1.68 MB`) không được gọi trên Android (`app_database.dart:24`).
  - `.github/workflows/ci.yml:59-61` chạy `flutter build apk --release` chưa có `--split-debug-info=build/debug-info`, và `android/app/build.gradle.kts:47-55` chưa bật `isShrinkResources = true`.
- **Ảnh hưởng tới người đọc:** APK tải về lớn hơn mức cần thiết (~2–3 MB với `arm64-v8a`, ~6–8 MB với `universal`).
- **Cách sửa:** Thêm `--split-debug-info=build/debug-info` trong `ci.yml` (lưu symbol làm artifact riêng để giải mã crash) và cấu hình `packaging { jniLibs { excludes += "**/libsqlite3.so" } }` trong `android/app/build.gradle.kts` *(chỉ loại khi xác nhận 100% đường chạy Android không bao giờ gọi `databaseFactoryFfi` — lưu ý `epub_exporter.dart:322` và `vietphrase_dictionary_store.dart:54` đều đã nhánh `Platform.isWindows/Linux/MacOS` riêng, nhưng **phải test cài thật trên Android sau khi loại**!)*.
- **Công sức:** Nhỏ (~1 giờ) · **Rủi ro:** Trung bình (cần smoke test Android thật để chắc chắn không có plugin nào gọi `libsqlite3.so`).
- **Chỉ số trước → Mục tiêu sau:** `[Đã đo]` `arm64-v8a = 23.82 MB`, `universal = 65.34 MB` → Mục tiêu: đo lại chính xác kích thước APK trên CI sau khi áp dụng (kỳ vọng giảm trực tiếp tối thiểu `1.68 MB` từ `libsqlite3.so` + phần symbol của `libapp.so`).

---

## 9. Những phần CHƯA đo được trong môi trường này & Hướng dẫn tự đo

Do Flutter SDK cục bộ treo tại `flutter_tools.snapshot` và chưa kết nối điện thoại Android thật, **4 nhóm chỉ số sau chưa thể đo trực tiếp**:

1. **Thời gian khởi động lạnh/ấm (Cold/Warm Startup) & Frame timing (UI / Raster jank) khi cuộn Reader / Khám Phá / Lật trang / SSE streaming:**
   - **Cách tự đo trên điện thoại Android (chế độ Profile):**
     1. *Cảnh báo mất dữ liệu trước khi cài bản profile:* Nếu trên máy bạn đang cài bản **Release ký bằng keystore riêng** (`com.opennovelai.open_novel_ai`), Android sẽ **chặn cài đè bản `--profile` (ký bằng debug key)** với lỗi `INSTALL_FAILED_UPDATE_INCOMPATIBLE`. Muốn cài bản profile sẽ phải **gỡ app cũ → mất toàn bộ SQLite DB, tủ truyện & API key** (trừ khi bạn xuất Backup JSON trước, hoặc đổi `applicationIdSuffix = ".profile"` tạm thời). **Hãy xác nhận trước nếu bạn muốn tôi chuẩn bị build profile.**
     2. Chạy `flutter run --profile --trace-startup` trên máy thật → mở DevTools (`Performance` tab), cuộn nhanh chương dài 5.000 chữ, kéo slider Cỡ chữ ở chế độ Lật trang, và bật dịch SSE → ghi lại tỷ lệ frame >16.6 ms (`jank %`) và thời gian `timeToFirstFrameMicros`.
2. **Tiêu thụ RAM & rò rỉ bộ nhớ sau 1–2 giờ đọc liên tục:**
   - Mở app, đọc 30–50 chương liên tiếp, mở/đóng hộp thoại thay chữ / Glossary 10 lần, rồi chạy:
     ```powershell
     adb shell dumpsys meminfo com.opennovelai.open_novel_ai
     ```
     So sánh `TOTAL PSS`, `Native Heap`, `Graphics` ở phút `0`, phút `30`, và phút `120` (kỳ vọng ổn định, không tăng tuyến tính).
3. **Hao pin & hành vi Doze / tắt màn hình khi treo máy Android (PERF-12 & PERF-13):**
   - Trước khi treo máy 30 phút (20 chương): `adb shell dumpsys batterystats --reset`.
   - Khóa màn hình trong khi hàng đợi chạy; kiểm tra xem màn hình có chịu tắt không (hiện tại sẽ **không tắt** vì `WakelockPlus.enable()`).
   - Sau 30 phút: `adb shell dumpsys batterystats com.opennovelai.open_novel_ai` để xem thời gian `Wake lock` và `Foreground service`.
4. **Phân tích chi tiết biểu đồ kích thước `libapp.so` theo package Dart:**
   - Chạy `flutter build apk --release --target-platform android-arm64 --analyze-size` trên máy/CI có Flutter hoạt động, mở tệp `apk-code-size-analysis_*.json` trong DevTools App Size Tool.

---

## 10. Xếp hạng Top 5 việc đáng làm nhất (Tác động lớn / Công sức nhỏ)

| Hạng | Mã | Việc cần làm | Lý do chọn (Tác động / Công sức) |
|---:|---|---|---|
| **1** | **PERF-02** *(phần 1–2)* | Tách `_progress` & `_streamingPreviewText` ra `ValueNotifier` (bỏ `setState` toàn màn khi cuộn 2% & throttle SSE 80–100 ms, bỏ `O(N^2)` regex) + đổi `_autoScrollTimer` sang `Ticker` | Tác động trực tiếp nhất tới cảm giác đọc hàng ngày trên mọi chương; sửa gọn trong `reader_screen.dart` & `openai_compatible_engine.dart`, rủi ro thấp. |
| **2** | **PERF-12** | Bỏ `WakelockPlus.enable()` trên Android (chỉ giữ cho Windows), dùng CPU/Wi-Fi WakeLock có sẵn của Foreground Service | Sửa đúng 1 nhánh `if (!isAndroid)` (~15 phút), cứu pin & chống lưu ảnh màn OLED khi treo máy Android. |
| **3** | **PERF-08** | Thêm 2 index `download_queue(session_id, status, id)` & `download_queue(chapter_id)` + gộp query `listQueueSessionOverviews()` (1 query thay N+1) + bulk `LEFT JOIN` cho `EpubExporter` & keyset cho `searchChaptersInBook` | Đã đo cải thiện trực tiếp **76×** cho danh sách phiên hàng đợi (`68.56 → 0.90 ms`) và **20,7×** cho `ON DELETE CASCADE` (`47.86 → 2.31 ms`). |
| **4** | **PERF-06** | Vá toàn bộ 14 `TextEditingController` bị rò rỉ + tái sử dụng 1 `Dio` singleton cho `OpenAiCompatibleEngine` + cache `VietPhraseDictionary` theo mtime + giới hạn LRU cho `_introTranslationCache` | Công sức nhỏ (2–3 giờ), dứt điểm rò rỉ tài nguyên trong phiên đọc dài 1–2 giờ và tránh mở hàng trăm TLS pool / nạp lại từ điển lặp lại khi treo máy. |
| **5** | **PERF-04 & PERF-05** | Đổi `ExploreScreen` sang `CustomScrollView` + `SliverGrid` (bỏ `shrinkWrap: true`), bỏ tạo `Future` trong `RankingScreen.build()`, cache `_chapters` trong `ReaderScreen` & bỏ `.reversed.toList()` mỗi build trong `BookDetailScreen` | Loại bỏ giật khi mở Khám Phá nhiều bìa, hết nháy spinner ở Xếp Hạng và hết đọc lại 5.000 chương mỗi lần lật chương. |

*(Ngay sau Top 5: **PERF-14** chuyển nén EPUB sang `Isolate.run` để chống ANR với truyện dài, và **PERF-16** dọn `render_cache` cũ + màn dọn DB trong Cài Đặt để chặn DB phình 241 MB → >500 MB.)*

---

## 11. Những chỗ KHÔNG cần tối ưu lúc này

1. **`listHistoryBooks` / `listBookmarkedBooks` (`COALESCE(last_read_at, 0)` gây `USE TEMP B-TREE FOR ORDER BY`):** `[Đã đo]` chỉ tốn **`1.04 ms`** median với 250/500 truyện. Sửa chỉ phức tạp hóa SQL với giá trị gần như bằng 0.
2. **Đổi bảng mã `charset` hoặc thay `sqflite` bằng Drift/Isar/ObjectBox:** `charset` bắt buộc cho web truyện Trung `GB18030`; `sqflite` hiện tại đọc 5.000 chương chỉ mất `6.10 ms` `[Đã đo]`. Đổi DB engine lúc này rủi ro mất dữ liệu cực cao mà không giải quyết nút thắt thật (nút thắt nằm ở N+1, thiếu 2 index `download_queue` và rebuild UI).
3. **Nén hoặc thay 6 tệp font SIL OFL (`assets/fonts/*.ttf`):** `[Đã đo]` Cả 6 tệp chỉ chiếm **`1.38 MB`** nén trong APK (5,8% dung lượng `arm64-v8a` 23.82 MB). Tự subset font có rủi ro làm mất ký tự tiếng Việt hiếm hoặc ký hiệu đặc biệt trong truyện dịch, lợi ích dung lượng không đáng kể.
4. **Thay `BookCoverImage` bằng thư viện nặng (`cached_network_image` / `flutter_cache_manager`):** Kéo thêm nhiều transitive dependency & tăng rủi ro xung đột license/bảo trì trong khi app đã chặn `cacheWidth` và chỉ cần disk cache nhẹ ~100 dòng (nếu cần dùng bìa offline) là đủ.
5. **Tối ưu vi mô `SourceHttpClient._nextAllowedByHost` hoặc `upsertChapters` SQLite thuần:** `upsertChapters` 1.000 chương mới trên SQLite chỉ tốn **`8.01 ms`** `[Đã đo]` (chủ yếu chờ mạng 1 giây/trang TOC). Chỉ nên bỏ `SELECT changes()` trong vòng lặp nếu đã sửa phần repo lân cận, không cần tách thành ưu tiên riêng.
6. **Chuyển `ReaderPaginator` sang Isolate riêng:** `TextPainter` phụ thuộc `dart:ui` nên **không thể** chạy trong background Dart Isolate chuẩn. Hướng đúng là giảm từ 2 lần xuống 1 lần `TextPainter.layout()` trên mỗi đoạn tràn và debounce slider (PERF-03), không tốn công kiến trúc sai hướng.

---

## 12. Trạng thái triển khai & Đo lại sau Đợt 1 (`perf/batch-1`) và Đợt 2 (`perf/batch-2`)

- **Đợt 1 (đã merge `main` tại `a5a66c3`, CI [`53019330721`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53019330721) 413/413 PASS):** `PERF-12`, `PERF-08` (2 index `download_queue` + gộp N+1 `listQueueSessionOverviews`, nâng `schemaVersion = 3`), `PERF-02` (`ValueNotifier` tiến độ + throttle SSE 80–100 ms), `PERF-14` (EPUB trong Isolate), `PERF-06` (14 dialog controllers + shared `Dio`), `PERF-04` & `PERF-05` (`SliverGrid` Khám Phá, cache `_chapters` Reader, bỏ Future trong `RankingScreen.build()`).
- **Đợt 2 (nhánh `perf/batch-2` `2026e2c`, CI full build [`53138918624`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53138918624) 547/547 PASS, `schemaVersion` giữ nguyên `3`):** `PERF-09`, `PERF-16`, `PERF-10`, `PERF-03`, `PERF-01`, `PERF-08 (keyset)`, `PERF-15`, `PERF-13`, `PERF-07 (nhẹ)`.
- **Số liệu đo mới `[Đã đo]`:**
  - `PERF-08 (keyset)` trên CI (`perf_08_keyset_search_test.dart`): tìm tiếng Việt có dấu trên **5.000 chương** đạt **`27–43 ms`** (`39 ms` ở run `53138651807`, khớp 3/3 chương).
  - `PERF-16` trên CI (`perf_16_cache_cleanup_test.dart`): on-disk `VACUUM` thu nhỏ thực tế tệp SQLite sau khi xóa dữ liệu rác (PASS).
  - Thiết bị Android thật `YPQS6PI7JBCY4LHE` (APK `arm64-v8a` `24.13 MB` từ `53138918624`): khởi động lạnh **`1347 ms`**, `TOTAL PSS` **`146,327 KB`** (~142.9 MB), **0** `wakelock_plus` (`USB powered: true`), **0** `SQLiteException`/`FATAL EXCEPTION`.
- **Chặng 1, 2 & 3 (đã triển khai sau `perf/batch-2`, giữ nguyên `schemaVersion = 3` & 0 thư viện mới):**
  - `PERF-06` (phần còn lại): cache `VietPhraseDictionary` RAM theo `(mtime, size)` + giới hạn LRU `_introTranslationCache` (100 mục) — **ĐÃ XONG** (`main` `18589bb`). Benchmark 100.000 mục: nạp lạnh **`582 ms`**, cache RAM hit **`1 ms`**, dịch 50 chương **`232 ms`** (`4.64 ms/chương`) `[Đã đo]`.
  - `PERF-07` (đầy đủ): `CoverDiskCache` thuần Dart 50 MB LRU (lọc magic bytes, dedupe in-flight, tích hợp `BookCoverImage` offline & nút Dọn cache) — **ĐÃ XONG** (`main` `3dfac68`).
  - `PERF-08` (phần còn lại): `EpubExporter` dùng bulk `LEFT JOIN` (`listChaptersWithContent`) + `getTokenUsageSummary` đổi sang SQL `GROUP BY` (**`5 ms`** cho 2.000 bản dịch `[Đã đo]`) — **ĐÃ XONG** (`main` `3dfac68`).
  - `PERF-02` (đầy đủ): đổi tự động cuộn sang **`Ticker` đồng bộ VSync** (`main` `3dfac68`) + ảo hóa cuộn dọc `ReaderScreen` bằng **`CustomScrollView + SliverList.builder`** (kiểm chứng trên chương 400 đoạn & Windows E2E thật) — **ĐÃ XONG** (`feat/stage-3-offline-pro-and-prep`).
  - `PERF-11` (cache Trie): giữ lại `GlossaryAhoCorasickMatcher` giữa các chunk & vòng retry — **ĐÃ XONG** (`main` `3dfac68`).
  - `PERF-09` CAS race guard & `PERF-10` detach sub-token `Expando` — **ĐÃ XONG** (`feat/stage-3-offline-pro-and-prep`).
  - `PERF-17` (phần an toàn): bật `--split-debug-info` + upload `open-novel-ai-android-symbols` (**`1.22 MB`**) + thêm `applicationIdSuffix = ".profile"` cho build Profile cài song song & `tools/adb_smoke.ps1` — **ĐÃ XONG**.
- **Chỉ còn chờ điện thoại Android thật:** kiểm chứng thực tế loại `libsqlite3.so` (`PERF-17` phần còn lại), đo RAM 1–2h đọc & WorkManager rút sạc trên thiết bị thật qua `tools/adb_smoke.ps1`.
