# TEST PLAN — Kiểm thử phá vỡ (Adversarial QA) OpenNovelAI (`Dai-MTC`)

> **Phiên bản mã nguồn thẩm định:** `0.4.0+5` (commit `6165248`, nhánh `main`)  
> **Đối chiếu tài liệu:** `docs/SPEC.md` (v1.2), `.agent/HANDOFF.md`, `pubspec.yaml`, `AndroidManifest.xml`, toàn bộ mã nguồn `lib/`  
> **Quy ước nhãn:** `[Đã xác minh]` = đọc trực tiếp code/schema kèm `file:dòng`; `[Suy đoán]` = hệ quả vận hành suy luận từ code & đặc tả nền tảng (chưa chạy trên phần cứng thật).  
> **Trạng thái GĐ 2:** Đã duyệt triển khai **27 mục P0 + P1** (4 Wave) trên nhánh `fix/qa-hardening`, giữ nguyên `schemaVersion = 2`, không thêm thư viện, giữ lại **5 mục P2/P3** cho chặng sau.

---

## 0. Tổng quan mức độ rủi ro phát hiện được (32 mã)

| Mức độ | Số mã | Danh sách mã | Bản chất chính |
|---|---:|---|---|
| **P0** (Chặn phát hành / mất dữ liệu / crash / đốt tiền API) | **16** | `CON-01..07`, `SYNC-01..02`, `NET-01`, `AI-01..02`, `DEV-01..02`, `SEC-01..02` | `String.hashCode` không ổn định sau restart gây crash `UNIQUE(source_id, url)`; `INSERT OR REPLACE` trên `sources` xóa `books.source_id = NULL`; dịch trùng cùng chương (double-tap / Reader vs Queue / UI vs WorkManager); ReDoS Zombie Isolate; thiếu `busy_timeout`/WAL; backup restore hỏng FK & xóa `chapter_id`; race `ReaderScreen` & TOC ghi đè chương/tiến độ; `RealQueueExecutor` bỏ qua AI 429; đổi giờ lùi làm treo HTTP; model mặc định đã deprecated |
| **P1** (Lỗi nghiêm trọng, sửa ngay sau P0) | **11** | `SYNC-04`, `NET-02..04`, `AI-03..04`, `DEV-03..04`, `SEC-03..04`, `USR-01` | `translateWithStream` ghi 0 token; `used_tokens` không tính chunk lỗi; `wifi_only`/`charging_only` bị bỏ qua ở chế độ `Chạy` foreground; `saveChapterRaw` hạ cấp `translated` → `raw`; `upsertChapters` lệch `idx`; `bindPendingBook` crash khi trùng `(source_id, url)`; EPUB lỗi ký tự điều khiển XML & tên file cấm Windows; `BatchTranslationService`/`AiAutoParser` thiếu redaction & bắt `DioException`; `10.0.2.2` coi như loopback; WebView/HTTP không chặn scheme `file://`; Android `allowBackup` + `flutter_secure_storage` |
| **P2** (Cải tiến ổn định & hiệu năng — để lại sau) | **4** | `SYNC-03`, `DEV-05`, `SEC-05`, `USR-02` | Backup không mang chương/key (đúng thiết kế); `GoRouter` tạo mới trong `build()` & `Paged`/`Scroll` lệch `scroll_offset`; truyện 5.000 chương / `VietPhrase.txt` lớn; `replace_rules` chèn `\n\n` lệch index |
| **P3** (Nhỏ / UX biên — để lại sau) | **1** | `USR-03` | Thông báo lỗi ngoại lệ thô ở một số hộp thoại người mới |

---

## 1. Nhóm Đồng thời (Concurrency)

### CON-01 — Đang đọc và bấm dịch cùng chương mà hàng đợi nền cũng đang tải/dịch
- **Điều kiện:** Truyện nguồn Trung (`lang = 'zh'`), chương 5 đã có `chapter_raw`, chưa có `translations`. Hàng đợi đang chạy phiên dịch chứa chương 5.
- **Các bước:**
  1. Bắt đầu chạy hàng đợi (`DownloadQueueWorker` / `RealQueueExecutor`).
  2. Khi hàng đợi vừa qua bước kiểm tra `content.hasTranslation` (trước lúc lưu DB) và đang chờ AI trả về, người dùng mở chương 5 trong `ReaderScreen` và bấm nút Dịch AI.
- **Kết quả đúng:** Có khóa in-process theo `chapterId` (và kiểm tra trạng thái đang chạy trong `download_queue`). Luồng thứ 2 không gọi lại API AI mà chờ kết quả của luồng thứ 1 hoặc thông báo "Chương đang được dịch trong hàng đợi". Chỉ tốn đúng 1 lần gọi API.
- **Dữ liệu SQLite:** `translations(chapter_id, translated_title, paragraphs_json, tokens_in, tokens_out)`, `chapters(content_status)`, `glossary_terms`, `render_cache`, `download_queue(status)`, `queue_sessions(used_tokens)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `RealQueueExecutor.execute` (`lib/workers/queue_executor.dart:80-83`) chỉ kiểm tra `content.hasTranslation` 1 lần trước khi gọi `pipeline.translateChapter`. `ReaderScreen._translateCurrentChapter` (`lib/ui/reader/reader_screen.dart:301-377`) hoàn toàn không biết hàng đợi đang dịch chương đó. Cả 2 cùng gọi API AI song song → **trả tiền 2 lần**, sau đó luồng sau ghi đè `translations` (`ConflictAlgorithm.replace` tại `book_repository.dart:911`).
- **Mức độ:** **P0**
- **Cách xử lý:** Tạo `ChapterTranslationCoordinator` (in-process lock map `Map<String, Future<TranslationResult>>` theo `chapterId`) dùng chung qua Riverpod giữa `ReaderScreen` và `RealQueueExecutor`; trước khi gọi AI trong `RealQueueExecutor` và `ReaderScreen`, tái kiểm tra DB + join vào Future đang chạy nếu trùng `chapterId`.
- **Cách tự động kiểm thử:** Unit test với fake `TranslationEngine` có `Completer` + bộ đếm `callCount`: gọi song song `Reader` flow và `RealQueueExecutor.execute` trên cùng `chapterId`, assert `callCount == 1` và DB có 1 bản dịch hợp lệ.

### CON-02 — Bấm nút Dịch AI 2 lần liên tiếp (Double-tap) trên Reader / Dịch giới thiệu / Đồng bộ TOC
- **Điều kiện:** Đang mở chương nguồn Trung chưa dịch trong `ReaderScreen` (hoặc trang Chi tiết truyện).
- **Các bước:** Chạm nhanh 2 lần liên tiếp trong vòng < 30ms vào nút Dịch AI (`Icons.translate`) hoặc nút "Dịch giới thiệu" hoặc nút làm mới TOC.
- **Kết quả đúng:** Chỉ 1 request AI / mạng được gửi đi; lần chạm thứ 2 bị chặn ngay lập tức.
- **Dữ liệu SQLite:** `translations`, `glossary_terms`, `chapters`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `ReaderScreen._translateCurrentChapter` (`lib/ui/reader/reader_screen.dart:302-323`): kiểm tra `_translating` ở dòng 302, nhưng `await ref.read(secureAiKeyStoreProvider).loadActiveConfig()` ở dòng 307 **trước khi** đặt `_translating = true` ở dòng 323! Hai cú chạm nhanh cùng lọt qua dòng 302 và gửi 2 request AI trả phí.
  - Lỗi y hệt tại `BookDetailScreen._translateIntroOnDemand` (`lib/ui/book_detail/book_detail_screen.dart:93-115`), `BookDetailScreen._syncTocFromSource` (`lib/ui/book_detail/book_detail_screen.dart:154-185`) và `ReaderScreen._promptAndRetranslateParagraph` (`lib/ui/reader/reader_screen.dart:792-851`).
- **Mức độ:** **P0**
- **Cách xử lý:** Đặt cờ khóa đồng bộ (`_translating = true` / `_translatingIntro = true` / `_syncingToc = true`) **ngay trước `await` đầu tiên** trong khối `try { ... } finally { ... }`.
- **Cách tự động kiểm thử:** Widget test bơm `ReaderScreen` với `SecretStore` giả có delay 50ms + `FakeTranslationEngine` đếm số lần gọi; tap nút dịch 2 lần liên tiếp cách nhau 5ms → assert `callCount == 1`.

### CON-03 — Chuyển chương liên tục (Rapid Chapter Switching) & chuyển chương khi đang dịch
- **Điều kiện:** Truyện có ≥ 5 chương, nguồn có độ trễ mạng biến thiên (Chương 2 chậm 800ms, Chương 3 nhanh 100ms).
- **Các bước:**
  1. Từ Chương 1, bấm "Chương sau" nhanh 2 lần (Ch1 → Ch2 → Ch3).
  2. Hoặc bấm Dịch AI ở Chương 1, trong lúc đang stream SSE thì bấm sang Chương 2.
- **Kết quả đúng:** Màn hình luôn hiển thị Chương 3 (hoặc Chương 2); response cũ của Chương 2 bị hủy bỏ không ghi đè UI hay `reading_progress`. Khi Chương 1 dịch xong trong nền, kết quả lưu DB cho Chương 1 nhưng **không** ghi đè text đang đọc của Chương 2 và **không** kéo người đọc quay lại Chương 1.
- **Dữ liệu SQLite:** `reading_progress(book_id, chapter_id, scroll_percent, scroll_offset, updated_at)`, `books(last_read_chapter_idx, last_read_at)`, `translations`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `ReaderScreen._loadChapter` (`lib/ui/reader/reader_screen.dart:195-296`): không có bộ đếm thế hệ (`_loadToken`). Response chậm của Chương 2 hoàn thành sau Chương 3 sẽ gọi `repo.saveReadingProgress(..., chapterId: ch2)` (dòng 267) và `setState(() { _activeChapterId = ch2; ... })` (dòng 279) → màn hình nhảy ngược về Chương 2 và ghi đè tiến độ đọc trong SQLite!
  - `ReaderScreen._translateCurrentChapter` (`lib/ui/reader/reader_screen.dart:354-379`): `onStreamPreview` không kiểm tra `_activeChapterId == content.chapter.id` nên text stream của Ch1 đè lên màn hình Ch2; khi dịch xong dòng 378 gọi `await _loadChapter(content.chapter.id)` kéo người đọc giật ngược về Ch1!
- **Mức độ:** **P0**
- **Cách xử lý:** Thêm `int _loadGeneration = 0;` trong `_ReaderScreenState`; mỗi `_loadChapter` tăng thế hệ và bỏ qua mọi `saveReadingProgress` / `setState` nếu `gen != _loadGeneration`. Trong `_translateCurrentChapter`, kiểm tra `_activeChapterId == targetChapterId` trước khi cập nhật `_streamingPreviewText` và trước khi gọi `_loadChapter`.
- **Cách tự động kiểm thử:** Widget test với `SourceHttpClient` mock trả Ch2 sau 300ms, Ch3 sau 20ms: bấm chuyển Ch1→Ch2→Ch3, đợi settle → assert UI hiển thị Ch3 và `reading_progress.chapter_id == ch3`.

### CON-04 — Xóa truyện / Đổi nguồn / Xóa phiên hàng đợi trong khi đang tải hoặc đang dịch
- **Điều kiện:** Đang chạy `DownloadQueueWorker` dịch chương của truyện A (hoặc `ReaderScreen` đang dịch chương của truyện A).
- **Các bước:**
  1. Người dùng vào `BookDetailScreen` → "Đổi nguồn truyện" (`bindPendingBook` xóa toàn bộ `chapters` của truyện A tại `book_repository.dart:335-340`), hoặc xóa phiên hàng đợi trong `DownloadQueueScreen` (`deleteQueueSession` tại `download_queue_screen.dart:322-330`), hoặc xóa truyện khỏi tủ (`removeFromShelf`) trong khi `ReaderScreen` đang đóng.
- **Kết quả đúng:** Hàng đợi dừng an toàn, không crash `FOREIGN KEY constraint failed`, không ghi đè bản ghi đã xóa, không phục sinh truyện đã xóa khỏi tủ (`in_history = 1`).
- **Dữ liệu SQLite:** `books(in_history, in_bookmark)`, `chapters` (`ON DELETE CASCADE` sang `chapter_raw`, `translations`, `download_queue`), `reading_progress`, `queue_sessions`, `download_queue`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `BookRepository.bindPendingBook` (`lib/core/storage/book_repository.dart:334-345`) xóa `chapters` nhưng không kiểm tra/tạm dừng hàng đợi đang dịch chương của `bookId`. Khi AI trả về sau vài giây, `saveTranslation` (`book_repository.dart:901`) cố `INSERT INTO translations` với `chapter_id` đã bị xóa → crash `FOREIGN KEY constraint failed`!
  - `DownloadQueueScreen` (`lib/ui/settings/download_queue_screen.dart:322-330`): nút Xóa phiên gọi trực tiếp `deleteQueueSession(s.id)` mà **không** dừng `_activeWorker` nếu `_runningSessionId == s.id` → worker tiếp tục chạy và gọi AI lãng phí token cho phiên đã xóa!
  - `ReaderScreen.dispose` (`lib/ui/reader/reader_screen.dart:72`) gọi fire-and-forget `_persistCurrentScroll(force: true)` → `saveReadingProgress` (`book_repository.dart:545-552`) đặt `in_history = 1` ngay cả khi người dùng vừa bấm "Xóa khỏi Tủ Truyện".
- **Mức độ:** **P0**
- **Cách xử lý:** (1) Trước khi `deleteQueueSession`, nếu session đang chạy thì gọi `requestPause()` (và vô hiệu hóa nút xóa khi đang chạy hoặc chờ dừng); (2) trong `saveTranslation` & `saveChapterRaw`, kiểm tra `chapters` còn tồn tại trong transaction trước khi insert (tránh FK crash); (3) `saveReadingProgress` không bật lại `in_history` nếu sách vừa bị xóa hoặc tách cờ cập nhật `in_history` chỉ khi mở đọc chủ động, không chạy ở `dispose()`.
- **Cách tự động kiểm thử:** Unit test xóa `chapters` giữa lúc mock AI đang `Completer.future`, sau đó complete → assert `saveTranslation` trả về an toàn (không ném FK exception) và DB sạch. Test xóa session đang chạy → worker dừng sau item hiện tại.

### CON-05 — Mở 2 cửa sổ ứng dụng Windows cùng lúc (hoặc Android UI + WorkManager Isolate chạy song song)
- **Điều kiện:** Trên Windows: chạy 2 tiến trình `open_novel_ai.exe` cùng mở chung `open_novel_ai.db`. Hoặc trên Android: bấm "Chạy nền" (WorkManager isolate `singleInstance: false`) rồi bấm tiếp "Chạy" trên UI chính cho cùng phiên hàng đợi.
- **Các bước:**
  1. Cửa sổ 1 (hoặc WorkManager isolate) bắt đầu chạy hàng đợi ghi vào `download_queue`, `chapter_raw`, `translations`.
  2. Cửa sổ 2 (hoặc UI chính) đọc/ghi `reading_progress`, `books`, hoặc bấm chạy cùng session.
- **Kết quả đúng:** Không ném `SQLITE_BUSY` ("database is locked"); hai tiến trình/isolate không được phép dịch trùng cùng 1 `download_queue` item; SQLite chạy `WAL` + `busy_timeout >= 5000ms` + cơ chế claim hàng đợi nguyên tử (`UPDATE ... WHERE id = ? AND status = 'pending'`).
- **Dữ liệu SQLite:** Toàn bộ tệp `open_novel_ai.db`, đặc biệt `download_queue(status, updated_at)`, `queue_sessions(used_tokens)`, `translations`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `AppDatabase` (`lib/core/storage/app_database.dart:24-75`): `onConfigure` chỉ chạy `PRAGMA foreign_keys = ON;`. **Thiếu `PRAGMA busy_timeout = 5000;`** và **thiếu `PRAGMA journal_mode = WAL;`**. Hai kết nối ghi đồng thời ném ngay `SQLITE_BUSY`!
  - `DownloadQueueWorker.runSession` (`lib/workers/download_queue_worker.dart:262-267`) reset mọi item `status IN ('running', 'paused')` về `'pending'` ngay khi khởi động, và `openNovelWorkmanagerDispatcher` (`lib/workers/notification_service.dart:161-190`) chạy trong isolate độc lập → bấm "Chạy nền" + "Chạy" trên `DownloadQueueScreen` (`download_queue_screen.dart:243-270`) khiến **2 worker chạy song song cùng 1 session, reset item của nhau và gọi AI 2 lần cho cùng chương**!
- **Mức độ:** **P0**
- **Cách xử lý:**
  1. Thêm `PRAGMA busy_timeout = 5000;` (và `PRAGMA journal_mode = WAL;` trên DB file thật, bỏ qua với `:memory:`) trong `AppDatabase.onConfigure` *(lưu ý: không đổi schema DB, chỉ PRAGMA kết nối)*.
  2. Trong `DownloadQueueWorker`: chỉ thu hồi item `running` bị kẹt nếu `updated_at < now - staleThreshold` (ví dụ 5 phút) thay vì reset mù quáng, và dùng atomic claim `UPDATE download_queue SET status = 'running', updated_at = ? WHERE id = ? AND status = 'pending'` kiểm tra `affectedRows == 1` trước khi gọi `executor`.
  3. Trên `DownloadQueueScreen`: kiểm tra session đã có `runningCount > 0` mới đây hoặc đang chạy trên coordinator trước khi cho phép bấm song song.
- **Cách tự động kiểm thử:** Integration test trên SQLite file tạm mở 2 kết nối (`singleInstance: false`), chạy 2 `DownloadQueueWorker` song song trên cùng `sessionId` → assert không lỗi `SQLITE_BUSY`, tổng `executorCallCount == số chương` (không dịch trùng).

### CON-06 — Khôi phục Backup JSON trong khi hàng đợi tải/dịch đang chạy
- **Điều kiện:** Một phiên `DownloadQueueWorker` đang chạy dịch nền. Người dùng vào `Cài Đặt → Sao lưu & Khôi phục` và dán JSON bấm "Khôi phục dữ liệu".
- **Các bước:**
  1. Khởi chạy hàng đợi ở `DownloadQueueScreen`.
  2. Quay lại `BackupRestoreScreen` và bấm "Khôi phục dữ liệu".
- **Kết quả đúng:** Hệ thống chặn khôi phục (hoặc yêu cầu tạm dừng hàng đợi trước khi khôi phục) để tránh tranh chấp ghi transaction và ghi đè chéo `sources`/`books`/`glossary_terms`.
- **Dữ liệu SQLite:** `source_repos`, `sources`, `books`, `reading_progress`, `glossary_terms`, `replace_rules`, `app_settings`, `download_queue`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `BackupRestoreScreen._restoreFromJson` (`lib/ui/settings/backup_restore_screen.dart:56-90`) gọi thẳng `BackupService.importBackup(db, raw)` mà không kiểm tra `ref.read(queueCoordinatorProvider).isRunning`. Kết hợp với `ConflictAlgorithm.replace` trên `sources` (`backup_service.dart:171`), việc restore giữa lúc queue chạy vừa có thể đặt `books.source_id = NULL` khiến queue fail hàng loạt, vừa gây `SQLITE_BUSY`!
- **Mức độ:** **P0**
- **Cách xử lý:** Kiểm tra `queueCoordinatorProvider.isRunning` (và kiểm tra `download_queue` có mục `running` mới cập nhật) trong `BackupRestoreScreen._restoreFromJson`: nếu đang chạy, hiển thị cảnh báo yêu cầu bấm "Tạm dừng hàng đợi" trước khi khôi phục *(hành vi người dùng nhìn thấy — sẽ xác nhận với người dùng ở GĐ 2)*.
- **Cách tự động kiểm thử:** Widget/unit test giả lập `coordinator.isRunning == true`, gọi restore → bị chặn an toàn, DB không bị thay đổi nửa vời.

### CON-07 — Lưu vị trí đọc ghi đè nhau (Scroll + Dispose + Đổi chương + Đồng bộ TOC)
- **Điều kiện:** Người dùng cuộn nhanh trong `ReaderScreen`, đổi chương, hoặc bật Bookmark/đọc chương 1 trong lúc `BookDetailScreen` đang đồng bộ TOC 50 trang.
- **Các bước:**
  1. Cuộn Chương 1 xuống 80% → trong vòng <2s bấm sang Chương 2 → thoát màn đọc.
  2. Mở `BookDetailScreen` của truyện 50 trang TOC; trang 1 vừa tải xong, người dùng bấm Đánh dấu (Bookmark) và mở đọc Chương 1 trong khi trang 2..50 vẫn đang tải nền.
- **Kết quả đúng:** Tiến độ lưu phản ánh đúng vị trí mới nhất của chương hiện tại; đồng bộ TOC không bao giờ ghi đè `in_bookmark`, `in_history`, `notify_enabled`, `last_read_chapter_idx`.
- **Dữ liệu SQLite:** `reading_progress(scroll_percent, scroll_offset, chapter_id, updated_at)`, `books(in_history, in_bookmark, notify_enabled, last_read_chapter_idx, last_read_at)`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `SourceService.syncBookDetailAndToc` (`lib/core/source/source_service.dart:364-396`): đóng gói biến `book` chụp **trước khi bắt đầu tải mạng** và gọi `bookRepo.upsertBook(updatedBook)` sau mỗi trang TOC. Mọi thao tác Bookmark / Notify / Đọc chương mới trong lúc TOC đang đồng bộ bị **ghi đè quay ngược về giá trị cũ**!
  - `ReaderScreen._persistCurrentScroll` (`lib/ui/reader/reader_screen.dart:117-137`) không hủy/tuần tự hóa với `_loadChapter` (`line 267`) nên lệnh lưu cũ có thể hoàn tất sau lệnh lưu chương mới.
  - `BookDetailScreen._syncTocFromSource` (`lib/ui/book_detail/book_detail_screen.dart:195-197`) gọi `onProgress: (_) { if (mounted) _load(); }` không chống chồng chéo (bắn tới 50 `_load()` song song).
- **Mức độ:** **P0** (mất bookmark & tiến độ đọc)
- **Cách xử lý:** Trong `SourceService.syncBookDetailAndToc`, gọi `bookRepo.upsertBookPreservingState(...)` (hoặc đọc lại `getBook(book.id)` mới nhất trong DB trước khi update metadata); trong `ReaderScreen`, gắn `_loadGeneration` và kiểm tra trước mọi ghi `saveReadingProgress`.
- **Cách tự động kiểm thử:** Unit test giả lập TOC 2 trang có callback đổi `toggleBookmark(id, true)` & `saveReadingProgress(idx: 3)` giữa trang 1 và trang 2 → sau khi sync xong, assert `inBookmark == true` và `lastReadChapterIdx == 3`.

---

## 2. Nhóm Hai người chung 1 tài khoản / 2 thiết bị (Chưa có đồng bộ)

### 2.1. Hành vi thực tế hiện tại `[Đã xác minh]`
OpenNovelAI là ứng dụng **100% Local-First, không có tài khoản, không có máy chủ trung tâm**. Hai thiết bị (ví dụ Android + Windows, hoặc 2 người dùng chung 1 API Key) hoạt động hoàn toàn độc lập, chỉ chuyển dữ liệu thủ công qua `Cài Đặt → Sao lưu & Khôi phục` (`BackupService`, `lib/core/storage/backup_service.dart`).

Các rủi ro và hỏng hóc thực tế khi chuyển dữ liệu giữa 2 thiết bị hiện nay:

| Mã số | Kịch bản 2 thiết bị / chung API Key | Hành vi thực tế hiện tại (`file:dòng`) | Mức độ |
|---|---|---|---|
| **SYNC-01** | Xuất Backup từ Android sang Windows đã có sẵn 1 số truyện cùng nguồn | `BackupService.importBackup` (`backup_service.dart:171`) dùng `ConflictAlgorithm.replace` trên `sources` → kích hoạt `ON DELETE SET NULL` làm mọi truyện cục bộ không có trong backup bị mất `source_id`. Với truyện đã có sẵn trên máy đích nhưng khác `books.id` (vì `bookId` sinh bằng `url.hashCode` ngẫu nhiên theo phiên tại `explore_screen.dart:24`, `search_screen.dart:118`!), `txn.insert('books', ..., ignore)` (`backup_service.dart:252`) bỏ qua ngầm → khi chèn `reading_progress`/`glossary_terms` theo `book_id` cũ lập tức **crash `FOREIGN KEY constraint failed` và rollback toàn bộ restore!** `[Đã xác minh]` | **P0** |
| **SYNC-02** | Khôi phục Backup đè lên thiết bị đang có dữ liệu mới hơn | `BackupService.importBackup` (`backup_service.dart:243-277`) ghi đè mù quáng `last_read_chapter_idx`, `in_bookmark`, `reading_progress` bằng bản trong file JSON kể cả khi file backup cũ hơn tiến độ hiện tại; đồng thời hardcode `'chapter_id': null` (`backup_service.dart:270`) làm mất liên kết chương đang đọc dù thiết bị đã tải sẵn chương đó! `[Đã xác minh]` | **P0** |
| **SYNC-03** | Chuyển dữ liệu sang máy 2: nội dung chương đã tải/dịch & API Key có đi theo không? | `BackupService.exportBackup` (`backup_service.dart:78-119`) chỉ xuất metadata (`source_repos`, `sources`, `books`, `reading_progress`, `glossary_terms`, `replace_rules`, `app_settings`). **Không xuất** `chapters`, `chapter_raw`, `translations` (giữ nhẹ & không vi phạm bản quyền) và **không xuất** API Key / Cookie Cloudflare (đúng luật bảo mật). Người dùng phải nhập lại API Key & tải/dịch lại chương trên máy 2 (tốn thêm tiền API nếu dịch lại các chương đã dịch ở máy 1). `[Đã xác minh]` | **P2** (đúng thiết kế bảo mật, cần ghi rõ trên UI) |
| **SYNC-04** | Hai người dùng chung 1 API Key Gemini/DeepSeek trên 2 máy chạy hàng đợi cùng lúc | Vì mỗi máy giữ `queue_sessions.used_tokens` cục bộ riêng, tổng lượt gọi vượt RPM/RPD của chung 1 API Key → cả 2 máy đồng loạt gặp HTTP 429; và do `RealQueueExecutor` không map AI 429 sang `QueueRateLimitException` (`queue_executor.dart:109-121`), hàng đợi fail hàng loạt mà không backoff. `[Đã xác minh]` | **P1** (liên thông với `AI-01`) |

### 2.2. Đề xuất thiết kế xử lý xung đột (CHỈ đề xuất để người dùng quyết định — KHÔNG tự xây server/tài khoản)
Nếu sau này muốn cải thiện chuyển dữ liệu giữa 2 thiết bị (qua file Backup JSON / đồng bộ file đám mây tự quản như Google Drive / Syncthing / WebDAV mà vẫn giữ nguyên triết lý 0 máy chủ riêng):
1. **Định danh ổn định xuyên thiết bị (bắt buộc làm ngay ở GĐ 2 trong P0):** Thay `url.hashCode` bằng **SHA-256 rút gọn (16 ký tự hex)** của `(source_id, normalized_url)` cho `books.id` và `(book_id, chapter_url)` cho `chapters.id` → cùng 1 truyện trên Android và Windows luôn có chung `id`.
2. **Chính sách gộp xung đột khi Import Backup (đề xuất cho người dùng chọn):**
   - **Tùy chọn A — Gộp thông minh (Merge, khuyên dùng):**
     - `books` & `reading_progress`: giữ bản có `updated_at` / `last_read_at` mới hơn (hoặc `max(last_read_chapter_idx)` nếu cùng nguồn), **giữ nguyên** `chapter_id` cục bộ nếu `book_id` và `chapter_id` vẫn tồn tại.
     - `sources` / `source_repos`: `UPDATE` trước rồi mới `INSERT` (tuyệt đối không `INSERT OR REPLACE` để không mất `books.source_id`).
     - `glossary_terms`: gộp theo `(book_id, src)`, ưu tiên bản `locked = 1`.
     - `replace_rules`: gộp theo `(scope, book_id, pattern)`, không xóa rule cục bộ.
   - **Tùy chọn B — Ghi đè toàn bộ (Overwrite):** người dùng chọn chủ động khi muốn đưa máy mới về y hệt bản sao lưu (vẫn không làm vỡ FK hay mất `books.source_id`).

---

## 3. Nhóm Mạng và Nguồn (Network & Sources)

### NET-01 — Cập nhật / Tái nhập JSON nguồn hiện có làm mất sạch liên kết `books.source_id`
- **Điều kiện:** Đã có nguồn `src_demo` và 10 truyện trên Tủ Truyện trỏ tới `source_id = 'src_demo'`.
- **Các bước:** Vào `Kho nguồn truyện` → nhập lại JSON/URL chứa `id: 'src_demo'` (ví dụ bản cập nhật sửa CSS selector mới).
- **Kết quả đúng:** Cập nhật `rule_json`, `version`, `mirror_urls_json` của `src_demo`; giữ nguyên `books.source_id = 'src_demo'` cho toàn bộ 10 truyện.
- **Dữ liệu SQLite:** `source_repos`, `sources`, `books(source_id)`, `explore_cache`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `SourceRepoManager.importFromJsonString` (`lib/core/parser/source_repo_manager.dart:335-353`) dùng `ConflictAlgorithm.replace` cho cả `source_repos` và `sources`. Với `PRAGMA foreign_keys = ON` và `books.source_id REFERENCES sources(id) ON DELETE SET NULL` (`app_database.dart:119`), `INSERT OR REPLACE` xóa dòng cũ trước khi chèn dòng mới → **toàn bộ 10 truyện bị set `books.source_id = NULL`** và vỡ hoàn toàn ("Truyện chưa gắn nguồn để tải chương")!
- **Mức độ:** **P0**
- **Cách xử lý:** Thay `ConflictAlgorithm.replace` bằng `UPDATE ... WHERE id = ?; if (updated == 0) INSERT ...` cho cả `source_repos` và `sources` trong `SourceRepoManager.importFromJsonString` và `BackupService.importBackup`.
- **Cách tự động kiểm thử:** Unit test tạo nguồn `s1` + sách `b1(source_id='s1')` → gọi lại `importFromJsonString` với `s1` v2 → assert `getBook('b1').sourceId == 's1'` và `rule_json` đã cập nhật.

### NET-02 — Tải lại nội dung gốc chương đã dịch làm hạ cấp `content_status` từ `translated` xuống `raw`
- **Điều kiện:** Chương 1 đã tải & dịch AI (`chapters.content_status = 'translated'`, có dòng trong `translations`).
- **Các bước:** Người dùng bấm "Thử tải lại chương" (`_loadChapter(..., forceFetch: true)`) hoặc gọi `fetchAndSaveChapter`.
- **Kết quả đúng:** Cập nhật `chapter_raw` và `raw_hash`. Nếu `raw_hash` không đổi và đã có `translations`, giữ nguyên `content_status = 'translated'`; nếu `raw_hash` thay đổi (tác giả sửa chương), đánh dấu `content_status = 'stale'` (đúng `SPEC.md` mục 3.2) để người đọc biết bản gốc đã thay đổi mà không mất bản dịch cũ.
- **Dữ liệu SQLite:** `chapter_raw(raw_text, fetched_at)`, `chapters(raw_hash, content_status)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `BookRepository.saveChapterRaw` (`lib/core/storage/book_repository.dart:417-436`) luôn chạy `UPDATE chapters SET raw_hash = ?, content_status = 'raw'` vô điều kiện! Hậu quả: hàng đợi `enqueueBookChapters(action: 'translate')` (`queue_executor.dart:161`) lọc `c.contentStatus != 'translated'` → đưa chương đã dịch vào dịch lại lần nữa (tốn tiền AI vô ích!).
- **Mức độ:** **P1**
- **Cách xử lý:** Trong `saveChapterRaw`, kiểm tra bản dịch tồn tại trong `translations` & so sánh `raw_hash` cũ: giữ `'translated'` nếu hash không đổi, chuyển `'stale'` nếu hash đổi và đã có bản dịch, ngược lại đặt `'raw'`.
- **Cách tự động kiểm thử:** Unit test lưu `raw` + `saveTranslation` (`content_status == 'translated'`), sau đó gọi lại `saveChapterRaw` với cùng `rawHash` → assert `content_status == 'translated'`; gọi với `rawHash` khác → assert `content_status == 'stale'`.

### NET-03 — Nguồn đổi thứ tự / chèn / xóa chương trong mục lục (TOC)
- **Điều kiện:** Truyện đã đồng bộ 100 chương (`idx` 1..100). Nguồn web chèn thêm "Chương 0: Lời mở đầu" ở đầu TOC (đẩy toàn bộ chương cũ tăng `idx` lên +1) hoặc sửa tiêu đề chương 50 hoặc xóa chương lỗi.
- **Các bước:** Mở `BookDetailScreen` và bấm "Cập nhật mục lục".
- **Kết quả đúng:** Chương cũ không mất `chapter_raw`/`translations` (giữ khóa `UNIQUE(book_id, url)`), nhưng `idx` và `title` của chương đã tồn tại được đồng bộ lại nhất quán, không phát sinh 2 chương trùng `idx`.
- **Dữ liệu SQLite:** `chapters(id, book_id, idx, title, url)`, `books(total_chapters)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `BookRepository.upsertChapters` (`lib/core/storage/book_repository.dart:382-415`) dùng `ConflictAlgorithm.ignore`. Khi nguồn chèn Chương 0 (`idx = 1`), Chương 0 được chèn với `idx = 1`, còn Chương 1 cũ (cùng URL) bị bỏ qua và vẫn giữ `idx = 1` → **hai chương cùng `idx = 1`**, phá vỡ thứ tự và logic tìm `lastReadChapterIdx` ở `BookDetailScreen._openPrimaryChapter` (`book_detail_screen.dart:262`). Ngoài ra tiêu đề chương bị sửa trên nguồn không bao giờ được cập nhật.
- **Mức độ:** **P1**
- **Cách xử lý:** Trong `upsertChapters`, với chương đã tồn tại theo `(book_id, url)` thực hiện `UPDATE chapters SET idx = ?, title = ? WHERE book_id = ? AND url = ?` (giữ nguyên `id`, `raw_hash`, `content_status` để không kích hoạt `ON DELETE CASCADE` mất `translations`).
- **Cách tự động kiểm thử:** Unit test chèn Ch1 (`idx=1`), Ch2 (`idx=2`), lưu translation cho Ch1; sau đó sync TOC mới có Ch0 (`idx=1`), Ch1 (`idx=2`), Ch2 (`idx=3`) → assert `idx` là 1, 2, 3 không trùng và translation của Ch1 còn nguyên.

### NET-04 — Nguồn đổi HTML / sai bảng mã / mạng đứt giữa chừng / timeout / Cloudflare 403/503
- **Điều kiện:**
  - (a) Web đổi cấu trúc HTML khiến `content_selector` khớp rỗng.
  - (b) Trang nguồn khai báo thiếu charset nhưng trả bytes `GB18030` hoặc UTF-8 bị cắt cụt giữa chừng.
  - (c) Nguồn chính timeout / 502 / 504, có `mirror_urls`.
  - (d) Nguồn trả 403 kèm `cf-mitigated: challenge` hoặc HTML `<title>Just a moment...</title>`.
- **Các bước:** Gọi `SourceService.fetchChapterContent` / `fetchBookDetailAndToc` với từng kịch bản mock.
- **Kết quả đúng:** (a) Báo lỗi rõ ràng, không lưu `chapter_raw` rỗng; (b) giải mã đúng không crash; (c) tự chuyển sang mirror dự phòng; (d) ném `CloudflareBlockedException` mở xác minh thủ công, không báo nhầm trên HTTP 200.
- **Dữ liệu SQLite:** `chapter_raw` (không ghi đè rỗng), `sources(health_status)`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - (a) `fetchAndSaveChapter` (`source_service.dart:460-476`) đã chặn `rawText.trim().isEmpty` (TỐT).
  - (b) `HtmlRuleParser.decodeHtmlBytes` (`html_rule_parser.dart:91-101`): khi `charset == 'auto'` và header/meta không ghi `gbk/gb18030`, mặc định `utf8.decode(allowMalformed: true)` → chữ Hán GBK biến thành chuỗi `` rồi đem gửi AI dịch (tốn tiền dịch rác!). Tuy nhiên đây là giới hạn chung nếu web không ghi meta charset và nguồn không khai báo `charset: gb18030`. Điểm yếu thật trong code: `SourceHttpClient.fetch` (`source_http_client.dart:80-108`) không kiểm tra scheme URL (nếu `base_url` hoặc `mirror_urls` sai cú pháp sẽ ném `FormatException` không bọc trong `SourceFetchException`, hoặc cho phép scheme lạ), và không giới hạn kích thước phản hồi (tải nhầm file binary 100MB gây OOM).
  - (c) `SourceHttpClient.fetch` (`source_http_client.dart:138-163`) đã fallback mirror khi `DioException` hoặc 502/504, **nhưng không fallback mirror khi nguồn chính trả 403/404/500/503 non-Cloudflare**.
  - (d) `isCloudflareChallenge` (`html_rule_parser.dart:72-88`) kiểm tra đúng 403/503 (TỐT).
- **Mức độ:** **P1**
- **Cách xử lý:** Validate scheme `http/https` và bắt `FormatException` URI trong `SourceHttpClient.fetch` & `SourceRepoManager.importFromJsonString`; giới hạn kích thước HTML response (ví dụ tối đa 10 MB); phát hiện tỷ lệ ký tự lỗi `U+FFFD` > 10% khi `charset == 'auto'` để thử fallback giải mã `gbk`.
- **Cách tự động kiểm thử:** Unit test với bytes GBK không có `<meta charset>`, URL lỗi cú pháp/scheme `file://`, và response vượt ngưỡng kích thước.

---

## 4. Nhóm AI & Bảo vệ Chi phí Token

### AI-01 — Hàng đợi nền gặp HTTP 429 (hết quota) hoặc lỗi mạng 5xx khi gọi AI
- **Điều kiện:** Chạy `DownloadQueueWorker` với `RealQueueExecutor` (`action = 'translate'`). Nhà cung cấp AI trả HTTP 429 (rate limit) hoặc 503 / timeout.
- **Các bước:** Bắt đầu phiên dịch 20 chương; chương 2 gặp HTTP 429 từ Gemini/DeepSeek.
- **Kết quả đúng:** Map `AiEngineException(statusCode: 429)` sang `QueueRateLimitException` (kích hoạt exponential backoff & retry) và lỗi mạng/5xx sang `QueueTransientException`; nếu 401/403 (sai key) hoặc 404 (model bị ngừng) thì **dừng toàn bộ phiên ngay lập tức** thay vì thử và fail cả 19 chương còn lại!
- **Dữ liệu SQLite:** `download_queue(status, attempts, error, updated_at)`, `queue_sessions(used_tokens)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `RealQueueExecutor.execute` (`lib/workers/queue_executor.dart:109-121`) gọi `pipeline.translateChapter(...)` **không hề có `try/catch` cho `AiEngineException`!** Mọi lỗi AI (kể cả HTTP 429 và 503/timeout) rơi vào `catch (e)` chung tại `download_queue_worker.dart:456`, đánh dấu `failed` ngay ở lần thử 1 mà **không backoff/retry**, rồi tiếp tục đâm đầu gọi tiếp 18 chương sau khi API Key sai (401) hoặc hết quota ngày!
- **Mức độ:** **P0**
- **Cách xử lý:** Trong `RealQueueExecutor.execute`: bọc `pipeline.translateChapter` để map 429 → `QueueRateLimitException`, 5xx/timeout/connectionError → `QueueTransientException`, và tạo `QueueFatalException` cho 401/403/404 (model bị ngừng / key sai) để `DownloadQueueWorker` dừng phiên ngay, giữ các chương chưa chạy ở trạng thái `pending`.
- **Cách tự động kiểm thử:** Unit test `DownloadQueueWorker` + `RealQueueExecutor` với fake engine ném `AiEngineException(statusCode: 429)` 1 lần rồi thành công → assert retry có backoff và thành công; ném 401 ở chương 1 trong 5 chương → assert dừng phiên ngay, chỉ gọi engine đúng 1 lần, 4 chương còn lại vẫn `pending`.

### AI-02 — Model mặc định Onboarding (`gemini-3.5-flash`) đã bị đánh dấu Deprecated & đắt gấp 3–5 lần
- **Điều kiện:** Người dùng mới cài app lần đầu, mở `Thiết lập AI (BYOK)`, dán Gemini API Key và bấm Lưu (không sửa tên model).
- **Các bước:** Mở `AiOnboardingScreen` → chọn mặc định Google Gemini → kiểm tra model điền sẵn.
- **Kết quả đúng:** Model mặc định phải là model đang hoạt động (active), có Free Tier và tối ưu chi phí theo `ModelCatalog.builtInDefault` (`gemini-3.5-flash-lite`), không dùng model đã deprecated!
- **Dữ liệu SQLite / SecureStorage:** `open_novel_ai.model.gemini` trong `flutter_secure_storage`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `AiProviderPreset.onboardingPresets.first` (`lib/core/ai/translation_engine.dart:34`) vẫn hardcode `defaultModel: 'gemini-3.5-flash'` (và OpenRouter dòng 49 dùng `'google/gemini-3.5-flash'`), TRONG KHI ngay trong `lib/core/ai/model_catalog_service.dart:146-152` lại ghi rõ: `Gemini 3.5 Flash (Deprecated -> 3.6 Flash) — Deprecated 19/05/2026`, giá `$1.50/$7.50` so với `gemini-3.5-flash-lite` giá `$0.30/$2.50`! Người dùng mới dán key sẽ mặc định dùng model deprecated và trả đắt gấp 3–5 lần.
- **Mức độ:** **P0** (mâu thuẫn trực tiếp trong code, gây tốn tiền API ngoài ý muốn — *lưu ý: đổi model mặc định là hành vi người dùng thấy, sẽ hỏi xác nhận trước khi sửa ở GĐ 2*).
- **Cách xử lý:** Đổi `defaultModel` của Gemini preset sang `'gemini-3.5-flash-lite'` (và OpenRouter sang `'google/gemini-3.5-flash-lite'`) khớp với đầu bảng `ModelCatalog.builtInDefault`.
- **Cách tự động kiểm thử:** Unit test xác minh mọi `defaultModel` trong `AiProviderPreset.onboardingPresets` tồn tại trong `ModelCatalog.builtInDefault` và không chứa nhãn `Deprecated`.

### AI-03 — Dịch trực tiếp (SSE Streaming) ghi `tokens_in = 0, tokens_out = 0` → Sai thống kê chi phí
- **Điều kiện:** Người dùng dịch chương từ `ReaderScreen` bằng Gemini / OpenAI-compatible qua `translateWithStream`.
- **Các bước:** Bấm Dịch AI chương trên `ReaderScreen` → mở `Cài Đặt → Thống kê Token & Chi phí AI`.
- **Kết quả đúng:** Ghi nhận chính xác `tokens_in`, `tokens_out` trả về từ API (hoặc ước tính fallback có ghi chú nếu provider không hỗ trợ `usage` trong stream).
- **Dữ liệu SQLite:** `translations(tokens_in, tokens_out)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `OpenAiCompatibleEngine.translateWithStream` (`lib/core/ai/openai_compatible_engine.dart:321-334`) gửi `'stream': true` nhưng **không gửi `'stream_options': {'include_usage': true}`**. Theo chuẩn OpenAI-compatible (và Gemini OpenAI endpoint), nếu thiếu `stream_options.include_usage`, server không trả object `usage` ở frame cuối → `tokensIn = 0`, `tokensOut = 0` lưu vào `translations`!
- **Mức độ:** **P1**
- **Cách xử lý:** Bổ sung `'stream_options': {'include_usage': true}` vào request body của `translateWithStream` (chú ý xử lý an toàn nếu proxy/Ollama trả 400 không hiểu field này — chỉ gửi cho các provider cloud chuẩn hoặc fallback không kèm `stream_options`).
- **Cách tự động kiểm thử:** Unit test kiểm tra payload JSON gửi lên Dio trong `translateWithStream` có `stream_options.include_usage == true` và parse đúng `usage` từ frame SSE cuối cùng.

### AI-04 — Chi phí rò rỉ khi dịch lại đoạn lỗi / chunk lỗi giữa chừng / AI từ chối (`content_filter`)
- **Điều kiện:**
  - (a) Chương dài 3 chunk: Chunk 1 thành công (tốn 5.000 token), Chunk 2 gặp lỗi mạng/429 ném exception.
  - (b) AI từ chối nội dung (`finish_reason == 'content_filter'` hoặc `'safety'`) trả về 0/30 đoạn.
  - (c) Tiêu đề chương còn 1 chữ Hán sót nhưng 30 đoạn thân đều sạch.
  - (d) Một đoạn văn duy nhất dài 12.000 ký tự (do trang web không có thẻ `<br>`/`<p>`).
- **Các bước:** Gọi `TranslationPipeline.translateChapter` & `DownloadQueueWorker` với từng trường hợp mock.
- **Kết quả đúng:**
  - (a) Token đã tiêu ở Chunk 1 vẫn phải được cộng vào `queue_sessions.used_tokens` để không vượt trần `max_tokens` khi retry.
  - (b) Khi `finish_reason` là `content_filter` / `safety` / `recitation`, **không** tự động retry toàn bộ 30 đoạn (vì retry gần như chắc chắn bị từ chối tiếp và tốn thêm tiền input) — báo cảnh báo ngay cho người đọc.
  - (c) Nếu chỉ tiêu đề lỗi mà thân sạch, không gửi lại `chunkParagraphs.first` dài hàng trăm chữ chỉ để sửa 1 dòng tiêu đề.
  - (d) Đoạn đơn > `maxCharsPerChunk` được tách mềm theo dấu câu (`。`, `.`, `!`, `?`, `\n`) để không tràn `max_output_tokens`.
- **Dữ liệu SQLite:** `queue_sessions(used_tokens)`, `translations(tokens_in, tokens_out)`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - (a) `DownloadQueueWorker.runSession` (`lib/workers/download_queue_worker.dart:350-385`): chỉ cộng `usedTokens` khi `outcome.succeeded == true`. Khi chunk 2 fail, `tokensUsed` của chunk 1 bị mất trắng khỏi `used_tokens`!
  - (b) `TranslationPipeline.translateChapter` (`lib/core/translator/translation_pipeline.dart:231-249`): không kiểm tra `finishReason == 'content_filter'`/`'safety'` trước khi retry → khi AI từ chối trả về rỗng, `defectiveIndices` chứa **tất cả 30 đoạn** và pipeline lập tức gọi AI lần 2 đốt gấp đôi input token!
  - (c) `translation_pipeline.dart:233-235`: khi `titleIssue.hasIssue` và `defectiveIndices.isEmpty`, gửi lại `[chunkParagraphs.first]` thừa thãi.
  - (d) `TranslationPipeline.splitIntoChunks` (`translation_pipeline.dart:28-49`): không tách đoạn đơn dài > `maxCharsPerChunk`.
- **Mức độ:** **P1**
- **Cách xử lý:** Chặn auto-retry khi `finishReason` thuộc `{content_filter, safety, recitation}` (hoặc khi > 70% đoạn trống kèm `abnormalFinishReason`); ghi nhận `partialTokensUsed` trong exception để `DownloadQueueWorker` cộng vào `queue_sessions.used_tokens`; tách mềm đoạn đơn > `maxCharsPerChunk` theo ranh giới câu.
- **Cách tự động kiểm thử:** Unit test `TranslationPipeline`: (1) `finishReason: 'content_filter'` + 0 đoạn → assert `engine.callCount == 1` và có warning; (2) đoạn 6.000 ký tự có dấu `。` → assert chia thành ≥ 3 chunk; (3) chunk 2 ném lỗi → assert `queue_sessions.used_tokens` vẫn ghi nhận token chunk 1.

---

## 5. Nhóm Thiết bị (Device Lifecycle & OS Constraints)

### DEV-01 — Khởi động lại app làm thay đổi `String.hashCode` → Crash `UNIQUE(source_id, url)` khi mở lại truyện cũ
- **Điều kiện:** Người dùng mở Truyện A từ màn `Khám Phá`, `Xếp Hạng`, hoặc `Tìm Kiếm` (lưu vào `books`). Đóng hẳn app rồi mở lại (hoặc chuyển sang máy khác).
- **Các bước:** Mở lại `Khám Phá` / `Xếp Hạng` / `Tìm Kiếm` và bấm vào đúng Truyện A.
- **Kết quả đúng:** Mở đúng bản ghi Truyện A cũ trong `books`, giữ nguyên lịch sử đọc, chương đã tải và Glossary.
- **Dữ liệu SQLite:** `books(id, source_id, url)` với ràng buộc `UNIQUE(source_id, url)` (`app_database.dart:139`).
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `ExploreScreen.openExploreBook` (`lib/ui/explore/explore_screen.dart:24`) và `SearchScreen._selectItem` (`lib/ui/search/search_screen.dart:118`) tạo khóa chính bằng:
    `final bookId = 'bk_${item.sourceId}_${item.url.hashCode.abs()}';`
  - Trong Dart VM/AOT, `String.hashCode` dùng seed ngẫu nhiên mới mỗi tiến trình. Sau khi tắt mở app, `item.url.hashCode.abs()` ra số **khác hẳn**. `upsertBookPreservingState` (`book_repository.dart:247`) tra `getBook(newBookId)` trả `null` rồi `INSERT INTO books` với cùng `(source_id, url)` → **NÉM `DatabaseException: UNIQUE constraint failed: books.source_id, books.url` — KHÔNG THỂ MỞ LẠI TRUYỆN!**
  - Cùng lỗi `hashCode` không ổn định tại: `LegadoSourceImporter.convert` (`lib/core/source/legado_source_importer.dart:356` — nhập lại nguồn Legado sau restart tạo nguồn trùng lặp) và `BookRepository.saveTranslation` (`lib/core/storage/book_repository.dart:943` — đụng `src.hashCode` làm rollback toàn bộ bản dịch trả phí!).
- **Mức độ:** **P0** (Lỗi chí mạng 100% tái hiện sau mỗi lần restart app trên bản release thật!)
- **Cách xử lý:**
  1. Tạo hàm băm xác định `stableShortHash(String input)` dùng `sha256` (đã có `package:crypto` trong `pubspec.yaml`, không cần thêm thư viện) thay toàn bộ `.hashCode` dùng làm ID trong `explore_screen.dart`, `search_screen.dart`, `legado_source_importer.dart`, `book_repository.dart`.
  2. Trong `BookRepository.upsertBookPreservingState`, tra cứu fallback theo `(source_id, url)` nếu `getBook(incoming.id)` không thấy (tương thích ngược với các truyện đã lưu từ bản `0.4.0` trở về trước, không làm mất dữ liệu khi nâng cấp!).
  3. Trong `saveTranslation`, dùng `ConflictAlgorithm.ignore` hoặc `sha256` cho `glossary_terms.id`.
- **Cách tự động kiểm thử:** Unit test: chèn truyện với `id = 'bk_old_random'`, `(source_id='s1', url='https://example.invalid/b/1')`; sau đó gọi `upsertBookPreservingState` với `id` mới khác `'bk_old_random'` nhưng cùng `(s1, url)` → assert không crash, giữ nguyên tiến độ đọc và không tạo bản ghi trùng. Test `stableShortHash` cho giá trị cố định.

### DEV-02 — Đổi giờ hệ thống lùi về quá khứ làm treo `SourceHttpClient` hàng giờ
- **Điều kiện:** App vừa gọi 1 request tới nguồn truyện, sau đó người dùng (hoặc NTP/đổi múi giờ du lịch) chỉnh đồng hồ hệ thống lùi lại 1 giờ.
- **Các bước:** Gọi request tiếp theo tới cùng domain qua `SourceHttpClient.fetch`.
- **Kết quả đúng:** Chỉ chờ tối đa `minIntervalPerDomain` (1 giây) bằng đồng hồ đơn điệu (`Stopwatch`), không bao giờ bị ảnh hưởng bởi chỉnh giờ hệ thống. `explore_cache` vẫn xử lý hợp lý khi đồng hồ nhảy.
- **Dữ liệu SQLite:** `explore_cache(expires_at)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `SourceHttpClient._respectRateLimit` (`lib/core/parser/source_http_client.dart:197-209`) dùng `DateTime.now()` (wall-clock). Nếu đồng hồ lùi 1 giờ, `now.difference(prev)` = `-3600s` < `1s`, nên `minIntervalPerDomain - elapsed` = **+3601 giây** → app **treo cứng `Future.delayed` hơn 1 giờ đồng hồ** cho mọi request tới domain đó! Ngoài ra còn thiếu serialization khi 2 request song song tới cùng host cùng đọc `prev` trước khi ghi.
- **Mức độ:** **P0**
- **Cách xử lý:** Thay `Map<String, DateTime>` bằng `Stopwatch` đơn điệu (cộng thời gian chờ nối tiếp theo từng host), và clamp `delay <= minIntervalPerDomain`.
- **Cách tự động kiểm thử:** Unit test inject clock lùi 2 giờ giữa 2 lần `fetch` (hoặc kiểm chứng bằng `Stopwatch`) → assert lần fetch 2 hoàn tất trong ≤ `minIntervalPerDomain + 200ms`.

### DEV-03 — Chế độ tiết kiệm pin / Android 15 6h `onTimeout` & Cờ `wifi_only` / `charging_only` bị bỏ qua ở chế độ `Chạy`
- **Điều kiện:**
  - (a) Người dùng tạo phiên hàng đợi có `wifi_only = true` hoặc `charging_only = true`, sau đó bấm "Chạy" trên `DownloadQueueScreen`.
  - (b) Android 15 gọi `Service.onTimeout` sau 6h hoặc OS kill app giữa chừng khi đang dịch 1 chương.
- **Các bước:**
  1. Tắt Wi-Fi (dùng 4G) hoặc rút sạc → bấm "Chạy" trên `DownloadQueueScreen`.
  2. Mô phỏng `onSystemTimeout()` hoặc kill tiến trình khi item đang ở trạng thái `running`.
- **Kết quả đúng:** (a) Nếu không đủ điều kiện Wi-Fi/sạc, không đốt 4G/pin (hoặc báo rõ ràng trên UI rằng `wifi_only`/`charging_only` chỉ áp dụng khi bấm "Chạy nền" WorkManager, hoặc kiểm tra thực tế trước khi chạy); (b) khi `onSystemTimeout` kích hoạt, dừng an toàn, trả item về `pending` và giữ checkpoint để resume.
- **Dữ liệu SQLite:** `queue_sessions(wifi_only, charging_only, used_tokens)`, `download_queue(status, attempts)`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - (a) `QueueSessionCoordinator.runSession` (`lib/workers/queue_executor.dart:192-199`) khởi tạo `DownloadQueueWorker` với `constraintChecker` mặc định là `AlwaysAllowConstraintChecker`! Kết quả: trên `DownloadQueueScreen` hiển thị icon Wi-Fi (`download_queue_screen.dart:195`), nhưng bấm "Chạy" **luôn chạy cả trên 4G và không cắm sạc**! (Chỉ nút "Chạy nền" Android WorkManager tại `notification_service.dart:293-303` mới thực sự áp ràng buộc OS `NetworkType.unmetered` & `requiresCharging`).
  - (b) `PlatformWakelockGuard` (`lib/workers/platform_wakelock_guard.dart:17-31`) & `DownloadQueueWorker.onSystemTimeout` (`download_queue_worker.dart:179-181`) đã xử lý `isTimeout == true` và trả item về `pending` (TỐT).
- **Mức độ:** **P1** *(cần người dùng quyết định ở GĐ 2: thêm package `connectivity_plus`/`battery_plus` để kiểm tra thật ở chế độ foreground, hay chỉ hiển thị cảnh báo rõ khi bấm "Chạy" trực tiếp rằng Wi-Fi/Sạc chỉ áp dụng ở "Chạy nền" WorkManager).*
- **Cách tự động kiểm thử:** Unit test `DownloadQueueWorker` với `QueueConstraintChecker` trả `isUnmeteredWifi: false` → assert dừng với `QueueStopReason.constraintsNotMet` và 0 chương chạy.

### DEV-04 — Nâng cấp từ bản cũ & Đầy bộ nhớ (Disk Full) & Crash giữa lúc ghi
- **Điều kiện:**
  - (a) Nâng cấp từ schema v1 lên v2 (`AppDatabase._onUpgrade`).
  - (b) Android bật `allowBackup` mặc định + cài lại / chuyển máy khiến `flutter_secure_storage` ném `PlatformException` (`BadPaddingException` / `AEADBadTagException`) khi đọc key.
  - (c) Đầy bộ nhớ thiết bị khi ghi SQLite (`SQLITE_FULL`), xuất EPUB hoặc lưu từ điển VietPhrase.
- **Các bước:** Mở app với DB v1; giả lập `SecretStore.read` ném `PlatformException`; giả lập lỗi I/O khi xuất EPUB/lưu chương.
- **Kết quả đúng:** (a) Upgrade v1→v2 giữ nguyên 100% dữ liệu; (b) lỗi giải mã `flutter_secure_storage` không làm crash toàn bộ màn hình (`SettingsScreen`, `LibraryScreen`, `ReaderScreen`), tự bắt lỗi và thông báo người dùng nhập lại API Key; (c) lỗi đầy đĩa báo thông điệp rõ ràng, không tạo file EPUB hỏng nửa vời (ghi file tạm rồi rename).
- **Dữ liệu SQLite:** `app_settings` (tạo mới ở v2), toàn bộ bảng v1 giữ nguyên.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - (a) `AppDatabase._onUpgrade` (`lib/core/storage/app_database.dart:77-84`) tạo `app_settings` an toàn (TỐT).
  - (b) `AndroidManifest.xml` (`android/app/src/main/AndroidManifest.xml:10-14`) **không đặt `android:allowBackup="false"`**, và `SecureAiKeyStore.loadActiveConfig` (`lib/core/storage/secure_ai_key_store.dart:66-85`) không bắt `PlatformException` → nếu Keystore hỏng sau backup/restore Android, mọi lệnh gọi `loadActiveConfig()` đều crash!
  - (c) `EpubExporter.exportBookToFile` (`lib/core/exporter/epub_exporter.dart:111-113`) ghi trực tiếp vào tệp đích (`outFile.writeAsBytes`) không qua tệp `.tmp` → nếu đầy đĩa giữa chừng sẽ để lại tệp `.epub` hỏng nửa vời.
- **Mức độ:** **P1**
- **Cách xử lý:** Bọc `SecureAiKeyStore.loadActiveConfig` bắt lỗi giải mã keystore an toàn (trả config rỗng thay vì crash, cho phép người dùng ghi đè key mới); đặt `android:allowBackup="false"` trong `AndroidManifest.xml` *(hỏi xác nhận nếu ảnh hưởng chính sách backup Android)*; ghi EPUB qua file `.tmp` rồi `rename`.
- **Cách tự động kiểm thử:** Unit test: (1) mở DB v1 thật rồi upgrade lên v2, kiểm tra bảo toàn dữ liệu; (2) `SecretStore` mock ném `PlatformException` → `loadActiveConfig()` không crash; (3) `exportBookToFile` kiểm tra tạo file nguyên tử.

### DEV-05 — Xoay màn hình / Đổi kích thước cửa sổ Windows & `GoRouter` tạo mới trong `build()`
- **Điều kiện:** Đang ở trang `ReaderScreen` (chế độ Cuộn dọc hoặc Lật trang) hoặc sâu trong `/book/:id` → xoay màn hình Android hoặc resize/theme rebuild.
- **Các bước:**
  1. Đọc 50% chương ở chế độ Lật trang (`isPagedMode = true`), lưu `scroll_offset = 5.0` (chỉ số trang), rồi đổi sang Cuộn dọc và mở lại chương.
  2. Xoay màn hình ngang/dọc khi đang ở chế độ Cuộn dọc.
  3. Trigger rebuild widget gốc `OpenNovelAiApp`.
- **Kết quả đúng:** Giữ nguyên route hiện tại (không văng về `/library`), khôi phục đúng vị trí tương đối (~50%) khi xoay màn hình hoặc chuyển đổi giữa Lật trang ↔ Cuộn dọc.
- **Dữ liệu SQLite:** `reading_progress(scroll_percent, scroll_offset)`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `OpenNovelAiApp.build` (`lib/main.dart:33`) gọi `final router = createAppRouter();` bên trong `build()`! Mọi rebuild của `OpenNovelAiApp` tạo `GoRouter` mới và có thể đẩy người dùng về `/library`!
  - `ReaderScreen` dùng chung cột `scroll_offset` cho **2 đơn vị khác nhau**: pixel ở Cuộn dọc (`reader_screen.dart:133`) và `pageIndex` ở Lật trang (`reader_screen.dart:433`). Khi đổi từ Lật trang (trang 5 = 50%) sang Cuộn dọc và mở lại, dòng 291 nhảy về `5.0 px` (đầu chương = 0%) thay vì 50%!
- **Mức độ:** **P2**
- **Cách xử lý:** Chuyển `OpenNovelAiApp` giữ `final GoRouter _router = createAppRouter();` 1 lần (StatefulWidget hoặc final field). Khi khôi phục vị trí cuộn dọc, nếu `scrollOffset <= 0` hoặc lệch lớn so với `scrollPercent * maxScrollExtent`, ưu tiên `scrollPercent * maxScrollExtent`.
- **Cách tự động kiểm thử:** Widget test rebuild `OpenNovelAiApp` khi đang ở `/settings` → vẫn giữ `/settings`; test chuyển chế độ Lật trang 50% → Cuộn dọc → mở lại khôi phục ~50%.

---

## 6. Nhóm Dữ liệu và Bảo mật (Data Integrity & Security)

### SEC-01 — Regex độc hại (ReDoS) trong `replace_rules` tạo Zombie Isolate ăn 100% CPU vĩnh viễn & đầu độc `render_cache`
- **Điều kiện:** Người dùng nhập hoặc nhập Backup JSON chứa quy tắc `is_regex = 1`, `pattern = '(a+)+$'` (hoặc quy tắc ReDoS tương tự) rồi mở chương có chuỗi `"aaaaaaaaaaaaaaaaaaaaaaaaaaaa!"`.
- **Các bước:**
  1. Nhập Backup JSON chứa quy tắc ReDoS vào `replace_rules`.
  2. Mở chương trong `ReaderScreen` hoặc xuất EPUB.
- **Kết quả đúng:** Isolate chạy quá timeout (3s) bị **tiêu diệt ngay lập tức (`Isolate.kill(priority: Isolate.immediate)`)**, trả về văn bản gốc an toàn, **không** lưu kết quả timeout vào `render_cache`, và báo tên quy tắc lỗi để người dùng tắt/xóa.
- **Dữ liệu SQLite:** `replace_rules`, `render_cache(chapter_id, rules_version, rendered_text)`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `TextReplacerIsolate.applyInIsolate` (`lib/core/replacer/text_replacer_isolate.dart:60-76`) dùng `Isolate.run(...).timeout(...)`. Trong Dart, `.timeout()` trên `Future` của `Isolate.run` **KHÔNG HỦY ISOLATE!** Mỗi lần mở chương, một Zombie Isolate mới tiếp tục đốt 100% CPU vô hạn cho đến khi OS kill app!
  - `BookRepository.getRenderedChapterText` (`lib/core/storage/book_repository.dart:743-752`) lưu luôn kết quả timeout (bản gốc chưa thay chữ) vào `render_cache` vĩnh viễn cho `rules_version` đó!
- **Mức độ:** **P0**
- **Cách xử lý:** Viết lại `TextReplacerIsolate` dùng `Isolate.spawn` + `ReceivePort` + `Timer`, gọi `isolate.kill(priority: Isolate.immediate)` khi quá timeout; không ghi `render_cache` nếu `result.skippedInvalidRuleIds.contains('timeout')`.
- **Cách tự động kiểm thử:** Unit test với pattern ReDoS `(a+)+$` trên chuỗi 35 chữ `a` + `!`, timeout 300ms → assert trả về trong < 600ms, `skippedInvalidRuleIds` chứa `'timeout'`, isolate bị kill sạch, và `render_cache` không lưu bản ghi timeout.

### SEC-02 — Backup JSON hỏng / độc hại / xung đột FK & đường dẫn cục bộ tùy ý
- **Điều kiện:** Tệp Backup JSON (1) vượt kích thước quá lớn (ví dụ > 20 MB), (2) bị cắt cụt hoặc sai kiểu dữ liệu, (3) chứa `glossary_terms` / `replace_rules` / `reading_progress` trỏ tới `book_id` không tồn tại, (4) chứa `books.cover_local_path` trỏ ra ngoài thư mục app (path traversal `../../`), hoặc (5) chứa `sources` có `base_url: "file:///..."`.
- **Các bước:** Dán tệp JSON độc hại vào `BackupRestoreScreen` và bấm "Khôi phục dữ liệu".
- **Kết quả đúng:** Từ chối tệp vượt ngưỡng hoặc sai định dạng với thông báo rõ; bỏ qua an toàn các bản ghi con mồ côi (không crash rollback toàn bộ); không khôi phục `cover_local_path` trỏ ra ngoài/máy cũ; chặn scheme ngoài `http/https` cho `sources.base_url`; dùng `UPDATE`-trước-`INSERT` cho `source_repos` & `sources`.
- **Dữ liệu SQLite:** `source_repos`, `sources`, `books`, `reading_progress`, `glossary_terms`, `replace_rules`, `app_settings`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `BackupService.importBackup` (`lib/core/storage/backup_service.dart:123-348`):
  - Không kiểm tra kích thước chuỗi `rawJson`.
  - Dùng `ConflictAlgorithm.replace` cho `source_repos` (dòng 154) và `sources` (dòng 171) → làm `books.source_id = NULL`.
  - Không ánh xạ lại `book_id` khi gặp `UNIQUE(source_id, url)` và không kiểm tra `book_id` tồn tại trước khi chèn `reading_progress`/`glossary_terms`/`replace_rules` → crash FK!
  - Ghi thẳng `cover_local_path` từ JSON (`line 216`) dù tệp đó không tồn tại trên máy mới hoặc là đường dẫn độc hại.
  - Không kiểm tra scheme `http/https` của `sources.base_url`.
- **Mức độ:** **P0**
- **Cách xử lý:** Giới hạn kích thước backup (ví dụ ≤ 15 MB); `UPDATE` trước `INSERT` cho `source_repos`/`sources`; khớp `books` theo `id` HOẶC `(source_id, url)` để xây bảng ánh xạ `oldBookId -> resolvedBookId` rồi dùng cho `reading_progress`, `glossary_terms`, `replace_rules`; bỏ qua bản ghi con có `book_id` không tồn tại trong `books`; đặt `cover_local_path = null` khi restore; chỉ nhận `http/https` cho `base_url`.
- **Cách tự động kiểm thử:** Unit test `BackupService.importBackup` cho cả 5 biến thể hỏng/độc hại + test trùng `(source_id, url)` khác `book.id` + test nguồn đã tồn tại không làm mất `books.source_id`.

### SEC-03 — Lộ API Key / Cookie qua ngoại lệ, log, hoặc gửi HTTP plain-text qua `10.0.2.2`
- **Điều kiện:**
  - (a) Key dạng `sk-...` (DeepSeek / OpenAI / OpenRouter) hoặc `x-goog-api-key` xuất hiện trong phản hồi lỗi / `DioException` của `OpenAiCompatibleEngine`, `BatchTranslationService`, hoặc `AiAutoParser`.
  - (b) Kẻ tấn công hoặc người dùng cấu hình `base_url = "http://10.0.2.2:8080/v1"` trên điện thoại thật đang nối mạng Wi-Fi công ty dải `10.0.0.0/8`.
  - (c) Deep link `/cloudflare-verify?sourceId=s1&url=file:///etc/hosts` hoặc `javascript:...` mở `CloudflareVerifyScreen`.
- **Các bước:** Gọi các dịch vụ tương ứng với cấu hình/phản hồi lỗi trên.
- **Kết quả đúng:** Mọi chuỗi lỗi/SnackBar/`download_queue.error` đều che `AIza...`, `sk-...`, `Bearer ...`, `x-goog-api-key` và key đang dùng; `BatchTranslationService` và `AiAutoParser` bắt & redaction `DioException`; không gửi API Key qua HTTP tới `10.0.2.2` khi chạy release (hoặc chỉ cho `localhost`/`127.0.0.1`/`::1`); `CloudflareVerifyScreen` chỉ mở `http://` hoặc `https://`.
- **Dữ liệu SQLite:** `download_queue(error)` (không bao giờ lưu API key).
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `OpenAiCompatibleEngine._redactSecret` (`openai_compatible_engine.dart:94-101`) & `BatchTranslationService._redact` (`batch_translation_service.dart:102-110`): không có regex che `sk-[A-Za-z0-9_-]{10,}` tổng quát; `BatchTranslationService` (`lines 179-219`, `236-267`, `395-417`) và `AiAutoParser.buildOpenAiCaller` (`ai_auto_parser.dart:519-550`) **không bắt `DioException`**, để ngoại lệ mạng thô thoát ra ngoài; `OpenAiCompatibleEngine.translateStream` (`line 429`) cũng không bắt `DioException`.
  - `OpenAiCompatibleEngine._isLoopbackHost` (`openai_compatible_engine.dart:105-110`) và `AiAutoParser.buildOpenAiCaller` (`ai_auto_parser.dart:511`) coi `10.0.2.2` (IP LAN RFC1918 trên máy thật!) là loopback!
  - `CloudflareVerifyScreen` (`cloudflare_verify_screen.dart:107, 152`) chỉ kiểm tra `uri.hasScheme`, không kiểm tra `http`/`https` → cho phép nạp `file://` vào WebView có `JavaScriptMode.unrestricted`!
- **Mức độ:** **P1**
- **Cách xử lý:** Chuẩn hóa helper `SecretRedactor.redact(text, activeKey)` (che `activeKey`, `Bearer`, `AIza...`, `sk-...`, `x-goog-api-key`) dùng chung cho cả 3 engine/service và `DownloadQueueWorker`; bắt `DioException` trong `BatchTranslationService`, `AiAutoParser`, `translateStream`; bỏ `10.0.2.2` khỏi danh sách loopback mặc định (chỉ giữ `localhost`, `127.0.0.1`, `::1`); chỉ cho phép `http`/`https` trong `CloudflareVerifyScreen`.
- **Cách tự động kiểm thử:** Unit test giả lập lỗi chứa `sk-proj-secret123456789` / `AIzaSySecret123456` / `DioException` trên `BatchTranslationService`, `AiAutoParser`, `OpenAiCompatibleEngine` → assert chuỗi ngoại lệ không chứa secret; test `http://10.0.2.2` bị từ chối; test `CloudflareVerifyScreen` từ chối `file://`.

### SEC-04 — Ký tự lạ (XML control chars) làm hỏng file EPUB & tên file Windows cấm (`CON`, `NUL`, `...`)
- **Điều kiện:** Truyện chứa ký tự điều khiển ASCII `\x00`–`\x08`, `\x0B`, `\x0C`, `\x0E`–`\x1F` (thường lẫn từ web cào cũ) hoặc tên truyện là `CON`, `NUL`, `COM1`, hoặc kết thúc bằng dấu `.` / khoảng trắng trên Windows.
- **Các bước:** Gọi `EpubExporter.exportBookToFile` với truyện trên.
- **Kết quả đúng:** Lọc sạch ký tự điều khiển XML 1.0 bất hợp lệ trước khi đóng gói XHTML/OPF; chuẩn hóa tên file tránh tên thiết bị Windows và dấu chấm cuối.
- **Dữ liệu SQLite:** Chỉ đọc (`books`, `chapters`, `chapter_raw`, `translations`).
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `EpubExporter._xmlEscape` (`lib/core/exporter/epub_exporter.dart:316-323`) chỉ escape `& < > " '`, **không loại bỏ** ký tự điều khiển `\x00`–`\x08`, `\x0B`, `\x0C`, `\x0E`–`\x1F` → trình đọc EPUB (Calibre/Moon+/Kindle) báo lỗi XML Parse Error không mở được sách!
  - `EpubExporter._sanitizeFileName` (`epub_exporter.dart:307-314`) không chặn tên dành riêng Windows (`CON`, `PRN`, `AUX`, `NUL`, `COM1-9`, `LPT1-9`) và không cắt dấu `.` cuối tên (NTFS từ chối hoặc tạo file lỗi).
- **Mức độ:** **P1**
- **Cách xử lý:** Loại bỏ `[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]` trong `_xmlEscape`; bổ sung xử lý tên dành riêng Windows & strip dấu `.`/space cuối trong `_sanitizeFileName`.
- **Cách tự động kiểm thử:** Unit test xuất EPUB có `\x00`, `\x0B`, `\x1F` trong nội dung & tên truyện `'CON.'` → giải nén kiểm tra XHTML sạch control chars và tên file hợp lệ (vd `'book_CON.epub'`).

### SEC-05 — Truyện rất dài (3.000–5.000 chương) & Từ điển VietPhrase lớn (20 MB) gây treo UI / OOM
- **Điều kiện:** Truyện có 3.000–5.000 chương đã tải/dịch; hoặc người dùng nạp tệp `VietPhrase.txt` ~20 MB.
- **Các bước:**
  1. Mở `BookContentSearchScreen` tìm 1 từ khóa trong truyện 5.000 chương.
  2. Bấm "Xuất tệp EPUB 3.0 offline" khi truyện có quy tắc `replace_rules`.
  3. Nạp file `VietPhrase.txt` 20 MB trong `AiOnboardingScreen`.
- **Kết quả đúng:** Không treo UI Isolate, không OOM trên máy RAM 4GB.
- **Dữ liệu SQLite:** `chapters`, `chapter_raw`, `translations`, `render_cache`.
- **Hành vi code hiện tại `[Đã xác minh]`:**
  - `BookRepository.searchChaptersInBook` (`lib/core/storage/book_repository.dart:765-777`) `SELECT` toàn bộ `t.paragraphs_json, r.raw_text` của cả 5.000 chương lên Dart RAM cùng lúc không có `WHERE ... LIKE ?` ở tầng SQLite!
  - `EpubExporter.exportBookToBytes` (`lib/core/exporter/epub_exporter.dart:51-71`) gọi `repo.getRenderedChapterText(...)` trong vòng lặp — nếu cache trống sẽ **spawn 5.000 Isolate tuần tự** và giữ toàn bộ XHTML + ZIP trong RAM!
  - `AiOnboardingScreen._importVietPhraseLayer` (`lib/ui/settings/ai_onboarding_screen.dart:117-129`) gọi `file.readAsString()` và `parseKeyValueText` ngay trên main UI isolate (treo UI nhiều giây với từ điển thật).
- **Mức độ:** **P2**
- **Cách xử lý:** Thêm lọc sơ bộ `LIKE ?` ở SQLite cho `searchChaptersInBook` (giữ không đổi schema); trong `EpubExporter` áp `TextReplacer` theo lô trong 1 Isolate duy nhất thay vì 5.000 Isolate; nạp/parse file VietPhrase trong `Isolate.run` và giới hạn dung lượng tệp hợp lý.
- **Cách tự động kiểm thử:** Benchmark unit test trên 1.000 chương giả lập kiểm tra thời gian tìm kiếm & xuất EPUB không spawn N Isolate.

---

## 7. Nhóm Người dùng (Thao tác sai, Bấm liên tục, Người mới)

### USR-01 — Ghép / Đổi nguồn truyện sang một truyện đã tồn tại trên DB gây crash `UNIQUE(source_id, url)`
- **Điều kiện:** Người dùng nhập truyện "Phàm Nhân Tu Tiên" từ Novel Fever (`pending_match`, `bookId = imp_123`). Trước đó người dùng đã từng bấm xem "Phàm Nhân Tu Tiên" từ nguồn `s1` ở màn Khám Phá (tạo bản ghi `bk_abc` với `(source_id='s1', url='https://.../pntt')`).
- **Các bước:** Bấm "Tìm nguồn" trên thẻ `pending_match` → chọn đúng truyện đó trên nguồn `s1`.
- **Kết quả đúng:** Hợp nhất sạch tiến độ đọc (`last_read_chapter_idx`), bookmark, Glossary, Replace Rules vào bản ghi đích (hoặc xóa bản ghi rác chưa đọc `bk_abc` rồi gắn vào `imp_123`) mà không crash!
- **Dữ liệu SQLite:** `books`, `chapters`, `reading_progress`, `glossary_terms`, `replace_rules`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `BookRepository.bindPendingBook` (`lib/core/storage/book_repository.dart:347-368`) chạy thẳng `UPDATE books SET source_id = ?, url = ? WHERE id = ?` mà không kiểm tra xem `(source_id, url)` đã thuộc về `book_id` khác hay chưa; và `SearchScreen._selectItem` (`lib/ui/search/search_screen.dart:91`) không bọc `try/catch` → **crash `UNIQUE constraint failed: books.source_id, books.url`!**
- **Mức độ:** **P1**
- **Cách xử lý:** Trong `bindPendingBook` (bên trong transaction), kiểm tra có bản ghi khác trùng `(source_id, url)` không: nếu có, giữ lại tiến độ `max(last_read_chapter_idx)`, `in_history |`, `in_bookmark |`, `notify_enabled |`, chuyển `glossary_terms` & `replace_rules` sang bản ghi đích (tránh trùng), xóa bản ghi thừa và trả về `resolvedBookId` để `SearchScreen` mở đúng `/book/$resolvedBookId`.
- **Cách tự động kiểm thử:** Unit test tạo sẵn sách `bk_existing(source_id='s1', url='u1')` và sách pending `imp_1(last_read_chapter_idx=120)` → gọi `bindPendingBook(bookId: 'imp_1', sourceId: 's1', url: 'u1')` → assert không crash, tiến độ `120` được bảo toàn, chỉ còn 1 bản ghi cho `(s1, u1)`.

### USR-02 — Nhấn giữ "Dịch lại đoạn" bị lệch chỉ số đoạn khi `replace_rules` chèn xuống dòng `\n\n`
- **Điều kiện:** Chương đã dịch có 5 đoạn. Người dùng có quy tắc `replace_rules` thay một cụm từ bằng chuỗi chứa `\n\n` (hoặc xóa sạch 1 đoạn thành rỗng).
- **Các bước:** Nhấn giữ vào đoạn thứ 4 trên màn hình đọc để "Dịch lại đoạn này".
- **Kết quả đúng:** Ánh xạ chính xác chỉ số đoạn gốc trong `translations.paragraphs_json`, không sửa nhầm sang đoạn 3 hoặc đoạn 5, không ném `RangeError`.
- **Dữ liệu SQLite:** `translations(paragraphs_json)`.
- **Hành vi code hiện tại `[Đã xác minh]`:** `ReaderScreen._buildInteractiveTranslatedParagraphs` (`lib/ui/reader/reader_screen.dart:1185-1215`) tách `_renderedText` (đã qua `replace_rules`) bằng `.split('\n\n')` và truyền chỉ số `i` trực tiếp vào `_promptAndRetranslateParagraph(i)` vốn lập chỉ mục trên `content.translatedParagraphs[i]` (`line 791`) → lệch đoạn hoặc `RangeError`!
- **Mức độ:** **P2**
- **Cách xử lý:** Áp `replace_rules` theo từng đoạn (hoặc ghép bằng ký tự phân tách hiếm trước khi render) để bảo toàn chỉ số 1-1 giữa danh sách đoạn hiển thị và `translatedParagraphs`.
- **Cách tự động kiểm thử:** Unit/widget test với `replace_rules` chèn `\n\n` trong đoạn 0 → nhấn giữ đoạn 2 mở đúng đoạn 2.

### USR-03 — Người mới chưa có nguồn hay API Key thao tác khắp app
- **Điều kiện:** Cài mới 100% (DB trống, chưa có nguồn JSON, chưa gắn API Key).
- **Các bước:** Mở lần lượt 4 tab (Tủ Truyện, Khám Phá, Xếp Hạng, Cài Đặt), vào Tìm Kiếm, Auto-Parser, Hàng đợi, Backup, Kiểm tra chương mới.
- **Kết quả đúng:** Không có crash hay thông báo lỗi kỹ thuật (`StateError`, `FormatException`), mọi màn hình rỗng đều có hướng dẫn 1 chạm tới đúng chỗ thêm nguồn / thiết lập AI.
- **Dữ liệu SQLite:** Đọc sạch trên DB rỗng.
- **Hành vi code hiện tại `[Đã xác minh]`:** Đa số màn hình (`LibraryScreen`, `ExploreScreen`, `RankingScreen`, `SearchScreen`, `SourceManagerScreen`) đã có Empty State rõ ràng (TỐT). Còn 2 điểm yếu nhỏ: (1) `BookDetailScreen._enqueueBatch` (`book_detail_screen.dart:412`) và `LibraryScreen` (`library_screen.dart:335`) in thô `'Không tạo được hàng đợi: $e'` (hiển thị `'Bad state: ...'`); (2) `AiOnboardingScreen._testConnection` (`ai_onboarding_screen.dart:236`) in thô `'$e'` thay vì đi qua `AiErrorFormatter.formatAiError(e)`.
- **Mức độ:** **P3**
- **Cách xử lý:** Dùng `AiErrorFormatter.formatAiError(e)` trong `AiOnboardingScreen._testConnection` và làm sạch tiền tố `Bad state:` trong thông báo hàng đợi.
- **Cách tự động kiểm thử:** Widget test luồng người mới bấm Test Connection với API key rỗng/sai → hiển thị thông báo tiếng Việt thân thiện không lộ exception thô.

---

## 8. Phần chưa bao phủ (Uncovered Scope & Giới hạn kiểm chứng)

Để giữ báo cáo trung thực, các hạng mục sau **chưa được bao phủ bằng test tự động** và/hoặc cần kiểm tra thủ công trên thiết bị thật:
1. **Môi trường Flutter cục bộ:** Flutter SDK cục bộ tại `E:\sdks\flutter` bị treo khi biên dịch `flutter_tools.snapshot` (đã ghi nhận từ phiên trước). Trong GĐ 2, việc chứng minh **test fail trước → sửa → test pass** sẽ chạy trên **GitHub Actions CI** (nhánh riêng, không gắn tag/release) cho từng commit hoặc lô nhỏ.
2. **Phần cứng & HĐH đặc thù:**
   - Hành vi kill tiến trình nền đặc thù từng hãng OEM (MIUI/HyperOS, ColorOS, One UI Doze mode sau 2–6 giờ ngủ máy thật).
   - Lỗi đầy bộ nhớ vật lý thật (`ENOSPC` / `SQLITE_FULL` ở tầng kernel Android/Windows) — chỉ có thể mô phỏng một phần qua mock exception/IO.
   - Tương tác thật với Microsoft Edge WebView2 & Android WebView khi gặp Cloudflare Turnstile sống trên tên miền thật.
3. **API trả phí thực tế & tải lớn:** Không gọi API AI trả phí thật trong GĐ 2 (chỉ dùng mock Dio/Engine); các bài đo stress 5.000 chương thực tế trên điện thoại RAM 3–4GB cần kiểm chứng thủ công.
4. **Đa người dùng / Đồng bộ thời gian thực:** Chưa có server hay tài khoản, nên không kiểm thử mạng đồng bộ P2P/Cloud.
5. **Tấn công bảo mật cấp hệ điều hành:** Không kiểm thử thiết bị Android đã root (trích xuất Keystore/SQLite trực tiếp) hay MITM có cài chứng chỉ CA giả trên máy người dùng.

---

## 9. Các quyết định đã duyệt cho GĐ 2 (0 đổi schema DB, 0 thêm thư viện)

1. **`AI-02` (P0 — ĐÃ DUYỆT):** Đổi mặc định onboarding Gemini sang `gemini-3.5-flash-lite` và OpenRouter sang `google/gemini-3.5-flash-lite` (giữ nguyên cấu hình nếu người dùng cũ đã lưu model khác). `schemaVersion` giữ nguyên = `2`.
2. **`DEV-03` (P1 — ĐÃ DUYỆT Phương án A):** Không thêm thư viện mới. Hiển thị ghi chú/cảnh báo rõ trên UI khi `wifi_only` hoặc `charging_only` bật mà người dùng bấm nút `Chạy` trực tiếp rằng ràng buộc Wi-Fi/Sạc chỉ áp dụng cho `Chạy nền` (WorkManager Android).
3. **`CON-06` & `SYNC-02` (P0 — ĐÃ DUYỆT):**
   - Chặn khôi phục Backup khi hàng đợi đang chạy (chỉ coi item `running` có `updated_at` còn mới trong ngưỡng stale ~90–120s là đang chạy để tránh khóa vĩnh viễn sau crash).
   - Áp dụng **Gộp thông minh (Merge)**: giữ `chapter_id` cục bộ nếu còn tồn tại; ưu tiên bản có `last_read_at`/`updated_at` mới hơn (chỉ fallback sang `max(last_read_chapter_idx)` khi timestamp bằng nhau hoặc null); giữ `cover_local_path` cục bộ đang tồn tại nếu khôi phục trên cùng máy.
4. **`DEV-04` (P1 — ĐÃ DUYỆT):** Đặt `android:allowBackup="false"` trong `AndroidManifest.xml`, bọc bắt `PlatformException` ở `SecureAiKeyStore.loadActiveConfig`, và ghi EPUB qua file `.tmp` rồi `rename`.
5. **Quy trình Git & CI (ĐÃ DUYỆT):** Làm trên nhánh `fix/qa-hardening`, 1 commit/lỗi cục bộ, hoàn tất toàn bộ 4 Wave + rà tĩnh tổng thể rồi `git push` 1 lần lên GitHub Actions CI, không tag và không release.

### Ghi chú kỹ thuật bổ sung áp dụng trong GĐ 2
- `CON-04`: Vẫn cho phép lưu tiến độ ở `dispose()`, dùng cờ `markInHistory: false` và chỉ `UPDATE` khi dòng `books` còn tồn tại.
- `CON-05` + `CON-01`: `Map<String, Future>` chống trùng in-process; atomic claim SQLite chống trùng giữa Android UI và WorkManager; đặt `PRAGMA busy_timeout = 5000;` trước `PRAGMA journal_mode = WAL;` (gọi WAL qua `rawQuery`, bỏ qua `:memory:`); cập nhật heartbeat `updated_at` định kỳ để giữ ngưỡng stale ~90–120s.
- `DEV-01`: `upsertBookPreservingState` tra fallback theo `(source_id, url)` và trả về `resolvedBookId` cũ cho màn gọi; chuẩn hóa URL trước khi băm SHA-256.
- `DEV-02`: Dùng clock đơn điệu inject được và cập nhật `nextAllowedAt` theo host đồng bộ trước `await`.
- `NET-03` / `NET-04`: Chạy `upsertChapters` trong 1 transaction; fallback `gbk`/`gb18030` đọc từ raw bytes và ưu tiên nguồn `lang == 'zh'`.
- `AI-03`: Thêm `stream_options: {'include_usage': true}` kèm fallback bỏ trường này nếu gặp HTTP 400 không nhận trường.
- `SEC-01`: `Isolate.spawn` xử lý `onError`/`onExit` (và `try/catch` trong entry point), luôn `close()` `ReceivePort` + `cancel()` `Timer` ở mọi nhánh.
- `SEC-02`: Gộp `replace_rules` xử lý riêng `book_id IS NULL` cho global rules; kiểm tra scheme `http`/`https` cho cả `mirror_urls_json`.
- `SEC-03`: Tạo `SecretRedactor` trước/cùng `AI-01` để không lọt secret vào `download_queue.error`; chỉ giữ `10.0.2.2` là loopback khi `kDebugMode`.
- `SEC-04`: Kiểm tra tên thiết bị cấm Windows không phân biệt hoa thường, kể cả khi có đuôi mở rộng.
