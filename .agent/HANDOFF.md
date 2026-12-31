# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã triển khai trọn bộ **GĐ 14 (`v0.2.0`: `14.1 → 14.5`)** trên `main`: First-Run Onboarding 2 bước & ánh xạ lỗi thân thiện (`14.1`), `LegadoSourceImporter` (`14.2`), HTTP SSE streaming thật trong `OpenAiCompatibleEngine` & `ReaderScreen` (`14.3`), `BackupService` + `BackupRestoreScreen` + `SecureSourceCookieStore` (`14.4`), và `ReaderPaginator` chuẩn `TextPainter` + phím tắt đọc Windows (`14.5`).
- **Ràng buộc:** Không tự gắn tag `v0.2.0` trước khi CI xanh 100% và người dùng duyệt; không chụp/log API Key; không đưa tên miền thật vào repo chính.
- **Task kế tiếp:**
  1. Xác minh CI full build GĐ 14 (`Analyze & Unit Tests`, `Build Windows EXE` + `integration_test/app_e2e_test.dart`, `Build Android APK` ký cố định).
  2. (Tùy chọn) Cài đè APK GĐ 14 kiểm chứng SSE streaming thật + Lật trang `TextPainter` + Backup/Restore trên Android thật, rồi duyệt gắn tag **`v0.2.0`** để bước sang **GĐ 15 (`v0.3.0`)**.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md; kiểm tra CI GĐ 14 trên main, chạy smoke test cài đè (SSE + Lật trang + Backup) rồi hỏi duyệt tag v0.2.0 trước khi chuyển GĐ 15.`
