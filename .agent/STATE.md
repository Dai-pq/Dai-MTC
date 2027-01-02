# STATE — Trạng thái dự án Dai-MTC

> Cập nhật: `2027-01-02` · Single source of truth ngắn gọn cho mọi phiên mới.

## [Đã xong]
- **GĐ 0 → GĐ 16 + QA Hardening + PERF Đợt 1 & 2 + CI Tối ưu + Bộ lọc Offline QuickTranslator & Tự lấy nguồn 3 chương (`18589bb`):** Toàn bộ đã ở trên `main` (CI [`53294680047`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53294680047) 100% XANH).
- **Chặng 1 — Thực chiến & Tinh gọn UX 0-API (`feat/stage-1-zero-api-ux`, CI [`53300623302`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53300623302) XANH `2m04s`):**
  - Lưu bền vững `autoConvertMetadataProvider` vào `app_settings` (nạp trước `runApp`), `DownloadQueueWorker` `maxTokens <= 0` không giới hạn offline, sửa dứt điểm deadlock `queue_and_glossary_screen_test.dart` trên Windows.
  - `AiAutoParser` tự dò `toc.next_page_selector` & `chapter.next_page_selector`; mở rộng 6 mẫu `LuatNhan` câu phức khởi đầu.
  - `SourceManagerScreen` thêm **Sửa nguồn + Thử tìm kiếm ngay**; `AiOnboardingScreen` thêm trình chọn tệp cục bộ thuần Dart `LocalDictFilePickerDialog` (0 thư viện mới).
  - Benchmark từ điển 100.000 mục: nạp lạnh `582 ms`, cache RAM `1 ms`, dịch 50 chương `232 ms` (`4.64 ms/chương`).
- **Chặng 2 — Hiệu năng Offline, Cache Bìa & Trình Đọc VSync (`feat/stage-2-perf-cover-reader`, nối tiếp Chặng 1):**
  - `CoverDiskCache` thuần Dart (`PERF-07`): cache ảnh bìa cục bộ `<dbDir>/cover_cache/<sha256>.img`, trần **50 MB LRU**, lọc magic bytes ảnh thật, dedupe request trùng, hiển thị bìa tức thì khi Offline và tích hợp vào nút Dọn bộ nhớ đệm ở `SettingsScreen`.
  - Tối ưu `BookRepository.getTokenUsageSummary` (`PERF-08` Q5) bằng **SQL `GROUP BY`** trực tiếp (`5 ms` cho 2.000 dòng `translations`, bỏ kéo toàn bảng về Dart).
  - Cache `GlossaryAhoCorasickMatcher` giữa các chunk & vòng retry trong `TranslationPipeline` (`PERF-11`, chỉ rebuild khi `runningGlossary` tăng).
  - Nâng cấp `ReaderScreen`: đổi Tự động cuộn sang **`Ticker` đồng bộ VSync** (`PERF-02`, `35 px/s × tốc độ`) và thêm **Lưu nhanh vào Từ điển Offline toàn cục (`Names.txt` / `VietPhrase.txt`) + tự dịch lại chương tức thì 0 đồng API**.
  - Bật `--split-debug-info` + upload symbols cho Android build trong `.github/workflows/ci.yml` (`PERF-17` phần an toàn, chưa chạm `libsqlite3.so`).
  - **Kiểm chứng cục bộ:** `flutter analyze` 0 lỗi; **585/585** unit & widget tests PASS trong `47s` (`--concurrency=4`).

## [Đang làm]
- Chờ CI nhanh nhánh `feat/stage-2-perf-cover-reader` xác nhận xanh, sau đó chờ người dùng duyệt merge gộp Chặng 1 + Chặng 2 vào `main` (sẽ tự xuất APK Android `arm64-v8a` + Windows EXE mới nhất) và kiểm thử thực tế trên Android.

## [Tiếp theo]
1. Merge `feat/stage-2-perf-cover-reader` (bao gồm cả Chặng 1 + Chặng 2) vào `main` → kiểm chứng full CI (APK + EXE + symbols).
2. Khi kết nối điện thoại Android: cài đè APK mới nhất (`adb install -r` trên `com.opennovelai.open_novel_ai`) để smoke test thực tế (offline cover cache, VSync auto-scroll, quick-add từ điển, chọn tệp cục bộ, sửa nguồn + thử tìm kiếm).
3. Chặng 3 (tùy chọn phát hành `v0.5.0`): kiểm chứng kích thước APK sau `--split-debug-info`, rà `libsqlite3.so` trên thiết bị thật, và gắn tag phát hành công khai `v0.5.0` khi người dùng duyệt.
