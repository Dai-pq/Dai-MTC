# FIELD TEST REPORT — OpenNovelAI (Dai-MTC)

> Ngày cập nhật: 2026-12-29 · CI Release Build chuẩn: run `52474226961` (Analyze & Unit Tests ✓, Windows EXE ✓, Android APK ✓)

## 1. Kết quả kiểm chứng theo kịch bản (`docs/REVIEW_AND_NEXT_PLAN.md` Mục 5)

| ID | Ưu tiên | Nền tảng / Hạng mục | Trạng thái | Bằng chứng / Ghi chú |
|---|---|---|---|---|
| **TC-01 (Win)** | P0 | Khởi chạy bản release `open_novel_ai.exe` | **PASS** | Chạy `build_artifacts/windows/open_novel_ai.exe` (run `52473495560`): sống ổn định sau 4s (`Alive=True`), tiêu đề cửa sổ `'OpenNovelAI'`, RAM ~104.3 MB, đóng sạch gọn, đủ DLL (`flutter_windows.dll`, `sqlite3.dll`, `flutter_secure_storage_windows_plugin.dll`) |
| **TC-01 (APK Manifest)** | P0 | Kiểm tra đóng gói APK release & quyền mạng (P0-6) | **PASS** | `aapt2 dump badging build_artifacts/android/app-release.apk` (63.6 MB, run `52474226961`): `package='com.opennovelai.open_novel_ai'`, `versionName='0.1.0'`, `application-label='OpenNovelAI'`, đủ 6 quyền (`INTERNET`, `ACCESS_NETWORK_STATE`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC`, `WAKE_LOCK`) |
| **TC-01 (Android Launch)** | P0 | Cài & mở APK trên điện thoại `YPQS6PI7JBCY4LHE` | **CHƯA KIỂM CHỨNG** (bị chặn cài qua USB) | `adb install -r` trả về `INSTALL_FAILED_USER_RESTRICTED: Install canceled by user` (máy Android yêu cầu bật *"Cài đặt qua USB"* trong Developer Options hoặc xác nhận tay trên màn hình điện thoại) |
| **TC-02** | P0 | Kết nối mạng trên APK release (nạp `sample-index.json` từ GitHub Raw) | **CHƯA KIỂM CHỨNG** | Chờ hoàn tất cài APK lên điện thoại (quyền `INTERNET` đã xác minh có trong APK) |
| **TC-03** | P0 | Onboarding Gemini API key thật & kiểm tra không lộ log | **CHƯA KIỂM CHỨNG** | Người dùng sẽ tự nhập tay Gemini API key trên thiết bị khi kiểm thử |
| **TC-04** | P0 | Nguồn VN UTF-8 (`truyenfull.live`): Search → TOC → Đọc chương 1 | **PASS (probe DOM + CI fixtures) / CHƯA KIỂM CHỨNG (trên UI máy thật)** | Đã probe live: `truyenfull.live` HTTP 200 UTF-8, `/danh-sach/truyen-hot/`, `/truyen-moi/`, `/truyen-full/`, `/tim-kiem/?tukhoa=...` đều trả 27 truyện; unit + widget test xanh 100% với chính rule trong `sources/sample-index.json` |
| **TC-05** | P0 | Nguồn CN GB18030 (`piaotia.com`): Search GBK → TOC → Đọc chương 1 | **PASS (probe DOM + CI fixtures) / CHƯA KIỂM CHỨNG (trên UI máy thật)** | Đã probe live: `www.piaotia.com` HTTP 200 không Cloudflare, `meta charset=gbk`, search GBK `%D0%DE%CF%C9` trả 30 truyện, TOC `index.html` trả 2.694 chương; unit test xanh 100% với `sources/sample-index.json` |
| **TC-06** | P0 | Dịch 1 chương CN bằng Gemini thật + đo token thực tế | **CHƯA KIỂM CHỨNG** | Chờ người dùng nhập tay Gemini API key trên thiết bị |
| **TC-07** | P0 | Nhập kệ sách Novel Fever → "Tìm nguồn" → ghép giữ nguyên chương | **PASS (widget test) / CHƯA KIỂM CHỨNG (trên thiết bị thật)** | Widget test `test/ui/search_and_bind_test.dart` xác nhận ghép `pending_match` → `matched` giữ nguyên `lastReadChapterIdx = 120` |
| **TC-08..TC-15** | P1–P2 | Replace rules UI, treo máy nền Android FGS, WorkManager, CF WebView, >1.000 chương, cài đè keystore | **CHƯA KIỂM CHỨNG** | Thuộc phần GĐ 10.2–10.4 (FGS, WorkManager, Notification, WebView CF) và GĐ 11 |

## 2. Cách tiếp tục chạy kiểm thử trên điện thoại thật
1. Trên điện thoại Android (`YPQS6PI7JBCY4LHE`), bật **Cài đặt qua USB** (*Install via USB*) trong **Tùy chọn nhà phát triển** (hoặc xác nhận hộp thoại cài đặt trên màn hình khi `adb install` chạy).
2. Cài file đã tải sẵn tại `build_artifacts/android/app-release.apk` (hoặc bảo agent chạy lại `adb install -r build_artifacts/android/app-release.apk`).
3. Trong app OpenNovelAI:
   - Vào **Cài Đặt → Quản lý kho nguồn → Thêm từ URL**, dán:
     `https://raw.githubusercontent.com/Dai-pq/Dai-MTC/main/sources/sample-index.json`
   - Thử **Khám Phá → Đồng bộ ngay**, **Tìm kiếm**, mở **Chi Tiết Truyện** và **Trình Đọc** cho cả `TruyenFull (VN)` và `PiaoTia (CN · GB18030)`.
   - Vào **Cài Đặt → Thiết lập AI**, tự nhập tay **Gemini API Key** và thử dịch 1 chương CN để đo token thực tế cho TC-03 & TC-06.
