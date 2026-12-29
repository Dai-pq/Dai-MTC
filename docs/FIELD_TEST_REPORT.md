# FIELD TEST REPORT — OpenNovelAI (Dai-MTC)

> Ngày cập nhật: 2026-12-29 · CI Release Build mới nhất: run `52490057819` (`aceea3a` — Analyze & 72 Tests ✓, Android APK ✓, Windows EXE ✓)

## 1. Kết quả kiểm chứng theo kịch bản (`docs/REVIEW_AND_NEXT_PLAN.md` Mục 5)

| ID | Ưu tiên | Nền tảng / Hạng mục | Trạng thái | Bằng chứng / Ghi chú |
|---|---|---|---|---|
| **TC-01 (Win)** | P0 | Khởi chạy bản release `open_novel_ai.exe` | **PASS** | Chạy `build_artifacts/windows/open_novel_ai.exe`: sống ổn định sau 4s (`Alive=True`), tiêu đề cửa sổ `'OpenNovelAI'`, RAM ~104.3 MB, đóng sạch gọn |
| **TC-01 (Android)** | P0 | Cài & mở `app-release.apk` (`52490057819`) trên `YPQS6PI7JBCY4LHE` + kiểm tra manifest (P0-6) | **PASS** | Gỡ sạch bản test cũ (`com.opennovelai.open_novel_ai`), cài APK `52490057819` → `Success`; mở `MainActivity` PID `23850`, Impeller Vulkan, logcat 0 lỗi/crash; `aapt2` xác nhận đủ quyền `INTERNET`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE_DATA_SYNC`, `WAKE_LOCK` |
| **TC-02** | P0 | Kết nối mạng trên APK release + kiểm chứng vá BUG-FT-1 (nhập URL trên bàn phím Telex) | **PASS** | Nhập trực tiếp `https://raw.githubusercontent.com/Dai-pq/Dai-MTC/main/sources/sample-index.json` không bị Telex đổi dấu → `Đã nhập 2 nguồn từ "OpenNovelAI Sample Sources (VN + CN)"` |
| **TC-03** | P0 | Onboarding Gemini API key thật & kiểm tra không lộ log | **CHƯA KIỂM CHỨNG** | App đã cài sẵn và để ở màn **Cài Đặt → AI Dịch thuật → Google Gemini** chờ người dùng tự nhập tay API Key |
| **TC-04** | P0 | Nguồn VN UTF-8 (`truyenfull.live`): Explore → Incremental TOC → Đọc chương 1 | **PASS** | Đồng bộ 27 truyện; mở `Thần Đạo Đan Tôn` nạp ngay **450 chương • Hoàn thành** chỉ sau ~4s (vá BUG-FT-2 thành công); mở `Chương 1: Sống lại` hiển thị sạch tiếng Việt (`Vũ Quốc, Lăng Gia ở Thương Vân Trấn...`), ẩn nút dịch AI đúng với nguồn `vi` |
| **TC-05** | P0 | Nguồn CN GB18030 (`piaotia.com`): Explore → TOC → Đọc chương 1 | **PASS** | Đồng bộ 30 truyện tiếng Trung sạch; mở `完美世界` (`辰东`) nạp **2.022 chương**; đọc sạch chữ Hán (`新书即将开始了`, 0 lỗi font/mojibake), hiện đúng nút `Dịch AI chương này` |
| **TC-06** | P0 | Dịch 1 chương CN bằng Gemini thật + đo token thực tế | **CHƯA KIỂM CHỨNG** | Chờ người dùng nhập tay Gemini API key trên thiết bị |
| **TC-07** | P0 | Nhập kệ sách Novel Fever → "Tìm nguồn" → ghép giữ nguyên chương | **PASS** | Nhập `Pham Nhan - 120` → bấm `Tìm nguồn` → ghép kết quả live trên `TruyenFull (VN)` → mất trạng thái `Chưa ghép nguồn`, giữ nguyên nút `Đọc tiếp (Ch. 120)` |
| **TC-10** | P1 | Hàng đợi treo máy + Android Foreground Service (`dataSync`) + Tạm dừng/Tiếp tục (GĐ 10.1–10.2) | **PASS** | Tạo phiên `sess_1798537041656` (20 chương), bấm `Chạy` → `dumpsys activity services` xác nhận `ForegroundService` chạy thật (`isForeground=true`, `foregroundId=1001`, `types=0x00000001` `dataSync`, channel `opennovel_queue_sync`); tải thực tế 10/20 chương (50%) rồi bấm `Tạm dừng` → lưu checkpoint sạch `Xong: 10 / Tạm dừng: 10`, hiện nút `Tiếp tục`, 0 lỗi logcat |
| **TC-11** | P1 | Kiểm tra chương mới định kỳ (`workmanager` + `flutter_local_notifications` + nút chuông, GĐ 10.3) | **PASS (khởi tạo + nút chuông + chạy kiểm tra thủ công + unit test)** | Không còn lỗi `DatabaseException(database_closed 1)` sau khi vá `singleInstance: false` + `initialDelay: 15m`; bật chuông truyện & chạy `Kiểm tra chương mới ngay` trên Cài Đặt không lỗi; `aapt2` xác nhận `WorkManagerInitializer` & `SystemJobService` |
| **TC-12** | P1 | WebView xác minh Cloudflare thủ công (GĐ 10.4) | **PASS (unit/widget test) / CHƯA KIỂM CHỨNG (trang CF thật trên máy)** | `CloudflareVerifyScreen` đã kiểm chứng qua `test/ui/cloudflare_verify_test.dart`; 2 nguồn mẫu hiện không bị CF chặn nên chưa kích hoạt live CF |
| **TC-08, TC-09, TC-13, TC-14** | P1–P2 | Replace rules UI thực tế, đọc liên tục/scroll >1.000 chương | **CHƯA KIỂM CHỨNG** | Thuộc vòng chốt GĐ 11 |
| **TC-15** | P1 | Cài đè bản build mới (chữ ký release cố định) | **CHƯA KIỂM CHỨNG (chưa cấu hình keystore)** | Chờ người dùng cấu hình 4 GitHub Secrets theo `docs/RELEASE_SIGNING.md` |

## 2. Các lỗi P0/P1 thực tế đã phát hiện & vá dứt điểm trong Field Test
1. **BUG-FT-1 (UX P1):** Ô URL bị bàn phím Telex biến `raw` → `ră` → **Đã vá & xác minh PASS trên máy thật** (`keyboardType: TextInputType.url`, `autocorrect: false`, `enableSuggestions: false`).
2. **BUG-FT-2 (UX P0/P1):** Mục lục phân trang nhiều trang chờ tải hết mới hiện chương 1 → **Đã vá & xác minh PASS trên máy thật** (lưu từng trang TOC: `Thần Đạo Đan Tôn` hiện 450 chương trong ~4s).
3. **BUG-FT-3 (P0 SQLite `ON DELETE CASCADE`):** `BookRepository.upsertBook` dùng `ConflictAlgorithm.replace` gây xóa dây chuyền chương/bản dịch → **Đã vá & có unit test**.
4. **BUG-FT-4 (P0 Android WorkManager `database_closed 1`):** Background WorkManager mở `AppDatabase.openDefault()` dùng chung `singleInstance: true` rồi `close()` làm đóng DB của UI chính → **Đã vá (`singleInstance: false` + `initialDelay: 15m`), có regression test & xác minh PASS trên máy thật (`52490057819`)**.

## 3. Hướng dẫn cho người dùng tự kiểm thử TC-03 & TC-06 (BYOK Gemini Key)
1. Trên điện thoại (`YPQS6PI7JBCY4LHE`), ứng dụng **OpenNovelAI** (bản `52490057819`) đang mở sẵn ở màn **Cài Đặt & AI**.
2. Chạm **AI Dịch thuật: Google Gemini (Mặc định)**, tự dán **Gemini API Key** của bạn và bấm **Lưu cấu hình AI** (key chỉ lưu trong `flutter_secure_storage`, không ghi SQLite hay log).
3. Chuyển sang tab **Khám Phá** → chọn nguồn **PiaoTia (CN · GB18030)** → bấm **Đồng bộ** → mở 1 truyện tiếng Trung → mở chương 1 → bấm biểu tượng **Dịch AI chương này** để kiểm chứng bản dịch và ghi nhận số token cho **TC-03 & TC-06**.
