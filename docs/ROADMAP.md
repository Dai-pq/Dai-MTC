# Lộ Trình Phát Triển Theo Giai Đoạn — OpenNovelAI (`Dai-MTC`)

> **Tài liệu theo dõi tổng thể (Single Source of Truth)** cho toàn bộ vòng đời dự án OpenNovelAI (GPL-3.0, Local-First, BYOK, Android & Windows).
> Cập nhật lần cuối: `2027-01-02`

---

## 1. Bảng tổng quan tất cả giai đoạn (GĐ 0 → GĐ 16)

| GĐ | Tên giai đoạn | Phiên bản / Mốc | Trạng thái | Tóm tắt đầu ra chính |
|---|---|---|---|---|
| **GĐ 0** | Khung dự án, CI/CD & Giấy phép GPL-3.0 | Nền tảng | **ĐÃ XONG** | Flutter scaffold, `LICENSE` (GPL-3.0), `DISCLAIMER.md`, GitHub Actions CI, hạ tầng `.agent/`. |
| **GĐ 1** | Core Storage, Parser & Fixtures | Nền tảng | **ĐÃ XONG** | SQLite `sqflite`/`sqflite_common_ffi`, `HTML/CSS` parser, giải mã `GB18030`, phát hiện Cloudflare, fixtures VN/CN giả lập. |
| **GĐ 2** | MVP-1 Tủ Truyện, Trình Đọc & Nhập Novel Fever | MVP-1 | **ĐÃ XONG** | `LibraryScreen`, `BookDetailScreen`, `ReaderScreen`, `NovelFeverShelfImporter` (`pending_match`), `TextReplacer` non-destructive. |
| **GĐ 3** | AI Engine & Pipeline Dịch 3 Tầng | Core AI | **ĐÃ XONG** | `TranslationEngine` interface, `OpenAiCompatibleEngine` (Gemini mặc định, DeepSeek #2, Ollama), chunking `[1]..[n]` + `<<<META` + Glossary + Regex hậu xử lý. |
| **GĐ 4** | Thay thế chữ lỗi (`replace_rules`) & `render_cache` | Core Reader | **ĐÃ XONG** | `whole_word` Unicode tiếng Việt, chạy trên `Isolate`, `render_cache` không sửa bản gốc `chapter_raw`. |
| **GĐ 5** | Hàng đợi tải/dịch & Kiểm tra chương mới | Core Worker | **ĐÃ XONG** | `DownloadQueueWorker`, `NewChapterChecker`, `DownloadQueueScreen`, `GlossaryScreen`. |
| **GĐ 6** | Kho nguồn từ xa, Khám Phá & Xếp Hạng | Core Discovery | **ĐÃ XONG** | `SourceRepoManager`, `ExploreScreen` (chỉ tải metadata, 0 token AI), `RankingScreen`. |
| **GĐ 7** | Rà soát kiến trúc & Lập kế hoạch kiểm thử thật | QA Prep | **ĐÃ XONG** | Báo cáo rà soát, bộ test case hiện trường TC-01 → TC-15. |
| **GĐ 8** | Nguồn End-to-End, Tìm kiếm đa nguồn & Ghép nguồn | Core Flow | **ĐÃ XONG** | Tìm kiếm đa nguồn, ghép `pending_match`, làm mới Khám Phá / Xếp Hạng end-to-end. |
| **GĐ 9** | Đóng gói Android/Windows & SQLite v2 | Release Prep | **ĐÃ XONG** | Commit `android/` & `windows/`, quyền `INTERNET`, migration SQLite v2, lưu bền vững `ReaderSettings` & `scroll_offset`, `RELEASE_SIGNING.md`. |
| **GĐ 10** | Hàng đợi thật, FGS/Wakelock, WorkManager & CF WebView | Runtime | **ĐÃ XONG** | `RealQueueExecutor`, Android FGS `dataSync` + Windows `wakelock_plus`, WorkManager + Local Notifications, `CloudflareVerifyScreen` (Android). |
| **GĐ 11** | Pháp lý, Bảo mật, Keystore cố định & Field Test thật | Hardening | **ĐÃ XONG** | Xóa tên miền thật khỏi repo (`sources/example-index.json`), khóa HTTP cleartext ngoài loopback (`network_security_config.xml`), 4 Secrets keystore, PASS thật TC-06 (`gemini-3.5-flash`), TC-08b/09/10/11/15 trên Android thật. |
| **GĐ 12** | Dọn "Vỏ rỗng", Font/Bìa thật & E2E Windows | **`v0.1.0-beta`** | **ĐÃ XONG** | 3 bộ font SIL OFL 1.1 nhúng thật (`Noto Serif`, `Literata`, `Noto Sans`), `BookCoverImage` có `Referer`, vá `BUG-FT-9`, nối `previousSummary` & `genreHint`, `integration_test/app_e2e_test.dart`, phát hành `v0.1.0-beta`. |
| **GĐ 13** | Kiểm chứng trải nghiệm người dùng mới (Synthetic QA) | QA Gate | **ĐÃ XONG** | Kiểm thử mô phỏng luồng fresh-user & lỗi biên trên APK `v0.1.0-beta` thật, ghi nhận trung thực trong `docs/BETA_FEEDBACK.md` → Go sang GĐ 14. |
| **GĐ 14** | Giảm Ma sát, Legado Import, SSE Streaming, Backup & Lật trang | **`v0.2.0`** | **ĐÃ XONG** | Onboarding 2 bước & lỗi thân thiện (`14.1`), `LegadoSourceImporter` (`14.2`), HTTP SSE streaming thật (`14.3`), Backup/Restore lọc key/cookie + mã hóa Cookie CF (`14.4`), Lật trang `TextPainter` + phím tắt Windows (`14.5`). CI `52935281291` PASS (`89/89` tests), smoke test cài đè Android thật OK → gắn tag **`v0.2.0`**. |
| **GĐ 15** | Chạy nền Chuẩn, Batch API (-50%), WebView2 & Model Catalog | **Gộp vào Chặng A (`0.2.1`)** | **CI XANH — GỘP CHẶNG A** | Remote Model Catalog + kiểm tra bản mới (`15.1`), Batch API -50% + Aho-Corasick Glossary + thống kê token/chi phí (`15.2`), chạy nền WorkManager độc lập UI + Android 15 `onTimeout` + `wifi_only`/`charging_only` thật (`15.3`), Windows WebView2 (`15.4`). CI `52941235435` PASS (`99/99` tests); **không gắn tag `v0.3.0` riêng**, gộp vào APK `0.2.1` cùng Chặng A. |
| **Chặng A** | **Chất lượng dịch (Hán-Việt/Hàn), Sửa giá Catalog & Kiểm tra `finish_reason`** | **`0.2.1 → 0.3.0`** | **ĐÃ XONG CODE** | Chấm mù Bước 1.0 (Mức 2 thắng 2/2, `temp = 0.3` thắng 3/3), A3 kiểm tra thiếu đoạn/`finish_reason`/chữ sót/âm tiết hỏng + dịch lại 1 lần + banner cảnh báo, A2 System Prompt mới tách Trung/Hàn + 3 mức Hán-Việt (mặc định Mức 2), sửa bảng giá chính thức `2026-12-31` trong `assets/model-catalog.json`. |
| **Chặng B** | **Khám phá, Văn án (PiaoTia + Dịch nhanh) & Giãn dòng Reader** | **`0.3.0`** | **ĐÃ XONG CODE** | B1 vá `_queryText` (`@index` + `<br>`) + tự dò văn án khi selector trúng thẻ rỗng; B2 nút **"Dịch giới thiệu"** theo yêu cầu (cache RAM) + hiện tiêu đề chương đã dịch trên TOC; B3 Khám phá tự tải metadata + lưới bìa 3 cột; B4 thanh kéo `Giãn dòng` trong `ReaderScreen`. |
| **Chặng C** | **Khóa đại từ nhẹ (0 đổi DB) & Dịch lại 1 đoạn ngay trong Reader** | **`0.3.0`** | **ĐÃ XONG CODE** | C1 truyền 2 đoạn dịch cuối + giữ nhân vật qua ranh giới chunk; C2 mã hóa giới tính trong cột `type` Glossary (`char_m`/`char_f`/`char_n`) + UI thêm/sửa giới tính trên `GlossaryScreen`; C3 **"Dịch lại đoạn này"** (±1 đoạn ngữ cảnh + ghi chú tùy chọn) ngay trong `ReaderScreen`. |
| **GĐ 16** | Hệ sinh thái OSS, VietPhrase Offline, EPUB, AI Auto-Parser & UX Parity | **`0.4.0+5`** | **ĐÃ XONG CODE** | `CONTRIBUTING.md`, Issue/PR templates, `distribution/obtainium.json`, `fastlane/metadata/` (EN/VI); `VietPhraseEngine` offline 0 API Key + `VietPhraseDictionaryStore`; `EpubExporter` thuần Dart (0 dep ngoài, non-destructive); `BookContentSearchScreen`; `Auto-scroll` + **Song ngữ** + Thay chữ/Glossary nhanh trong Reader; Đổi nguồn giữ tiến độ; `BookFilterSheet`; `AiAutoParser` (SPA pre-check + heuristic 0 token + 2 vòng AI tự sửa); WAL checkpoint; Audit UI thực tế Windows EXE (`docs/WINDOWS_UI_AUDIT_0_3_0.md`). |
| **QA Hardening** | Kiểm thử phá vỡ & vá 32/32 mã P0–P3 (`fix/qa-hardening`, PR #1) | **`main` (`10ead16`)** | **ĐÃ MERGE `main`** | Vá toàn bộ 16 P0 + 11 P1 + 5 P2/P3 (`docs/TEST_PLAN.md`): khóa dịch trùng chương, WAL + `busy_timeout`, chống ReDoS, redaction secret, merge backup an toàn, chặn scheme độc hại. |
| **PERF Đợt 1** | Tối ưu hiệu năng ưu tiên cao (`perf/batch-1`, 6 mục, SQLite `v3`) | **`main` (`a5a66c3`)** | **ĐÃ MERGE `main`** | `PERF-12` (tắt `WakelockPlus` trên Android), `PERF-08` (2 index `download_queue` + bỏ N+1, `schemaVersion = 3`), `PERF-02` (`ValueNotifier` + SSE throttle), `PERF-14` (EPUB Isolate), `PERF-06` (14 dialog controllers + shared `Dio`), `PERF-04`/`05` (`SliverGrid` Khám Phá + cache `_chapters`). CI `53019330721` (`413/413` PASS). |
| **PERF Đợt 2** | Tối ưu DB/Cache, Mạng, Pagination, Isolate & Tách luồng CI (`perf/batch-2`, 9 mục) | **`main` (`9b6f1b4`)** | **ĐÃ MERGE `main`** | `PERF-09`, `PERF-16`, `PERF-10`, `PERF-03`, `PERF-01`, `PERF-08` (keyset search `27–43 ms`/5k chương), `PERF-15`, `PERF-13`, `PERF-07` nhẹ + `dart_test.yaml` 60s + Gradle cache + tách artifact `arm64` (`7abbf49`). CI `53279584468` XANH 100%. |
| **Offline Filter & Auto-Source 0-API** | Chuyển mặc định sang Bộ lọc dịch Offline chuẩn QuickTranslator + Tự lấy nguồn 3 chương mẫu (`feat/offline-filter-and-auto-source`) | **`main` (`18589bb`)** | **ĐÃ MERGE `main`** | `VietPhraseEngine` nâng cấp (`LuatNhan.txt` `{0}/{1}/{2}`, Phồn→Giản, xóa 5 ký tự ẩn, lọc rác web, bẫy `把`, token Hệ thống, Hangul, `styleLevel 1/2/3`), `SimpleZipReader` + cache RAM `(mtime, size)`, mặc định 0 API Key + tự lọc metadata 0đ, `AiAutoParser` 3 chương mẫu + lọc rác lặp + `WebViewCaptureScreen` + màn chỉnh selector live, Windows E2E thật + Stress Test 30 nguồn / 5.000 chương. CI `53294680047` (`572/572` PASS). |
| **Chặng 1 & Chặng 2** | Tinh gọn UX 0-API, Disk Cache Bìa 50MB LRU, SQL `GROUP BY`, VSync Auto-Scroll & `--split-debug-info` | **`main` (`3dfac68`)** | **ĐÃ MERGE `main`** | Lưu bền vững `autoConvertMetadata`, `maxTokens <= 0` offline, tự dò `next_page_selector`, Sửa nguồn + Thử tìm kiếm ngay, `LocalDictFilePickerDialog` thuần Dart, benchmark từ điển 100k mục (`582ms` cold / `1ms` RAM / `4.64ms/ch`), `CoverDiskCache` offline (`PERF-07`), SQL `GROUP BY` `getTokenUsageSummary` (`5ms`/2k dòng), cache Trie `PERF-11`, VSync `Ticker` auto-scroll, quick-add từ điển offline, `--split-debug-info`. Full CI `53303994709` XANH 100% (`585/585` PASS). |
| **Chặng 3 (`#1 → #9`)** | Quản lý từ điển Offline Pro, Tự dò Khám Phá 0-API, Xuất `.zip`, Nhật ký lỗi, `SliverList` Reader & Script ADB 1 lệnh (`feat/stage-3-offline-pro-and-prep`) | **Chuẩn bị `v0.5.0`** | **XONG CODE & WINDOWS E2E** | `OfflineDictManagerScreen` (tìm/sửa/xóa + thử dịch live), `detectExploreSectionFromHtml` 0-API, xuất/nhập gói `.zip` từ điển cá nhân, `DiagnosticsLogScreen`, vá `PERF-09` CAS race + `PERF-10` cancel cleanup, ảo hóa `ReaderScreen` bằng `CustomScrollView + SliverList.builder`, mở rộng Windows E2E thật (`-d windows` PASS), `tools/adb_smoke.ps1` + `profile` suffix. Chờ smoke test điện thoại Android trước khi gắn tag `v0.5.0`. |

---

## 2. Chi tiết 2 giai đoạn hiện tại & kế tiếp

### GĐ 14 (`v0.2.0`) — Đã hoàn tất & Gắn tag phát hành
- **14.1 (`95f35fd`, `c29aa9a`):** Onboarding 2 bước trên `LibraryScreen`, chuẩn hóa lỗi nguồn/JSON/AI bằng tiếng Việt (`AiErrorFormatter`), template Release Notes tự động trong `.github/workflows/ci.yml`.
- **14.2 (`d1fd442`):** `LegadoSourceImporter` chuyển đổi nguồn Legado 3.0 HTML/CSS tĩnh sang `SourceRule v1`, tự lọc & báo cáo nguồn chứa JS/XPath động.
- **14.3 (`da721e6`):** Streaming dịch AI thật qua HTTP SSE (`OpenAiCompatibleEngine.translateWithStream`), ẩn khối `<<<META` khi hiển thị trực tiếp trên `ReaderScreen`.
- **14.4 (`ed9b665`):** `BackupService` + `BackupRestoreScreen` (`/settings/backup`) xuất/nhập JSON an toàn (lọc tuyệt đối API Key & `Cookie`/`Authorization`) + `SecureSourceCookieStore` chuyển Cookie Cloudflare từ SQLite sang `flutter_secure_storage`.
- **14.5 (`9b1b2e5`):** `ReaderPaginator` chia trang chuẩn `TextPainter` (khớp cỡ chữ, `textScaler`, chạm 3 vùng trái/giữa/phải, lưu tiến độ trang) + phím tắt đọc Windows (`←`/`→`, `Space`, `PageUp`/`PageDown`, `Esc`).
- **Xác minh:** CI run `52935281291` xanh 100% (`No issues found`, `89/89` unit/widget tests, Windows EXE + E2E PASS, Android APK ký release PASS) + cài đè smoke test thật trên `YPQS6PI7JBCY4LHE`.

---

### GĐ 15 — Đã xong code (`15.1 → 15.4`, gộp vào `APK 0.2.1` của Chặng A)

| Task | Trọng tâm | Tiêu chí xong (Exit Criteria) |
|---|---|---|
| **15.1 — Remote Model Catalog & Kiểm tra cập nhật** | Nạp danh mục preset model AI từ JSON công khai có cache cục bộ + fallback preset mặc định (`gemini-3.5-flash-lite`, `gemini-3.8-flash`, `deepseek-flash`...); thêm nút kiểm tra phiên bản mới qua GitHub Releases API trong `SettingsScreen`. | Cập nhật danh sách model mà không cần build lại APK; có unit test parse catalog & so sánh semver. |
| **15.2 — Batch API (-50%), Trie Glossary & Thống kê Token/Chi phí** | Thêm adapter Batch API cho Gemini/OpenAI khi treo máy ≥ 10 chương (giảm ~50% chi phí token); tối ưu `filterRelevantGlossary` bằng cấu trúc Trie/Aho-Corasick cho truyện >3.000 chương; thêm màn thống kê token & chi phí ước tính theo ngày/truyện. | Unit test Batch request/poll/parse + benchmark Trie trên ≥ 2.000 thuật ngữ + UI thống kê chi phí hiển thị chính xác từ SQLite `translations`. |
| **15.3 — Chạy nền Chuẩn (Android 15 + `wifi_only`/`charging_only`)** | Tách thực thi hàng đợi an toàn với vòng đời Android 15 (`onTimeout` gọi `stopSelf()` sạch, tránh `RemoteServiceException`), nối thật kiểm tra điều kiện mạng `wifi_only` & sạc pin `charging_only` từ `queue_sessions` trước mỗi bước, và cho phép Worker nền (`WorkManager` / `FlutterForegroundTask` task handler) tiếp tục/resume bền vững kể cả khi đóng UI. | Unit test chặn/chờ đúng khi vi phạm `wifi_only`/`charging_only`, test `onTimeout` checkpoint không mất trạng thái, CI Android + Windows xanh 100%. |
| **15.4 — Desktop Parity (Windows WebView2 Cloudflare)** | Tích hợp luồng xác minh Cloudflare trên Windows bằng WebView2 (`webview_windows` hoặc bridge tương thích GPL-3.0, fallback mượt nếu máy thiếu WebView2 Runtime) để lấy `cf_clearance` trực tiếp vào `SecureSourceCookieStore` thay vì copy tay từ DevTools. | Build `Build Windows EXE` + `integration_test/` xanh trên CI; Android không bị ảnh hưởng. |

---

### Chặng A → B → C (Ưu tiên hiện tại — Tập trung trải nghiệm người đọc, 0 đổi schema DB)

| Chặng | Bản APK mục tiêu | Hạng mục chính | Tiêu chí đạt (Exit Criteria) |
|---|---|---|---|
| **Chặng A** | **`APK 0.2.1`** *(gộp GĐ 15)* | **Bước 1.0** chấm mù Prompt → áp System Prompt mới (tách Trung/Hàn, 3 mức Hán-Việt, khóa đại từ), kiểm tra thiếu đoạn `[1]..[n]` & `finish_reason`, sửa giá & bổ sung `gemini-3.5-flash-lite` trong `assets/model-catalog.json`. | Chấm mù xác nhận Prompt mới thắng rõ về Hán-Việt & giới tính; unit test thiếu đoạn/`finish_reason` PASS; CI xanh; cài đè test thật trên Android. |
| **Chặng B** | **`APK 0.2.2`** | Vá `_queryText` (`@index` + giữ `<br>`), sửa selector văn án PiaoTia, nút **"Dịch giới thiệu"** theo yêu cầu (cache RAM), Khám phá tự tải lưới 3 cột bìa, thêm thanh kéo `lineHeight` trong `ReaderScreen`. | PiaoTia hiện đủ văn án & bấm dịch 1 chạm ra tiếng Việt; Khám phá mở là thấy lưới 3 cột; kéo giãn dòng đổi ngay trong Reader. |
| **Chặng C** | **`APK 0.3.0`** | Truyền 2 đoạn dịch cuối qua ranh giới chunk, mã hóa giới tính/đại từ trong cột `type` sẵn có của Glossary (`char_m`/`char_f`/`char_n`), nút **"Dịch lại đoạn này"** (±1 đoạn ngữ cảnh) trong `ReaderScreen`. | Giảm lỗi đảo giới tính qua ranh giới chunk mà không nâng DB v3; bấm dịch lại 1 đoạn lỗi cập nhật tức thì không ảnh hưởng đoạn khác. |

---

### GĐ 16 (`0.4.0+5`) — Đã hoàn tất mã nguồn & đẩy CI (chờ test thiết bị thật trước khi gắn tag)
- **16.1 Phân phối OSS & Cộng đồng:** `CONTRIBUTING.md`, Issue/PR templates, `distribution/obtainium.json` & `fastlane/metadata/android/{en-US,vi}/`.
- **16.2 VietPhrase Offline, EPUB 3.0 & Tìm kiếm trong truyện:** `VietPhraseEngine` (0 API Key, Trie Longest-Match-First), `VietPhraseDictionaryStore`, `EpubExporter` thuần Dart (0 dep ngoài, non-destructive), `BookContentSearchScreen`, `Auto-scroll`, WAL checkpoint backup.
- **16.3 Trải nghiệm đọc chuẩn Novel Fever:** Đọc 3 chế độ `Dịch → Song ngữ → Gốc`, Thay chữ nhanh & Khóa Glossary nhanh ngay trong Reader, Đổi nguồn giữ tiến độ, `BookFilterSheet`, hướng dẫn pin MIUI/ColorOS/One UI.
- **16.4 AI Auto-Parser & Audit UI Windows EXE:** `AiAutoParser` (tiền kiểm SPA 0 token + Readability Heuristic 0 token + 2 vòng AI tự sửa có xác thực `SourceRuleValidator`), audit thực tế Windows EXE & vá bố cục desktop.

---

## 3. Tài liệu liên quan
- Đặc tả kỹ thuật: [docs/SPEC.md](SPEC.md)
- Báo cáo kiểm thử thiết bị thật: [docs/FIELD_TEST_REPORT.md](FIELD_TEST_REPORT.md)
- Báo cáo Synthetic Beta QA (`v0.1.0-beta`): [docs/BETA_FEEDBACK.md](BETA_FEEDBACK.md)
- Chuẩn cấu trúc nguồn `SourceRule v1`: [docs/SOURCE_RULE_SCHEMA.md](SOURCE_RULE_SCHEMA.md)
- Hướng dẫn ký bản phát hành Android: [docs/RELEASE_SIGNING.md](RELEASE_SIGNING.md)
- Đánh giá tồn đọng & tối ưu tốc độ CI/Workflow: [docs/ISSUES_AND_WORKFLOW_OPTIMIZATION.md](ISSUES_AND_WORKFLOW_OPTIMIZATION.md)
- Thẩm định hiệu năng & benchmark: [docs/PERF_REVIEW.md](PERF_REVIEW.md)
- Kế hoạch kiểm thử phá vỡ (Adversarial QA): [docs/TEST_PLAN.md](TEST_PLAN.md)
