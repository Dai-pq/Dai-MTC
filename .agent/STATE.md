# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`: Khóa `docs/SPEC.md` (4 quyết định + 6 P0 + Mục 3 Novel Fever) và khởi tạo `.agent/`
- `6bf178a`: GĐ 0 — `LICENSE` (GPL-3.0), `DISCLAIMER.md`, `AGENTS.md`, `.gitignore`, `README.md`, `.github/workflows/ci.yml`
- `4e4dcc3`–`a62548c`: GĐ 1 — `pubspec.yaml`, `analysis_options.yaml`, 8 bảng màu trình đọc & 7 font SIL OFL 1.1, `TranslationEngine` interface (Gemini #1, DeepSeek #2), SQLite schema v1 (`UNIQUE(book_id, url)`), GoRouter 4 tab
- `c12bc0b`–`be48b87`: GĐ 2 lõi — `test/fixtures/`, `HtmlRuleParser`, `NovelFeverShelfImporter`, `TextReplacer`
- `02e5f58`–`70ddd72`: GĐ 2 hoàn chỉnh (MVP-1) — `SourceHttpClient` (`mirror_urls`, headers, rate limit, CF 403/503), `BookRepository` + Riverpod providers, UI `Tủ Truyện` (`Lịch sử`/`Đánh dấu`, `pending_match`, menu sách, `Sắp xếp`), `Nhập nhanh kệ sách Novel Fever`, `Chi Tiết Truyện` (`SliverAppBar` 4 tab + Mục lục), `Trình Đọc` (`Cuộn dọc`/`Lật trang`, 8 màu, 7 font, non-destructive `TextReplacer`) — **CI xanh 100% (23/23 tests)**

## [Đang làm]
- GĐ 3: Đưa `TextReplacer` vào `Isolate` + `render_cache` + màn quản lý quy tắc thay thế (`ReplaceRulesScreen`) + thêm nhanh từ trình đọc

## [Tiếp theo]
- GĐ 4: Adapter AI (`GeminiEngine` mặc định #1, `DeepSeekEngine` #2, `OpenAiCompatibleEngine`), Pipeline dịch 3 tầng (Glossary → Chunking `[1]..[n]` + `<<<META` → Regex hậu xử lý), Onboarding 3 bước + `flutter_secure_storage`
- GĐ 5: Hàng đợi treo máy (checkpoint, `max_chapters`/`max_tokens`, Android 15 `onTimeout`/UIDT, Windows wakelock) + kiểm tra chương mới
- GĐ 6: Remote Source Index, Khám Phá (metadata-only cache 6–24h), Xếp Hạng, WebView xác minh Cloudflare thủ công

## Backlog (P1/P2)
- P1: Cài Flutter SDK cục bộ nếu muốn chạy `flutter test` offline không cần chờ CI
- P2: Cấu hình Android keystore cố định trong GitHub Secrets để APK release cài đè được
- P2: Tích hợp TTS đọc truyện & FTS5 tìm kiếm toàn văn ngoại tuyến
