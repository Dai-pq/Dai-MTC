# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất **Field Test Android đợt 2** (TC-01, TC-02, TC-05, TC-07 **PASS** trên `com.opennovelai.open_novel_ai`), vá **P0 SQLite** (`upsertBook` tránh `ON DELETE CASCADE`) + **BUG-FT-1/2** (URL keyboardType + incremental TOC), và hoàn tất trọn bộ **GĐ 10 (10.1–10.4)**: FGS `dataSync`/`onTimeout` + `wakelock_plus`, `workmanager` + `flutter_local_notifications`, và `CloudflareVerifyScreen` thủ công (`webview_flutter`).
- **CI chuẩn mới nhất:** Run `52485670025` (`2fc55cf`) **XANH 100%** (Analyze & 71 Unit/Widget Tests ✓, Android APK `compileSdk 37` + JDK 21 ✓, Windows EXE ✓). APK mới đã tải về `build_artifacts/android/app-release.apk` và xác minh manifest bằng `aapt2`.
- **Điểm cần người dùng xác nhận:**
  1. Cài đè APK `52485670025` lên bản test cũ bị `INSTALL_FAILED_UPDATE_INCOMPATIBLE` (khác chữ ký debug giữa 2 runner CI). **Chưa tự gỡ app** theo đúng quy tắc hỏi trước khi xóa dữ liệu — chờ người dùng cho phép gỡ bản test cũ hoặc cấu hình 4 GitHub Secrets theo `docs/RELEASE_SIGNING.md`.
  2. TC-03 & TC-06 chờ người dùng tự nhập tay Gemini API Key trên thiết bị.
  3. **Chưa gắn/push tag `v0.1.0`** cho tới khi hoàn tất GĐ 11, CI xanh và người dùng duyệt.
- **Task kế tiếp (GĐ 11):**
  1. Nếu người dùng đồng ý gỡ bản debug cũ: cài `build_artifacts/android/app-release.apk` (`52485670025`), chạy kiểm chứng TC-04 (incremental TOC `TruyenFull` + đọc chương 1), TC-08..TC-12 (replace rules, FGS queue, notification checker, CF UI) và kiểm chứng lại Windows EXE mới.
  2. Bổ sung `integration_test/` chạy trên CI, chốt `docs/FIELD_TEST_REPORT.md` và báo cáo sẵn sàng chờ duyệt `v0.1.0`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/FIELD_TEST_REPORT.md rồi triển khai GĐ 11 (integration_test/ trên CI + hoàn tất field test trên APK/EXE mới sau khi xác nhận quyền cài lại app).`
