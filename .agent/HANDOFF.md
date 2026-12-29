# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất kiểm thử toàn bộ kịch bản thực tế trên Android (`YPQS6PI7JBCY4LHE`) & Windows EXE (`52490057819`), phát hiện và vá sạch **8 lỗi thực tế (BUG-FT-1..8)** — nổi bật là **BUG-FT-6** (Google Gemini trả lỗi dạng mảng JSON `[{"error": ...}]` + thêm nút `Kiểm tra kết nối AI`) và **BUG-FT-8** (`upsertBookPreservingState` chống reset lịch sử/tiến độ khi mở lại từ Khám Phá/Tìm Kiếm).
- **CI chuẩn mới nhất:** Run `52497477600` (`cf4f49f`) **XANH 100%** (Analyze & 74 Tests ✓, Android APK ✓, Windows EXE ✓).
- **Tổng hợp TC:** PASS thực tế: **TC-01 (Win & Android), TC-02, TC-03 (`KEY_LEAK_COUNT=0`), TC-04, TC-05, TC-07, TC-08, TC-10 (FGS `dataSync`), TC-11, TC-13/14 (2.022 & 4.146 chương, `165.6 MB PSS`)**. Còn **TC-06** cần thử lại trên APK `52497477600` (đã vá BUG-FT-6), **TC-12** pass widget test (chưa gặp CF live), **TC-15** chờ keystore Secrets.
- **Ràng buộc:** Không tự gỡ app khi đã có API key của người dùng mà chưa hỏi; không chụp/log key; không tạo keystore; chưa gắn tag `v0.1.0` trước khi hoàn tất GĐ 11 và người dùng duyệt.
- **Task kế tiếp:**
  1. Nếu người dùng đồng ý tải & cài APK `52497477600` (hoặc cấu hình 4 GitHub Secrets trước để cài đè giữ key), chạy lại **TC-06** xác minh dịch Gemini thật.
  2. Triển khai **GĐ 11** (`integration_test/` trên CI + chốt `docs/FIELD_TEST_REPORT.md`), chờ người dùng duyệt mới gắn tag `v0.1.0`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/FIELD_TEST_REPORT.md rồi triển khai GĐ 11 (integration_test/ trên CI) và kiểm chứng lại TC-06 trên APK 52497477600 sau khi người dùng xác nhận.`
