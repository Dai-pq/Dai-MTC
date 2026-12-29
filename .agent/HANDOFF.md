# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã hoàn tất trọn vẹn **GĐ 8** (nguồn end-to-end + Search + ghép `pending_match` + Explore/Ranking refresh + `sources/sample-index.json`), **GĐ 9** (commit `android/` & `windows/` kèm quyền `INTERNET`, SQLite migration v2, persisted `ReaderSettings`, Gốc/Dịch, restore `scroll_offset`, `docs/RELEASE_SIGNING.md`), và **GĐ 10.1** (`RealQueueExecutor` + UI queue).
- **CI chuẩn mới nhất:** Run `52474226961` xanh 100% (Analyze & Unit Tests ✓, Windows EXE ✓, Android APK ✓).
- **Field test (`docs/FIELD_TEST_REPORT.md`):** Windows EXE TC-01 **PASS**; APK manifest `aapt2` **PASS** (đủ `INTERNET`, `com.opennovelai.open_novel_ai`); `adb install` bị chặn bởi `INSTALL_FAILED_USER_RESTRICTED` (chờ người dùng bật *Install via USB* hoặc bấm xác nhận trên điện thoại).
- **Ràng buộc bắt buộc:** Chỉ thao tác đúng package `com.opennovelai.open_novel_ai`, không chụp màn hình khi có API key, hỏi trước nếu clear data, không tự tạo/commit keystore, không tự push tag `v0.1.0` trước khi người dùng duyệt.
- **Task kế tiếp:**
  1. Nếu người dùng đã bật *Install via USB*: cài `build_artifacts/android/app-release.apk` và chạy TC-01, TC-02, TC-04, TC-05, TC-07 trên thiết bị thật (cập nhật `docs/FIELD_TEST_REPORT.md`).
  2. Triển khai GĐ 10.2–10.4 (Android Foreground Service + Windows wakelock, WorkManager + Local Notifications cho kiểm tra chương mới, WebView xác minh Cloudflare thủ công).
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/FIELD_TEST_REPORT.md rồi tiếp tục cài APK chạy smoke test trên com.opennovelai.open_novel_ai (nếu đã bật Install via USB) và triển khai GĐ 10.2–10.4 (FGS/wakelock, WorkManager+notification, WebView Cloudflare).`
