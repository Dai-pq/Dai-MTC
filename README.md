# OpenNovelAI (`Dai-MTC`)

Ứng dụng đọc truyện chữ và dịch thuật AI mã nguồn mở, hoạt động **Local-First** trên **Android** và **Windows** (Flutter + SQLite `sqflite`/`sqflite_common_ffi`, giấy phép **GNU GPL-3.0**).

> **Đối tượng mục tiêu (`v0.1.0-beta`):** Độc giả truyện chữ Trung/Việt muốn đọc đa nền tảng (Android & Windows) và tự chủ dịch bằng API Key riêng (BYOK) có từ điển thuật ngữ (**Glossary**) và tóm tắt mạch truyện liên chương.

## Tính năng cốt lõi
- **Mã nguồn mở GPL-3.0 & BYOK:** Không lưu trữ nội dung trên máy chủ riêng, không tích hợp sẵn tên miền web truyện thật; người dùng tự nạp kho nguồn JSON bên ngoài và tự gắn API Key (mặc định **Google Gemini**, preset #2 **DeepSeek**, hỗ trợ OpenRouter / OpenAI-compatible / Ollama cục bộ).
- **Tách nguồn Việt & Ngoại:** Nguồn tiếng Việt (`lang: "vi"`) đọc trực tiếp **0 token AI**; nguồn Trung/ngoại ngữ (`GB18030`/UTF-8) đi qua pipeline dịch 3 tầng (Glossary → chia nhỏ chương định dạng `[1]..[n]` + `<<<META` → hậu xử lý Regex).
- **Thay thế chữ lỗi toàn truyện (Non-destructive):** Giữ nguyên bản gốc và bản dịch AI; khớp nguyên từ `whole_word` chuẩn Unicode tiếng Việt trên `Isolate` + `render_cache`.
- **Treo máy tải/dịch & Kiểm tra chương mới:** Lưu checkpoint từng chương (chịu được force-kill & ngắt mạng), giới hạn ngân sách chương/token, Android Foreground Service `dataSync` & Windows `wakelock_plus`.
- **Nhập nhanh kệ sách:** Hỗ trợ dán danh sách truyện + số chương đang đọc từ Novel Fever vào kệ sách (`pending_match`) rồi ghép nguồn giữ nguyên chương đang đọc.

## Cài đặt nhanh (`v0.1.0-beta`)
1. **Tải bản dựng từ GitHub Releases:**
   - **Android:** Tải `OpenNovelAI-android-arm64-v8a.apk` (nhẹ nhất cho máy 64-bit) hoặc `OpenNovelAI-android-universal.apk` (có thể dùng kèm [Obtainium](https://github.com/ImranR98/Obtainium) để tự theo dõi cập nhật từ GitHub Releases).
   - **Windows:** Tải `OpenNovelAI-windows-x64.zip`, giải nén và chạy `open_novel_ai.exe`.
   - Đối chiếu mã băm trong `SHA256SUMS.txt` nếu cần kiểm tra toàn vẹn tệp.

## Hướng dẫn thiết lập 3 bước (3 phút)
1. **Thêm kho nguồn JSON của bạn:** Vào **Cài Đặt → Quản lý kho nguồn truyện (JSON)** → chọn **URL Index** hoặc **Dán JSON** tuân thủ [SOURCE_RULE_SCHEMA.md](docs/SOURCE_RULE_SCHEMA.md) (xem cấu trúc mẫu tại [sources/example-index.json](sources/example-index.json)).
2. **Gắn API Key AI (chỉ cần nếu đọc nguồn ngoại ngữ):**
   - Tạo API Key miễn phí tại [Google AI Studio](https://aistudio.google.com/apikey) (hoặc dùng key DeepSeek / OpenRouter / Ollama cục bộ).
   - Vào **Cài Đặt → AI Dịch thuật** → dán API Key → bấm **Kiểm tra kết nối** → **Lưu cấu hình AI**.
   - *Lưu ý bảo mật:* API Key chỉ lưu mã hóa cục bộ qua `flutter_secure_storage`, không lưu SQLite/log và bị chặn gửi qua `http://` ra ngoài `localhost`. *(Lưu ý: gói miễn phí Google AI Studio có điều khoản cho phép Google dùng dữ liệu cải thiện mô hình; dùng gói trả phí hoặc Ollama cục bộ nếu cần riêng tư tuyệt đối.)*
3. **Đọc & Dịch:** Mở tab **Khám Phá** hoặc **Tìm Kiếm** → chọn truyện → bấm biểu tượng dịch trên thanh tiêu đề trình đọc hoặc đưa vào **Hàng đợi treo máy**.

## Tài liệu kỹ thuật
- Đặc tả kiến trúc: [docs/SPEC.md](docs/SPEC.md)
- Chuẩn Schema Rule nguồn: [docs/SOURCE_RULE_SCHEMA.md](docs/SOURCE_RULE_SCHEMA.md)
- Hướng dẫn khóa ký Release Android: [docs/RELEASE_SIGNING.md](docs/RELEASE_SIGNING.md)
- Báo cáo kiểm thử thực tế trên thiết bị: [docs/FIELD_TEST_REPORT.md](docs/FIELD_TEST_REPORT.md)
- Tuyên bố miễn trừ trách nhiệm: [DISCLAIMER.md](DISCLAIMER.md)
- Giấy phép: [LICENSE](LICENSE) (GNU GPL v3.0)
