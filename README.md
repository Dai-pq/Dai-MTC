# OpenNovelAI (`Dai-MTC`)

Ứng dụng đọc truyện và dịch thuật AI mã nguồn mở, hoạt động **Local-First** trên **Android** và **Windows** (Flutter + SQLite/Drift).

## Tính năng cốt lõi
- **Mã nguồn mở GPL-3.0 & BYOK:** Không lưu trữ nội dung trên máy chủ riêng, không tích hợp sẵn tên miền nguồn; người dùng tự thêm kho nguồn cộng đồng qua link/QR và gắn API Key riêng (mặc định **Gemini**, preset #2 **DeepSeek**, hỗ trợ OpenAI-compatible / OpenRouter / Ollama).
- **Tách nguồn Việt & Ngoại:** Nguồn tiếng Việt đọc trực tiếp (0 token AI); nguồn Trung/ngoại ngữ đi qua pipeline dịch 3 tầng (Glossary → AI chia nhỏ chương + định dạng `[1]..[n]` → Regex hậu xử lý).
- **Thay thế chữ lỗi toàn truyện (Non-destructive):** Giữ nguyên bản gốc và bản dịch AI; bật/tắt quy tắc không làm mất dữ liệu.
- **Treo máy tải/dịch & Thông báo chương mới:** Lưu checkpoint từng chương, đặt trần ngân sách token, tương thích Android 15 và Windows.
- **Nhập nhanh kệ sách:** Hỗ trợ dán danh sách truyện + số chương đang đọc từ app cũ vào kệ sách (`pending_match`).

## Tài liệu
- Đặc tả kỹ thuật: [docs/SPEC.md](docs/SPEC.md)
- Báo cáo rà soát kiến trúc: [docs/PLAN_REVIEW.md](docs/PLAN_REVIEW.md)
- Tuyên bố miễn trừ trách nhiệm: [DISCLAIMER.md](DISCLAIMER.md)
- Giấy phép: [LICENSE](LICENSE) (GNU GPL v3.0)
