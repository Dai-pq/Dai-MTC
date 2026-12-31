# STATE — Trạng thái dự án Dai-MTC

## [Đã xong]
- **GĐ 0 → GĐ 14 (`v0.2.0`):** Đã phát hành công khai `v0.1.0-beta` và `v0.2.0` (run `52939084735` 4/4 jobs xanh).
- **GĐ 15 (`15.1 → 15.4`, gộp chung vào bản `0.3.0`):** Remote Model Catalog, AppUpdateChecker, Aho-Corasick Glossary, Batch API -50%, Thống kê Token/Chi phí, WorkManager chạy nền + Android 15 `onTimeout` + `wifi_only`/`charging_only`, Windows WebView2 Cloudflare.
- **Chặng A + B + C (`0.3.0+4` — Gộp liền mạch, 0 đổi schema DB):**
  - **Bước 1.0 & A2:** Chấm mù xác nhận Mức 2 thắng 2/2, `temp = 0.3` thắng 3/3; triển khai System Prompt mới tách Trung/Hàn, 3 mức văn phong Hán-Việt (mặc định Mức 2) trong `TranslationPromptCodec` + cấu hình chọn mức trên `AiOnboardingScreen`.
  - **A3 & Catalog:** Phát hiện thiếu đoạn `[1]..[n]`, `finish_reason`, chữ ngoại lai sót, âm tiết Việt hỏng (0 báo nhầm từ mượn/tên phiên âm), dịch lại đúng đoạn lỗi tối đa 1 lần, banner cảnh báo không xóa chữ; cập nhật bảng giá chính thức `2026-12-31` trong `assets/model-catalog.json`.
  - **B1 → B4:** Sửa văn án rỗng (`@index`, `<br>`, dò nhãn `内容简介：`), nút **"Dịch giới thiệu"** theo yêu cầu (cache RAM) + tiêu đề chương đã dịch trên TOC (`BookDetailScreen`), **Khám phá tự tải + lưới 3 cột bìa** (`ExploreScreen`), thanh kéo **Giãn dòng `lineHeight`** (`ReaderScreen`).
  - **C1 → C3:** Truyền 2 đoạn dịch cuối & giữ nhân vật qua ranh giới chunk (`TranslationPipeline`), mã hóa giới tính trong cột `type` Glossary (`char_m`/`char_f`/`char_n`) + UI sửa giới tính (`GlossaryScreen`), **"Dịch lại đoạn này"** (±1 đoạn ngữ cảnh + ghi chú tùy chọn) ngay trong `ReaderScreen` mà không sửa `chapter_raw`.
  - Đồng bộ `docs/SPEC.md` (đóng 4 điểm lệch) và `docs/ROADMAP.md`.

## [Đang làm]
- Chạy **CI full build 1 lần duy nhất** cho bản **`0.3.0+4`** (gồm trọn bộ GĐ 15 + Chặng A–C) để kiểm chứng `flutter analyze`, toàn bộ unit/widget tests, Windows EXE + E2E và Android APK ký release (CHƯA tag / CHƯA phát hành GitHub Release).

## [Tiếp theo]
- Smoke test tổng hợp 1 lần trên **APK `0.3.0`** (Android thật) & **Windows EXE `0.3.0`** → sau khi xác nhận OK mới gắn tag `v0.3.0` và quyết định mở lại **GĐ 16** (Obtainium/F-Droid, VietPhrase `v0.5`).
