# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 10:** Lõi đọc/dịch AI 3 tầng, nguồn end-to-end VN/CN, SQLite v2, Android/Windows native, FGS `dataSync`/`onTimeout` + `wakelock_plus`, WorkManager + Local Notifications, WebView Cloudflare thủ công, vá `BUG-FT-1..8`.
- **GĐ 11 (HOÀN TẤT 100% — Đủ mọi Exit Criteria):**
  - 4 GitHub Secrets keystore hoạt động thật (`Release keystore configured.` ở CI `52829211061`), `OpenNovelAI-android-arm64-v8a.apk` (`23,1 MB`) cài đè **TC-15 PASS** (`apkSigningVersion=2`, giữ nguyên `firstInstallTime`).
  - Khóa P0 Pháp lý & Bảo mật: xóa `sources/sample-index.json` khỏi repo chính (sao lưu ngoài Git tại `E:\OpenNovelAI_LocalSources\sample-index.json`), thay bằng `sources/example-index.json` chuẩn RFC `*.invalid`; thay `usesCleartextTraffic="true"` bằng `network_security_config.xml` (đã xác minh loopback `127.0.0.1` trên máy thật) + chặn gửi API Key qua HTTP ngoài loopback.
  - **TC-06 PASS thật trên Android (`YPQS6PI7JBCY4LHE`):** phát hiện `gemini-2.5-flash` ngừng hỗ trợ → xác minh **`gemini-3.5-flash`** (`Kết nối thành công!`), dịch thật Chương 1 `完美世界` (`29.1s`), bảo toàn nguyên văn Trung (`RAW_CN_PRESERVED=True`), tự trích xuất 3 thuật ngữ Glossary (`起点 → Khởi Điểm`, `辰东 → Thần Đông`, `遮天 → Che Thiên`), đo thật qua Hàng đợi dịch AI: **`2.405 token`** cho 1 chương ngắn (`KEY_LEAK_COUNT=0`).
  - **TC-08b (`BUG-FT-7/8`), TC-09 (tắt màn hình MIUI `20/20`), TC-10 (force-kill → Resume `20/20`), TC-11 (ngắt mạng 12s tự khôi phục)** đều **PASS** trên Android thật.
- **GĐ 12 (Đã triển khai trọn bộ & merge lên `main`, đang chờ CI kiểm chứng):**
  - 12.1: Nhúng thật 6 file `.ttf` SIL OFL 1.1 (`Noto Serif`, `Literata`, `Noto Sans` Regular+Bold) vào `assets/fonts/` + `pubspec.yaml`; widget `BookCoverImage` có `Referer` + `cacheWidth` trên toàn bộ màn danh sách & chi tiết.
  - 12.2: Nối nút `"Tải truyện về máy"` ở Library; xóa tab `"Ghi Chú"` tĩnh; ẩn hoàn toàn `Lật trang` trên UI ở `v0.1.0-beta`; vá **`BUG-FT-9`** (nút `"Thử lại lỗi"` / `"Tiếp tục"` 1 chạm); đổi tab mặc định thêm nguồn sang `URL Index`; cảnh báo `lastReadChapterIdx` ngoài trang TOC; `AiErrorFormatter` ánh xạ lỗi sang tiếng Việt kèm nút hành động.
  - 12.3: Nối `previousSummary` & `genreHint` liên chương; cập nhật preset mặc định lên **`gemini-3.5-flash`** & **`deepseek-flash`**; thêm lưu ý quyền riêng tư Free Tier Google Gemini; dialog chọn `5/20/50` chương + ước tính token; hậu xử lý `tu 6` → `tu vi`.
  - 12.4: Đồng bộ tài liệu bỏ `Drift`; bổ sung unit/widget test mới + `integration_test/app_e2e_test.dart` chạy trên `windows-latest` trong CI.

## [Đang làm]
- Xác minh CI GitHub Actions (`Analyze & Unit Tests`, `Build Android APK` ký cố định, `Build Windows EXE` + `integration_test/app_e2e_test.dart`) trên `main` sau khi gộp GĐ 12.

## [Tiếp theo]
- Sau khi CI GĐ 12 xanh 100%: cài đè APK GĐ 12 lên máy thật (giữ nguyên dữ liệu & Gemini key nhờ TC-15!) để smoke test nhanh 3 font OFL + ảnh bìa + ẩn Lật trang, sau đó chờ người dùng duyệt gắn tag **`v0.1.0-beta`** (tự động tạo GitHub Release) để bước sang **GĐ 13 (Beta Test 10–15 người thật)**.

## Backlog (P1/P2)
- GĐ 13: Beta test 10–15 người thật, tổng hợp `docs/BETA_FEEDBACK.md` (cổng Go/Pivot).
- GĐ 14 (`v0.2.0`): Sao lưu/Khôi phục an toàn (lọc key & chuyển Cookie CF sang `flutter_secure_storage`), First-Run Onboarding 2 bước, Importer tập con Legado JSON, SSE streaming thật, viết lại `isPagedMode` chuẩn `TextPainter` + phím tắt Windows.
- GĐ 15–16 (`v0.3.0+`): Chạy nền `DownloadQueueWorker` độc lập UI Isolate / UIDT Job, Batch API (-50%), WebView2 Windows, Remote Model Catalog, VietPhrase offline (`v0.5`).
