# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`–`d9f2310`: GĐ 0 → GĐ 7 + UI Queue/Glossary + CI kiểm chứng xanh.
- `e58b6de`: Review toàn diện (`docs/REVIEW_AND_NEXT_PLAN.md`) phát hiện 6 P0 cần đóng trước v0.1.0.
- `706f1df`–`79bd44b`: **GĐ 8 hoàn tất trọn bộ (P0-1…P0-5)** — Rule Schema v1 (`docs/SOURCE_RULE_SCHEMA.md`, `SourceRuleValidator`), `SourceService` (search đa nguồn UTF-8/GBK, explore refresh, TOC pagination, chapter multi-page + `@index` selector), BookDetail tự tải TOC, Reader tự fetch chương & lấy `sourceLang` theo nguồn, `SearchScreen` + ghép `pending_match` giữ nguyên tiến độ đọc, Explore/Ranking refresh ghi `explore_cache` (0 token AI), kho nguồn mẫu ngoài `lib/` (`sources/sample-index.json`: `truyenfull.live` + `piaotia.com` GB18030) kèm fixture tests.
- `9428d8c`–`2db4509`: **GĐ 9 hoàn tất trọn bộ (P0-6, P1-1, P1-2, P1-8)** — SQLite migration v1→v2 (`app_settings` chặn key nhạy cảm), lưu/khôi phục `ReaderSettings`, nút chuyển Gốc ↔ Bản dịch, lưu/khôi phục `scroll_offset`; commit `android/` & `windows/` chuẩn (`com.opennovelai.open_novel_ai`, đủ 6 quyền gồm `INTERNET`, tên `OpenNovelAI`, optional release signing từ GitHub Secrets); cập nhật `.gitignore`, `ci.yml`, `docs/RELEASE_SIGNING.md`.
- `59cd1a3`–`run 52474226961`: **GĐ 10.1 hoàn tất** (`RealQueueExecutor`, `QueueSessionCoordinator`, nút tạo/chạy phiên từ BookDetail & DownloadQueueScreen) + **CI Release Build xanh 100%** (Analyze & Unit Tests ✓, Windows EXE ✓, Android APK ✓).
- **Field Test đợt 1 (`docs/FIELD_TEST_REPORT.md`):** Windows EXE TC-01 **PASS** (`OpenNovelAI`, RAM 104.3 MB, không crash); APK release `aapt2` xác minh đủ quyền `INTERNET` & `com.opennovelai.open_novel_ai` (**P0-6 đã đóng**); Android `adb install` đang bị `INSTALL_FAILED_USER_RESTRICTED` chờ người dùng bật *"Cài đặt qua USB"*.

## [Đang làm]
- Chờ người dùng bật *"Cài đặt qua USB"* trên thiết bị Android (hoặc tự cài `build_artifacts/android/app-release.apk`) để hoàn tất TC-01..TC-07 thực tế, rồi chuyển tiếp GĐ 10.2–10.4.

## [Tiếp theo]
- Field test trên điện thoại thật (`com.opennovelai.open_novel_ai`): TC-01, TC-02, TC-04, TC-05, TC-07 (và TC-03/TC-06 sau khi người dùng tự nhập tay Gemini API key).
- GĐ 10.2–10.4: Foreground service Android (`flutter_foreground_task`) + `wakelock_plus` Windows, `workmanager` + `flutter_local_notifications` cho thông báo chương mới, WebView xác minh Cloudflare thủ công (`webview_flutter`).
- GĐ 11: `integration_test/` trên CI, chốt toàn bộ `docs/FIELD_TEST_REPORT.md`, chờ người dùng duyệt mới gắn tag `v0.1.0`.

## Backlog (P1/P2)
- P1: Cấu hình 4 GitHub Secrets keystore (theo `docs/RELEASE_SIGNING.md`) để ký APK release cố định.
- P1: Nâng `actions/checkout@v4` / `actions/setup-java@v4` khi cần tránh cảnh báo Node20.
- P2: Sao lưu/khôi phục (không chứa key), FTS5, TTS, VietPhrase offline (v0.5), thống kê token theo ngày, cache ảnh bìa.
