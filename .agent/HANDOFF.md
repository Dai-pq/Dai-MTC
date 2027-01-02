# HANDOFF — Hoàn tất trọn bộ `#1 → #9` (`feat/stage-3-offline-pro-and-prep`)

> **Trạng thái:** Đã hoàn tất toàn bộ 9 hạng mục chuẩn bị trước khi test trên điện thoại Android thật (`#1 → #9`) trên nhánh `feat/stage-3-offline-pro-and-prep` (rẽ từ `main` `3dfac68`).
> **Bất biến giữ nguyên 100%:** `AppDatabase.schemaVersion == 3`, `pubspec.yaml` 0 thư viện mới, 0 hardcode domain, 0 vượt CAPTCHA, 0 log secret, chưa đụng `libsqlite3.so`, chưa gắn tag `v0.5.0`.

## 1. Kết quả kiểm chứng cục bộ (Windows)
- `flutter analyze --no-pub`: **0 issues**.
- Windows Real E2E (`flutter test -d windows integration_test/offline_filter_and_auto_source_e2e_test.dart`): **PASS (`20s`)** — phủ trọn Offline Filter 0đ, Auto-Source 3 chương, `SliverList` Reader, `DiagnosticsLogScreen`, Sửa nguồn + Thử tìm kiếm ngay + Tự dò danh mục Khám Phá 0-API.
- Cú pháp `tools/adb_smoke.ps1`: **0 lỗi PowerShell Parser**.
- Android thực tế: `[CHƯA ĐO - thiết bị đang bận]`.

## 2. Khi điện thoại Android rảnh (chỉ 2 bước)
1. Merge `feat/stage-3-offline-pro-and-prep` vào `main` để lấy bản APK `arm64-v8a` mới nhất từ GitHub Actions CI.
2. Cắm cáp USB và chạy 1 lệnh duy nhất:
   ```powershell
   .\tools\adb_smoke.ps1 -RunId <MAIN_CI_RUN_ID>
   ```
   (Script chỉ chạm `com.opennovelai.open_novel_ai`, cài đè `adb install -r` giữ nguyên DB/API key, đo `am start -W`, `meminfo`, `batterystats` và lọc `logcat`).
