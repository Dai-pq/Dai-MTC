# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã xuất bản chính thức **GitHub Release `v0.2.0`** (run `52939084735` 4/4 jobs PASS) và hoàn tất trọn bộ **GĐ 15 (`v0.3.0`: `15.1 → 15.4`)** trên `main` (`3490d14`) với **CI full build run `52941235435` XANH 100%** (`No issues found`, `99/99` unit/widget tests, Windows EXE có `webview_windows` + E2E PASS, Android APK ký release PASS).
- **Ràng buộc:** Không tự gắn tag `v0.3.0` trước khi người dùng duyệt; không chụp/log API Key; không đưa tên miền thật vào repo chính; chỉ thao tác đúng package `com.opennovelai.open_novel_ai`.
- **Task kế tiếp:**
  1. (Tùy chọn theo duyệt của người dùng) Cài đè smoke test bản GĐ 15 (`52941235435`) trên Android thật / Windows thật (kiểm tra Remote Model Catalog, Thống kê Token/Chi phí, nút `Chạy nền` WorkManager, WebView2 Cloudflare trên Windows).
  2. Bump `pubspec.yaml` → `0.3.0+3`, cập nhật `kAppVersion = '0.3.0'` & gắn tag **`v0.3.0`**.
  3. Bước sang **GĐ 16 (`v0.4.0+` / `v0.5.0`)**: `CONTRIBUTING.md`, Issue/PR templates, cấu hình Obtainium/IzzyOnDroid, VietPhrase offline (`v0.5`).
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/ROADMAP.md; xác minh Release v0.2.0 & CI GĐ 15 rồi hỏi duyệt smoke test / tag v0.3.0 trước khi chuyển GĐ 16.`
