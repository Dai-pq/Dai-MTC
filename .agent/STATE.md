# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 10:** Lõi đọc/dịch AI 3 tầng, nguồn end-to-end VN/CN, SQLite v2, Android/Windows native, FGS `dataSync`/`onTimeout` + `wakelock_plus`, WorkManager + Local Notifications, WebView Cloudflare thủ công, vá `BUG-FT-1..8`.
- **GĐ 11 & GĐ 12 (`v0.1.0-beta`):**
  - Toàn bộ kiểm thử thực tế trên Android (`YPQS6PI7JBCY4LHE`) PASS: **TC-06** (`gemini-3.5-flash`, `29.1s`, `RAW_CN_PRESERVED=True`, 3 Glossary terms, `2.405 token`/chương ngắn, `KEY_LEAK_COUNT=0`), **TC-08b**, **TC-09** (`20/20` tắt màn hình MIUI), **TC-10** (force-kill → `20/20`), **TC-11** (ngắt mạng 12s), **TC-15** (cài đè APK ký cố định `23,51 MB`).
  - Đóng trọn GĐ 12 (3 font `.ttf` SIL OFL 1.1 thật, `BookCoverImage` có `Referer`, ẩn `Lật trang`, xóa tab `Ghi Chú`/placeholder GĐ 5, vá `BUG-FT-9`, nối `previousSummary`/`genreHint`, preset `gemini-3.5-flash`/`deepseek-flash`, `AiErrorFormatter`, dialog ước tính token, `tu 6` → `tu vi`, Windows E2E `integration_test/app_e2e_test.dart`).
  - **Phát hành GitHub Pre-release `v0.1.0-beta`** thành công (CI `52930167903` 4/4 jobs xanh, đủ 4 tệp phát hành).
- **GĐ 13 (Synthetic / AI-driven Beta QA):** Hoàn tất kiểm thử mô phỏng hành trình người dùng mới & lỗi biên trực tiếp trên bản `v0.1.0-beta` cài trên Android thật + rà soát GitHub Release; ghi nhận trung thực trong `docs/BETA_FEEDBACK.md` và chốt **GO sang GĐ 14**.

## [Đang làm]
- **Khởi động GĐ 14 (`v0.2.0`):** Đề xuất thứ tự ưu tiên các hạng mục GĐ 14 dựa trên điểm ma sát thực tế từ `docs/BETA_FEEDBACK.md` và chờ người dùng duyệt trước khi viết code.

## [Tiếp theo]
- Sau khi người dùng duyệt thứ tự ưu tiên GĐ 14: triển khai tuần tự theo atomic commits + unit/widget/E2E tests cho `v0.2.0`.

## Backlog (P1/P2)
- GĐ 15 (`v0.3.0`): Chạy nền `DownloadQueueWorker` độc lập UI Isolate / UIDT Job, Batch API (-50%), WebView2 Windows, Remote Model Catalog.
- GĐ 16 (`v0.4.0+`): Kênh OSS (Obtainium/IzzyOnDroid), `CONTRIBUTING.md`, VietPhrase offline (`v0.5`).
