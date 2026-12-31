# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 14 (`v0.2.0`):** Đã phát hành công khai `v0.1.0-beta` và `v0.2.0`.
- **GĐ 15 + Chặng A–C (`0.3.0+4`):** CI full build `52969512933` XANH 100% (`114/114` tests).
- **GĐ 16 + Novel Fever Parity + AI Auto-Parser (`0.4.0+5`, commit `2c99bdb`):**
  - **16.1 OSS & Phân phối (`8da040b`):** `CONTRIBUTING.md`, Issue/PR templates, `distribution/obtainium.json`, `fastlane/metadata/android/{en-US,vi}/`.
  - **16.2a VietPhrase Offline (`2ff6192`):** `VietPhraseEngine` (Trie Longest-Match-First, O(N), 0 API Key), `VietPhraseDictionaryStore`, `TranslationEngineFactory`, nạp `.txt` cục bộ.
  - **16.2b EPUB, Tìm toàn truyện, Auto-scroll & WAL Backup (`fad44af`):** `EpubExporter` thuần Dart (0 dep ngoài, non-destructive), `BookContentSearchScreen`, `Auto-scroll` trong `ReaderScreen`, `BackupService.checkpointWal` + test WAL on-disk.
  - **16.3 Song ngữ, Đổi nguồn, Bộ lọc nâng cao & Công cụ nhanh (`d20c771`):** Chế độ `Dịch → Song ngữ → Gốc` (Cuộn dọc & Lật trang), Thay chữ nhanh & Khóa Glossary nhanh, Đổi nguồn giữ tiến độ, `BookFilterSheet` trên Search/Explore, hướng dẫn tắt tối ưu pin Android.
  - **16.4 AI Auto-Parser & Audit UI Windows EXE (`ca29d70`):** `AiAutoParser` (SPA pre-check 0 token + Readability Heuristic 0 token + tối đa 2 vòng AI tự sửa), UI tạo nguồn tự động trên `SourceManagerScreen`, audit thực tế Windows EXE (`docs/WINDOWS_UI_AUDIT_0_3_0.md`).
  - **Audit & CI Verification (`e5c990b`, `2c99bdb`):**
    - CI full build **`52978959529`** XANH 100%: `flutter analyze` **0 issues**, **`127/127`** unit/widget tests PASS, Windows E2E (`integration_test/app_e2e_test.dart`) PASS, Android APK ký bằng **release keystore cố định** PASS, Windows EXE `0.4.0+5` khởi chạy thật OK (`110.7 MB` RAM).
    - Đã tải sẵn & khớp SHA256 3/3 tại `build_artifacts/v040_rc/`.

## [Đang làm]
- **CHỜ THỬ THỰC TẾ TRÊN ĐIỆN THOẠI:** Toàn bộ bản dựng `0.4.0+5` đã sẵn sàng trên đĩa (`build_artifacts/v040_rc/open-novel-ai-android-apk/OpenNovelAI-android-arm64-v8a.apk`); chưa gắn tag phát hành (`v0.4.0`) và chưa gọi ADB.

## [Tiếp theo]
- Khi người dùng kết nối điện thoại → chạy `adb install -r build_artifacts/v040_rc/open-novel-ai-android-apk/OpenNovelAI-android-arm64-v8a.apk` (giữ nguyên DB, nguồn & API Key) và hoàn tất checklist smoke test trước khi duyệt gắn tag phát hành.
