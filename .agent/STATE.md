# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 12 (`v0.1.0-beta`):** Đã phát hành công khai GitHub Pre-release `v0.1.0-beta` (`52930167903` 4/4 jobs xanh, APK arm64/universal ký cố định + Windows ZIP + SHA256SUMS), kiểm chứng thực tế trên Android (`TC-06` `gemini-3.5-flash`, `TC-08b/09/10/11/15` PASS).
- **GĐ 13 (Synthetic / AI-driven QA):** Hoàn tất kiểm thử mô phỏng trên `v0.1.0-beta` thật & ghi nhận trung thực trong `docs/BETA_FEEDBACK.md`.
- **GĐ 14 (`v0.2.0` — ĐÃ GẮN TAG `v0.2.0`):** CI `52935281291` xanh 100% (`89/89` tests, Windows EXE + E2E, Android APK ký release), smoke test cài đè thật trên `YPQS6PI7JBCY4LHE` OK, đã tạo `docs/ROADMAP.md`, bump `pubspec.yaml` → `0.2.0+2` và đẩy tag **`v0.2.0`** (`ade562b`).
- **GĐ 15 (gộp vào `APK 0.2.1` — Hoàn tất code `15.1 → 15.4`):**
  - `15.1` (`64ac8c2`): `assets/model-catalog.json`, `ModelCatalogService` (HTTPS + cache SQLite + ước tính giá), `AppUpdateChecker` (GitHub Releases API + `compareSemver`) nối vào `AiOnboardingScreen` & `SettingsScreen`.
  - `15.2` (`4db6bf2`): `GlossaryAhoCorasickMatcher` (Trie + failure links `O(L + matches)` cho >3.000 thuật ngữ), `BatchTranslationService` (-50% OpenAI-compatible JSONL + Gemini Native Batch REST), `BookRepository.getTokenUsageSummary` + `TokenStatsScreen` (`/settings/stats`).
  - `15.3` (`ada9218`): Ràng buộc thật `wifi_only` / `charging_only` trong `DownloadQueueWorker`, Android 15 `onTimeout` gọi `stopService()` ngay, chạy hàng đợi nền độc lập UI Isolate qua Android `WorkManager` (`kBackgroundQueueTaskName`) + nút `Chạy nền` trên `DownloadQueueScreen`.
  - `15.4`: Nhúng Microsoft Edge WebView2 (`webview_windows: ^0.4.0`, MIT) trong `CloudflareVerifyScreen` cho Windows, tự fallback mượt sang dán Cookie tay nếu thiếu WebView2 Runtime.

## [Đang làm]
- **Chặng A (`APK 0.2.1` — gộp GĐ 15 + A3 + B1 + sửa giá `model-catalog.json`, CHƯA tag / CHƯA phát hành):**
  - Đã mở đáp án chấm mù **Bước 1.0** (`gemini-3.5-flash-lite`): Phần A hòa `3–3` (`old_prompt` vs `new_level2`, cùng tỷ lệ lỗi ký tự `5/12` do đặc thù model nhẹ); Phần B **Mức 2 thắng 2/2**; Phần C **`temp = 0.3` thắng 3/3**.
  - Đã hoàn tất 4 commit tách bạch (`4bb66c5` `docs:`, `39f1999` **A3** phát hiện thiếu đoạn/`finish_reason`/chữ ngoại lai/âm tiết hỏng + dịch lại 1 lần + banner cảnh báo không xóa chữ, `f5e0198` **B1** sửa văn án rỗng + giữ `<br>` + `@index` + fixture test, `2515ad4` sửa giá chính thức `2026-12-31` trong `assets/model-catalog.json`), kèm `e650428` fix lint → **CI run `52961981636` XANH 100%** (`flutter analyze` + toàn bộ unit/widget tests PASS).
  - Đã tăng version lên **`0.2.1+3`** và kích hoạt `workflow_dispatch` build APK `0.2.1` ký release để bàn giao smoke test (gồm phần GĐ 15 còn thiếu). Chưa làm A2, chưa đổi DB/prompt chính/`temperature`.

## [Tiếp theo]
- Người dùng smoke test **APK `0.2.1`** (A3 + B1 + giá `model-catalog.json` + các mục GĐ 15 còn thiếu).
- Quyết định về **A2 (System Prompt mới)**: dựa trên kết quả chấm mù hòa `3–3` trên `gemini-3.5-flash-lite` (bị nhiễu bởi lỗi token của model nhẹ), quyết định có thử lại trên model sạch hơn (`gemini-3.8-flash` / `deepseek-flash`) hay giữ nguyên prompt.
- **Chặng B còn lại (`APK 0.2.2`):** nút "Dịch giới thiệu" theo yêu cầu, Khám phá tự tải lưới 3 cột, thanh giãn dòng `lineHeight`.
- **Chặng C (`APK 0.3.0`):** Khóa đại từ nhẹ không đổi DB + "Dịch lại đoạn này" trong `ReaderScreen`.

## Backlog (P1/P2 — Đã hoãn)
- **GĐ 16 (TẠM DỪNG):** Kênh OSS (Obtainium/IzzyOnDroid), `CONTRIBUTING.md`, VietPhrase offline (`v0.5`).
- DB v3 (`character_relations`, `reveal_chapter_idx`, WAL backup/restore thử nghiệm, dịch metadata hàng loạt): hoãn sau Chặng C.
