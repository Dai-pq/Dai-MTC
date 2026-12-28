# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`: Khóa `docs/SPEC.md` (4 quyết định + 6 P0 + Mục 3 Novel Fever) và khởi tạo `.agent/`
- `6bf178a`: GĐ 0 — `LICENSE` (GPL-3.0), `DISCLAIMER.md`, `AGENTS.md`, `.gitignore`, `README.md`, `.github/workflows/ci.yml`
- `4e4dcc3`, `2d8375d`, `a62548c`: GĐ 1 — `pubspec.yaml`, `analysis_options.yaml` (tương thích Flutter 3.50+), 8 bảng màu trình đọc & 7 font mở SIL OFL 1.1, `TranslationEngine` interface (Gemini #1, DeepSeek #2), SQLite schema v1 (`UNIQUE(book_id, url)`), GoRouter 4 tab, unit tests
- `c12bc0b`, `67ae967`, `0cf11b0`: GĐ 2 (lõi) — `test/fixtures/` (VN UTF-8, CN GBK/GB2312 chia trang, CN UTF-8), `HtmlRuleParser` (GB18030 + chống Cloudflare dương tính giả), `NovelFeverShelfImporter` (`pending_match`), `TextReplacer` (non-destructive, `whole_word` Unicode tiếng Việt) + 14 unit tests

## [Đang làm]
- Chốt xanh CI 14/14 test sau khi sửa lỗi validate regex độc lập trong `TextReplacer` (dừng theo Token Budget Guard Mức VÀNG)

## [Tiếp theo]
- GĐ 2 (UI MVP-1): Màn hình `Tủ Truyện` (`Lịch sử`/`Đánh dấu`, `pending_match`, menu sách Bottom Sheet, `Sắp xếp tủ truyện`), màn `Nhập nhanh kệ sách Novel Fever`, `Chi Tiết Truyện` (`SliverAppBar`), `Mục Lục`, `Trình Đọc` (`Cuộn dọc` / `Lật trang`, 8 màu, 7 font)
- GĐ 2 (Network): `SourceHttpClient` dùng `dio` + `mirror_urls[]` fallback + rate limiter theo domain
- GĐ 3: Chạy `TextReplacer` Preview/Apply trong `Isolate` + `render_cache` + TTS + FTS5
- GĐ 4: Adapter AI (Gemini mặc định, DeepSeek #2, OpenAI-compatible), Pipeline dịch 3 tầng + Chunking `[1]..[n]` + `<<<META` + Onboarding 3 bước

## Backlog (P1/P2)
- P1: Cài Flutter SDK cục bộ nếu muốn chạy `flutter test` offline không cần chờ CI
- P1: Chạy `TextReplacer` Preview trên `Isolate` với timeout chống ReDoS cho truyện > 1.000 chương
- P2: Cấu hình Android keystore cố định trong GitHub Secrets để APK release cài đè được
