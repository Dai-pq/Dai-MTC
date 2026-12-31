# HANDOFF — Bàn giao nhanh phiên mới

- **Nhánh hiện tại:** `fix/qa-hardening` (rẽ từ `main` tại `6165248`, `0.4.0+5`; chưa tag, chưa phát hành).
- **Đã hoàn tất trọn vẹn GĐ 2 QA Hardening (32/32 mã P0 + P1 + P2 + P3 trong `docs/TEST_PLAN.md`):**
  - **Wave 1 (5 mã P0):** `DEV-01`, `NET-01`, `DEV-02`, `CON-05`, `CON-04`.
  - **Wave 2 (8 mã P0):** `CON-01`, `CON-07`, `CON-02`, `CON-06`, `CON-03`, `SYNC-01`, `SYNC-02`, `SEC-02`.
  - **Wave 3 (5 mã P0/P1):** `SEC-03`, `SEC-01`, `AI-01` + `SYNC-04`, `AI-02`.
  - **Wave 4 (9 mã P1):** `AI-03`, `NET-04`, `SEC-04`, `AI-04`, `DEV-03`, `DEV-04`, `NET-02`, `NET-03`, `USR-01`.
  - **Wave 5 (5 mã P2/P3):** `SYNC-03`, `DEV-05`, `SEC-05`, `USR-02`, `USR-03`.
- **Bất biến giữ nguyên:** `AppDatabase.schemaVersion == 2`, 0 thư viện mới trong `pubspec.yaml`, 0 hardcode tên miền thật, 0 gọi API trả phí thật, 0 đụng dữ liệu điện thoại.
- **Trạng thái CI:** XANH 100% — Run `53010480015` (commit code `c1264ae`): `flutter analyze` 0 issues, `flutter test` **403/403 pass** (58s), **Build Android APK** ✓, **Build Windows EXE (+ Windows E2E)** ✓.
- **Lưu ý quy trình:** Codex CLI (`codex-cli 0.180.0`) đã hoàn tất toàn bộ sửa mã & test Wave 1–4 và hết quota workspace ngay sau khi ghi xong `USR-01` (`0459452`); Antigravity trực tiếp hoàn tất rà tĩnh tổng thể và chu kỳ sửa lỗi CI cho đến khi xanh 100%.
- **Giới hạn phần cứng thật:** Chưa chạy kiểm chứng thực tế trên điện thoại Android (Doze OEM, cài đè APK, nhập API key thật, WebView Cloudflare sống) và chưa kiểm chứng `ENOSPC` đĩa vật lý thật.
