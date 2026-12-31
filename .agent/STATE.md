# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 14 (`v0.2.0`):** Đã phát hành công khai `v0.1.0-beta` và `v0.2.0`.
- **GĐ 15 + Chặng A–C (`0.3.0+4` trên `main` `c7b22bf`):** CI full build `52969512933` XANH 100% (`114/114` tests, Android APK ký release + Windows EXE + E2E, SHA256 khớp tại `build_artifacts/v030_final/`).
- **GĐ 16 + Novel Fever Parity (trên nhánh cục bộ `feat/phase-16-offline-epub-search`, CHƯA push CI theo yêu cầu người dùng):**
  - **16.1 OSS & Phân phối (`8da040b`):** `CONTRIBUTING.md`, GitHub Issue/PR templates, `distribution/obtainium.json`, `fastlane/metadata/android/{en-US,vi}/`.
  - **16.2a VietPhrase Offline (`2ff6192`):** `VietPhraseEngine` (Trie Longest-Match-First, 0 API Key), `VietPhraseDictionaryStore`, `TranslationEngineFactory`, nạp file `.txt` từ điển lớn từ đường dẫn cục bộ trên `AiOnboardingScreen`, unit tests.
  - **16.2b EPUB, Tìm toàn truyện, Auto-scroll & WAL Backup (`fad44af`):** `EpubExporter` thuần Dart (0 dependency ngoài, non-destructive), `BookContentSearchScreen`, `Auto-scroll` trong `ReaderScreen`, `BackupService.checkpointWal` + test WAL on-disk.
  - **16.3 Song ngữ, Đổi nguồn, Bộ lọc nâng cao & Công cụ nhanh trong Reader:**
    - Chế độ đọc 3 trạng thái **`Dịch` → `Song ngữ` (gốc/dịch từng đoạn) → `Gốc`** trong `ReaderScreen` (cả Cuộn dọc & Lật trang).
    - **Thay chữ nhanh** & **Khóa Glossary / giới tính nhanh** ngay trong Bottom Sheet Trình Đọc mà không rời chương.
    - **Đổi nguồn truyện (giữ nguyên tiến độ đọc, bookmark, chuông, Glossary & Replace Rules)** trong `BookRepository.bindPendingBook` + `BookDetailScreen`.
    - **Bộ lọc nâng cao dạng Bottom Sheet** (`BookFilterSheet`: Trạng thái, Thể loại, Ngôn ngữ nguồn, Sắp xếp) trên cả `SearchScreen` & `ExploreScreen`.
    - **Hướng dẫn tắt tối ưu pin Android (MIUI / HyperOS / ColorOS / FuntouchOS / One UI)** trên `DownloadQueueScreen`.

## [Đang làm]
- Giữ toàn bộ code mới gọn sạch trên nhánh cục bộ `feat/phase-16-offline-epub-search` (chưa merge `main`, chưa push CI, chưa gọi ADB) chờ người dùng báo khi sẵn sàng test trên điện thoại.

## [Tiếp theo]
- Khi người dùng có điện thoại và báo test: merge `feat/phase-16-offline-epub-search` vào `main`, bump version (vd `0.4.0+5`), chạy CI 1 lần duy nhất xác minh toàn bộ tests + build APK/EXE mới rồi cài test thật.
