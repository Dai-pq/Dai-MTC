# HANDOFF — Hoàn tất Chặng 1 + Chặng 2 (`feat/stage-2-perf-cover-reader`)

> **Trạng thái:** Đã hoàn tất trọn vẹn **Chặng 1 (Thực chiến & Tinh gọn UX 0-API)** và **Chặng 2 (Cache Bìa Offline, SQL GROUP BY, Trie Cache, VSync Auto-Scroll, Quick-Add Từ điển Offline, `--split-debug-info`)** trên nhánh `feat/stage-2-perf-cover-reader` (chứa đủ toàn bộ commit của Chặng 1 + Chặng 2, rẽ từ `main` `18589bb`).
> **Bất biến giữ nguyên 100%:** `AppDatabase.schemaVersion == 3`, `pubspec.yaml` không đổi (0 thư viện mới), không hardcode domain, không vượt CAPTCHA, không chạm `libsqlite3.so`.

## 1. Bằng chứng kiểm chứng mới nhất
- **Static analysis cục bộ:** `flutter analyze --no-pub` → **0 issues**.
- **Full test cục bộ (`--concurrency=4`):** **585 / 585 PASS trong 47s**.
- **Số đo thực tế nổi bật:**
  - Bộ từ điển 100.000 mục (`test/core/large_scale_stress_test.dart`): cold load **`582 ms`**, cache RAM **`1 ms`**, dịch 50 chương **`232 ms`** (**`4.64 ms/chương`**).
  - SQL `GROUP BY` `getTokenUsageSummary` trên 2.000 bản dịch (`test/core/storage/token_usage_stats_test.dart`): **`5 ms`**.
  - `CoverDiskCache` (`test/core/storage/cover_disk_cache_test.dart`): lọc HTML lỗi, dedupe 3 request thành 1, LRU eviction đúng trần, `BookCoverImage` render `FileImage` tức thì khi offline.
- **Android thực tế (`adb devices -l`):** `[CHƯA ĐO - thiết bị chưa kết nối]`.

## 2. Việc còn mở tiếp theo
1. Người dùng duyệt merge `feat/stage-2-perf-cover-reader` vào `main` (chạy full CI build APK `arm64-v8a` có `--split-debug-info` + Windows EXE).
2. Cài đè smoke test trên điện thoại Android (`adb install -r` đúng package `com.opennovelai.open_novel_ai`) và quyết định phát hành tag `v0.5.0`.
