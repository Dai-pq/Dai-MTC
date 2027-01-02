# STATE — Trạng thái dự án Dai-MTC

> Cập nhật: `2027-01-02` · Single source of truth ngắn gọn cho mọi phiên mới.

## [Đã xong]
- **GĐ 0 → GĐ 16 + QA Hardening (PR #1) + PERF Đợt 1 (`a5a66c3`) + PERF Đợt 2 (`9b6f1b4`) + CI Tối ưu (`7abbf49`):** Toàn bộ đã ở trên `main`.
- **Bộ lọc dịch Offline chuẩn QuickTranslator & Tự lấy nguồn 0-API (`feat/offline-filter-and-auto-source`, đã merge vào `main`):**
  - `SimpleZipReader` thuần Dart (STORED/DEFLATE, chống ZIP bomb & path traversal), `VietPhraseDictionaryStore` cache RAM theo `(mtime, size)` (`PERF-06`) + nhập 1 chạm từ `.zip`/`.txt`/URL.
  - `VietPhraseEngine` nâng cấp toàn diện: **Luật Nhân (`LuatNhan.txt` `{0}/{1}/{2}`)** chống ReDoS, chuẩn hóa số Hán tiêu đề (`第 005 章`/`第　三　章`/`番外`/`序章`/`大结局`), xóa đủ 5 ký tự ẩn (`BOM/ZWSP/ZWNJ/NBSP/U+3000`), bảng quy đổi **Phồn thể → Giản thể**, lọc dòng quảng cáo/watermark web, tách bẫy lượng từ `把` (`那把`/`一把`), giữ nguyên khối token Hệ thống (`Lv.15`, `+2.5%`, `100%`, `1/2`), bảo toàn Hangul tiếng Hàn, phân tách xưng hô Đô thị/Cổ trang theo `styleLevel 1/2/3`, đảo ngữ sở hữu chuẩn ranh giới Unicode tiếng Việt.
  - **Mặc định Bộ lọc dịch Offline (0 API Key)** qua `loadEffectiveConfig()` (giữ AI API ở mục Tùy chọn nâng cao), tự động lọc metadata 0 đồng (tên truyện, tác giả, văn án, mục lục).
  - **Tự lấy nguồn 0-API nâng cấp:** dán 1 URL truyện → tự rút & tải tối đa **3 chương mẫu không trùng**, kiểm chứng độ ổn định selector, gộp lọc rác lặp lại giữa các chương, dò `<form>` tìm kiếm GET, `WebViewCaptureScreen` fallback cho JS/Cloudflare, và màn xem thử chuyển nhanh **`Ch. 1` / `Ch. 2` / `Ch. 3`** + chỉnh selector trực tiếp.
  - **Kiểm chứng:** CI nhanh [`53294409476`](https://github.com/Dai-pq/Dai-MTC/actions/runs/53294409476) **XANH 100% (1m34s, 572/572 tests)**; chạy thật cả 2 Windows E2E (`app_e2e_test.dart` + `offline_filter_and_auto_source_e2e_test.dart`) PASS; stress test 30 nguồn / 20 mẫu Auto-Parser 3 chương / 60 truyện / 5.000 chương / dịch 200 chương (`3.30 ms/ch`) / hàng đợi 100 chương (`0 token`) PASS; bản Windows Release EXE build cục bộ hoạt động ổn định.

## [Đang làm]
- Chờ chốt kế hoạch giai đoạn tiếp theo từ người dùng (tải gói từ điển chuẩn thực tế, hoàn thiện kiểm thử Android/phát hành `v0.5.0`, và các hạng mục còn lại của `PERF_REVIEW` / UX).

## [Tiếp theo]
1. Cài thử bản Android `arm64-v8a` mới nhất từ `main` CI lên điện thoại thật (`adb install -r`) để smoke test Bộ lọc Offline + Tự lấy nguồn 3 chương + WebView trên Android.
2. Triển khai kế hoạch phát triển tiếp theo theo lựa chọn của người dùng (Gói từ điển/chọn file di động, vá nợ kỹ thuật nhỏ còn lại, phát hành công khai `v0.5.0`).
