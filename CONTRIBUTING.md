# Đóng góp cho OpenNovelAI (`Dai-MTC`)

Cảm ơn bạn đã quan tâm đóng góp cho **OpenNovelAI** — ứng dụng đọc truyện & dịch AI mã nguồn mở (GNU GPL-3.0, Local-First, BYOK) trên Android và Windows.

## 1. Quy tắc bắt buộc (Không thương lượng)
1. **Giấy phép GPL-3.0:** Mọi mã nguồn đóng góp phải tương thích [GNU GPL-3.0](LICENSE). Chỉ thêm package có giấy phép tương thích (MIT, BSD, Apache-2.0, GPL-3.0).
2. **Không tên miền web truyện thật & không nội dung bản quyền:**
   - Tuyệt đối không hardcode tên miền web truyện thật trong `lib/` hoặc commit vào `sources/` của repo chính.
   - `sources/` chỉ chứa cấu trúc mẫu chuẩn RFC `*.invalid` ([example-index.json](sources/example-index.json)).
   - `test/fixtures/` chỉ chứa khung DOM mẫu + văn bản giả lập ngắn (không commit chương truyện có bản quyền).
3. **Bảo mật khóa người dùng:**
   - Không lưu API Key hay Cookie xác thực vào SQLite, file log, hay file sao lưu JSON.
   - Không gửi API Key qua `http://` ra ngoài loopback (`localhost`/`127.0.0.1`).
4. **Không phá hủy bản gốc (Non-destructive):** Mọi quy tắc thay chữ (`replace_rules`) chỉ áp dụng lúc hiển thị/xuất file (có `render_cache`), tuyệt đối không sửa đè `chapter_raw`.
5. **Không sử dụng asset/logo/font thương mại của ứng dụng bên thứ ba:** Chỉ dùng font mã nguồn mở SIL OFL 1.1 hỗ trợ tiếng Việt.

## 2. Cấu trúc thư mục chính
- `lib/core/ai/` — `TranslationEngine`, adapter OpenAI-compatible/Gemini/DeepSeek/Ollama, `BatchTranslationService`, `ModelCatalogService`.
- `lib/core/translator/` — Pipeline dịch 3 tầng, `TranslationPromptCodec`, `TranslationQualityChecker`, `GlossaryAhoCorasickMatcher`, `VietPhraseEngine` offline.
- `lib/core/source/` & `lib/core/parser/` — `SourceRule v1`, `SourceService`, `HtmlRuleParser` (GB18030/UTF-8, Cloudflare detection), `LegadoSourceImporter`.
- `lib/core/replacer/` — Bộ máy thay thế chữ lỗi Unicode tiếng Việt chạy trên `Isolate`.
- `lib/core/exporter/` — Bộ xuất EPUB 3.0 thuần Dart không phá hủy bản gốc.
- `lib/core/storage/` — `AppDatabase` (`sqflite`/`sqflite_common_ffi`, schema v2), `BookRepository`, `BackupService`, `SecureAiKeyStore`.
- `lib/workers/` — Hàng đợi tải/dịch nền (`DownloadQueueWorker`, Android Foreground Service / WorkManager, Windows `wakelock_plus`) & kiểm tra chương mới.
- `lib/ui/` — Giao diện Flutter theo kiến trúc Riverpod + GoRouter.

## 3. Quy trình gửi Pull Request
1. Fork repo và tạo nhánh mới từ `main` (`feat/...`, `fix/...`, `docs/...`).
2. Viết unit/widget test cho thay đổi mới trong `test/`.
3. Chạy đầy đủ bộ kiểm chứng trước khi mở PR:
   ```bash
   flutter pub get
   flutter analyze
   flutter test
   ```
4. Commit theo chuẩn Conventional Commits (`feat:`, `fix:`, `docs:`, `test:`, `chore:`) và điền đủ mẫu Pull Request.
