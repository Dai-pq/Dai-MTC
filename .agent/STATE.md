# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 12 (`v0.1.0-beta`):** Đã phát hành công khai GitHub Pre-release `v0.1.0-beta` (`52930167903` 4/4 jobs xanh, APK arm64/universal ký cố định + Windows ZIP + SHA256SUMS), kiểm chứng thực tế trên Android (`TC-06` `gemini-3.5-flash`, `TC-08b/09/10/11/15` PASS).
- **GĐ 13 (Synthetic / AI-driven QA):** Hoàn tất kiểm thử mô phỏng trên `v0.1.0-beta` thật & ghi nhận trung thực trong `docs/BETA_FEEDBACK.md`.
- **GĐ 14 (`v0.2.0` — ĐÃ GẮN TAG `v0.2.0`):** CI `52935281291` xanh 100% (`89/89` tests, Windows EXE + E2E, Android APK ký release), smoke test cài đè thật trên `YPQS6PI7JBCY4LHE` OK, đã tạo `docs/ROADMAP.md`, bump `pubspec.yaml` → `0.2.0+2` và đẩy tag **`v0.2.0`** (`ade562b`).
- **GĐ 15 (`v0.3.0` — Hoàn tất code `15.1 → 15.4`):**
  - `15.1` (`64ac8c2`): `assets/model-catalog.json`, `ModelCatalogService` (HTTPS + cache SQLite + ước tính giá), `AppUpdateChecker` (GitHub Releases API + `compareSemver`) nối vào `AiOnboardingScreen` & `SettingsScreen`.
  - `15.2` (`4db6bf2`): `GlossaryAhoCorasickMatcher` (Trie + failure links `O(L + matches)` cho >3.000 thuật ngữ), `BatchTranslationService` (-50% OpenAI-compatible JSONL + Gemini Native Batch REST), `BookRepository.getTokenUsageSummary` + `TokenStatsScreen` (`/settings/stats`).
  - `15.3` (`ada9218`): Ràng buộc thật `wifi_only` / `charging_only` trong `DownloadQueueWorker`, Android 15 `onTimeout` gọi `stopService()` ngay, chạy hàng đợi nền độc lập UI Isolate qua Android `WorkManager` (`kBackgroundQueueTaskName`) + nút `Chạy nền` trên `DownloadQueueScreen`.
  - `15.4`: Nhúng Microsoft Edge WebView2 (`webview_windows: ^0.4.0`, MIT) trong `CloudflareVerifyScreen` cho Windows, tự fallback mượt sang dán Cookie tay nếu thiếu WebView2 Runtime.

## [Đang làm]
- **Release `v0.2.0` ĐÃ XUẤT BẢN (4/4 jobs PASS, run `52939084735`)** & **GĐ 15 (`v0.3.0`) CI ĐÃ XANH 100%** — Full build run `52941235435` (`3490d14`): `Analyze & Unit Tests` (`No issues found`, `99/99` tests PASS), `Build Windows EXE` (`webview_windows` + E2E PASS), `Build Android APK` (ký release cố định PASS). Chờ người dùng duyệt smoke test / gắn tag **`v0.3.0`** hoặc chuyển sang **GĐ 16**.

## [Tiếp theo]
- Chốt xanh 100% CI GĐ 15 → báo cáo người dùng kết quả GitHub Release **`v0.2.0`** & kiểm chứng GĐ 15 (tùy chọn smoke test / gắn tag **`v0.3.0`** trước khi bước sang **GĐ 16**).

## Backlog (P1/P2)
- GĐ 15 (`v0.3.0`): Chạy nền `DownloadQueueWorker` độc lập UI Isolate / UIDT Job, Batch API (-50%), WebView2 Windows, Remote Model Catalog.
- GĐ 16 (`v0.4.0+`): Kênh OSS (Obtainium/IzzyOnDroid), `CONTRIBUTING.md`, VietPhrase offline (`v0.5`).
