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

## [Đang làm]
- Hoàn tất toàn bộ GĐ 0 → GĐ 7 + kiểm chứng đóng gói release APK & EXE (CI xanh 100%)

## [Tiếp theo]
- Gắn tag `v0.1.0` nếu muốn tạo GitHub Release chính thức kèm APK & EXE
- Tích hợp WebView xác minh Cloudflare thủ công khi gặp HTTP 403/503 (P1)
- Các hạng mục mở rộng `v0.5`: `VietPhraseEngine` offline, TTS, FTS5 tìm kiếm toàn văn

## Backlog (P1/P2)
- P1: Bổ sung scaffold `android/` & `windows/` (`flutter create --platforms=android,windows .`) để kích hoạt build release APK & EXE trên GitHub Actions
- P1: Cài Flutter SDK cục bộ nếu muốn chạy `flutter test` offline không cần chờ CI
- P2: Cấu hình Android keystore cố định trong GitHub Secrets để APK release cài đè được
- P2: Tích hợp TTS đọc truyện & FTS5 tìm kiếm toàn văn ngoại tuyến
- P2: Cắm `VietPhraseEngine` offline vào `TranslationEngine` ở `v0.5`
