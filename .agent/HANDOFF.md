# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất trọn bộ **GĐ 14 (`v0.2.0`: `14.1 → 14.5`)** trên `main` (`9b1b2e5`) và **CI full build run `52935281291` XANH 100%** (`No issues found`, `89/89` unit/widget tests, Windows EXE + E2E PASS, Android APK ký release PASS).
- **Ràng buộc:** Không tự gắn tag `v0.2.0` trước khi người dùng duyệt; không chụp/log API Key; không đưa tên miền thật vào repo chính; chỉ thao tác đúng package `com.opennovelai.open_novel_ai`.
- **Task kế tiếp:**
  1. (Tùy chọn theo duyệt của người dùng) Tải artifact run `52935281291` & cài đè (`adb install -r`) kiểm chứng SSE streaming thật (`gemini-3.5-flash`), Lật trang `TextPainter`, Backup/Restore & Legado import trên Android thật (giữ nguyên DB & API Key).
  2. Gắn & đẩy tag **`v0.2.0`** để GitHub Actions tự phát hành Release kèm template ghi chú mới + 4 artifact.
  3. Bước sang **GĐ 15 (`v0.3.0`)**: Worker nền độc lập UI Isolate / UIDT Job, Batch API (-50%), WebView2 Windows, Remote Model Catalog.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md; kiểm tra CI GĐ 14 trên main, chạy smoke test cài đè (SSE + Lật trang + Backup) rồi hỏi duyệt tag v0.2.0 trước khi chuyển GĐ 15.`
