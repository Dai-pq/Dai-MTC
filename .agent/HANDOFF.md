# HANDOFF — Tổng kết Merge `feat/offline-filter-and-auto-source` vào `main`

> **Trạng thái:** Đã hoàn tất & merge `--no-ff` toàn bộ **Bộ lọc dịch Offline chuẩn QuickTranslator (0 API Key)** + **Tự lấy nguồn 0-API (3 chương mẫu + WebView fallback)** + **11 bản vá QA** + **Stress Test 30 nguồn / 5.000 chương** vào `main`.

## 1. Bằng chứng kiểm chứng mới nhất
- **CI nhanh nhánh tính năng ([`53294409476`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53294409476)):** **XANH 100% trong `1m34s`** (`flutter analyze` 0 issues, **572/572** tests PASS).
- **Windows E2E thật cục bộ (`-d windows`):** `app_e2e_test.dart` PASS (5s), `offline_filter_and_auto_source_e2e_test.dart` PASS (17s).
- **Stress Test 30 nguồn / 5.000 chương (`test/core/large_scale_stress_test.dart`):** 30 nguồn (`117 ms`), 20 site Auto-Parser 3 chương (`418 ms`), 5.000 metadata (`232 ms`), 200 chương dịch offline (`3.30 ms/chương`), hàng đợi 100 chương (`1.419 ms`, `0 token`), tìm kiếm keyset 2.000 chương (`8 ms`).
- **Bản Windows Release cục bộ:** `build_artifacts/windows/feat_offline_filter/open_novel_ai.exe` (`53.6s`).
- **Bất biến giữ nguyên 100%:** `AppDatabase.schemaVersion == 3`, `pubspec.yaml` không đổi (0 thư viện mới), không hardcode tên miền web truyện, không tự vượt CAPTCHA.

## 2. Việc còn mở ưu tiên cao nhất
1. Test thực tế trên Android thật (APK `arm64-v8a` từ `main` CI): cài đè, thử dán 1 link truyện thật + WebView + nạp file từ điển trên điện thoại.
2. Cải thiện UX chọn tệp từ điển trên Android (hiện nhập URL `.zip`/`.txt` hoặc gõ đường dẫn cục bộ; chưa có nút File Picker gốc Android) + lưu bền vững công tắc `autoConvertMetadataProvider` vào `app_settings`.
3. Xử lý các điểm còn lại: ổn định hóa `queue_and_glossary_screen_test.dart` trên Windows song song, `DownloadQueueWorker` chấp nhận `maxTokens == 0` cho chế độ 0-token, `EpubExporter` bulk `LEFT JOIN` (`PERF-08`), `PERF-17` (`libsqlite3.so`), disk cache bìa offline (`PERF-07`), và phát hành tag công khai `v0.5.0`.
