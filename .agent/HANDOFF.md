# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:**
  - **GĐ 11 HOÀN TẤT 100% trên Android thật (`YPQS6PI7JBCY4LHE`):** **TC-06 PASS** (dịch thật Chương 1 `完美世界` bằng **`gemini-3.5-flash`** trong `29.1s`, `RAW_CN_PRESERVED=True`, 3 thuật ngữ Glossary, `2.405 token`/chương ngắn, `KEY_LEAK_COUNT=0`), **TC-08b PASS** (`BUG-FT-7/8`), **TC-09 PASS** (tắt màn hình MIUI `20/20`), **TC-10 PASS** (force-kill → Resume `20/20`), **TC-11 PASS**, **TC-15 PASS** (`OpenNovelAI-android-arm64-v8a.apk` `23,1 MB`, ký release cố định, `adb install -r` `Success`).
  - **GĐ 12 (`v0.1.0-beta cleanup`) ĐÃ MERGE & PUSH LÊN `main`:** 3 bộ font SIL OFL 1.1 nhúng `.ttf` thật (`Noto Serif`, `Literata`, `Noto Sans`), `BookCoverImage` có `Referer`, ẩn `Lật trang`, xóa tab Ghi chú/placeholder GĐ 5, vá `BUG-FT-9`, nối `previousSummary`/`genreHint`, preset `gemini-3.5-flash`/`deepseek-flash`, `AiErrorFormatter`, dialog ước tính token, `tu 6` → `tu vi`, đồng bộ `sqflite`, và `integration_test/app_e2e_test.dart`.
- **Ràng buộc:** Chỉ thao tác trên `com.opennovelai.open_novel_ai`, không chụp/log API key, chưa gắn tag `v0.1.0-beta` trước khi CI GĐ 12 xanh 100% và người dùng duyệt.
- **Task kế tiếp:**
  1. Xác minh CI GĐ 12 trên `main` (Analyze & Tests + Windows E2E `integration_test/app_e2e_test.dart` + APK ký cố định + Windows ZIP).
  2. Cài đè APK GĐ 12 (`adb install -r`, giữ nguyên tủ truyện & Gemini key!) để kiểm nhanh 3 font OFL + ảnh bìa + ẩn Lật trang.
  3. Sau khi người dùng duyệt, gắn & push tag **`v0.1.0-beta`** (tự động tạo GitHub Release) → chuyển sang **GĐ 13 (Beta Test 10–15 người thật)**.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và docs/FIELD_TEST_REPORT.md; kiểm tra CI GĐ 12 trên main, cài đè APK ký cố định smoke test nhanh font/ảnh bìa rồi báo người dùng duyệt gắn tag v0.1.0-beta sang GĐ 13.`
