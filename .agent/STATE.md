# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`: Khóa `docs/SPEC.md` (4 quyết định + 6 P0 + Mục 3 Novel Fever) và khởi tạo `.agent/`
- `6bf178a`: GĐ 0 — `LICENSE` (GPL-3.0), `DISCLAIMER.md`, `AGENTS.md`, `.gitignore`, `README.md`, `.github/workflows/ci.yml`
- `4e4dcc3`–`a62548c`: GĐ 1 — `pubspec.yaml`, `analysis_options.yaml`, 8 bảng màu trình đọc & 7 font SIL OFL 1.1, `TranslationEngine` interface (Gemini #1, DeepSeek #2), SQLite schema v1 (`UNIQUE(book_id, url)`), GoRouter 4 tab
- `c12bc0b`–`70ddd72`: GĐ 2 (MVP-1) — `test/fixtures/`, `HtmlRuleParser` (GB18030 + CF 403/503), `SourceHttpClient` (`mirror_urls` fallback + rate limit), `NovelFeverShelfImporter` (`pending_match`), `BookRepository` + Riverpod providers, UI `Tủ Truyện` / `Sắp xếp` / `Nhập nhanh` / `Chi Tiết Truyện` / `Trình Đọc`
- `bc414c4`–`986011f`: GĐ 3 — `TextReplacerIsolate` (timeout chống ReDoS + `computeRulesVersion`), `render_cache` trong `BookRepository`, `ReplaceRulesScreen` UI
- `62246e1`–`e46c67d`: GĐ 4 — `TranslationPromptCodec` (`[1]..[n]` + `<<<META`), `OpenAiCompatibleEngine` (Gemini #1, DeepSeek #2, OpenRouter, OpenAI, Ollama), `TranslationPipeline` 3 tầng, `SecureAiKeyStore`, `SettingsScreen` & `AiOnboardingScreen`
- `8158573`–`8c6535f`: GĐ 5 — `DownloadQueueWorker` (checkpoint SQLite từng chương, `max_chapters` & `max_tokens`, backoff HTTP 429, `onSystemTimeout` Android 15, `WakelockGuard`) & `NewChapterChecker` (chỉ đọc metadata + lọc thông báo tác giả)
- `4dbd582`–`e1ffa14`: GĐ 6 — `SourceRepoManager` (Remote Source Index JSON, 0 domain hardcode, `explore_cache` TTL 6–24h), `ExploreScreen`, `RankingScreen`, `SourceManagerScreen`
- `d968084`–`6001ed1`: GĐ 7 (lõi) — Lưu `translations` & `glossary_terms` (giữ nguyên `chapter_raw`, tự xóa `render_cache`) + nút **Dịch AI** trực tiếp trong `ReaderScreen`
- `a29e773`–`d9f2310`: Bổ sung UI `DownloadQueueScreen` & `GlossaryScreen` + widget tests, cập nhật `.github/workflows/ci.yml` tự scaffold `android/` & `windows/` và kiểm chứng xanh 100% qua `workflow_dispatch` (run `52341820497`: **47/47 tests**, **Android APK** ✓, **Windows EXE** ✓)

- `docs/REVIEW_AND_NEXT_PLAN.md`: Review toàn bộ GĐ 0–7 — lõi tốt nhưng **chưa có luồng end-to-end** (SourceHttpClient/HtmlRuleParser/Workers chưa được nối với UI); kế hoạch GĐ 8–11 + 15 test case thực tế

## [Đang làm]
- Chờ người dùng chốt 5 câu hỏi ở `docs/REVIEW_AND_NEXT_PLAN.md` Mục 6

## [Tiếp theo]
- GĐ 8 (P0): 8.1 Rule Schema v1 + validator → 8.2 `SourceService` → 8.3 BookDetail tải TOC → 8.4 Reader fetch chương → 8.5 `SearchScreen` + bind `pending_match` → 8.6 Explore/Ranking refresh → 8.7 rule mẫu ngoài `lib/`
- GĐ 9: commit `android/`+`windows/` (quyền INTERNET!), `app_settings` + migration v2, sourceLang theo nguồn, toggle Gốc/Dịch, restore vị trí đọc
- GĐ 10: `QueueExecutor`, foreground service, workmanager + notification, WebView CF
- GĐ 11: integration_test trên CI, keystore + release theo tag, field test → `docs/FIELD_TEST_REPORT.md`, tag `v0.1.0`

## Backlog (P1/P2)
- P1: Cài Flutter SDK cục bộ (tùy chọn) để rút ngắn vòng phản hồi
- P1: `actions/checkout@v4` cảnh báo Node20 → nâng khi có bản mới
- P2: Sao lưu/khôi phục (không chứa key), FTS5, TTS, VietPhrase offline (v0.5), thống kê token theo ngày, cache ảnh bìa, emulator Android trên CI
