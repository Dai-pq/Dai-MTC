# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã cài APK đã vá (`52490057819`, commit `aceea3a`) lên thiết bị thật (`com.opennovelai.open_novel_ai`) và xác minh **PASS** toàn bộ **TC-01, TC-02 (+BUG-FT-1), TC-04 (+BUG-FT-2 incremental TOC), TC-05, TC-07, TC-10 (Android FGS `dataSync` thực tế), TC-11 (WorkManager không còn lỗi `database_closed`)**. Logcat 0 lỗi/crash.
- **CI chuẩn mới nhất:** Run `52490057819` **XANH 100%** (Analyze & 72 Tests ✓, Android APK ✓, Windows EXE ✓).
- **Chờ người dùng:** Tự mở **Cài Đặt → AI Dịch thuật → Google Gemini** trên điện thoại nhập tay API Key để kiểm chứng **TC-03 & TC-06** (màn hình đang để sẵn ở **Cài Đặt & AI**).
- **Ràng buộc:** Không chụp màn hình khi có API key, không log key, chỉ thao tác đúng `com.opennovelai.open_novel_ai`, không tự tạo keystore, không tự push tag `v0.1.0` trước khi người dùng duyệt.
- **Task kế tiếp (GĐ 11):** Bổ sung `integration_test/` chạy trên CI, kiểm thử nốt TC-08/TC-09/TC-13/TC-14 + Windows EXE `52490057819`, hoàn thiện `docs/FIELD_TEST_REPORT.md` và chờ duyệt `v0.1.0`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/FIELD_TEST_REPORT.md rồi ghi nhận kết quả TC-03/TC-06 từ người dùng và triển khai GĐ 11 (integration_test/ trên CI + chốt kiểm thử trước v0.1.0).`
