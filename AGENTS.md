# AGENTS.md — Hướng dẫn cho AI Coding Agents (Antigravity, Codex, Cursor...)

> Đọc nhanh `.agent/RULES.md` và `.agent/STATE.md` trước khi sửa mã. Chỉ đọc `docs/SPEC.md` khi cần tra chi tiết 1 module.

## Tổng quan kiến trúc
- **Stack:** Flutter (Android & Windows) + SQLite (`sqflite` / `sqflite_common_ffi`) + `flutter_riverpod` + `go_router` + `flutter_secure_storage`.
- **Giấy phép:** GPL-3.0. Chỉ thêm dependency tương thích GPL-3.0 (MIT, BSD, Apache-2.0, GPL-3.0).
- **Cấu trúc thư mục:**
  - `lib/core/ai/` — `TranslationEngine` interface, adapter Gemini (mặc định), DeepSeek (#2), OpenAI-compatible / Ollama (chặn gửi API Key qua HTTP ngoài loopback).
  - `lib/core/parser/` — HTML/CSS parser, giải mã `GB18030`, phát hiện Cloudflare (HTTP 403/503), `mirror_urls`.
  - `lib/core/source/` — `SourceRule v1`, `SourceRuleValidator`, `SourceService` (tìm kiếm đa nguồn, incremental TOC, phân trang chương).
  - `lib/core/translator/` — Pipeline 3 tầng (Glossary → AI Chunking `[1]..[n]` + `<<<META` → Regex hậu xử lý).
  - `lib/core/replacer/` — Bộ máy thay thế chữ lỗi non-destructive (`whole_word` Unicode tiếng Việt, `Isolate`, `render_cache`).
  - `lib/core/importer/` — Bộ nhập nhanh kệ sách từ Novel Fever (`pending_match`).
  - `lib/core/storage/` — `AppDatabase` (`sqflite` / `sqflite_common_ffi`, schema v2) + `flutter_secure_storage` cho API Key.
  - `lib/workers/` — Hàng đợi treo máy (Android Foreground Service `dataSync` + `onTimeout`, Windows `wakelock_plus`) & kiểm tra chương mới (`workmanager` + `flutter_local_notifications`).
  - `lib/ui/` — Theme (font mở SIL OFL 1.1 nhúng `.ttf` thật trong `pubspec.yaml`, 8 màu nền trình đọc) & các màn hình (`library`, `explore`, `ranking`, `search`, `book_detail`, `reader`, `settings`).
  - `sources/` — Chỉ chứa mẫu cấu trúc chuẩn RFC `*.invalid` (`example-index.json`), tuyệt đối không chứa tên miền web truyện thật.
  - `test/fixtures/` — Khung DOM mẫu + văn bản giả lập ngắn (không commit chương truyện có bản quyền).

## Luật bất di bất dịch
1. **Không hardcode tên miền web truyện trong `lib/` và không commit tên miền thật vào `sources/` của repo chính.**
2. **Không lưu API Key trong SQLite, log hay file sao lưu; không gửi API Key qua `http://` ngoài loopback.**
3. **Không phá hủy bản gốc:** `replace_rules` chỉ áp khi hiển thị/xuất (có `render_cache`).
4. **Khóa chương duy nhất:** `UNIQUE(book_id, url)` — không dùng số chương parse từ tiêu đề.
5. **Khám phá chỉ tải metadata** (0 token AI khi mở app).
6. **Nghiệm thu trung thực:** Không đánh dấu `ĐÃ XONG` cho tính năng cốt lõi nếu mới qua unit/mock test mà chưa kiểm chứng trên bản release thật.

## Lệnh kiểm chứng chuẩn
```bash
flutter pub get
flutter analyze
flutter test
```
