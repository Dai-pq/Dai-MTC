# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- `b6160dd`–`d9f2310`: GĐ 0 → GĐ 7 + UI Queue/Glossary + CI kiểm chứng xanh.
- `e58b6de`: Review toàn diện (`docs/REVIEW_AND_NEXT_PLAN.md`).
- `706f1df`–`79bd44b`: **GĐ 8 hoàn tất trọn bộ (P0-1…P0-5)**.
- `9428d8c`–`2db4509`: **GĐ 9 hoàn tất trọn bộ (P0-6, P1-1, P1-2, P1-8)**.
- `59cd1a3`–`aceea3a` (CI `52490057819`): **GĐ 10 hoàn tất trọn bộ (10.1–10.4) + Field Test đợt 3 PASS trên thiết bị Android thật (`com.opennovelai.open_novel_ai`)**:
  - Đã gỡ riêng bản test debug cũ của `com.opennovelai.open_novel_ai`, cài APK `52490057819` (đã vá P0 `singleInstance: false` cho WorkManager).
  - **PASS trên máy thật:** **TC-01** (Launch, PID `23850`, 0 lỗi logcat), **TC-02 + BUG-FT-1** (nhập trực tiếp URL `raw.githubusercontent.com` không lỗi Telex), **TC-04 + BUG-FT-2** (`Thần Đạo Đan Tôn` nạp 450 chương sau ~4s, đọc sạch `Chương 1: Sống lại`, ẩn nút dịch AI nguồn `vi`), **TC-05** (`PiaoTia` GB18030 → 2.022 chương → đọc sạch), **TC-07** (Novel Fever → ghép nguồn giữ nguyên Ch. 120), **TC-10** (FGS `dataSync` `isForeground=true` `foregroundId=1001` tải 10/20 chương rồi Tạm dừng giữ checkpoint), **TC-11** (bật chuông + kiểm tra chương mới thủ công, 0 lỗi `database_closed`).
  - **CI chuẩn mới nhất:** Run `52490057819` **XANH 100%** (Analyze & 72 Tests ✓, Android APK `compileSdk 37` + JDK 21 ✓, Windows EXE ✓).

## [Đang làm]
- Đã để sẵn màn hình **Cài Đặt & AI** trên điện thoại cho người dùng tự nhập tay Gemini API Key kiểm chứng **TC-03 & TC-06**.

## [Tiếp theo]
- **GĐ 11:** Viết `integration_test/` chạy tự động trên CI, kiểm chứng nốt TC-08/TC-09/TC-13/TC-14 + Windows EXE bản `52490057819`, chốt `docs/FIELD_TEST_REPORT.md`.
- Chỉ gắn tag & push `v0.1.0` sau khi GĐ 11 hoàn tất, CI xanh và người dùng xác nhận đã smoke test xong.

## Backlog (P1/P2)
- P1: Cấu hình 4 GitHub Secrets keystore (theo `docs/RELEASE_SIGNING.md`) để đóng TC-15.
- P1: Nâng `actions/checkout@v4` / `actions/setup-java@v4` / `actions/upload-artifact@v4` tránh cảnh báo Node20.
- P2: Sao lưu/khôi phục (không chứa key), FTS5, TTS, VietPhrase offline (v0.5), thống kê token theo ngày, cache ảnh bìa.
