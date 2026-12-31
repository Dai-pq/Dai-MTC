# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 14 (`v0.2.0`):** Đã phát hành công khai `v0.1.0-beta` và `v0.2.0`.
- **GĐ 15 + Chặng A–C (`0.3.0+4`):** CI full build `52969512933` XANH 100% (`114/114` tests, Android APK + Windows EXE + E2E).
- **GĐ 16 + Novel Fever Parity + AI Auto-Parser (`0.4.0+5`):**
  - **16.1 OSS & Phân phối (`8da040b`):** `CONTRIBUTING.md`, Issue/PR templates, `distribution/obtainium.json`, `fastlane/metadata/android/{en-US,vi}/`.
  - **16.2a VietPhrase Offline (`2ff6192`):** `VietPhraseEngine` (Trie Longest-Match-First, 0 API Key), `VietPhraseDictionaryStore`, `TranslationEngineFactory`, nạp `.txt` cục bộ, tối ưu O(N) `_polishConvertedText`.
  - **16.2b EPUB, Tìm toàn truyện, Auto-scroll & WAL Backup (`fad44af`):** `EpubExporter` thuần Dart (0 dep ngoài, non-destructive), `BookContentSearchScreen`, `Auto-scroll` trong `ReaderScreen`, `BackupService.checkpointWal` + test WAL on-disk.
  - **16.3 Song ngữ, Đổi nguồn, Bộ lọc nâng cao & Công cụ nhanh (`d20c771`):** Chế độ `Dịch → Song ngữ → Gốc` (Cuộn dọc & Lật trang), Thay chữ nhanh & Khóa Glossary nhanh, Đổi nguồn giữ tiến độ, `BookFilterSheet` trên Search/Explore, hướng dẫn tắt tối ưu pin Android.
  - **16.4 AI Auto-Parser & Audit UI Windows EXE (`ca29d70`):** `AiAutoParser` (SPA pre-check 0 token + Readability Heuristic 0 token + tối đa 2 vòng AI tự sửa), UI tạo nguồn tự động trên `SourceManagerScreen`, audit thực tế Windows EXE `0.3.0` (`docs/WINDOWS_UI_AUDIT_0_3_0.md`) + vá bố cục desktop.
  - **Audit & Hardening trước CI (`0.4.0+5`):** Sửa `prefer_final_locals` (`book_filter_sheet.dart`), sửa lỗi kéo thanh tốc độ Auto-scroll bị giật về giá trị cũ (`reader_screen.dart`), xóa tham số thừa `detailHtml` & hỗ trợ custom port trong `AiAutoParser`/`SourceManagerScreen`, tối ưu hiệu năng O(N) trong `VietPhraseEngine`, sửa thông báo rỗng khi bật bộ lọc trên `ExploreScreen`, tô xanh trạng thái sẵn sàng VietPhrase trên `AiOnboardingScreen`, nâng phiên bản lên `0.4.0+5`.

## [Đang làm]
- Merge vào `main`, đẩy lên GitHub Actions CI để chạy `Analyze & Unit Tests`, `Build Android APK` (keystore cố định) và `Build Windows EXE` (`workflow_dispatch`) rồi tải sẵn APK/EXE về máy chờ điện thoại test thật.

## [Tiếp theo]
- Chạy smoke test APK `0.4.0+5` trên điện thoại Android thật (`adb install -r`) ngay khi người dùng có thiết bị; chỉ gắn tag phát hành sau khi người dùng xác nhận đạt.
