# HANDOFF — Hoàn tất Chặng 1 (`feat/stage-1-zero-api-ux`)

> **Trạng thái:** Đã hoàn tất trọn vẹn **Chặng 1 (Thực chiến & Tinh gọn UX 0-API)** trên nhánh `feat/stage-1-zero-api-ux` (rẽ từ `main` `18589bb`). Bất biến giữ nguyên 100%: `AppDatabase.schemaVersion == 3`, `pubspec.yaml` không đổi (0 thư viện mới), 0 hardcode domain, 0 vượt CAPTCHA.

## 1. Bằng chứng kiểm chứng mới nhất
- **Static analysis cục bộ:** `flutter analyze --no-pub` → **0 issues**.
- **Full test cục bộ (`--concurrency=4`):** **579 / 579 PASS trong 46s** (bao gồm `queue_and_glossary_screen_test.dart` đã hết hẳn deadlock trên Windows).
- **Benchmark từ điển 100.000 mục (`test/core/large_scale_stress_test.dart`):**
  - Cold load từ đĩa + `Isolate.run` + dựng Trie: **`582 ms`**
  - RAM cache hit `(mtime, size)`: **`1 ms`**
  - Dịch 50 chương (~1.400 chữ Hán/chương): **`232 ms`** (**`4.64 ms/chương`**)
- **Android thực tế (`adb devices -l`):** `[CHƯA ĐO - thiết bị chưa kết nối]` (không tìm thấy thiết bị ADB lúc kiểm tra).

## 2. Việc còn mở tiếp theo
1. Merge `feat/stage-1-zero-api-ux` vào `main` sau khi CI xanh & người dùng duyệt.
2. Khi người dùng cắm điện thoại: cài đè APK `arm64-v8a` mới nhất (`adb install -r` trên `com.opennovelai.open_novel_ai`) để đo khởi động, `dumpsys meminfo`, `logcat`, thử nút **Chọn tệp trên máy**, **Sửa nguồn + Thử tìm kiếm ngay** và **Tự dò phân trang**.
3. Chuyển sang **Chặng 2** (`EpubExporter` bulk query, disk cache ảnh bìa offline, chuẩn bị phát hành `v0.5.0`).
