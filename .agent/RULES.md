# RULES — OpenNovelAI (Dai-MTC)

> Luật kiến trúc bắt buộc rút ra từ `docs/SPEC.md` và `docs/PLAN_REVIEW.md`.

## 1. Pháp lý & Mã nguồn mở (GPL-3.0)
- Giấy phép duy nhất: **GPL-3.0**. Chỉ dùng thư viện tương thích GPL-3.0 (MIT, BSD, Apache-2.0, GPL-3.0).
- **Cấm tuyệt đối** hardcode tên miền web truyện trong `lib/` **và** cấm lưu tên miền web truyện thật trong `sources/` của repo chính (chỉ dùng tên miền mẫu chuẩn RFC `*.invalid`). Nguồn thật chỉ nạp từ URL ngoài hoặc import cục bộ ngoài Git.
- **Cấm** sao chép logo, icon, tên thương hiệu hoặc font thương mại (`Avenir Next`, `Bookerly`, `Helvetica`, `Arial`, `Palatino`) từ app cũ. Chỉ dùng font mở SIL OFL 1.1 hỗ trợ tiếng Việt (phải nhúng `.ttf` thật trong `pubspec.yaml`).
- `test/fixtures/` chỉ chứa khung DOM thật + văn bản mẫu ngắn giả lập, không commit nguyên chương truyện có bản quyền.

## 2. Bảo mật & Dữ liệu
- API Key **chỉ lưu trong `flutter_secure_storage`**, tuyệt đối không lưu trong SQLite, log, crash report hay file sao lưu. Chặn gửi API Key qua HTTP không mã hóa ra ngoài loopback (`localhost`/`127.0.0.1`).
- Không bật `android:usesCleartextTraffic="true"` toàn cục; chỉ cho phép cleartext cho loopback qua `network_security_config.xml`.
- Không tự động giải CAPTCHA / vượt Cloudflare bằng script. Chỉ nhận diện Cloudflare ở HTTP `403`/`503` + `cf-mitigated` / `Just a moment...`, sau đó mở WebView cho người dùng tự xác minh.

## 3. Kiến trúc & 6 Chốt P0
- **Khám phá:** Chỉ tải metadata (cache 6–24h). Không tự tải/dịch 3 chương đầu lúc mở app.
- **Schema:** Khóa duy nhất chương là `UNIQUE(book_id, url)` (không dùng số chương parse từ tiêu đề vì có chương `(1/2)`, `(2/2)`). Lưu `raw_hash` và `book_identity_key`.
- **Nguồn & Mã hóa:** Hỗ trợ `mirror_urls[]`, luôn giải mã nguồn Trung bằng `GB18030` (tập cha GBK/GB2312).
- **Dịch AI:** Dùng interface trừu tượng `TranslationEngine` (để cắm VietPhrase offline ở `v0.5`). Chia nhỏ chương > 2.500–3.000 chữ Hán. Đầu ra thống nhất `[1]..[n]` + `<<<META` (không dùng JSON bao toàn văn). Mặc định Onboarding: Gemini (#1), DeepSeek (#2).
- **Thay thế chữ lỗi:** **Non-destructive** (giữ nguyên `chapter_raw` và `translations`). Khớp `whole_word` chuẩn Unicode tiếng Việt; chạy `book` trước → `global` sau; Preview/Apply trong `Isolate`.
- **Treo máy:** Lưu checkpoint từng chương, có giới hạn `max_chapters` & `max_tokens`, xử lý `onTimeout` (Android 15 6h/24h).

## 4. Quy chuẩn Code, Nghiệm thu & Git
- Mỗi atomic task phải đi kèm Unit Test tương ứng và vượt qua `flutter analyze` + `flutter test` trước khi commit.
- **Luật nghiệm thu trung thực:** Không đánh dấu `ĐÃ XONG` cho tính năng cốt lõi nếu mới chỉ qua mock/unit test; phải ghi rõ `CHỜ THỬ THỰC TẾ` cho đến khi có bằng chứng chạy trên thiết bị thật.
- Commit theo Conventional Commits (`docs:`, `chore:`, `feat:`, `fix:`, `test:`) và `git push origin main` sau mỗi task xanh.
