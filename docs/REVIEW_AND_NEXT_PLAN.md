# REVIEW & NEXT PLAN — OpenNovelAI (Dai-MTC)

> Ngày review: 2026-12-29 · HEAD được review: `cd1871c` · CI chuẩn: run `52341820497` (47/47 test, APK ✓, EXE ✓)
> Cách đọc: **✅ có bằng chứng** · **⚠️ có code nhưng chưa nối** · **❌ chưa có** · **CHƯA KIỂM CHỨNG** = chưa chạy trên thiết bị thật.

## 1. Kết luận nhanh

| Hạng mục | Đánh giá |
|---|---|
| Lõi logic (parser, replacer, AI codec/pipeline, worker, DB) | ✅ Tốt, có unit test, CI xanh |
| **Luồng end-to-end dùng được thật** (nguồn → TOC → chương → đọc/dịch) | ❌ **Chưa có.** App hiện chỉ hiển thị dữ liệu đã có sẵn trong DB |
| Đóng gói | ⚠️ Build được APK/EXE nhưng APK release **có khả năng không có quyền INTERNET**, ký debug key, chưa có tên/icon riêng |
| Kiểm thử thực tế trên thiết bị | **CHƯA KIỂM CHỨNG** (0 lần cài APK/EXE thật) |
| **Mức sẵn sàng phát hành v0.1.0** | **Chưa nên phát hành** — cần xong GĐ 8 + GĐ 9 + checklist thực tế (Mục 5) |

## 2. Review theo giai đoạn đã làm

| GĐ | Đã làm (bằng chứng) | Khoảng trống phát hiện khi review |
|---|---|---|
| 0 | LICENSE GPL-3.0, DISCLAIMER, CI (`6bf178a`) | CI dùng `actions/checkout@v4` (cảnh báo Node20); chưa có job release theo tag |
| 1 | Theme 8 màu/7 font, `TranslationEngine`, schema 13 bảng, router (`4e4dcc3`–`a62548c`) | Chưa có cơ chế migration v1→v2 (sẽ cần khi thêm cột rule/tiến độ) |
| 2 | Fixtures, `HtmlRuleParser`, `SourceHttpClient`, importer NF, UI Tủ/Nhập/Chi tiết/Đọc (`c12bc0b`–`70ddd72`) | `SourceHttpClient(` và `HtmlRuleParser(` **không được khởi tạo ở đâu trong `lib/ui`** (grep) → BookDetail không tải TOC, Reader không tải chương ([reader_screen.dart#L182](file:///e:/project/Dai-MTC/lib/ui/reader/reader_screen.dart#L182) chỉ hiện "(Chương chưa có nội dung)") |
| 2 | Nút **Tìm nguồn** cho `pending_match` | ⚠️ Chỉ SnackBar + `context.go('/explore')` ([library_screen.dart#L165-L176](file:///e:/project/Dai-MTC/lib/ui/library/library_screen.dart#L165-L176)); **không có màn Tìm kiếm** |
| 3 | `TextReplacer(Isolate)`, `render_cache`, `ReplaceRulesScreen` (`bc414c4`–`986011f`) | OK. Chưa đo hiệu năng >1.000 chương trên máy thật (CHƯA KIỂM CHỨNG) |
| 4 | Codec `[1]..[n]`+`<<<META`, `OpenAiCompatibleEngine`, pipeline, `SecureAiKeyStore` (`62246e1`–`e46c67d`) | Chưa gọi API thật lần nào (CHƯA KIỂM CHỨNG token/latency/định dạng trả về của Gemini OpenAI-compat endpoint) |
| 5 | `DownloadQueueWorker`, `NewChapterChecker` + test (`8158573`–`8c6535f`) | ⚠️ `DownloadQueueWorker(`/`NewChapterChecker(` chỉ được tạo trong test → **không có executor thật, scheduler, foreground service, notification** |
| 6 | `SourceRepoManager`, Explore/Ranking/SourceManager (`4dbd582`–`e1ffa14`) | ⚠️ `saveExploreSection` ([source_repo_manager.dart#L386](file:///e:/project/Dai-MTC/lib/core/parser/source_repo_manager.dart#L386)) chỉ được gọi trong test → Explore/Ranking **luôn rỗng** với người dùng thật. Rule JSON chưa có schema cho `explore/ranking/search` |
| 7 | `saveTranslation` + glossary, nút Dịch AI (`d968084`–`6001ed1`) | `sourceLang: 'zh'` hardcode ([reader_screen.dart#L148](file:///e:/project/Dai-MTC/lib/ui/reader/reader_screen.dart#L148)); chưa có nút chuyển Gốc/Bản dịch |
| UI+ | Queue/Glossary screen, CI scaffold platform (`a29e773`–`d9f2310`) | Queue screen chỉ quản lý session trong DB, chưa có nút "Tạo hàng đợi" từ BookDetail |
| Reader | Phân trang/cuộn, settings | `ReaderSettings` chỉ trong RAM ([providers.dart#L98](file:///e:/project/Dai-MTC/lib/core/storage/providers.dart#L98)) → mất khi tắt app; `scroll_offset` có cột DB nhưng chưa khôi phục vị trí |

## 3. Lỗ hổng & mục tiêu bổ sung (ưu tiên)

### P0 — chặn việc dùng thật
| # | Vấn đề → Ảnh hưởng | Đề xuất |
|---|---|---|
| P0-1 | Không có `SourceService` nối HTTP + parser → app không tải được gì | Tạo `lib/core/source/source_service.dart`: `search()`, `fetchBookInfo()`, `fetchToc()` (phân trang TOC), `fetchChapter()` (gộp trang con, GB18030) dùng rule JSON |
| P0-2 | Rule JSON thiếu khối `search`, `explore`, `ranking`, `tocPagination`, `contentNextPage`, `lang`, `encoding` | Chốt **Rule Schema v1** trong `docs/SOURCE_RULE_SCHEMA.md` + validator + test bằng fixtures hiện có |
| P0-3 | Explore/Ranking rỗng | `ExploreRefresher`: kéo-để-làm-mới → gọi `explore` rule → `saveExploreSection` (vẫn 0 token AI) |
| P0-4 | Không có Search; `pending_match` không ghép được | `SearchScreen` (đa nguồn, timeout từng nguồn) + "Tìm nguồn" mở Search với tên truyện điền sẵn → chọn kết quả → `bindPendingBook()` giữ `last_read_chapter` |
| P0-5 | BookDetail/Reader không tải mạng | BookDetail: nút "Cập nhật mục lục" + tự tải lần đầu; Reader: nếu thiếu `chapter_raw` → fetch → `saveChapterRaw` → render |
| P0-6 | APK release do `flutter create` sinh ra: `AndroidManifest.xml` main **không khai báo `INTERNET`** (chỉ manifest debug/profile có) → mọi request lỗi trên APK release | Commit `android/` + `windows/` vào repo; thêm `INTERNET`, `POST_NOTIFICATIONS`, `FOREGROUND_SERVICE(_DATA_SYNC)`, `WAKE_LOCK`; tên app "OpenNovelAI", icon tự vẽ. *Trạng thái: suy ra từ hành vi mặc định của Flutter, CHƯA KIỂM CHỨNG trên máy — kiểm bằng Mục 5 TC-02* |

### P1 — cần cho v0.1.0
| # | Vấn đề | Đề xuất |
|---|---|---|
| P1-1 | Hardcode `sourceLang 'zh'` | Lấy từ `sources.lang`; nguồn `vi` → ẩn nút Dịch |
| P1-2 | Không chuyển Gốc ↔ Bản dịch, không lưu settings đọc, không khôi phục vị trí | Bảng `app_settings` (key/value) hoặc `shared_preferences` (BSD-3); toggle Gốc/Dịch; restore `scroll_offset` |
| P1-3 | Worker không chạy thật | `QueueExecutor` (fetch → dịch → lưu) cắm vào `DownloadQueueWorker`; nút "Tải/Dịch N chương" trên BookDetail |
| P1-4 | Không chạy nền / thông báo | Android: `flutter_foreground_task` (MIT) cho hàng đợi, `workmanager` (MIT) cho kiểm tra chương mới 6–12h; `flutter_local_notifications` (BSD-3); Windows: `wakelock_plus` (BSD-3) + kiểm tra khi mở app. *Cần xác minh license từng gói trước khi thêm* |
| P1-5 | Cloudflare 403/503 chỉ báo lỗi | Màn WebView xác minh thủ công (người dùng tự vượt, app chỉ lấy cookie) — Android `webview_flutter` (BSD-3); Windows cân nhắc `webview_windows` (CHƯA KIỂM CHỨNG license/độ ổn định) |
| P1-6 | APK ký debug key → không cài đè được giữa các bản | Keystore trong GitHub Secrets; job `release` khi push tag `v*` đính kèm APK/EXE (zip) |
| P1-7 | Phản hồi chậm vì máy không có Flutter | Cài Flutter SDK cục bộ (tuỳ chọn) hoặc giữ CI nhưng thêm `integration_test/` chạy `-d windows` trên CI |
| P1-8 | Chưa có migration | `onUpgrade` v1→v2 + test nâng cấp DB có dữ liệu |

### P2 — sau v0.1.0
Sao lưu/khôi phục (không chứa key) · FTS5 tìm trong truyện · TTS · VietPhrase offline (v0.5) · thống kê token/chi phí theo ngày · tối ưu ảnh bìa (cache + giới hạn kích thước) · emulator Android trên CI.

## 4. Kế hoạch triển khai tiếp theo

| GĐ | Mục tiêu | Atomic tasks (mỗi task = 1 commit + CI xanh) | Tiêu chí hoàn thành |
|---|---|---|---|
| **8** — Nguồn end-to-end | P0-1…P0-5 | 8.1 Rule Schema v1 + validator + test · 8.2 `SourceService` (search/info/toc/chapter, phân trang, GB18030) test bằng fixtures + fake HTTP · 8.3 BookDetail tải TOC · 8.4 Reader fetch chương thiếu · 8.5 `SearchScreen` + "Tìm nguồn" bind `pending_match` · 8.6 Explore/Ranking refresh ghi `explore_cache` · 8.7 Repo rule mẫu **ngoài `lib/`** (`sources/sample-index.json`) | Từ app trắng: nhập index JSON → tìm 1 truyện → thêm tủ → mở chương 1 đọc được (integration test trên fixtures + kiểm tay) |
| **9** — Nền tảng & trình đọc | P0-6, P1-1, P1-2, P1-8 | 9.1 Commit `android/`,`windows/` + permission + tên/icon · 9.2 `app_settings` + migration v2 · 9.3 sourceLang theo nguồn + toggle Gốc/Dịch · 9.4 restore vị trí đọc | APK cài trên máy thật mở được mạng (TC-02 pass) |
| **10** — Treo máy & thông báo | P1-3, P1-4, P1-5 | 10.1 `QueueExecutor` + nút tạo hàng đợi · 10.2 foreground service Android + wakelock Windows · 10.3 `workmanager` + notification chương mới · 10.4 WebView xác minh CF | Treo 20 chương, tắt màn hình 10 phút vẫn chạy; kill app → resume đúng checkpoint |
| **11** — Kiểm thử thực tế & v0.1.0 | P1-6, P1-7 | 11.1 `integration_test/` chạy Windows trên CI · 11.2 keystore + job release theo tag · 11.3 chạy toàn bộ Mục 5, ghi `docs/FIELD_TEST_REPORT.md` · 11.4 sửa lỗi phát hiện · 11.5 tag `v0.1.0` | Tất cả TC P0 ở Mục 5 pass, báo cáo có bằng chứng |

## 5. Kế hoạch kiểm thử thực tế (Field Test)

**Chuẩn bị:** `gh run download <run_id> -D build_artifacts` → Android: `adb install -r build_artifacts/open-novel-ai-android-apk/app-release.apk`; log: `adb logcat -s flutter | Select-Object -Last 30`. Windows: giải nén artifact, chạy `open_novel_ai.exe`. Nguồn thật: tối đa 1–3 truyện/nguồn, delay 1–2 s. API key nhập trực tiếp trên thiết bị (không gửi qua chat/log).

| ID | Ưu tiên | Kịch bản | Tiêu chí pass | Bằng chứng cần lưu |
|---|---|---|---|---|
| TC-01 | P0 | Cài & mở app lần đầu (Android + Windows) | Không crash, vào Onboarding < 3 s | Ảnh chụp, logcat 30 dòng |
| TC-02 | P0 | Kết nối mạng trên APK release (nhập index JSON qua URL) | Tải được danh sách nguồn | Ảnh SourceManager |
| TC-03 | P0 | Onboarding Gemini key thật → "Kiểm tra kết nối" | Báo thành công; key không xuất hiện trong logcat / file DB | `adb shell run-as` không khả dụng với release → kiểm bằng bản debug + grep DB |
| TC-04 | P0 | Tìm truyện → thêm tủ → mở TOC → đọc chương 1 (nguồn VN UTF-8) | Nội dung đúng, không rác HTML | Ảnh Reader |
| TC-05 | P0 | Như TC-04 với nguồn CN GBK có chia trang | Không lỗi mã hóa, gộp đủ trang | Ảnh + số ký tự |
| TC-06 | P0 | Dịch 1 chương CN bằng Gemini | Bản dịch đủ đoạn `[1]..[n]`, glossary sinh ra, raw giữ nguyên | Token in/out, thời gian (ghi bảng) |
| TC-07 | P0 | Nhập kệ sách NF (dán 5 dòng) → "Tìm nguồn" ghép 1 bộ | Bộ chuyển từ `pending_match` sang bình thường, giữ chương đang đọc | Ảnh trước/sau |
| TC-08 | P1 | Replace rule `whole_word` toàn truyện, rồi tắt rule | Hiển thị đổi đúng, tắt rule → về bản gốc | Ảnh |
| TC-09 | P1 | Hàng đợi 20 chương, tắt màn hình 10 phút | Tiến độ tăng, không bị kill | Ảnh Queue + logcat |
| TC-10 | P1 | Kill app giữa hàng đợi → mở lại → Resume | Tiếp tục đúng chương checkpoint, không trùng | Ảnh Queue |
| TC-11 | P1 | Tắt mạng giữa chừng / giả lập 429 | Tạm dừng + backoff, không mất dữ liệu | Log |
| TC-12 | P1 | Nguồn bị Cloudflare | Hiện WebView xác minh, không tự vượt | Ảnh |
| TC-13 | P1 | Thông báo chương mới (đặt chu kỳ ngắn ở bản debug) | Nhận notification đúng truyện | Ảnh |
| TC-14 | P2 | Hiệu năng: truyện >1.000 chương (TOC + replace) | Cuộn TOC mượt, replace không treo UI | Thời gian đo |
| TC-15 | P2 | Cài đè bản mới (cùng keystore) | Dữ liệu tủ truyện còn nguyên | Ảnh |

**Đo token thực tế (TC-06):** ghi `prompt_tokens`/`completion_tokens` từ response cho 3 chương → cập nhật lại ước lượng trong `docs/PLAN_REVIEW.md` Mục 4.

## 6. Quyết định đã chốt (2026-12-29)
1. **ADB & OpenNovelAI:** Đã duyệt. Chỉ cài, chạy, lấy logcat và thao tác UI trong đúng `applicationId` của OpenNovelAI (không đụng app khác, kể cả Novel Fever); không đọc dữ liệu cá nhân, không chụp màn hình khi có API key, hỏi trước nếu clear dữ liệu app.
2. **Commit `android/` & `windows/`:** Đã duyệt. Đặt `applicationId` chuẩn; `.gitignore` chặn `local.properties`, `key.properties`, `*.jks`, `*.keystore`, `build/`, `ephemeral/`; chỉnh `ci.yml` không ghi đè thư mục đã commit.
3. **Rule JSON mẫu:** Tạm đặt trong `sources/` (ngoài `lib/`), thiết kế loader hỗ trợ nạp từ URL ngoài / import local để sau tách repo riêng không sửa logic. Viết cho `truyenfull.live` và 1 nguồn Trung HTML tĩnh (kiểm tra CF/GBK trước); không commit nội dung truyện thật, kèm HTML fixture giả lập trong `test/`.
4. **Gemini API key:** Người dùng tự nhập tay trên thiết bị khi field test; lưu qua `flutter_secure_storage`, không log/in key, test tự động dùng mock.
5. **Khóa ký release & tag `v0.1.0`:** Không tự tạo/commit keystore — cung cấp hướng dẫn lệnh `keytool` + tên GitHub Secrets trong `ci.yml`. Chỉ gắn tag `v0.1.0` sau khi hoàn tất GĐ 11, CI xanh và người dùng xác nhận smoke test xong.
