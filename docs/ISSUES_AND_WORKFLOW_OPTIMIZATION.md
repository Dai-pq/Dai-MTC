# Đánh Giá Vấn Đề Còn Tồn Tại & Tối Ưu Tốc Độ Triển Khai (CI / Workflow)

> **Ngày lập:** `2027-01-01` · **Mốc mã nguồn đối chiếu:** nhánh `perf/batch-2` (`5334a6f`, 17 commit trên `main` `a5a66c3`), phiên bản `0.4.0+5`, `AppDatabase.schemaVersion = 3`, CI full build xanh [`53138918624`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53138918624) (**547/547** tests PASS).  
> **Quy ước nhãn:** `[Đã xác minh]` = đọc trực tiếp code/cấu hình/file; `[Đã đo]` = số đo thực tế từ CI/ADB/benchmark; `[Suy đoán]` = phân tích kỹ thuật chưa chạy thử trực tiếp; `[Chưa kiểm chứng]` = thiếu bài đo trên phần cứng/người dùng thật.

---

## Phần 1 — Các vấn đề kỹ thuật, hiệu năng & sản phẩm còn tồn tại

### 1.1. Git, Phát hành & Đồng bộ tài liệu (Cần xử lý ngay)

| Mức | Vấn đề | Bằng chứng | Ảnh hưởng | Cách giải quyết |
|---|---|---|---|---|
| **P1** | Nhánh `perf/batch-2` (9 mục PERF + `ci.yml` tối ưu) **chưa merge vào `main`** | `[Đã xác minh]` `main` ở `a5a66c3`, `perf/batch-2` đi trước 17 commit (`5334a6f`) | Input `test_path` trên `workflow_dispatch` chưa kích hoạt toàn repo (GitHub chỉ đọc schema `workflow_dispatch` từ nhánh mặc định `main`); bản `main` chưa có Đợt 2 | Merge `--no-ff` hoặc tạo PR `perf/batch-2` → `main` (giữ lịch sử commit theo từng `PERF-xx`) |
| **P1** | Chưa gắn tag phát hành công khai sau QA Hardening + PERF Batch 1 & 2 | `[Đã xác minh]` `pubspec.yaml:4` vẫn là `0.4.0+5`; bản release công khai mới nhất trên GitHub vẫn là `v0.2.0` (`docs/ROADMAP.md`) | Người dùng chưa nhận được bản vá 32 lỗi QA Hardening + 15 mục PERF + VietPhrase/EPUB/Song ngữ | Sau khi merge `perf/batch-2` và smoke test cuối, nâng version (`0.4.0+6` hoặc `0.5.0+6`) và phát hành 1 tag chính thức |
| **P2** | Tài liệu theo dõi bị lệch giữa các chặng | `[Đã xác minh]` `.agent/STATE.md` dừng ở `0.4.0+5` GĐ 16 (`2c99bdb`), `docs/ROADMAP.md` thiếu PR #1 QA Hardening & PERF Batch 1–2 | Agent/Codex ở phiên mới dễ đọc nhầm bối cảnh cũ | Đã đồng bộ `.agent/STATE.md` và `docs/ROADMAP.md` cùng lượt lập tài liệu này; quy ước cập nhật `STATE.md` ngay khi xong mỗi đợt |

### 1.2. Hạng mục hiệu năng còn lại trong `docs/PERF_REVIEW.md`

| Mức | Mã | Vấn đề còn mở | Bằng chứng | Cách giải quyết & Lưu ý |
|---|---|---|---|---|
| **P1** | **PERF-06 (phần còn lại)** | `VietPhraseDictionary` nạp lại toàn bộ 3 tệp từ điển từ đĩa cho **mỗi chương** trong hàng đợi; `_introTranslationCache` chưa có giới hạn kích thước LRU | `[Đã xác minh]` `docs/PERF_REVIEW.md:83-94`, `lib/core/ai/translation_engine_factory.dart` | Cache `VietPhraseDictionary` theo `(mtime, size)` và giới hạn `_introTranslationCache` tối đa 100 mục (LRU) |
| **P1** | **PERF-08 (phần còn lại)** | `EpubExporter` vẫn gọi `getChapterContent(ch.id)` kiểu N+1 (3 query × 2.000 chương = 6.000 vòng IPC) | `[Đã đo]` `docs/PERF_REVIEW.md:122, 134` (`118.81 ms` SQLite thuần, chưa tính IPC Android/FFI) | Thêm truy vấn lô `LEFT JOIN` 200 chương/lượt (`listChaptersWithContentBatch`) cho `EpubExporter` |
| **P1** | **PERF-17** | APK Android đóng gói thừa `libsqlite3.so` (`1.68 MB` arm64 / `~5 MB` universal); CI chưa bật `--split-debug-info` và `isShrinkResources = true` | `[Đã đo]` `docs/PERF_REVIEW.md:214-243`; `[Đã xác minh]` `android/app/build.gradle.kts:47-55`, `.github/workflows/ci.yml:87-90` | Loại `**/libsqlite3.so` trong `packaging.jniLibs.excludes` + thêm `--split-debug-info` (upload symbol riêng) + **bắt buộc** smoke test thật trên Android |
| **P2** | **PERF-07 (phần còn lại)** | Chưa có disk cache cho ảnh bìa (`books.cover_local_path` có trong schema nhưng chưa dùng) → mất ảnh bìa khi offline hoặc khởi động lại | `[Đã xác minh]` `docs/PERF_REVIEW.md:97-109` | Tự viết disk cache gọn ~100 dòng vào `cache/covers/<sha256>.img` giới hạn trần 50 MB LRU (0 thư viện ngoài) |
| **P2** | **PERF-02 (phần còn lại)** | `ReaderScreen` cuộn dọc vẫn dùng `SingleChildScrollView` + `Column` (chưa ảo hóa `SliverList.builder`); auto-scroll dùng `Timer.periodic(40ms)` thay vì `Ticker` VSync | `[Đã xác minh]` `docs/PERF_REVIEW.md:24-43` | Đổi auto-scroll sang `Ticker` trước (rủi ro thấp); `SliverList.builder` chỉ đổi sau khi kiểm kỹ tương tác `SelectionArea` + khôi phục `scrollOffset` |
| **P2** | **PERF-11** | Chương dài 2.601–3.200 chữ Hán bị cắt tạo chunk đuôi ngắn (100–600 chữ) tốn thêm 1 lượt gửi `systemPrompt`; `GlossaryAhoCorasickMatcher` rebuild mỗi chunk | `[Đã xác minh]` `docs/PERF_REVIEW.md:162-171` | Cache Trie theo độ dài/hash `runningGlossary`; cân nhắc dung sai mềm chunk cuối (chỉ sau khi test không chạm `max_output_tokens`) |

### 1.3. Nợ kỹ thuật biên `[P2]` ghi nhận từ `self_audit.md`

| Mức | Vị trí | Vấn đề | Cách giải quyết |
|---|---|---|---|
| **P2** | `lib/core/storage/book_repository.dart:1363` (`PERF-09`) | Race lý thuyết: nếu bản dịch được ghi đè đúng lúc Isolate đang render đoạn cũ thì cache có thể lưu kết quả cũ | Kiểm tra `updated_at` hoặc `paragraphs_json` hash trước khi ghi `render_cache` |
| **P2** | `lib/core/parser/source_http_client.dart:141` (`PERF-10`) | Khi 1 `CancelToken` dùng chung cho nhiều trang TOC, `callerToken.whenCancel.then(...)` tích lũy callback nhẹ cho đến khi rời màn hình | Lưu map/unregister listener hủy nội bộ sau khi từng request hoàn tất |

### 1.4. Khoảng trống trải nghiệm người đọc & kiểm chứng thực tế

| Mức | Hạng mục | Trạng thái | Cách giải quyết |
|---|---|---|---|
| **P1** | **Trải nghiệm khám phá truyện ngoại ngữ (so với Novel Fever):** Tên truyện, tác giả, tiêu đề chương trên danh sách Khám phá/Tìm kiếm/TOC mới dịch giới thiệu theo yêu cầu (cache RAM), chưa tự động dịch nhẹ & lưu cache bền vững vào SQLite | `[Đã xác minh]` `docs/ROADMAP.md` (Chặng B mới cache RAM giới thiệu) | Bổ sung bảng/cơ chế cache dịch metadata bền vững (khóa theo hash ổn định + ngôn ngữ nguồn/đích + loại dữ liệu + phiên bản prompt) với nút bật/tắt để không đốt quota người dùng |
| **P1** | **Chưa kiểm chứng trên phần cứng thật 4 kịch bản:** (1) Doze/OEM WorkManager retry `PERF-13` khi rút sạc tắt màn; (2) Đọc liên tục 1–2h đo trôi RAM/PSS & DevTools frame time; (3) Windows EXE startup delay 10s + cooldown 6h `PERF-01`; (4) `ENOSPC` đầy đĩa thật cho `VACUUM` `PERF-16` | `[Chưa kiểm chứng]` `docs/FIELD_TEST_REPORT.md:54`, `docs/PERF_REVIEW.md:254-269` | Lập 1 buổi test checklist gọn: chạy Windows EXE đã tải sẵn từ CI `53138918624`, và chạy 1 phiên treo máy Android rút sạc 30 phút ghi `dumpsys meminfo` + `batterystats` |
| **P2** | **Chưa có thử nghiệm người dùng thật (Real-user Beta):** `docs/BETA_FEEDBACK.md` mới là Synthetic/AI QA | `[Đã xác minh]` `docs/BETA_FEEDBACK.md` | Gửi APK bản phát hành tiếp theo cho 5–10 người đọc truyện thật (không rành kỹ thuật) để đo tỷ lệ vượt bước nạp nguồn JSON & gắn API Key |

---

## Phần 2 — Các nút thắt gây làm việc lâu (đo thực tế) & Cách giải quyết triệt để

Dựa trên số liệu thực tế trong các phiên làm việc gần nhất (đặc biệt `perf/batch-2`), có **6 nguyên nhân chính** kéo dài thời gian triển khai:

### Nút thắt 1 — Flutter SDK cục bộ (`E:\sdks\flutter`) bị treo `flutter_tools.snapshot` (Tác động: RẤT LỚN)
- **Thực tế `[Đã đo]`:** Mọi lỗi nhỏ như thiếu `const`, `unnecessary_import`, sai kiểu `await container.pump()`, hoặc sửa 1 dòng test đều không thể kiểm tra ngay trên máy mà phải đi vòng: `sửa code → commit → git push → đợi GitHub Actions (~2 phút) → đọc log lỗi → lặp lại`.
- **Phát hiện quan trọng `[Đã xác minh]`:** Tệp `E:\sdks\flutter\bin\cache\dart-sdk\bin\dart.exe` **đã tồn tại sẵn trên máy** (phần treo chỉ là bước tạo `flutter_tools.snapshot` của công cụ `flutter`, không nhất thiết là `dart.exe`).
- **Cách giải quyết (theo thứ tự ưu tiên từ rẻ đến triệt để):**
  1. **Mở khóa kiểm tra tĩnh cục bộ bằng `dart.exe analyze` (bỏ qua `flutter_tools.snapshot`):** `[Suy đoán]` Thử chạy có timeout ngắn (15–30s):
     ```powershell
     & "E:\sdks\flutter\bin\cache\dart-sdk\bin\dart.exe" --version
     & "E:\sdks\flutter\bin\cache\dart-sdk\bin\dart.exe" analyze
     ```
     Nếu `dart.exe` chạy thông (và có `.dart_tool/package_config.json`), ta bắt được **100% lỗi biên dịch, kiểu dữ liệu, null-safety và `flutter_lints` trong ~5–10 giây ngay trên máy** — triệt tiêu hoàn toàn các vòng CI đỏ kiểu `53133149087` (13 lỗi lint).
  2. **Sửa dứt điểm `flutter_tools.snapshot` bị treo trên Windows:**
     - Thêm loại trừ (Exclusion) trong **Windows Security (Defender)** cho 3 thư mục: `E:\sdks\flutter`, `e:\project\Dai-MTC`, và `%LOCALAPPDATA%\Pub\Cache` (real-time scan quét hàng nghìn tệp nhỏ khi tạo snapshot là nguyên nhân treo phổ biến nhất trên Windows).
     - Nếu ổ `E:` chậm hoặc bị khóa I/O, thử giải nén bản Flutter stable sạch vào đường dẫn ngắn không dấu cách trên ổ SSD hệ thống (`C:\src\flutter`).
  3. **Fallback không cần SDK (khi chưa sửa xong Flutter):** Thêm 1 script kiểm tra nhanh bằng PowerShell (~30 dòng) trước khi push để bắt sớm các lỗi lặp lại nhiều nhất (`print(`, `await container.pump()`, `const <double,`, sửa nhầm `schemaVersion`, lộ key/domain thật).

### Nút thắt 2 — Timeout mặc định 10 phút của `flutter test` trên CI (Tác động: RẤT LỚN)
- **Thực tế `[Đã đo]`:** Chỉ 1 widget test bị deadlock (`reader_paginator_test.dart`, trộn `test()` + `testWidgets()` với `sqflite_common_ffi` + `FakeAsync`) đã đốt **3 lần × ~11m30s ≈ 34 phút** chờ CI (`53133460710`, `53135151375`, `53136920657`) vì `flutter test` mặc định chờ **10 phút** mới kết thúc 1 test treo, và trong repo `[Đã xác minh]` chưa có tệp `dart_test.yaml`.
- **Cách giải quyết:**
  1. Tạo tệp `dart_test.yaml` ở thư mục gốc dự án với mức giới hạn toàn cục:
     ```yaml
     timeout: 60s
     ```
     (hoặc truyền trực tiếp `--timeout 60s` vào lệnh `flutter test` trong `.github/workflows/ci.yml:47-51`). Các bài test benchmark nặng (nếu cần) có thể tự ghi đè cục bộ `timeout: const Timeout(Duration(seconds: 120))`.
  2. Thêm `--concurrency=4` (khớp runner 4 vCPU `ubuntu-latest`) để rút ngắn thời gian chạy **547 tests** hiện đang mất `1m07s`.
  3. Kết quả kỳ vọng: nếu có test deadlock, CI báo đỏ ngay sau **~60 giây thay vì 10 phút** (tiết kiệm ~9 phút/lần lỗi).

### Nút thắt 3 — Build Android APK (`5m36s`), Windows EXE (`5m43s`) và tải Artifact (`7m00s`) chậm (Tác động: LỚN)
- **Thực tế `[Đã đo]` & `[Đã xác minh]` trong `.github/workflows/ci.yml`:**
  - `build_android` (`ci.yml:53-104`) mất **`5m36s`** vì:
    1. **Không có Gradle cache** (`gradle/actions/setup-gradle@v4`) → tải lại dependency & biên dịch Gradle lạnh mỗi lần chạy.
    2. Chạy tuần tự **cả 2 lệnh** `flutter build apk --release` (universal `~69 MB`) **và** `flutter build apk --release --split-per-abi` (`arm64-v8a` `~24 MB`) kể cả khi chỉ cần kiểm thử trên 1 điện thoại arm64.
    3. **Gộp chung 2 APK vào 1 artifact duy nhất** `open-novel-ai-android-apk` (`~95 MB`) → khi chạy `gh run download` để cài ADB thực tế mất **7 phút** chỉ để lấy file `24 MB` vì phải tải thêm file `69 MB` không dùng!
  - `build_windows` (`ci.yml:106-135`) mất **`5m43s`** vì chạy nối tiếp cả Windows E2E + build Release mỗi khi full build, không có tùy chọn chỉ build Android khi đang smoke test điện thoại.
  - Nút `workflow_dispatch -f test_path=...` đã viết ở `perf/batch-2` (`7914878`) nhưng **chưa có hiệu lực** cho đến khi merge vào `main`.
- **Cách giải quyết:**
  1. **Merge `perf/batch-2` vào `main`** ngay để kích hoạt `inputs.test_path` và tách nhánh fast CI toàn repo.
  2. **Bật cache Gradle** trong `build_android` bằng `gradle/actions/setup-gradle@v4` (giảm đáng kể thời gian tải/build Gradle lặp lại).
  3. **Tách riêng 2 artifact Android:**
     - `open-novel-ai-android-arm64` (`OpenNovelAI-android-arm64-v8a.apk`, ~24 MB)
     - `open-novel-ai-android-universal` (`OpenNovelAI-android-universal.apk`, ~69 MB)
     → Tải bản arm64 để cài ADB giảm dung lượng **~75%** (từ ~95 MB xuống ~24 MB, rút thời gian tải từ **7 phút → ~1–2 phút**).
  4. **Chỉ build `universal` trên tag `v*` hoặc khi yêu cầu rõ:** Với push `main` / `[full-build]` / smoke test thường, chỉ chạy `flutter build apk --release --split-per-abi --target-platform android-arm64` (bỏ build universal + armeabi-v7a + x86_64 thừa → giảm gần một nửa thời gian biên dịch Android).
  5. **Thêm input `build_target` (`both` / `android` / `windows` / `none`)** cho `workflow_dispatch` để khi chỉ cần test điện thoại không tốn 6 phút runner Windows (và ngược lại).

### Nút thắt 4 — Chi phí vòng lặp với Codex CLI & quản lý ngữ cảnh (Tác động: TRUNG BÌNH – LỚN)
- **Thực tế `[Đã đo]`:**
  - Mỗi lượt gọi Codex mất **1,5–7 phút** (phần lớn thời gian bị tiêu vào khởi tạo, cảnh báo `codex_models_manager` timeout, đọc lại nhiều file lớn, và suy luận sâu cho cả những chỉnh sửa nhỏ).
  - Trên Windows PowerShell 5.1, gọi `codex exec` thiếu `"" |` sẽ treo chờ stdin (đã khắc phục trong `.agent/rules/codex-orchestrator.md`).
  - Việc dùng Codex để sửa cả các lỗi lint/test rất nhỏ (5–15 dòng) khiến mất thêm 2–4 phút/lượt thay vì sửa trực tiếp trong vài giây.
- **Cách giải quyết:**
  1. **Quy tắc ngưỡng giao việc:**
     - Sửa nhỏ (<40 dòng, 1–2 file, vá lint/typo/widget test nhỏ): **Antigravity sửa trực tiếp** trong 1 lượt (tiết kiệm 2–5 phút/lần).
     - Task lớn (triển khai tính năng/module mới, sửa nhiều file, hoặc rà tĩnh cuối Wave): giao **Codex CLI** kèm danh sách chính xác đường dẫn file + khoảng dòng để Codex không phải quét toàn repo.
  2. **Giữ `STATE.md` / `HANDOFF.md` ngắn gọn (<50 dòng) và luôn khớp hiện tại** để không tốn token đọc lại lịch sử dài sau mỗi lần `/compact`.

### Nút thắt 5 — Rào cản đo hiệu năng thật trên điện thoại (Bản Release vs Profile & thao tác ADB thủ công) (Tác động: TRUNG BÌNH)
- **Thực tế `[Đã xác minh]`:** Bản cài trên máy là Release ký keystore riêng (`com.opennovelai.open_novel_ai`), nên không thể cài đè bản `--profile` (ký debug) mà không gỡ app → sợ mất DB/API Key (`docs/PERF_REVIEW.md:256`). Ngoài ra mỗi lần smoke test phải chạy nhiều lệnh tải artifact, `adb install -r`, đo `am start -W`, `meminfo`, `logcat`.
- **Cách giải quyết:**
  1. Cấu hình `applicationIdSuffix = ".profile"` riêng cho `buildTypes.profile` trong `android/app/build.gradle.kts` (khi nào cần đo DevTools) để bản Profile cài **song song** cạnh bản Release, tuyệt đối không đụng DB thật.
  2. Gom kịch bản kiểm thử nhanh thành 1 script PowerShell `tools/adb_smoke.ps1` (tự động: kiểm tra `adb devices` timeout 10s → cài `adb install -r` → đo `am start -W` → lấy `dumpsys meminfo` + `batterystats` + lọc `logcat` lỗi).

### Nút thắt 6 — Widget test trộn `sqflite_common_ffi` và `FakeAsync` (Đã tìm ra nguyên nhân gốc)
- **Thực tế `[Đã xác minh]`:** Trộn `test()` thường và `testWidgets()` mở `AppDatabase` trong cùng file hoặc đọc/đóng DB từ `tester.runAsync` khi widget vẫn còn IO nền chưa xong gây deadlock khóa `synchronized`.
- **Cách giải quyết:** Đã ghi thành checklist bắt buộc tại Mục 4 của `.agent/rules/codex-orchestrator.md` (`7914878`). Bổ sung thêm `dart_test.yaml` (`timeout: 60s`) để làm lưới an toàn thứ hai.

---

## Phần 3 — Kế hoạch hành động đề xuất (Xếp theo Tác động / Công sức)

| Ưu tiên | Nhóm việc | Chi tiết cụ thể | Công sức ước tính | Lợi ích đo được |
|---:|---|---|---:|---|
| **1 (Làm ngay)** | **Thông tắc CI & Git** | (1) Merge `perf/batch-2` → `main` (`--no-ff`); (2) Thêm `dart_test.yaml` (`timeout: 60s`); (3) Nâng cấp `ci.yml`: thêm `gradle/actions/setup-gradle@v4`, tách riêng artifact `arm64` / `universal`, chỉ build `arm64` ở chế độ non-tag, thêm `build_target` & `--concurrency=4` | ~30–45 phút | Test kẹt fail sau 60s thay vì 10 phút; tải APK smoke test giảm từ **7 phút → ~1–2 phút**; build Android lặp nhanh hơn rõ rệt; kích hoạt ngay `test_path` |
| **2 (Làm ngay)** | **Mở khóa kiểm tra tĩnh cục bộ** | Thử chạy `E:\sdks\flutter\bin\cache\dart-sdk\bin\dart.exe analyze` (timeout 30s); nếu kẹt/cần chạy test cục bộ, thêm Windows Defender exclusion cho `E:\sdks\flutter` & `%LOCALAPPDATA%\Pub\Cache` | ~15–30 phút | Bắt 100% lỗi lint/type trong **5–10 giây tại máy** thay vì đợi vòng CI 2 phút |
| **3 (Ngắn hạn)** | **Chốt kiểm chứng phần cứng & phát hành** | Chạy checklist 4 mục còn thiếu (Windows EXE `PERF-01`, Android rút sạc `PERF-13`/`PERF-12`, đọc lâu đo RAM), rồi chốt tag phát hành mới (`v0.4.0` hoặc `v0.5.0`) | ~1–2 giờ | Đóng hoàn toàn các mục `[Chưa kiểm chứng]` và đưa toàn bộ QA Hardening + PERF Batch 1–2 ra bản phát hành thật |
| **4 (Đợt tiếp theo)** | **Đợt hiệu năng nhỏ còn lại (`perf/batch-3`)** | `PERF-06` (cache `VietPhrase` + LRU `_introTranslationCache`), `PERF-08` (`EpubExporter` bulk `LEFT JOIN`), `PERF-17` (loại `libsqlite3.so` + `--split-debug-info` + test Android thật), `PERF-07` (disk cache bìa 50 MB), auto-scroll `Ticker` | ~1–2 ngày | Giảm ~2–3 MB APK, xuất EPUB nhanh hơn nhiều lần, giữ ảnh bìa offline, mượt auto-scroll |
| **5 (Trọng tâm người đọc)** | **Nâng trải nghiệm Khám phá & Dịch metadata** | Dịch nhẹ & cache bền vững SQLite cho tên truyện/tác giả/văn án/tên chương (có khóa hash + tắt/bật tiết kiệm quota) + test 5–10 người đọc thật | ~2–3 ngày | Xóa khoảng cách UX lớn nhất với Novel Fever cho truyện Trung/Hàn |
