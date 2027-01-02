# STATE — Trạng thái dự án Dai-MTC

> Cập nhật: `2027-01-02` · Single source of truth ngắn gọn cho mọi phiên mới.

## [Đã xong]
- **GĐ 0 → GĐ 16 + QA Hardening (PR #1) + PERF Đợt 1 (`a5a66c3`) + PERF Đợt 2 (`9b6f1b4`) + CI Tối ưu (`7abbf49`):** Đã merge trọn vẹn vào `main`, CI full build [`53279584468`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53279584468) xanh 100% (`dart_test.yaml` 60s, `--concurrency=4`, `gradle/actions/setup-gradle@v4`, tách artifact `open-novel-ai-android-arm64`, input `build_target`).
- **Bộ lọc dịch Offline chuẩn QuickTranslator & Tự lấy nguồn 0-API (`feat/offline-filter-and-auto-source`, HEAD `a37c43e`):**
  - `SimpleZipReader` thuần Dart (0 dep ngoài, STORED/DEFLATE, chống ZIP bomb & path traversal).
  - `VietPhraseEngine` nâng cấp: **Luật Nhân (`LuatNhan.txt` `{0}/{1}/{2}`)** chống ReDoS, chuẩn hóa số Hán tiêu đề chương (`第十二章` → `Chương 12`), tầng đảo ngữ sở hữu & làm mượt Trung→Việt + hỗ trợ `styleLevel 1/2/3`, mở rộng bộ từ điển khởi đầu GPL-3.0.
  - `VietPhraseDictionaryStore`: cache Trie trong RAM theo `(mtime, size)` (`PERF-06`), nhập từng file `.txt` / đường dẫn / URL / gói `.zip` 1 chạm.
  - **Đặt Bộ lọc dịch Offline làm mặc định (0 API Key)** qua `SecureAiKeyStore.loadEffectiveConfig()`, giữ AI API (Gemini/DeepSeek/OpenRouter/OpenAI/Ollama) ở mục **Tùy chọn nâng cao** (`AiOnboardingScreen`), bật **tự động lọc metadata 0 đồng** (tên truyện, tác giả, văn án, mục lục) trên Tủ Truyện / Khám Phá / Tìm Kiếm / Chi Tiết Truyện.
  - **Tự lấy nguồn truyện 0-API (`AiAutoParser` + `WebViewCaptureScreen` + `SourceManagerScreen`):** Dán 1 URL truyện → tự rút & tải chương 1, tự dò `<form>` tìm kiếm & `remove_selectors` lọc rác, fallback WebView lấy HTML sau render JS + Cookie Cloudflare, và màn xem thử/chỉnh sửa CSS Selector trực quan (0 mạng, 0 AI).
  - **CI Nhanh [`53281176149`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53281176149):** XANH 100% trong **1m33s** (`flutter analyze` 0 issues, **557/557** unit & widget tests PASS; giữ nguyên `schemaVersion = 3`, 0 thư viện ngoài mới).

## [Đang làm]
- Chờ người dùng chốt: (1) build thử APK `arm64` / cài đè test thật trên điện thoại, hoặc (2) merge `feat/offline-filter-and-auto-source` vào `main`.

## [Tiếp theo]
1. Smoke test thật trên điện thoại Android (thử dán 1 link truyện bất kỳ + tải gói từ điển VietPhrase/Luật Nhân + đọc 0 đồng API).
2. Merge `feat/offline-filter-and-auto-source` vào `main` và cân nhắc phát hành tag mới.
