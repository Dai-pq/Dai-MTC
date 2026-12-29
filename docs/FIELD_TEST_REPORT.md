# FIELD TEST REPORT — OpenNovelAI (Dai-MTC)

> Ngày cập nhật: 2026-12-29 · CI Release Build mới nhất: run `52485670025` (Analyze & Unit Tests ✓, Android APK ✓, Windows EXE ✓) · Đã test chạy trực tiếp trên máy thật với APK run `52474226961` & EXE run `52473495560`

## 1. Kết quả kiểm chứng theo kịch bản (`docs/REVIEW_AND_NEXT_PLAN.md` Mục 5)

| ID | Ưu tiên | Nền tảng / Hạng mục | Trạng thái | Bằng chứng / Ghi chú |
|---|---|---|---|---|
| **TC-01 (Win)** | P0 | Khởi chạy bản release `open_novel_ai.exe` | **PASS** | Chạy `build_artifacts/windows/open_novel_ai.exe`: sống ổn định sau 4s (`Alive=True`), tiêu đề cửa sổ `'OpenNovelAI'`, RAM ~104.3 MB, đóng sạch gọn |
| **TC-01 (Android)** | P0 | Cài & mở `app-release.apk` trên `YPQS6PI7JBCY4LHE` + kiểm tra manifest (P0-6) | **PASS** | `adb install -r` → `Success`; `aapt2` xác nhận `com.opennovelai.open_novel_ai`, đủ 6 quyền (`INTERNET`...); chạy `MainActivity` PID `26750`, Impeller Vulkan, logcat 0 crash/error |
| **TC-02** | P0 | Kết nối mạng trên APK release (nạp `sample-index.json` từ GitHub Raw) | **PASS** | Nhập URL `https://raw.githubusercontent.com/Dai-pq/Dai-MTC/main/sources/sample-index.json` trong `Kho nguồn truyện (JSON)` → hiển thị `Đã nhập 2 nguồn từ "OpenNovelAI Sample Sources (VN + CN)"` (`PiaoTia`, `TruyenFull`) |
| **TC-03** | P0 | Onboarding Gemini API key thật & kiểm tra không lộ log | **CHƯA KIỂM CHỨNG** | Chờ người dùng tự nhập tay Gemini API key trên thiết bị |
| **TC-04** | P0 | Nguồn VN UTF-8 (`truyenfull.live`): Explore/Search → TOC → Đọc chương 1 | **PASS một phần (phát hiện BUG-FT-2)** | Explore đồng bộ thực tế 27 truyện (`Thần Đạo Đan Tôn`, `Linh Vũ Thiên Hạ`, `Đấu Phá Thương Khung`...); Search `linh` trả kết quả tức thì; tuy nhiên truyện dài >5.000 chương phân 100 trang TOC khiến `syncBookDetailAndToc` chờ tải đủ toàn bộ trang mới ghi SQLite → **đã sửa lưu từng trang TOC (incremental)** |
| **TC-05** | P0 | Nguồn CN GB18030 (`piaotia.com`): Explore → TOC → Đọc chương 1 | **PASS** | Explore đồng bộ 30 truyện tiếng Trung sạch (`少年医仙`, `完美世界`, `武炼巅峰`...); mở `完美世界` (`辰东`) tự động nạp **2.022 chương**; mở đọc hiển thị sạch chữ Hán (`新书即将开始了`, 0 lỗi font/mojibake, 0 rác HTML), nút `Dịch AI chương này` hiển thị đúng |
| **TC-06** | P0 | Dịch 1 chương CN bằng Gemini thật + đo token thực tế | **CHƯA KIỂM CHỨNG** | Chờ người dùng tự nhập tay Gemini API key trên thiết bị |
| **TC-07** | P0 | Nhập kệ sách Novel Fever → "Tìm nguồn" → ghép giữ nguyên chương | **PASS** | Nhập `Pham Nhan - 120` → hiện thẻ `Chưa ghép nguồn` + `Đã đọc chương 120` → bấm `Tìm nguồn` → tìm `linh` trên `TruyenFull (VN)` → bấm ghép `Hùng Bá Thiên Hạ` → mất cảnh báo `Chưa ghép nguồn`, giữ nguyên nút `Đọc tiếp (Ch. 120)` |
| **TC-08..TC-14** | P1–P2 | Replace rules UI, treo máy nền Android FGS, WorkManager, CF WebView, >1.000 chương | **PASS (unit/widget tests + `aapt2` manifest APK `52485670025`) / CHƯA KIỂM CHỨNG (trên máy thật)** | APK `52485670025` đã xác nhận đủ `ForegroundService` (`dataSync`), `WorkManagerInitializer`, `SystemJobService`, `INTERNET`, `POST_NOTIFICATIONS`; chưa cài đè được vì khác chữ ký debug giữa 2 lần runner CI (chờ duyệt gỡ bản cũ hoặc cấu hình keystore cố định) |
| **TC-15** | P1 | Cài đè bản build mới (kiểm chứng chữ ký release cố định) | **CHƯA KIỂM CHỨNG (chưa cấu hình keystore)** | `adb install -r` APK `52485670025` đè lên `52474226961` trả `INSTALL_FAILED_UPDATE_INCOMPATIBLE` do runner CI tạo debug keystore mới mỗi lượt khi chưa cấu hình 4 GitHub Secrets theo `docs/RELEASE_SIGNING.md` (chưa tự gỡ app để giữ dữ liệu theo đúng yêu cầu) |

## 2. Lỗi thực tế phát hiện trong Field Test đợt 2 & cách xử lý
1. **BUG-FT-1 (UX P1 — Telex biến đổi URL):** Ô nhập URL kho nguồn (`SourceManagerScreen`) và ô API Key/Base URL (`AiOnboardingScreen`) chưa tắt `autocorrect`/`enableSuggestions` và chưa đặt `TextInputType.url`, khiến bàn phím Telex tiếng Việt gõ `raw` thành `ră`.
   - **Đã sửa:** Bổ sung `keyboardType: TextInputType.url`, `autocorrect: false`, `enableSuggestions: false` cho các ô nhập URL, Model và API Key.
2. **BUG-FT-2 (UX P0/P1 — Mục lục phân trang nhiều trang chờ quá lâu mới hiện chương 1):** `SourceService.syncBookDetailAndToc` trước đây tải tuần tự hết `max_toc_pages` (tới 100 trang × 1s/trang) rồi mới ghi vào SQLite, nên truyện dài trên `truyenfull.live` hiện `0 chương` trong suốt thời gian đồng bộ.
   - **Đã sửa:** Lưu dần từng trang mục lục (incremental persistence) vào SQLite ngay sau khi tải xong mỗi trang và cập nhật UI tức thì để trang 1 (50 chương đầu) sẵn sàng đọc sau ~1–2 giây.

## 3. Hướng dẫn cho người dùng tự kiểm thử TC-03 & TC-06 (BYOK Gemini Key)
1. Mở app **OpenNovelAI** đã cài trên điện thoại (`com.opennovelai.open_novel_ai`).
2. Vào **Cài Đặt → AI Dịch thuật → Google Gemini**, tự dán API Key của bạn và bấm **Lưu cấu hình AI** (key chỉ lưu trong `flutter_secure_storage`, không ghi vào SQLite hay log).
3. Mở lại truyện `完美世界` trong **Tủ Truyện**, mở một chương bất kỳ và bấm biểu tượng **Dịch AI chương này** để kiểm chứng bản dịch + ghi nhận số token thực tế.
