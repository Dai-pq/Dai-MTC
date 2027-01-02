# HANDOFF — Bàn giao & Tổng kết `perf/batch-2` (XANH 100% CI + ADB Smoke Test)

> **Trạng thái:** **HOÀN TẤT TRỌN VẸN Chặng 0 → Chặng 4** trên nhánh `perf/batch-2` (đã xanh **547/547** unit/widget tests, **0 issues** `flutter analyze`, Windows E2E + EXE ✓, Android Release APK ✓, và cài đè smoke test thành công trên thiết bị Android thật `YPQS6PI7JBCY4LHE`). Chưa merge `perf/batch-2` vào `main`, chưa tag, chưa phát hành.

## 1. Mốc Git & Hoàn tác
- **Nhánh hiện tại:** `perf/batch-2` (HEAD code đã kiểm chứng full build: `2026e2c`).
- **Nhánh `main`:**
  - SHA trước merge Đợt 1 (`perf/batch-1`): `10ead16277d8a56f6833f38520e07ab20f696892` (và commit README `d272034`).
  - SHA sau merge `--no-ff` Đợt 1 (`perf/batch-1`, CI xanh `53019330721` 413/413): **`a5a66c3`** (đã push `origin/main`).
- **Bất biến giữ nguyên 100%:** `AppDatabase.schemaVersion == 3`, `pubspec.yaml` không đổi (0 thư viện mới), 0 gọi API trả phí, không đụng `PERF-17` (`libsqlite3.so`) và không đổi `ReaderScreen` sang `SliverList`, không xóa/nới lỏng assertion test cũ, không chạy `flutter`/`dart` cục bộ.

## 2. Bảng commit đầy đủ trên `perf/batch-2` (`a5a66c3..2026e2c`)

| Wave / Chặng | Mã | Commit SHA | Tóm tắt thay đổi | Test mới / sửa | CI (`53138918624`) |
|---|---|---|---|---|---|
| Wave A | **PERF-09** | `6337080` | Cache đoạn dịch đã áp `replace_rules` vào `render_cache` (khóa âm `-(version+1)`), bỏ qua khi timeout/error, FK-safe | `test/core/replacer/text_replacer_isolate_test.dart` | ✅ PASS |
| Wave A | **PERF-16** | `4ab1dfb` | Xóa `render_cache` khi thêm/sửa/xóa `replace_rules` (cả `global`/`book_id IS NULL`), dọn `explore_cache`/`download_queue` >30d, nút dọn & `VACUUM` ngoài transaction | `test/core/storage/perf_16_cache_cleanup_test.dart` | ✅ PASS |
| Wave B | **PERF-10** | `26e203e` | Truyền `CancelToken?` vào `SourceHttpClient`/`SourceService`, hủy request khi rời `SearchScreen`/`BookDetailScreen`, không fallback mirror hay giảm `health_status` | `test/core/parser/perf_10_cancel_token_test.dart`, `test/ui/reader_screen_test.dart` | ✅ PASS |
| Wave B | **PERF-03** | `b286046` | Gộp 1 lần `TextPainter.layout()` cho mỗi đoạn trong `ReaderPaginator`, lưu slider Cỡ chữ/Giãn dòng ở `onChangeEnd` + `flushPendingPersistence` | `test/ui/reader_paginator_test.dart`, `test/ui/reader_settings_slider_test.dart` | ✅ PASS |
| Wave B | **PERF-01** | `4ee605f` | Trễ 10s + cooldown 6h (`app_settings`, chịu clock rollback) + `SecureSourceCookieStore` an toàn `PlatformException` lúc khởi động Windows | `test/workers/new_chapter_runner_test.dart` | ✅ PASS |
| Wave C | **PERF-08 (keyset)** | `7577ddc` | Đổi `searchChaptersInBook` sang keyset `(c.idx, c.id)` cho cả 2 nhánh + benchmark CI 5.000 chương | `test/core/storage/perf_08_keyset_search_test.dart` | ✅ PASS (`39 ms`) |
| Wave C | **PERF-15** | `c99cd12` | `AppErrorBuffer` (ring buffer 50 dòng, lọc `SecretRedactor`, chống đệ quy) + `FlutterError.onError`/`PlatformDispatcher.instance.onError`; `Isolate.run` cho HTML >128 KB | `test/core/perf_15_error_buffer_and_isolate_parse_test.dart` | ✅ PASS |
| Wave C | **PERF-13** | `6475bfe` | Kiểm tra `stopReason` trong `openNovelWorkmanagerDispatcher`, giới hạn retry bền vững 6 lượt trong `app_settings`, không retry lỗi fatal 401/403/404 hay pause | `test/workers/queue_constraints_and_background_test.dart` | ✅ PASS |
| Wave C | **PERF-07 (nhẹ)** | `27a11b2` | `sourceByIdMapProvider` O(1) reactive trong `BookCoverImage` + `computeCacheWidth` theo `devicePixelRatio` clamp `[1.0, 3.0]` | `test/ui/book_cover_image_test.dart` | ✅ PASS |
| Audit Wave C | **PERF-15 polish** | `0d221e9` | Đọc `nextPageSelector` trên DOM gốc trước khi `removeSelectors` xóa node con | `lib/core/source/source_service.dart` | ✅ PASS |
| Audit 4.1 (P1) | **PERF-16 & PERF-13** | `5e70de9` | Giữ checkpoint `done` >30d cho session chưa kết thúc; thêm `consumeErrorRetryOrStop` cho nhánh `catch` sau mở DB | `perf_16_cache_cleanup_test.dart`, `queue_constraints_and_background_test.dart` | ✅ PASS |
| CI Fix | **Lint & Tests** | `dec826b`, `7128d0e`, `c14dfa3`, `2026e2c` | Vá 13 lint `flutter analyze`, 2 nhịp `pump()` tab `perf_10`, tách `reader_settings_slider_test.dart` (45s timeout + full IO drain, không trộn `test()` & `testWidgets()`) | `app_error_buffer.dart` + 4 file test | ✅ PASS |
| CI Tối ưu | **Workflow & Rules** | `7914878` | Tách `analyze_and_test` nhanh trên `perf/**`/`feat/**`/`fix/**`, build APK/EXE chỉ chạy trên `main`/`tag`/`workflow_dispatch`/`[full-build]`, thêm `concurrency` + `test_path`, thêm checklist widget test vào `.agent/rules/codex-orchestrator.md` | `.github/workflows/ci.yml`, `.agent/rules/codex-orchestrator.md` | ✅ PASS |

## 3. Thời gian chạy thực tế từng Job sau khi tách Workflow CI

| Chế độ CI | Run ID / Link | `Analyze & Unit Tests` | `Build Android APK` | `Build Windows EXE` | `Publish Release` | Tổng thời gian |
|---|---|---:|---:|---:|---:|---:|
| **Fast push CI** (`push` nhánh `perf/batch-2`) | [`53138651807`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53138651807) | **1m50s** (`analyze` 9.5s, **547/547** 1m07s) | Bỏ qua (`0s`) | Bỏ qua (`0s`) | Bỏ qua (`0s`) | **1m50s** |
| **Full build CI** (`workflow_dispatch` `perf/batch-2`) | [`53138918624`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53138918624) | **1m49s** (**547/547 PASS**) | **5m36s** (universal + arm64-v8a) | **5m43s** (Windows E2E + EXE ZIP) | Bỏ qua (`0s`) | **7m32s** |

## 4. Kết quả đo thực tế trên thiết bị Android (`YPQS6PI7JBCY4LHE`)
- **Cài đè (`adb install -r`):** `OpenNovelAI-android-arm64-v8a.apk` (`25,304,985 bytes` = `24.13 MB`) từ CI `53138918624` → **Success trong 12s** (giữ nguyên toàn bộ DB, nguồn & API key).
- **Khởi động lạnh (`am start -W`):** `LaunchState: COLD`, `TotalTime: 1347 ms`, `WaitTime: 1363 ms`, tiến trình sống ổn định (`PID 28286`).
- **Bộ nhớ (`dumpsys meminfo com.opennovelai.open_novel_ai`):** `TOTAL PSS: 146,327 KB` (~142.9 MB; `Native Heap: 32,540 KB`, `Dalvik Heap: 2,289 KB`, `Graphics: 38,934 KB`).
- **Pin & WakeLock (`PERF-12`):** Trạng thái thiết bị khi đo: **`USB powered: true`, `status: 2` (đang cắm sạc USB), `level: 66%`**. `dumpsys power` chỉ ghi nhận wake lock `*launch*` chuẩn của hệ điều hành (đã release sau 1.4s), **0 `wakelock_plus` bị giữ**.
- **Logcat lỗi:** **0** `FATAL EXCEPTION`, **0** `SQLiteException`, **0** `AndroidRuntime` / `Unhandled Exception`.

## 5. Điểm chưa kiểm chứng trên phần cứng thật & Bước kế tiếp
- `[CHƯA KIỂM CHỨNG trên phần cứng thật]` Doze/OEM WorkManager retry `PERF-13` khi tắt màn hình không cắm sạc, Windows startup 10s/6h cooldown `PERF-01` trên bản Windows EXE thật, `ENOSPC` đĩa vật lý đầy thật cho `VACUUM` `PERF-16`, và đọc liên tục 1–2 giờ đo RSS/PSS.
- **Đánh giá toàn diện tồn đọng & nút thắt CI/Workflow:** Xem chi tiết tại [docs/ISSUES_AND_WORKFLOW_OPTIMIZATION.md](../docs/ISSUES_AND_WORKFLOW_OPTIMIZATION.md).
- **Bước kế tiếp đề xuất:** Review PR / merge `perf/batch-2` vào `main` (lúc đó input `test_path` trên `workflow_dispatch` cũng sẽ kích hoạt toàn repo từ default branch `main`), sau đó áp dụng gói tối ưu CI (`dart_test.yaml` 60s timeout, Gradle cache, tách artifact `arm64` riêng) và thử mở khóa `dart.exe analyze` cục bộ.
