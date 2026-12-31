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
- **Chuyển trọng tâm sang trải nghiệm người đọc (Chặng A → B → C, tạm dừng GĐ 16; gộp GĐ 15 vào `APK 0.2.1` của Chặng A, chưa đổi schema DB).**
- **Bước 1.0 (Chặng A — Chấm mù Prompt trước khi sửa `lib/`):**
  - Đã xác minh trực tiếp bảng giá chính thức Gemini (`ai.google.dev`) & DeepSeek (`api-docs.deepseek.com`) ngày `2026-12-31` và ghi phụ lục vào `docs/PLAN_REVIEW.md` (phát hiện `gemini-3.5-flash` deprecated tự route sang `3.6-flash` và bỏ qua `temperature`; `gemini-3.5-flash-lite` là model active chuyên dịch có Free Tier cả Standard & Batch).
  - Đã thử đọc chỉ-đọc DB test trên `YPQS6PI7JBCY4LHE`: `adb shell run-as com.opennovelai.open_novel_ai` bị chặn `package not debuggable` (đúng hành vi bản release APK, không vượt quyền).
  - Đã rút gọn bộ thử Bước 1.0 xuống 6 mẫu (`SELF_AUTHORED`, 100% tên tự đặt) và viết script chạy chấm mù không dependency tại thư mục `scratch/` (chờ người dùng chạy với `$env:GEMINI_API_KEY` và chấm mù).

## [Tiếp theo]
- Chờ người dùng chạy script Bước 1.0 cục bộ và gửi kết quả chấm mù → khóa bộ System Prompt & mức Hán-Việt mặc định.
- **Chặng A (`APK 0.2.1`, gộp GĐ 15):** Triển khai System Prompt mới (Trung/Hàn + 3 mức Hán-Việt + khóa đại từ), kiểm tra thiếu đoạn `[1]..[n]` + `finish_reason`, sửa giá & preset trong `assets/model-catalog.json` → CI xanh → build APK `0.2.1` test thật.
- **Chặng B (`APK 0.2.2`):** Sửa `_queryText` + văn án PiaoTia, nút dịch giới thiệu theo yêu cầu, Khám phá tự tải lưới 3 cột, thanh giãn dòng `lineHeight`.
- **Chặng C (`APK 0.3.0`):** Khóa đại từ nhẹ không đổi DB + "Dịch lại đoạn này" trong `ReaderScreen`.

## Backlog (P1/P2 — Đã hoãn)
- **GĐ 16 (TẠM DỪNG):** Kênh OSS (Obtainium/IzzyOnDroid), `CONTRIBUTING.md`, VietPhrase offline (`v0.5`).
- DB v3 (`character_relations`, `reveal_chapter_idx`, WAL backup/restore thử nghiệm, dịch metadata hàng loạt): hoãn sau Chặng C.
