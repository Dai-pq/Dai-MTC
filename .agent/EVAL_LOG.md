# EVAL_LOG — Nhật ký Tự Đánh Giá Định Kỳ

| Thời điểm / Chặng | Commit | Bám SPEC & P0/P1 | Fixtures / Dữ liệu thật | Hiệu năng / Bộ nhớ | Bản quyền / GPL-3.0 | Tech debt / UX Zero-Code | Hành động |
|---|---|---|---|---|---|---|---|
| Khởi tạo SPEC & `.agent/` | `b6160dd` | Đủ 4 quyết định + 6 P0 | Dựa trên đo thật Novel Fever + probe VN/CN | N/A | Chốt GPL-3.0, cấm hardcode domain & font thương mại | Máy cục bộ thiếu Flutter SDK → dùng CI | Tiếp tục GĐ 0 |
| GĐ 0 + GĐ 1 (Scaffold, Theme, AI, DB) | `6bf178a`–`a62548c` | Đóng P0-3 (`UNIQUE(book_id, url)`), P0-6 (7 font OFL), Onboarding Gemini #1 / DeepSeek #2 | Test SQLite in-memory pass | Schema tách `chapter_raw`/`translations`, có index | 100% dependency MIT/BSD/Apache-2.0 tương thích GPL-3.0 | Đã xử lý cảnh báo Flutter 3.50 `material.dart` trong `analysis_options.yaml` | Tiếp tục GĐ 2 |
| GĐ 2 lõi (Fixtures, Parser, Importer, Replacer) | `c12bc0b`–`fix` | Đóng P0-2 (GB18030, CF 403/503), P1-2 (`whole_word` Unicode), P1-5 (Importer) | 3 fixtures (VN UTF-8, CN GBK chia trang, CN UTF-8) + 14 unit tests; phát hiện & sửa ngay lỗi P0 regex thiếu ngoặc đóng trong `TextReplacer` | `TextReplacer` chưa đưa vào `Isolate` (ghi backlog P1 cho GĐ 3) | Không hardcode domain trong `lib/`, fixtures chỉ chứa văn bản giả lập ngắn | Cần bổ sung UI MVP-1 ở phiên tiếp theo | Chốt xanh CI & dừng Mức VÀNG |
