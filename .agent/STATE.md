# STATE — Trạng thái dự án Dai-MTC

> Cập nhật: `2027-01-02` · Single source of truth ngắn gọn cho mọi phiên mới.

## [Đã xong]
- **GĐ 0 → GĐ 16 + QA Hardening + PERF Đợt 1 & 2 + CI Tối ưu + Bộ lọc Offline QuickTranslator & Tự lấy nguồn 3 chương (`18589bb`):** Toàn bộ đã ở trên `main` (CI [`53294680047`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53294680047) 100% XANH).
- **Chặng 1 — Thực chiến & Tinh gọn UX 0-API (`feat/stage-1-zero-api-ux`, 4 atomic commits):**
  - Lưu bền vững công tắc `autoConvertMetadataProvider` vào `app_settings` (`reader.auto_convert_metadata`, nạp sẵn tại `main.dart` trước `runApp`, 0 tranh chấp lock SQLite, giữ nguyên `schemaVersion = 3`).
  - Chuẩn hóa `DownloadQueueWorker`: `maxTokens <= 0` là không giới hạn cho chế độ Offline 0 token; cập nhật hiển thị `DownloadQueueScreen`.
  - Xử lý dứt điểm deadlock `sqflite_common_ffi` trong `test/ui/queue_and_glossary_screen_test.dart` trên Windows song song.
  - `AiAutoParser`: tự dò `toc.next_page_selector` & `chapter.next_page_selector` (phân biệt rõ phân trang con `下一页` / `_2.html` với nút sang chương `下一章` / `Chương sau`), đồng bộ trình chỉnh sửa selector.
  - `VietPhraseEngine`: bổ sung 6 mẫu `LuatNhan` câu phức khởi đầu (`虽然{0}但是`, `不仅{0}而且`, `连{0}也`, `一边{0}一边`, `把{0}丢进`, `被{0}打飞`, `maxSlotChars = 12`).
  - `SourceManagerScreen`: thêm nút **Sửa nguồn** (`_EditSourceDialog`, giữ nguyên khối `explore`/`ranking`) + **"Thử tìm kiếm ngay"** kiểm chứng trực tiếp trước khi lưu.
  - `AiOnboardingScreen`: thêm trình chọn tệp cục bộ thuần Dart `LocalDictFilePickerDialog` (0 thư viện mới, hỗ trợ duyệt thư mục `Download`/`Documents`/thư mục từ điển app).
  - **Benchmark 100.000 mục từ điển VietPhrase:** nạp lạnh + `Isolate.run` + dựng Trie **`582 ms`**, cache RAM hit **`1 ms`**, dịch 50 chương (~1.400 chữ Hán/chương) **`232 ms` (`4.64 ms/chương`)**.
  - **Kiểm chứng cục bộ:** `flutter analyze` 0 lỗi; **579/579** unit & widget tests PASS trong `46s` (`--concurrency=4`).

## [Đang làm]
- Chờ CI nhanh nhánh `feat/stage-1-zero-api-ux` xác nhận xanh, sau đó chờ người dùng duyệt merge vào `main` và kiểm thử trên điện thoại Android (lúc kiểm tra `adb devices` chưa có máy kết nối).

## [Tiếp theo]
1. Cắm điện thoại Android chạy smoke test cài đè (`adb install -r`, chỉ chạm `com.opennovelai.open_novel_ai`) để đo thực tế trên máy thật.
2. Triển khai **Chặng 2** (tối ưu hiệu năng/dung lượng: `EpubExporter` bulk `LEFT JOIN`, disk cache bìa offline `PERF-07`, rà `PERF-17`, và cải thiện UX trình đọc/thống kê).
