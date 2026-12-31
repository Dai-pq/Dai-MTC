# HANDOFF — Bàn giao nhanh phiên mới

- **Trạng thái:** Đã xuất bản **GitHub Release `v0.2.0`** (run `52939084735`) và hoàn tất code **GĐ 15** trên `main` (`2a190ae`, CI `52941235435` PASS `99/99` tests). Theo quyết định ngày `2026-12-31`: **tạm dừng GĐ 16**, **gộp GĐ 15 vào `APK 0.2.1` của Chặng A**, chuyển ưu tiên sang lộ trình 3 chặng phục vụ người đọc (**Chặng A → B → C**, 0 đổi schema DB).
- **Ràng buộc:** **Chưa sửa code `lib/`** trước khi hoàn tất chấm mù **Bước 1.0**; không chạy `flutter`/`dart` cục bộ (dùng GitHub Actions CI); không chụp/xem/log API Key; không đưa tên miền thật vào repo chính; chỉ thao tác đúng package `com.opennovelai.open_novel_ai` (bản release không `run-as` được).
- **Đang chờ ở Bước 1.0:**
  1. Người dùng chạy script đánh giá chấm mù cục bộ (`scratch/run_step1_0_eval.py` với `scratch/step1_0_benchmark_slim.json` và `$env:GEMINI_API_KEY`).
  2. Chấm mù trên `scratch/step1_0_blind_review.md` và gửi lựa chọn (so sánh Prompt Cũ vs Mới, chọn mức Hán-Việt mặc định, kiểm tra lỗi giới tính/xưng hô).
- **Task kế tiếp sau khi chấm mù xong:**
  1. **Chặng A (`APK 0.2.1`):** Áp System Prompt đã chốt vào `TranslationPromptCodec`, vá kiểm tra thiếu đoạn `[1]..[n]` & `finish_reason`, sửa giá + bổ sung `gemini-3.5-flash-lite` trong `assets/model-catalog.json`, push CI & build APK `0.2.1` (gộp luôn GĐ 15).
  2. **Chặng B (`APK 0.2.2`):** Sửa `_queryText` + văn án PiaoTia, nút "Dịch giới thiệu" theo yêu cầu, Khám phá tự tải lưới 3 cột, thanh giãn dòng `lineHeight`.
  3. **Chặng C (`APK 0.3.0`):** Truyền 2 đoạn cuối qua ranh giới chunk, mã hóa giới tính trong Glossary `type`, nút "Dịch lại đoạn này" trong `ReaderScreen`.
- **Prompt 1 dòng:**
  `Đọc .agent/RULES.md, .agent/STATE.md, .agent/HANDOFF.md và kết quả chấm mù Bước 1.0 (scratch/step1_0_results.json + scratch/step1_0_answer_key.json), mở khóa đáp án rồi triển khai Chặng A (APK 0.2.1).`
