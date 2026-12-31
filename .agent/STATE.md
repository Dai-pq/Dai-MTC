# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 14 (`v0.2.0`):** Đã phát hành công khai `v0.1.0-beta` và `v0.2.0`.
- **GĐ 15 + Chặng A–C (`0.3.0+4` trên `main` `c7b22bf`):** CI full build `52969512933` XANH 100% (`114/114` tests, Android APK ký release + Windows EXE + E2E, SHA256 khớp tại `build_artifacts/v030_final/`).
- **GĐ 16 (trên nhánh cục bộ `feat/phase-16-offline-epub-search`, CHƯA push CI theo yêu cầu người dùng):**
  - **16.1 OSS & Phân phối:** `CONTRIBUTING.md`, `.github/ISSUE_TEMPLATE/{bug_report,feature_request}.md`, `.github/PULL_REQUEST_TEMPLATE.md`, `distribution/obtainium.json`, `fastlane/metadata/android/{en-US,vi}/`.
  - **16.2a VietPhrase Offline (`v0.5`):** `VietPhraseEngine` (Trie Longest-Match-First, Glossary > Names > VietPhrase > Hán-Việt, 0 API Key, 0 token), `VietPhraseDictionaryStore`, `TranslationEngineFactory`, UI nạp 3 file từ điển trên `AiOnboardingScreen`, nối vào `ReaderScreen`, `BookDetailScreen`, `RealQueueExecutor` + unit tests (`vietphrase_engine_test.dart`).
  - **16.2b Xuất EPUB 3.0, Tìm toàn truyện, Auto-scroll & WAL Backup:** `EpubExporter` thuần Dart (0 dependency ngoài, áp `replace_rules` non-destructive), `BookRepository.searchChaptersInBook` + `BookContentSearchScreen` (`/book/:id/search`), `Auto-scroll` trong `ReaderScreen` (tốc độ `0.5x–2.5x`, dừng 1 chạm), `BackupService.checkpointWal` + test WAL on-disk (`epub_exporter_test.dart`, `backup_service_test.dart`).

## [Đang làm]
- Giữ toàn bộ code GĐ 16 gọn sạch trên nhánh cục bộ `feat/phase-16-offline-epub-search` (chưa merge `main`, chưa push CI, chưa build APK mới) chờ đến khi người dùng có điện thoại và yêu cầu chạy CI + cài test thật.

## [Tiếp theo]
- Khi người dùng báo sẵn sàng test trên điện thoại: merge `feat/phase-16-offline-epub-search` vào `main`, bump version (vd `0.4.0+5` hoặc gộp vào `0.3.0`), push & chạy CI 1 lần duy nhất để xác minh toàn bộ tests + xuất APK/EXE mới rồi cài test thật.
