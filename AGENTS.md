# AGENTS.md — Hướng dẫn cho AI Coding Agents (Antigravity, Codex, Cursor...)

> Đọc nhanh `.agent/RULES.md` và `.agent/STATE.md` trước khi sửa mã. Chỉ đọc `docs/SPEC.md` khi cần tra chi tiết 1 module.

## Tổng quan kiến trúc
- **Stack:** Flutter (Android & Windows) + SQLite (`drift`) + `flutter_riverpod` + `go_router` + `flutter_secure_storage`.
- **Giấy phép:** GPL-3.0. Chỉ thêm dependency tương thích GPL-3.0 (MIT, BSD, Apache-2.0, GPL-3.0).
- **Cấu trúc thư mục:**
  - `lib/core/ai/` — `TranslationEngine` interface, adapter Gemini (mặc định), DeepSeek (#2), OpenAI-compatible.
  - `lib/core/parser/` — HTML/CSS/XPath parser, giải mã `GB18030`, phát hiện Cloudflare (HTTP 403/503), `mirror_urls`.
  - `lib/core/translator/` — Pipeline 3 tầng (Glossary → AI Chunking `[1]..[n]` + `<<<META` → Regex hậu xử lý).
  - `lib/core/replacer/` — Bộ máy thay thế chữ lỗi non-destructive (`whole_word` Unicode tiếng Việt, `Isolate`).
  - `lib/core/importer/` — Bộ nhập nhanh kệ sách từ Novel Fever (`pending_match`).
  - `lib/core/storage/` — Drift SQLite schema + `flutter_secure_storage` cho API Key.
  - `lib/workers/` — Hàng đợi treo máy (Android 15 `onTimeout`/UIDT, Windows wakelock) & kiểm tra chương mới.
  - `lib/ui/` — Theme (7 font SIL OFL 1.1, 8 màu nền trình đọc) & các màn hình (`library`, `explore`, `ranking`, `search`, `book_detail`, `reader`, `settings`).
  - `test/fixtures/` — Khung DOM mẫu + văn bản giả lập ngắn (không commit chương truyện có bản quyền).

## Luật bất di bất dịch
1. **Không hardcode tên miền web truyện trong `lib/`.**
2. **Không lưu API Key trong SQLite, log hay file sao lưu.**
3. **Không phá hủy bản gốc:** `replace_rules` chỉ áp khi hiển thị/xuất (có `render_cache`).
4. **Khóa chương duy nhất:** `UNIQUE(book_id, url)` — không dùng số chương parse từ tiêu đề.
5. **Khám phá chỉ tải metadata** (0 token AI khi mở app).

## Lệnh kiểm chứng chuẩn
```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
```
