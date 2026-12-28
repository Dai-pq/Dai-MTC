# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`: Khóa `docs/SPEC.md` (4 quyết định + 6 P0 + Mục 3 Novel Fever) và khởi tạo `.agent/`
- `6bf178a`: GĐ 0 — `LICENSE` (GPL-3.0), `DISCLAIMER.md`, `AGENTS.md`, `.gitignore`, `README.md`, `.github/workflows/ci.yml`
- `4e4dcc3`–`a62548c`: GĐ 1 — `pubspec.yaml`, `analysis_options.yaml`, 8 bảng màu trình đọc & 7 font SIL OFL 1.1, `TranslationEngine` interface (Gemini #1, DeepSeek #2), SQLite schema v1 (`UNIQUE(book_id, url)`), GoRouter 4 tab
- `c12bc0b`–`70ddd72`: GĐ 2 (MVP-1) — `test/fixtures/`, `HtmlRuleParser` (GB18030 + CF 403/503), `SourceHttpClient` (`mirror_urls` fallback + rate limit), `NovelFeverShelfImporter` (`pending_match`), `BookRepository` + Riverpod providers, UI `Tủ Truyện` / `Sắp xếp` / `Nhập nhanh` / `Chi Tiết Truyện` / `Trình Đọc`
- `bc414c4`–`986011f`: GĐ 3 — `TextReplacerIsolate` (timeout chống ReDoS + `computeRulesVersion`), `render_cache` trong `BookRepository`, `ReplaceRulesScreen` UI
- `62246e1`–`e46c67d`: GĐ 4 — `TranslationPromptCodec` (`[1]..[n]` + `<<<META` chống cắt cụt JSON), `OpenAiCompatibleEngine` (Gemini #1, DeepSeek #2, OpenRouter, OpenAI, Ollama), `TranslationPipeline` 3 tầng (Glossary filter + Auto-chunking ≤ 2.600 ký tự + Regex hậu xử lý), `SecureAiKeyStore` (`flutter_secure_storage`), `SettingsScreen` & `AiOnboardingScreen` 3 bước — **CI xanh 100% (32/32 tests)**

## [Đang làm]
- Chốt checkpoint Mức VÀNG sau khi hoàn tất trọn vẹn GĐ 2, GĐ 3 và GĐ 4 (repo xanh, đã push lên `origin/main`)

## [Tiếp theo]
- GĐ 5: Hàng đợi treo máy tải & dịch nền (`DownloadQueueWorker` với checkpoint từng chương, `max_chapters`, `max_tokens`, retry/backoff cho HTTP 429, xử lý `onTimeout` Android 15 / Windows wakelock) + `NewChapterChecker` (chỉ đọc trang chi tiết + lọc thông báo tác giả) + UI tiến độ tải nền
- GĐ 6: Remote Source Index (`source_repos` / `sources`), màn `Khám Phá` (metadata-only + `explore_cache` 6–24h, 0 token AI lúc mở app), màn `Xếp Hạng`, WebView xác minh Cloudflare thủ công
- GĐ 7: Tích hợp dịch chương trực tiếp trong `ReaderScreen` (nút Dịch AI + lưu `translations` & `glossary_terms`), đóng gói thử APK Android & EXE Windows trên GitHub Actions

## Backlog (P1/P2)
- P1: Cài Flutter SDK cục bộ nếu muốn chạy `flutter test` offline không cần chờ CI
- P2: Cấu hình Android keystore cố định trong GitHub Secrets để APK release cài đè được
- P2: Tích hợp TTS đọc truyện & FTS5 tìm kiếm toàn văn ngoại tuyến
- P2: Cắm `VietPhraseEngine` offline vào `TranslationEngine` ở `v0.5`
