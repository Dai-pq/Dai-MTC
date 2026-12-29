# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`–`2fc55cf`: GĐ 0 → GĐ 10 trọn bộ (lõi đọc/dịch AI 3 tầng, nguồn end-to-end VN/CN, SQLite v2, Android/Windows native, FGS `dataSync`/`onTimeout` + `wakelock_plus`, WorkManager + Local Notifications, WebView Cloudflare thủ công).
- `aceea3a`–`cf4f49f` (CI `52497477600`): **Kiểm thử toàn bộ TC-01..TC-15 trên Android thật (`YPQS6PI7JBCY4LHE`) & Windows EXE** + vá sạch **8 lỗi thực tế (BUG-FT-1..8)** phát hiện trong field test:
  - **PASS trên máy thật:** **TC-01 (Win `106.8 MB` & Android)**, **TC-02 (+BUG-FT-1)**, **TC-03 (`Đã gắn API Key`, `KEY_LEAK_COUNT=0`)**, **TC-04 (+BUG-FT-2 incremental TOC 450 chương/4s)**, **TC-05 (`PiaoTia` GB18030 2.022 & 4.146 chương)**, **TC-07 (Novel Fever ghép nguồn giữ Ch. 120)**, **TC-08 (Replace Rules)**, **TC-10 (Android FGS `dataSync` tải 10/20 chương + Pause/Resume)**, **TC-11 (WorkManager không còn `database_closed`)**, **TC-13/14 (truyện >2.000/4.000 chương mượt <1s, RAM `165.6 MB PSS`)**.
  - **Đã vá & đóng gói xong trong CI `52497477600` (`cf4f49f`, xanh 100% — Analyze & 74 Tests ✓, Android APK ✓, Windows EXE ✓):**
    - **BUG-FT-5:** `SnackBarAction` stale context + `clearSnackBars()`.
    - **BUG-FT-6 (P0 Gemini):** `OpenAiCompatibleEngine` parse mảng lỗi JSON `[{"error": ...}]` của Google Gemini + lọc khoảng trắng API key + `_redactSecret` + nút `Kiểm tra kết nối` trên `AiOnboardingScreen`.
    - **BUG-FT-7:** `BookDetailScreen` tự `_load()` lại tiến độ sau khi quay về từ Reader.
    - **BUG-FT-8 (P0 Dữ liệu):** `BookRepository.upsertBookPreservingState` giữ nguyên lịch sử/đánh dấu/chuông/tiến độ/tổng chương khi mở lại truyện từ Khám Phá/Tìm Kiếm.

## [Đang làm]
- Chờ người dùng quyết định: cài APK mới `52497477600` (đã vá BUG-FT-5..8) để chạy lại **TC-06** (dịch thật Gemini + nút `Kiểm tra kết nối`), và chuyển sang **GĐ 11** (`integration_test/` trên CI).

## [Tiếp theo]
- Chạy lại **TC-06** trên APK `52497477600` (xác nhận dịch chương CN bằng Gemini thật hoặc xem thông báo lỗi HTTP chính xác nếu key/quota gặp hạn mức).
- **GĐ 11:** Bổ sung `integration_test/` chạy tự động trên CI, chốt toàn bộ `docs/FIELD_TEST_REPORT.md`.
- Chỉ gắn tag & push `v0.1.0` sau khi GĐ 11 hoàn tất, CI xanh và người dùng xác nhận duyệt.

## Backlog (P1/P2)
- P1: Cấu hình 4 GitHub Secrets keystore (theo `docs/RELEASE_SIGNING.md`) để đóng TC-15.
- P1: Nâng `actions/checkout@v4` / `actions/setup-java@v4` / `actions/upload-artifact@v4` tránh cảnh báo Node20.
- P2: Sao lưu/khôi phục (không chứa key), FTS5, TTS, VietPhrase offline (v0.5), thống kê token theo ngày, cache ảnh bìa.
