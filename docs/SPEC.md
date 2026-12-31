# SPEC — OpenNovelAI (Ứng dụng Đọc truyện & Dịch AI Mã nguồn mở)

> **Phiên bản:** v1.2 (Synced with `sqflite` implementation) · **Giấy phép:** GPL-3.0 · **Mô hình:** Open-Source / Local-First / BYOK
> **Nền tảng:** Android & Windows (Flutter + SQLite `sqflite` / `sqflite_common_ffi`) · **Repo:** `Dai-pq/Dai-MTC`

---

## 1. Mục tiêu & Quyết định đã chốt

1. **Thay thế app cũ (Novel Fever / MTC) & mở rộng:** Giữ trải nghiệm đọc quen thuộc (Tủ Truyện, Khám Phá, Xếp Hạng, Chi Tiết Truyện, Trình Đọc Cuộn dọc/Lật trang) nhưng bỏ hoàn toàn hệ thống thương mại/máy chủ riêng.
2. **Mã nguồn mở & Chống rủi ro bản quyền:** Giấy phép **GPL-3.0**. Không hardcode tên miền web truyện trong `lib/`. Người dùng tự thêm kho nguồn cộng đồng qua link/QR (mô hình Remote Source Index). Không lưu/phân phối nội dung truyện lên máy chủ riêng. Không sao chép asset/logo/font thương mại của app cũ.
3. **Nguồn & Fixtures (`test/fixtures/`):**
   - Nguồn Việt mẫu: cấu trúc DOM kiểu `truyenfull.live` (HTML UTF-8).
   - Nguồn Trung mẫu (2 kiểu DOM): (a) kiểu `biquge`/`piaotia` (mã hóa **GBK/GB18030**, hỗ trợ chương chia nhiều trang con), (b) kiểu UTF-8 cấu trúc khác (mô phỏng chuẩn khi nguồn gốc bị Cloudflare).
   - Chỉ lưu khung DOM thật + văn bản mẫu ngắn giả lập trong `test/fixtures/`, không commit nội dung có bản quyền.
4. **AI Provider & Dịch thuật:**
   - Mặc định khi Onboarding: **Gemini** (dễ tiếp cận, có gói miễn phí & Batch API -50% + Implicit Cache).
   - Preset thứ 2: **DeepSeek** (gắn chú thích tối ưu cho truyện Trung).
   - Hỗ trợ thêm **OpenAI-compatible / OpenRouter / Ollama** qua 1 adapter chung.
   - **VietPhrase offline:** Để sang **`v0.5`**; chừa sẵn interface trừu tượng `TranslationEngine` ngay từ đầu để cắm vào sau không cần refactor.
5. **Nhập nhanh kệ sách từ Novel Fever (MVP-1 / GĐ 2):** Màn hình dán danh sách text (`Tên truyện | Chương đang đọc` hoặc `Tên truyện - số chương`), parse lưu vào kệ sách với trạng thái `pending_match` kèm nút tìm trên nguồn cho từng bộ (chưa auto-match hàng loạt).

---

## 2. Kiến trúc hệ thống & Giải quyết 6 điểm P0

### 2.1. Nguồn truyện & Mạng (P0-2)
- **Tách nguồn Việt & Ngoại:** Nguồn `lang == 'vi'` bóc HTML trực tiếp (0 token AI). Nguồn ngoại (`zh`, `ko`, ...) đi qua pipeline dịch `TranslationEngine`.
- **Cấu trúc `SourceRule`:** Hỗ trợ `mirror_urls[]` (tự chuyển mirror khi timeout/chặn), `charset` (`auto` | `gb18030` | `utf-8`), `headers_json` (gồm `Referer` cho ảnh bìa), `requires_webview_cookie`, `timeout_ms`.
- **Cloudflare:** Chỉ nhận diện khi `status ∈ {403, 503}` kèm header `cf-mitigated: challenge` hoặc `<title>Just a moment...</title>` (tránh dương tính giả trên HTTP 200). Mở **WebView hiển thị** để người dùng tự bấm xác minh, lưu cookie (`cf_clearance`) + `User-Agent` vào `cookie_jar`.
- **AI Auto-Parser:** Readability heuristic (0 token) → kiểm tra SPA → chỉ gửi khung DOM rút gọn cho AI khi heuristic thất bại + tự chạy thử selector (tối đa 2 vòng sửa).

### 2.2. Chính sách Khám phá & Tối ưu Request/Token (P0-4)
- Trang **Khám Phá** chỉ tải **metadata** (ảnh bìa nén thumbnail, tên, tác giả, thể loại, giới thiệu), cache cục bộ 6–24 giờ → **0 token AI** khi mở app.
- 3 chương đầu chỉ tải `raw_text` khi người dùng mở **Chi tiết truyện** hoặc bấm nút chủ động; AI chỉ dịch khi mở đọc hoặc vào hàng đợi treo máy có đặt trần ngân sách.

### 2.3. Pipeline Dịch AI 3 tầng (`TranslationEngine`) (P0-1)
- **Tiền xử lý:** Giải mã `GB18030 → UTF-8`, chuẩn hóa NFC, Phồn → Giản (tùy chọn), gộp trang con, lọc quảng cáo rác.
- **Chia nhỏ (Chunking):** Chương > **2.600 ký tự** (`maxCharsPerChunk = 2600`) tự động chia theo ranh giới đoạn để tránh vượt trần `max_output_tokens`, đồng thời truyền tối đa **2 đoạn dịch cuối** + danh sách nhân vật đang xuất hiện qua ranh giới chunk (Chặng C1).
- **Định dạng đầu ra thống nhất (thay JSON bao toàn văn):**
  ```text
  TITLE: Tiêu đề chương đã dịch
  [1] Đoạn văn 1...
  [2] Đoạn văn 2...
  <<<META
  {"summary":"Tóm tắt 1-2 câu diễn biến chương","terms":[{"src":"原文","vi":"Tiếng Việt","type":"char_m|char_f|char_n|skill|org|realm|place|term"}]}
  META>>>
  ```
  Vừa hỗ trợ Stream SSE (đọc trực tiếp), vừa dùng được cho Batch API (-50%, treo máy), vừa đối chiếu số đoạn vào = số đoạn ra, kiểm tra `finish_reason`, chữ ngoại lai sót và âm tiết Việt hỏng (dịch lại đúng đoạn lỗi tối đa 1 lần, không tự xóa ký tự).
- **Tầng 1 (Glossary & Khóa giới tính):** Lưu theo `book_id` (và `global`); dùng Aho-Corasick lọc thuật ngữ theo chunk. Mã hóa giới tính/đại từ trong cột `type` (`char_m`/`char_f`/`char_n`) mà không đổi schema DB. Hỗ trợ tách quy tắc Trung/Hàn + 3 mức văn phong Hán-Việt (mặc định Mức 2 cân bằng, `temperature = 0.3`).
- **Tầng 3 (Hậu xử lý):** Xóa lời bình thừa của AI, chuẩn hóa dấu ngoặc, chặn lỗi La Mã theo ngữ cảnh (`(?i)\btu\s+6\b` → `tu vi`).

### 2.4. Thay thế chữ lỗi toàn truyện (Non-destructive)
- Không bao giờ sửa trực tiếp `chapter_raw` hay `translations`. Áp quy tắc lúc hiển thị/xuất file có `render_cache` theo `rules_version`.
- Khớp `whole_word` chuẩn Unicode tiếng Việt (`(?<![\p{L}\p{N}_])...(?![\p{L}\p{N}_])`).
- Thứ tự chạy: `book` trước → `global` sau (theo `priority`). Preview/Apply chạy trong `Isolate` có timeout chống ReDoS.

### 2.5. Treo máy & Thông báo chương mới (P0-5)
- **Phát hiện chương mới:** Chỉ tải trang **Detail** (nhẹ, không tải TOC hàng trăm KB); so sánh hash `(latest_chapter_title, total_chapters)` kèm lọc tiêu đề thông báo tác giả (`请假|新书|感言|thông báo`).
- **Android 15+:** Xử lý `onTimeout` (giới hạn `dataSync` 6h/24h) + lưu checkpoint từng chương trong `download_queue` để resume + dùng UIDT Job (Android 14+) + hướng dẫn tắt tối ưu pin cho MIUI/ColorOS.
- **Windows:** `wakelock_plus` chặn tự ngủ khi hàng đợi còn việc. Có giới hạn `max_chapters` và `max_tokens` cho mỗi phiên treo máy.

### 2.6. Bản quyền Font & Giao diện (P0-6)
- Thay toàn bộ font thương mại của Novel Fever bằng **3 bộ font mở SIL OFL 1.1** nhúng `.ttf` thật trong `pubspec.yaml`, hỗ trợ đầy đủ tiếng Việt: `Noto Serif`, `Literata`, `Noto Sans` (Regular + Bold).
- Giữ 8 bảng màu nền trình đọc (Trắng, Xám nhạt, Hồng phấn, Kem Sepia, Nâu giấy cũ, Nâu xám, Xám đen, Đen OLED), thanh kéo giãn dòng (`lineHeight`) và Dark theme xám than (`#1C1C1E` / `#262628`).

---

## 3. Ánh xạ Giao diện & Schema SQLite (`sqflite` / `sqflite_common_ffi`) (P0-3)

### 3.1. Các màn hình chính (từ khảo sát Novel Fever)
1. **Tủ Truyện (`/library`):** Sub-tab `Lịch sử` \| `Đánh dấu`, trạng thái `pending_match`, menu sách Bottom Sheet (`Tải truyện`, `Xóa`, `Thông báo`, `Glossary`, `Quy tắc thay chữ`), màn `Sắp xếp tủ truyện`, nút **Nhập nhanh kệ sách**.
2. **Khám Phá (`/explore`):** Chọn nguồn, Banner Carousel, khối `Mới nhất` (dải thumbnail + thẻ xem trước lớn), `Đề cử`, `Thời gian thực`, `Mới đăng`, `Mới hoàn thành`.
3. **Xếp Hạng (`/ranking`):** Lọc theo nguồn & bảng xếp hạng từ rule `explore`.
4. **Tìm Kiếm & Bộ Lọc (`/search`):** Tìm đa nguồn, dán URL gọi Auto-Parser, Bottom Sheet Bộ lọc nâng cao (chip lọc + nút `Gửi` cố định đáy).
5. **Chi Tiết Truyện (`/book/:id`):** `SliverAppBar` ảnh bìa mờ + 4 tab dính (`Giới Thiệu`, `Đánh Giá/Ghi chú`, `Cấu hình Dịch`, `D.S Chương`) + thanh nổi `Đọc` ở đáy.
6. **Trình Đọc (`/reader/:chapterId`):** 2 chế độ `Cuộn dọc` / `Lật trang`, thanh tiêu đề mảnh (`< Tên chương ... % ⚙`), Bottom Sheet 2 tab (`Thông tin` / `Cài đặt`: cỡ chữ, 8 màu, 7 font OFL, `Tự động` cuộn, `Nghe` TTS, bôi đen → `Thay thế toàn truyện`).
7. **Cài Đặt & AI (`/settings`):** Onboarding 3 bước (Gemini mặc định, DeepSeek #2), Kho Nguồn (URL/QR), Hàng đợi Treo máy & Ngân sách, Quy tắc thay chữ toàn cục, Sao lưu/Khôi phục.

### 3.2. Schema SQLite cốt lõi (`AppDatabase` v2)
- `source_repos`, `sources` (có `mirror_urls_json`, `charset`, `headers_json`, `requires_webview_cookie`, `timeout_ms`)
- `books` (có `book_identity_key`, `match_status`: `matched` | `pending_match`, `in_history`, `in_bookmark`, `notify_enabled`, `last_read_chapter_idx`, `total_chapters`, `latest_chapter_title`, `last_check_at`)
- `chapters` (`UNIQUE(book_id, url)`, `idx`, `title`, `raw_hash`, `content_status`: `empty` | `raw` | `translated` | `stale`)
- `chapter_raw` (`chapter_id` PK, `raw_text`, `fetched_at`)
- `translations` (`chapter_id` PK, `translated_title`, `paragraphs_json`, `summary`, `model`, `prompt_ver`, `glossary_ver`, `tokens_in`, `tokens_out`)
- `glossary_terms`, `replace_rules`, `render_cache`
- `reading_progress`, `download_queue`, `queue_sessions`, `explore_cache`
- API Keys: **chỉ lưu trong `flutter_secure_storage`**, không lưu trong SQLite.

---

## 4. Lộ trình triển khai

> Lộ trình chi tiết cập nhật liên tục (Single Source of Truth) nằm tại [docs/ROADMAP.md](ROADMAP.md).

- **GĐ 0–15 (`v0.1.0-beta` → `v0.2.0` + GĐ 15):** Hoàn tất nền tảng Flutter + `sqflite`/`sqflite_common_ffi` (schema v2), parser GB18030/UTF-8, nhập Novel Fever (`pending_match`), dịch AI SSE + Batch API -50%, Aho-Corasick Glossary, `replace_rules` non-destructive trên `Isolate`, WorkManager + FGS Android 15 `onTimeout`, WebView Cloudflare Android & WebView2 Windows, Remote Model Catalog.
- **Chặng A–C (`0.3.0`, 0 đổi schema DB):** Hoàn tất kiểm tra chất lượng & dịch lại 1 lần đoạn lỗi (A3), System Prompt tách Trung/Hàn + 3 mức Hán-Việt (A2), vá văn án rỗng & nút dịch giới thiệu theo yêu cầu (B1–B2), Khám phá tự tải lưới 3 cột (B3), giãn dòng Reader (B4), nối mạch 2 đoạn cuối qua chunk & khóa giới tính `char_m`/`char_f`/`char_n` (C1–C2), "Dịch lại đoạn này" ±1 ngữ cảnh trong Reader (C3).
- **GĐ 16 (`v0.4.0+` / `v0.5.0` — Tạm dừng chờ phản hồi bản `0.3.0`):** Kênh OSS (Obtainium/IzzyOnDroid/F-Droid), VietPhrase offline (`v0.5`), FTS5, TTS & xuất EPUB.
