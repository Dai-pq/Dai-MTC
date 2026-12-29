# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`–`d9f2310`: GĐ 0 → GĐ 7 + UI Queue/Glossary + CI kiểm chứng xanh.
- `e58b6de`: Review toàn diện (`docs/REVIEW_AND_NEXT_PLAN.md`) phát hiện 6 P0 cần đóng trước v0.1.0.
- `706f1df`–`79bd44b`: **GĐ 8 hoàn tất trọn bộ (P0-1…P0-5)** — Rule Schema v1, `SourceService`, BookDetail tự tải TOC, Reader tự fetch chương & lấy `sourceLang`, `SearchScreen` + ghép `pending_match`, Explore/Ranking refresh (0 token AI), kho nguồn mẫu ngoài `lib/` (`sources/sample-index.json`).
- `9428d8c`–`2db4509`: **GĐ 9 hoàn tất trọn bộ (P0-6, P1-1, P1-2, P1-8)** — SQLite migration v1→v2, persisted `ReaderSettings`, nút Gốc ↔ Bản dịch, `scroll_offset`, commit `android/` & `windows/` (`com.opennovelai.open_novel_ai`, `INTERNET`), `docs/RELEASE_SIGNING.md`.
- `59cd1a3`–`2fc55cf`: **GĐ 10 hoàn tất trọn bộ (10.1–10.4) + Field Test Android đợt 2 + Fix P0 SQLite**:
  - **Field test máy thật (`YPQS6PI7JBCY4LHE`, `com.opennovelai.open_novel_ai`):** **TC-01, TC-02, TC-05 (PiaoTia GB18030 → 2.022 chương → đọc sạch chương 1), TC-07 (nhập Novel Fever → ghép nguồn giữ nguyên Ch. 120) đều PASS**.
  - **Vá 3 lỗi phát hiện từ thực tế & test:** BUG-FT-1 (`keyboardType: TextInputType.url`, `autocorrect: false`), BUG-FT-2 (incremental TOC từng trang), **P0 SQLite** (`BookRepository.upsertBook` bỏ `ConflictAlgorithm.replace` để không kích hoạt `ON DELETE CASCADE` xóa chương/bản dịch/glossary).
  - **GĐ 10.2:** `PlatformWakelockGuard` (`wakelock_plus` Windows/Android + `flutter_foreground_task` Android `dataSync` + `onDestroy(isTimeout)` cho Android 15 `onTimeout`).
  - **GĐ 10.3:** `NewChapterCheckRunner` + `NewChapterBackgroundScheduler` (`workmanager` 6h/lần Android + startup check Windows + `flutter_local_notifications`), nút chuông ở `BookDetailScreen`, bật/tắt & nút `Kiểm tra chương mới ngay` ở `SettingsScreen`.
  - **GĐ 10.4:** `CloudflareVerifyScreen` (`webview_flutter` xác minh thủ công trên Android + fallback Desktop, lưu `Cookie`/`User-Agent` vào `sources.headers_json`, nối nút `Xác minh` ở BookDetail/Reader/Explore/Ranking).
  - **CI chuẩn mới nhất:** Run `52485670025` **XANH 100%** (Analyze & 71 Unit/Widget Tests ✓, Build Android APK `compileSdk 37` + JDK 21 ✓, Build Windows EXE ✓). `aapt2` xác nhận APK mới có đủ `ForegroundService` (`dataSync`), `WorkManager`, `INTERNET`, `POST_NOTIFICATIONS`.

## [Đang làm]
- Chờ người dùng xác nhận: (a) cho phép gỡ bản test debug cũ trên điện thoại để cài APK `52485670025` (hoặc cấu hình 4 GitHub Secrets theo `docs/RELEASE_SIGNING.md`) để kiểm chứng lại TC-04 (incremental TOC) & GĐ 10.2–10.4 trên máy thật; (b) tự nhập tay Gemini API Key để kiểm chứng TC-03 & TC-06.

## [Tiếp theo]
- **GĐ 11:** Viết `integration_test/` chạy tự động trên CI, kiểm thử thực tế vòng cuối (TC-04 trên APK mới, TC-08..TC-14, Windows EXE `52485670025`), hoàn thiện `docs/FIELD_TEST_REPORT.md`.
- Chỉ gắn tag & push `v0.1.0` sau khi GĐ 11 hoàn tất, CI xanh và người dùng xác nhận đã smoke test xong.

## Backlog (P1/P2)
- P1: Cấu hình 4 GitHub Secrets keystore (theo `docs/RELEASE_SIGNING.md`) để ký APK release cố định (đóng TC-15).
- P1: Nâng `actions/checkout@v4`, `actions/setup-java@v4`, `actions/upload-artifact@v4` lên phiên bản mới khi tránh cảnh báo Node20.
- P2: Sao lưu/khôi phục (không chứa key), FTS5, TTS, VietPhrase offline (v0.5), thống kê token theo ngày, cache ảnh bìa.
