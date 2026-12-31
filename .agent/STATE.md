# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 12 (`v0.1.0-beta`):** Đã phát hành công khai GitHub Pre-release `v0.1.0-beta` (`52930167903` 4/4 jobs xanh, APK arm64/universal ký cố định + Windows ZIP + SHA256SUMS), kiểm chứng thực tế trên Android (`TC-06` `gemini-3.5-flash`, `TC-08b/09/10/11/15` PASS).
- **GĐ 13 (Synthetic / AI-driven QA):** Hoàn tất kiểm thử mô phỏng trên `v0.1.0-beta` thật & ghi nhận trung thực trong `docs/BETA_FEEDBACK.md`.
- **GĐ 14 (`v0.2.0` — Hoàn tất trọn bộ `14.1 → 14.5`):**
  - `14.1`: First-Run Onboarding 2 bước trên `LibraryScreen`, `AiErrorFormatter.formatSourceImportError` & ánh xạ lỗi thân thiện trên `SourceManager`/`Explore`/`Ranking`/`BookDetail`, template mô tả GitHub Release trong `ci.yml`.
  - `14.2`: `LegadoSourceImporter` chuyển đổi tập con Legado 3.0 Book Source JSON (HTML/CSS tĩnh, chặn JS/XPath động) tự động tích hợp vào `SourceRepoManager` kèm báo cáo số nguồn bỏ qua.
  - `14.3`: Streaming dịch AI thật qua HTTP SSE (`OpenAiCompatibleEngine.translateWithStream` + `translateStream`, ẩn phần `<<<META` khi xem trước trực tiếp) nối vào `TranslationPipeline` & `ReaderScreen`.
  - `14.4`: `BackupService` & `BackupRestoreScreen` (`/settings/backup`) xuất/nhập JSON an toàn (lọc tuyệt đối API Key & Cookie/Authorization) + `SecureSourceCookieStore` chuyển Cookie Cloudflare ra khỏi SQLite sang `flutter_secure_storage`.
  - `14.5`: `ReaderPaginator` chia trang chuẩn `TextPainter` (khớp kích thước màn hình & cỡ chữ, chạm 3 vùng trái/giữa/phải, lưu/khôi phục vị trí trang) + phím tắt bàn phím đọc trên Windows (`←`/`→`, `Space`, `PageUp`/`PageDown`, `Esc`).

## [Đang làm]
- **GĐ 14 (`v0.2.0`) CI ĐÃ XANH 100%** — Full build run `52935281291` (`9b1b2e5`): `Analyze & Unit Tests` (`No issues found`, `89/89` tests PASS), `Build Windows EXE` (+ E2E Windows PASS), `Build Android APK` (ký release cố định PASS). Chờ người dùng duyệt smoke test cài đè / gắn tag **`v0.2.0`**.

## [Tiếp theo]
- Sau khi CI GĐ 14 xanh 100%: cài đè smoke test bản `v0.2.0` trên Android thật (kiểm chứng SSE streaming thật với `gemini-3.5-flash`, Lật trang `TextPainter`, Backup/Restore & Legado import) → chờ người dùng duyệt gắn tag **`v0.2.0`** rồi bước sang **GĐ 15 (`v0.3.0`)**.

## Backlog (P1/P2)
- GĐ 15 (`v0.3.0`): Chạy nền `DownloadQueueWorker` độc lập UI Isolate / UIDT Job, Batch API (-50%), WebView2 Windows, Remote Model Catalog.
- GĐ 16 (`v0.4.0+`): Kênh OSS (Obtainium/IzzyOnDroid), `CONTRIBUTING.md`, VietPhrase offline (`v0.5`).
